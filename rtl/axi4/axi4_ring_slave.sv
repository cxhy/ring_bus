`timescale 1ns/1ps
module axi4_ring_slave #(
    parameter int ID_WIDTH = 4,
    parameter int AXI_BITS = 33,
    parameter int SHIFT = AXI_BITS - 7,
    parameter logic [63:0][27:0] CAP_BYTES = '0,
    parameter logic [63:0][3:0] SEL_BITS = '0
) (
    input  logic clk, rst_n,

    input  logic [ID_WIDTH-1:0] s_axi_awid,
    input  logic [AXI_BITS-1:0] s_axi_awaddr,
    input  logic [7:0] s_axi_awlen,
    input  logic [2:0] s_axi_awsize,
    input  logic [1:0] s_axi_awburst,
    input  logic s_axi_awlock,
    input  logic [3:0] s_axi_awcache,
    input  logic [2:0] s_axi_awprot,
    input  logic [3:0] s_axi_awqos, s_axi_awregion,
    input  logic s_axi_awvalid,
    output logic s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    input  logic s_axi_wlast, s_axi_wvalid,
    output logic s_axi_wready,
    output logic [ID_WIDTH-1:0] s_axi_bid,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input  logic s_axi_bready,

    input  logic [ID_WIDTH-1:0] s_axi_arid,
    input  logic [AXI_BITS-1:0] s_axi_araddr,
    input  logic [7:0] s_axi_arlen,
    input  logic [2:0] s_axi_arsize,
    input  logic [1:0] s_axi_arburst,
    input  logic s_axi_arlock,
    input  logic [3:0] s_axi_arcache,
    input  logic [2:0] s_axi_arprot,
    input  logic [3:0] s_axi_arqos, s_axi_arregion,
    input  logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [ID_WIDTH-1:0] s_axi_rid,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rlast, s_axi_rvalid,
    input  logic s_axi_rready,

    output logic [32:0] lite_awaddr,
    output logic lite_awvalid,
    input  logic lite_awready,
    output logic [31:0] lite_wdata,
    output logic [3:0] lite_wstrb,
    output logic lite_wvalid,
    input  logic lite_wready,
    input  logic [1:0] lite_bresp,
    input  logic lite_bvalid,
    output logic lite_bready,
    output logic [32:0] lite_araddr,
    output logic lite_arvalid,
    input  logic lite_arready,
    input  logic [31:0] lite_rdata,
    input  logic [1:0] lite_rresp,
    input  logic lite_rvalid,
    output logic lite_rready
);
    if (ID_WIDTH < 1) begin : g_bad_config
        initial $fatal(1, "Require ID_WIDTH >= 1");
    end

    localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;
    localparam logic [1:0] FIXED = 2'b00, INCR = 2'b01, WRAP = 2'b10;

    logic unused_attributes;
    assign unused_attributes = ^{s_axi_awlock, s_axi_awcache, s_axi_awprot,
                                 s_axi_awqos, s_axi_awregion, s_axi_arlock,
                                 s_axi_arcache, s_axi_arprot, s_axi_arqos, s_axi_arregion};

    function automatic logic legal_burst(
        input logic [11:0] offset, input logic [7:0] len,
        input logic [2:0] size, input logic [1:0] burst
    );
        logic [10:0] last_word;
        logic valid_span;
        last_word = {1'b0, offset[11:2]} + {3'b0, len};
        case (burst)
            FIXED: valid_span = len <= 8'd15;
            INCR:  valid_span = last_word < 11'd1024;
            WRAP:  valid_span = len == 1 || len == 3 || len == 7 || len == 15;
            default: valid_span = 1'b0;
        endcase
        legal_burst = size == 3'd2 && offset[1:0] == 0 && valid_span;
    endfunction

    // Every legal burst stays in one page. A WRAP span is an aligned
    // power of two in words, so LEN selects exactly the bits that advance.
    function automatic logic [9:0] word_mask(input logic [1:0] burst, input logic [7:0] len);
        case (burst)
            INCR: word_mask = '1;
            WRAP: word_mask = {2'b0, len};
            default: word_mask = '0;
        endcase
    endfunction

    function automatic logic [9:0] next_word(input logic [9:0] word_index, mask);
        next_word = (word_index & ~mask) | ((word_index + 10'd1) & mask);
    endfunction

    typedef enum logic [1:0] {W_ADDR, W_BEAT, W_LITE, W_REPLY} wstate_t;
    wstate_t wstate;
    logic [8:0] w_left;
    logic [9:0] w_mask;
    logic w_buffered, w_last, w_failed;
    logic [3:0] w_strb;

    // All mapping boundaries are at least 16 KiB aligned. Translate once
    // on AW/AR acceptance, then only the low 12 bits can change per beat.
    // A page write at that edge takes effect for subsequent addresses.
    logic [63:0][12:0] page;
    function automatic logic [32:0] translate(input logic [AXI_BITS-1:0] addr);
        logic [5:0] id;
        logic [26:0] offset;
        id = addr[AXI_BITS-1 -: 6];
        offset = 27'(addr[SHIFT:0]);
        if (SEL_BITS[id] != 0 && addr[SHIFT])
            offset = (27'(page[id]) << SHIFT) | 27'(addr[SHIFT-1:0]);
        return {id, offset};
    endfunction

    // The unconfigured 8 GiB bridge delegates all checks to the ring.
    // In a configured bridge only implemented slots can reach AXI-Lite.
    function automatic logic forward_beat(input logic [32:0] addr);
        if (CAP_BYTES == '0) return 1'b1;
        case (addr[32:27])
            0: return 1'b0;
            1, 2: return addr[26:0] <= 27'h44;
            default: return {1'b0, addr[26:0]} < CAP_BYTES[addr[32:27]];
        endcase
    endfunction

    logic [63:0] writable;
    logic [5:0] write_id, read_id;
    logic page_write_ok, page_read_ok;
    assign write_id = lite_awaddr[7:2];
    assign read_id = lite_araddr[7:2];
    assign page_write_ok = lite_awaddr < 256 && writable[write_id];
    assign page_read_ok = lite_araddr < 256 && SEL_BITS[read_id] != 0;

    logic w_bad_beat, w_skip, w_response, w_local, w_execute;
    assign w_local = !forward_beat(lite_awaddr);
    assign w_bad_beat = w_last != (w_left == 9'd1) ||
                        (w_strb != 0 && (w_strb != 4'hf || (w_local && !page_write_ok)));
    assign w_execute = !w_failed && !w_bad_beat && w_strb == 4'hf;
    assign w_skip = !w_execute || w_local;

    for (genvar k = 0; k < 64; k++) begin : gen_page
        if (SEL_BITS[k] != 0) begin : enabled
            localparam int BITS = int'(SEL_BITS[k]);
            logic [BITS-1:0] q;
            assign writable[k] = lite_wdata != 0 && (lite_wdata >> BITS) == 0;
            assign page[k] = 13'(q);
            always_ff @(posedge clk) begin
                if (!rst_n) q <= BITS'(1);
                else if (wstate == W_BEAT && w_buffered && w_execute &&
                         page_write_ok && write_id == 6'(k))
                    q <= lite_wdata[BITS-1:0];
            end
        end else begin : disabled
            assign page[k] = '0;
            assign writable[k] = 1'b0;
        end
    end

    assign w_response = lite_bvalid && lite_bready;

    assign s_axi_awready = wstate == W_ADDR;
    assign s_axi_wready = !w_buffered && (wstate == W_ADDR || wstate == W_BEAT);
    assign s_axi_bvalid = wstate == W_REPLY;
    assign s_axi_bresp = w_failed ? SLVERR : OKAY;
    assign lite_wstrb = 4'hf;
    assign lite_bready = wstate == W_LITE && !lite_awvalid && !lite_wvalid;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wstate <= W_ADDR;
            w_left <= '0;
            w_mask <= '0;
            w_buffered <= 1'b0;
            w_last <= 1'b0;
            w_strb <= '0;
            w_failed <= 1'b0;
            s_axi_bid <= '0;
            lite_awaddr <= '0;
            lite_wdata <= '0;
            lite_awvalid <= 1'b0;
            lite_wvalid <= 1'b0;
        end else begin
            if (s_axi_wvalid && s_axi_wready) begin
                w_buffered <= 1'b1;
                lite_wdata <= s_axi_wdata;
                w_last <= s_axi_wlast;
                w_strb <= s_axi_wstrb;
            end

            case (wstate)
                W_ADDR: if (s_axi_awvalid) begin
                    s_axi_bid <= s_axi_awid;
                    lite_awaddr <= translate(s_axi_awaddr);
                    w_mask <= word_mask(s_axi_awburst, s_axi_awlen);
                    w_left <= {1'b0, s_axi_awlen} + 9'd1;
                    w_failed <= !legal_burst(s_axi_awaddr[11:0], s_axi_awlen,
                                             s_axi_awsize, s_axi_awburst);
                    wstate <= W_BEAT;
                end
                W_BEAT: if (w_buffered) begin
                    w_buffered <= 1'b0;
                    if (!w_skip) begin
                        lite_awvalid <= 1'b1;
                        lite_wvalid <= 1'b1;
                        wstate <= W_LITE;
                    end
                end
                W_LITE: begin
                    if (lite_awready) lite_awvalid <= 1'b0;
                    if (lite_wready) lite_wvalid <= 1'b0;
                end
                W_REPLY: if (s_axi_bready) wstate <= W_ADDR;
            endcase

            if ((wstate == W_BEAT && w_buffered && w_skip) || w_response) begin
                w_failed <= w_failed || (w_response ? lite_bresp != OKAY : w_bad_beat);
                w_left <= w_left - 9'd1;
                lite_awaddr[11:2] <= next_word(lite_awaddr[11:2], w_mask);
                wstate <= w_left == 9'd1 ? W_REPLY : W_BEAT;
            end
        end
    end

    typedef enum logic [2:0] {R_ADDR, R_SEND, R_WAIT, R_REPLY, R_REJECT} rstate_t;
    rstate_t rstate;
    logic [8:0] r_left;
    logic [9:0] r_mask;

    assign s_axi_arready = rstate == R_ADDR;
    assign lite_arvalid = rstate == R_SEND && forward_beat(lite_araddr);
    assign lite_rready = rstate == R_WAIT;
    assign s_axi_rvalid = rstate == R_REPLY || rstate == R_REJECT;
    assign s_axi_rlast = r_left == 9'd1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rstate <= R_ADDR;
            r_left <= '0;
            r_mask <= '0;
            s_axi_rid <= '0;
            s_axi_rresp <= OKAY;
            s_axi_rdata <= '0;
            lite_araddr <= '0;
        end else begin
            case (rstate)
                R_ADDR: if (s_axi_arvalid) begin
                    s_axi_rid <= s_axi_arid;
                    lite_araddr <= translate(s_axi_araddr);
                    r_mask <= word_mask(s_axi_arburst, s_axi_arlen);
                    r_left <= {1'b0, s_axi_arlen} + 9'd1;
                    if (legal_burst(s_axi_araddr[11:0], s_axi_arlen,
                                    s_axi_arsize, s_axi_arburst)) begin
                        rstate <= R_SEND;
                    end else begin
                        s_axi_rresp <= SLVERR;
                        s_axi_rdata <= '0;
                        rstate <= R_REJECT;
                    end
                end
                R_SEND: if (!forward_beat(lite_araddr)) begin
                    s_axi_rresp <= page_read_ok ? OKAY : SLVERR;
                    s_axi_rdata <= page_read_ok ? 32'(page[read_id]) : '0;
                    rstate <= R_REPLY;
                end else if (lite_arready) rstate <= R_WAIT;
                R_WAIT: if (lite_rvalid) begin
                    s_axi_rresp <= lite_rresp;
                    s_axi_rdata <= lite_rresp == OKAY ? lite_rdata : '0;
                    rstate <= R_REPLY;
                end
                R_REPLY, R_REJECT: if (s_axi_rready) begin
                    r_left <= r_left - 9'd1;
                    if (s_axi_rlast) rstate <= R_ADDR;
                    else if (rstate == R_REPLY) begin
                        lite_araddr[11:2] <= next_word(lite_araddr[11:2], r_mask);
                        rstate <= R_SEND;
                    end
                end
                default: rstate <= R_ADDR;
            endcase
        end
    end
endmodule
