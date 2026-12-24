`timescale 1ns/1ps
// Single-beat CPU, two one-burst DDR responders, and one end node.
module consumer (
    input logic clk, reset_req, hold_response,
    input logic [3:0] clear_ack,
    output logic clear_req, rst_n, read_pending, write_pending,
    input logic [63:0] cpu_addr,
    input logic w_before_aw, fail_third,
    input logic [127:0] descriptor,
    output logic [3:0] committed,
    output logic [1:0] fetched,
    output logic [63:0] cpu_base,
    output logic cpu_hit, ddr_seen,
    input logic [31:0] wdata,
    input logic awvalid, wvalid, arvalid,
    output logic awready, wready, arready, bvalid, rvalid,
    output logic [1:0] bresp, rresp, irq,
    output logic [31:0] rdata,
    output logic [5:0] target_id,
    output logic complete, fault
);
    `include "config.svh"
    localparam int NODES = CONFIG_NODES, ID_WIDTH = CONFIG_ID_WIDTH;
    logic cpu_awready, cpu_arready, cpu_wready;
    assign awready = cpu_hit && cpu_awready;
    assign arready = cpu_hit && cpu_arready;
    assign wready = cpu_hit && cpu_wready;
    logic [63:0] offset;
    assign cpu_base = CPU_BASE;
    assign offset = cpu_addr - CPU_BASE;
    assign cpu_hit = cpu_addr >= CPU_BASE && offset[63:33] == 0;

    ring_reset manager (.clk, .reset_req, .clear_ack, .clear_req, .rst_n);
    localparam int TARGET = CONFIG_NODE_0;
    assign target_id = 6'(TARGET);
    logic [48:0] to_peer, to_bridge;
    logic bridge_fault, peer_fault;
    assign fault = bridge_fault || peer_fault;
    logic [ID_WIDTH-1:0] rid, bid, arid, awid;
    logic rlast, ar, rr, aw, w, last, br;
    logic [63:0] src, dst;
    logic [7:0] rlen, wlen;
    logic [2:0] rsize, wsize;
    logic [1:0] rburst, wburst;
    logic [31:0] data;
    logic [3:0] strb;
    logic reading, written, replied, fetching, payload_read;
    logic [3:0] reads, writes;
    assign read_pending = reading;
    assign write_pending = written && writes == 8 && !replied;
    function automatic logic [31:0] sample(input logic [3:0] index);
        return 32'h8765_4321 ^ {index, index, 20'd0, index};
    endfunction

    logic arv, arr, rv, ready_r, rl, awv, awr, wv, wrdy, bv, ready_b, accept_aw;
    logic [1:0] resp_r, resp_b;
    logic [31:0] payload;
    assign accept_aw = !w_before_aw || writes == 8;
    ring_dma_route #(.M0_FIRST(M0_FIRST), .M0_LAST(M0_LAST),
                     .M1_FIRST(M1_FIRST), .M1_LAST(M1_LAST)) ddr_route (
        .clk, .rst_n, .araddr(src), .awaddr(dst), .arlen(rlen), .awlen(wlen),
        .arvalid(arv), .arready(arr), .rvalid(rv), .rready(ready_r),
        .rlast(rl), .rdata(payload), .rresp(resp_r), .awvalid(awv), .awready(awr),
        .wvalid(wv), .wready(wrdy), .wlast(last), .bvalid(bv), .bready(ready_b), .bresp(resp_b),
        .d_arvalid(ar), .d_arready(1'b1), .d_rready(rr), .d_rvalid(read_pending && !hold_response),
        .d_rdata(fetching ? descriptor[{reads[1:0],5'd0} +: 32] : sample(reads)),
        .d_rlast(reads == (fetching ? 3 : 7)), .d_rresp('0),
        .d_awvalid(aw), .d_awready(accept_aw), .d_wvalid(w), .d_wready(1'b1),
        .d_bready(br), .d_bvalid(write_pending && !hold_response), .d_bresp('0)
    );

    axi4_ring_dma #(.NODES(NODES), .ID_WIDTH(ID_WIDTH)) bridge (
        .clk, .rst_n, .ring_out(to_peer), .ring_in(to_bridge), .link_fault(bridge_fault), .irq,
        .s_axi_awaddr(offset[32:0]), .s_axi_awid('1), .s_axi_awlen('0), .s_axi_awsize(3'd2),
        .s_axi_awburst(2'd1), .s_axi_awlock('0), .s_axi_awcache('0), .s_axi_awqos('0),
        .s_axi_awprot('0), .s_axi_awregion('0), .s_axi_awvalid(awvalid && cpu_hit), .s_axi_awready(cpu_awready),
        .s_axi_wdata(wdata), .s_axi_wstrb('1), .s_axi_wlast(1'b1),
        .s_axi_wvalid(wvalid && cpu_hit), .s_axi_wready(cpu_wready),
        .s_axi_bready(1'b1), .s_axi_bvalid(bvalid), .s_axi_bresp(bresp), .s_axi_bid(bid),
        .s_axi_araddr(offset[32:0]), .s_axi_arid('1), .s_axi_arlen('0), .s_axi_arsize(3'd2),
        .s_axi_arburst(2'd1), .s_axi_arlock('0), .s_axi_arcache('0), .s_axi_arqos('0),
        .s_axi_arprot('0), .s_axi_arregion('0), .s_axi_arvalid(arvalid && cpu_hit), .s_axi_arready(cpu_arready),
        .s_axi_rready(1'b1), .s_axi_rvalid(rvalid), .s_axi_rresp(rresp),
        .s_axi_rlast(rlast), .s_axi_rid(rid), .s_axi_rdata(rdata),
        .m0_axi_arprot(), .m0_axi_arcache(), .m0_axi_arregion(), .m0_axi_arlock(), .m0_axi_arqos(),
        .m0_axi_araddr(src), .m0_axi_arid(arid), .m0_axi_arlen(rlen),
        .m0_axi_arsize(rsize), .m0_axi_arburst(rburst), .m0_axi_arvalid(arv), .m0_axi_arready(arr),
        .m0_axi_rready(ready_r), .m0_axi_rvalid(rv), .m0_axi_rdata(payload),
        .m0_axi_rid('0), .m0_axi_rresp(resp_r), .m0_axi_rlast(rl),
        .m1_axi_awprot(), .m1_axi_awcache(), .m1_axi_awregion(), .m1_axi_awlock(), .m1_axi_awqos(),
        .m1_axi_awaddr(dst), .m1_axi_awid(awid), .m1_axi_awlen(wlen),
        .m1_axi_awsize(wsize), .m1_axi_awburst(wburst), .m1_axi_awvalid(awv), .m1_axi_awready(awr),
        .m1_axi_wvalid(wv), .m1_axi_wready(wrdy), .m1_axi_wstrb(strb),
        .m1_axi_wlast(last), .m1_axi_wdata(data), .m1_axi_bid('0), .m1_axi_bresp(resp_b),
        .m1_axi_bvalid(bv), .m1_axi_bready(ready_b)
    );

    // Permissions cover the whole precheck phase. Only the first eight words of page 1 exist.
    logic [31:0] ram [8], din;
    logic [12:0] page;
    logic [11:0] word;
    logic rd, wr, allowed;
    logic [3:0] pushed;
    logic reject_word;
    assign committed = pushed;
    assign reject_word = wr && fail_third && pushed == 2;
    logic [4:0] popped;
    assign allowed = page == 1 && word < 8;
    node_biu #(.NODES(NODES), .ID(TARGET), .DEV_TIMEOUT_CYCLES(CONFIG_TIMEOUT_0)) peer (
        .clk, .rst_n, .ring_in(to_peer), .ring_out(to_bridge), .link_fault(peer_fault),
        .cmd_valid(1'b0), .cmd_ready(), .cmd_op('0), .cmd_dst('0), .cmd_addr('0),
        .cmd_len('0), .cmd_wdata('0), .rsp_ready(1'b1), .rsp_valid(), .rsp_status(), .rsp_rdata(),
        .bmi_rd_node(), .bmi_wr_node(), .bmi_addr_node(), .bmi_wr_data_node(),
        .bmi_rd_data_node('0), .vld_reg_addr(1'b0), .vld_reg_wr_addr(1'b0),
        .bmi_rd(rd), .bmi_wr(wr), .mem_addr(word), .mem_sel(page),
        .mem_wr_data(din), .mem_rd_data(ram[word[2:0]]),
        .vld_mem_addr(allowed), .vld_mem_wr_addr(allowed),
        .dev_ack(rd || wr), .dev_rsp(reject_word ? 2'd2 : 2'd0), .time_ticks()
    );
    assign complete = payload_read && writes == 8 && pushed == 8 && popped == 16 && replied;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // The external responders retain their queued replies until cancellation.
            if (clear_req && clear_ack[1]) begin
                reading <= 0;
                fetching <= 0;
                fetched <= 0;
                payload_read <= 0;
                reads <= 0;
            end
            if (clear_req && clear_ack[2]) begin
                written <= 0;
                replied <= 0;
                writes <= 0;
            end
            ddr_seen <= 0;
            pushed <= 0;
            popped <= 0;
        end else begin
            if (ar || aw || w) ddr_seen <= 1;
            if (bvalid) assert (&bid);
            if (rvalid) assert (&rid && rlast);
            if (ar) begin
                assert (!reading && arid == 0 && rsize == 2 && rburst == 1);
                if (src == 64'h1_0000_1000) begin
                    assert (rlen == 3);
                    fetched <= fetched + 1'b1;
                    fetching <= 1;
                end else begin
                    assert (src == 64'h1_0000_0020 && rlen == 7 && reads == 0);
                    fetching <= 0;
                end
                reads <= 0;
                reading <= 1;
            end
            if (rr && read_pending && !hold_response) begin
                if (fetching) begin
                    if (reads == 3) begin
                        reading <= 0;
                        reads <= 0;
                    end else reads <= reads + 1'b1;
                end else begin
                    reads <= reads + 1'b1;
                    if (reads == 7) begin
                        payload_read <= 1;
                        reading <= 0;
                    end
                end
            end
            if (wr && !reject_word) begin
                assert (allowed && pushed < 8 && word == 12'(pushed) && din == sample(pushed));
                ram[word[2:0]] <= din;
                pushed <= pushed + 1'b1;
            end
            if (rd) begin
                assert (allowed && popped < 16 && word[2:0] == popped[2:0]);
                popped <= popped + 1'b1;
            end
            if (aw && accept_aw) begin
                assert (!written && awid == 0 && dst == 64'h2_0000_0040);
                assert (wlen == 7 && wsize == 2 && wburst == 1);
                written <= 1;
            end
            if (w) begin
                assert (strb == 15 && writes < 8 && last == (writes == 7) && data == sample(writes));
                writes <= writes + 1'b1;
            end
            if (br && write_pending && !hold_response) replied <= 1;
        end
    end
endmodule
