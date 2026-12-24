`timescale 1ns/1ps
// SoC route for axi4_ring_dma only. ID=0, word INCR, one burst per direction.
// Wire address, LEN, sidebands, W data, WSTRB and WLAST straight to DDR.
module ring_dma_route #(
    parameter logic [63:0] M0_FIRST = 64'd4, M0_LAST = 64'd3,
    parameter logic [63:0] M1_FIRST = 64'd4, M1_LAST = 64'd3
) (
    input logic clk, rst_n,
    input logic [63:0] araddr, awaddr,
    input logic [7:0] arlen, awlen,
    input logic arvalid, rready, awvalid, wvalid, wlast, bready,
    output logic arready, rvalid, rlast, awready, wready, bvalid,
    output logic [31:0] rdata,
    output logic [1:0] rresp, bresp,

    output logic d_arvalid, d_rready, d_awvalid, d_wvalid, d_bready,
    input logic d_arready, d_rvalid, d_rlast, d_awready, d_wready, d_bvalid,
    input logic [31:0] d_rdata,
    input logic [1:0] d_rresp, d_bresp
);
    function automatic logic permitted(input logic [63:0] addr, first, limit,
                                       input logic [7:0] len);
        logic [64:0] last_byte;
        begin
            last_byte = {1'b0, addr} + {55'd0, len, 2'b11};
            permitted = addr >= first && last_byte <= {1'b0, limit};
        end
    endfunction

    logic allow_read, allow_write;
    assign allow_read = permitted(araddr, M0_FIRST, M0_LAST, arlen);
    assign allow_write = permitted(awaddr, M1_FIRST, M1_LAST, awlen);

    logic [8:0] rejected_beats;
    logic rejecting;
    assign rejecting = rejected_beats != 0;
    assign d_arvalid = arvalid && !rejecting && allow_read;
    assign arready = !rejecting && (!allow_read || d_arready);
    assign d_rready = !rejecting && rready;
    assign rvalid = rejecting || d_rvalid;
    assign rlast = rejecting ? rejected_beats == 1 : d_rlast;
    assign rdata = rejecting ? '0 : d_rdata;
    assign rresp = rejecting ? 2'b11 : d_rresp;

    always_ff @(posedge clk) begin
        if (!rst_n) rejected_beats <= '0;
        else if (arvalid && arready && !allow_read)
            rejected_beats <= {1'b0, arlen} + 9'd1;
        else if (rejecting && rready)
            rejected_beats <= rejected_beats - 9'd1;
    end

    // W may cross before AW. Until AW is accepted the master holds its address.
    typedef enum logic [1:0] {ADDRESS, FORWARD, DRAIN, ERROR_B} route_t;
    route_t route;
    assign d_awvalid = route == ADDRESS && awvalid && allow_write;
    assign awready = route == ADDRESS && (!allow_write || d_awready);
    assign d_wvalid = wvalid && (route == FORWARD ||
                      (route == ADDRESS && awvalid && allow_write));
    assign wready = route == DRAIN || (route == FORWARD && d_wready) ||
                    (route == ADDRESS && awvalid && (!allow_write || d_wready));
    assign d_bready = route == FORWARD && bready;
    assign bvalid = route == ERROR_B || (route == FORWARD && d_bvalid);
    assign bresp = route == ERROR_B ? 2'b11 : d_bresp;

    always_ff @(posedge clk) begin
        if (!rst_n) route <= ADDRESS;
        else case (route)
            ADDRESS: if (awvalid && awready) begin
                if (allow_write) route <= FORWARD;
                else if (wvalid && wlast) route <= ERROR_B;
                else route <= DRAIN;
            end
            DRAIN: if (wvalid && wlast) route <= ERROR_B;
            FORWARD, ERROR_B: if (bvalid && bready) route <= ADDRESS;
        endcase
    end
endmodule
