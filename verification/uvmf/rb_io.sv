`timescale 1ns/1ps
interface rb_io(input bit clk);
    bit rst_n;
    logic [48:0] ring_out;
    logic [48:0] target_tx;
    bit [48:0] damage;
    bit expect_link_fault;
    logic link_fault;
    logic [1:0] irq;
    logic [3:0] s_axi_awid;
    logic [32:0] s_axi_awaddr;
    logic [7:0] s_axi_awlen;
    logic [2:0] s_axi_awsize;
    logic [1:0] s_axi_awburst;
    logic s_axi_awlock;
    logic [3:0] s_axi_awcache;
    logic [2:0] s_axi_awprot;
    logic [3:0] s_axi_awqos, s_axi_awregion;
    logic s_axi_awvalid;
    logic s_axi_awready;
    logic [31:0] s_axi_wdata;
    logic [3:0] s_axi_wstrb;
    logic s_axi_wvalid, s_axi_wlast;
    logic s_axi_wready;
    logic [3:0] s_axi_bid;
    logic [1:0] s_axi_bresp;
    logic s_axi_bvalid;
    logic s_axi_bready;
    logic [3:0] s_axi_arid;
    logic [32:0] s_axi_araddr;
    logic [7:0] s_axi_arlen;
    logic [2:0] s_axi_arsize;
    logic [1:0] s_axi_arburst;
    logic s_axi_arlock;
    logic [3:0] s_axi_arcache;
    logic [2:0] s_axi_arprot;
    logic [3:0] s_axi_arqos, s_axi_arregion;
    logic s_axi_arvalid;
    logic s_axi_arready;
    logic [31:0] s_axi_rdata;
    logic [3:0] s_axi_rid;
    logic [1:0] s_axi_rresp;
    logic s_axi_rvalid, s_axi_rlast;
    logic s_axi_rready;
    logic [3:0] m0_axi_arid;
    logic m0_axi_arlock;
    logic [3:0] m0_axi_arcache, m0_axi_arqos, m0_axi_arregion;
    logic [2:0] m0_axi_arprot;
    logic [3:0] m0_axi_rid;
    logic [63:0] m0_axi_araddr;
    logic [7:0] m0_axi_arlen;
    logic [2:0] m0_axi_arsize;
    logic [1:0] m0_axi_arburst;
    logic m0_axi_arvalid;
    logic m0_axi_arready;
    logic [31:0] m0_axi_rdata;
    logic [1:0] m0_axi_rresp;
    logic m0_axi_rlast, m0_axi_rvalid;
    logic m0_axi_rready;
    logic [3:0] m1_axi_awid;
    logic m1_axi_awlock;
    logic [3:0] m1_axi_awcache, m1_axi_awqos, m1_axi_awregion;
    logic [2:0] m1_axi_awprot;
    logic [3:0] m1_axi_bid;
    logic [63:0] m1_axi_awaddr;
    logic [7:0] m1_axi_awlen;
    logic [2:0] m1_axi_awsize;
    logic [1:0] m1_axi_awburst;
    logic m1_axi_awvalid;
    logic m1_axi_awready;
    logic [31:0] m1_axi_wdata;
    logic [3:0] m1_axi_wstrb;
    logic m1_axi_wlast, m1_axi_wvalid;
    logic m1_axi_wready;
    logic [1:0] m1_axi_bresp;
    logic m1_axi_bvalid;
    logic m1_axi_bready;
    logic target_fault;
    bit cmd_valid, rsp_ready;
    bit [2:0] cmd_op, cmd_len;
    bit [5:0] cmd_dst;
    bit [24:0] cmd_addr;
    bit [255:0] cmd_wdata;
    logic cmd_ready, rsp_valid;
    logic [1:0] rsp_status;
    logic [255:0] rsp_rdata;
    logic [38:0] time_ticks;
    logic reg_rd, reg_wr, mem_rd, mem_wr;
    logic [24:0] word_addr;
    logic [31:0] wr_data;
    logic [31:0] rd_data;
    logic permitted, ack;
    logic [1:0] dev_rsp;

    logic [31:0] device[bit [24:0]];
    bit freeze, deny, fail;
    bit reserved_burst, bad_rid, bad_bid;
    bit inject_r, inject_b, hold_r, hold_b;
    bit [63:0] error_addr;
    logic [31:0] ddr[bit [63:0]];
    bit [24:0] fault_word;
    int unsigned delay_cycles, waited;

    assign permitted = !(deny && word_addr == fault_word);
    assign dev_rsp = fail && word_addr == fault_word ? 2 : 0;
    assign ack = !freeze && waited >= delay_cycles;
`ifdef RB_TARGET_TIMEOUT
    wire timeout_edge = waited + 1 == `RB_TARGET_TIMEOUT && !ack;
`else
    wire timeout_edge = 1'b0;
`endif
    always @(negedge clk) rd_data = device.exists(word_addr) ? device[word_addr] : 0;
    always @(posedge clk) begin
        if (!rst_n || !(mem_rd || mem_wr) || ack) waited <= 0;
        else waited <= waited + 1;
        if (rst_n && (reg_wr || (mem_wr && ack && dev_rsp == 0))) device[word_addr] = wr_data;
    end

    task automatic reset();
        @(negedge clk);
        rst_n = 0;
        repeat (8) @(negedge clk);
        rst_n = 1;
        repeat (5) @(negedge clk);
    endtask

    bit aw_seen, w_done;
    wire aw_fire = m1_axi_awvalid && m1_axi_awready;
    wire w_fire = m1_axi_wvalid && m1_axi_wready;
    wire b_fire = m1_axi_bvalid && m1_axi_bready;

    always @(posedge clk) begin : ddr_write
        bit [63:0] addr;
        int unsigned left;
        logic [32:0] pending[$];
        logic [32:0] beat;
        if (!rst_n) begin
            aw_seen <= 0;
            w_done <= 0;
            pending.delete();
        end else begin
            if (m1_axi_bvalid && !(aw_seen && w_done))
                $fatal(1,"DDR_EARLY_B before AW and final W handshakes");
            if (b_fire) begin
                aw_seen <= 0;
                w_done <= 0;
            end
            if (aw_fire) begin
                if (aw_seen || $isunknown({m1_axi_awaddr,m1_axi_awlen}) ||
                    m1_axi_awaddr[1:0] != 0 || m1_axi_awlen > 7)
                    $fatal(1,"DDR_AW addr=%h len=%h",m1_axi_awaddr,m1_axi_awlen);
                aw_seen <= 1;
                addr = m1_axi_awaddr;
                left = 1 + m1_axi_awlen;
            end
            if (w_fire) begin
                if (m1_axi_wstrb !== 4'hf) $fatal(1,"DDR_WSTRB strobe=%h",m1_axi_wstrb);
                if ($isunknown(m1_axi_wdata)) $fatal(1,"DDR_WDATA unknown data");
                if (w_done || $isunknown(m1_axi_wlast) || (pending.size() == 7 && !m1_axi_wlast))
                    $fatal(1,"DDR_WLAST unexpected beat");
                pending.push_back({m1_axi_wlast,m1_axi_wdata});
                w_done <= m1_axi_wlast;
            end
            while ((aw_seen || aw_fire) && pending.size()) begin
                beat = pending.pop_front();
                if (beat[32] != (left == 1)) $fatal(1,"DDR_WLAST addr=%h left=%0d",addr,left);
                ddr[addr] = beat[31:0];
                addr += 4;
                left--;
            end
        end
    end

`ifndef RB_SVT
    `include "rb_bfm.svh"
`endif

    default clocking cb @(posedge clk); endclocking
    default disable iff (!rst_n);
    assert property (!$isunknown({irq, link_fault, target_fault, ring_out, reg_rd, reg_wr,
        mem_rd, mem_wr, s_axi_rvalid, s_axi_bvalid, m0_axi_arvalid, m1_axi_awvalid,
        m1_axi_wvalid, m0_axi_rready, m1_axi_bready}));
    assert property (link_fault == expect_link_fault && !target_fault && ^ring_out == 0);
    assert property (s_axi_rvalid |-> !$isunknown({s_axi_rdata,s_axi_rid,s_axi_rresp,s_axi_rlast}));
    assert property (s_axi_bvalid |-> !$isunknown({s_axi_bid,s_axi_bresp}));
    assert property (m0_axi_arvalid |-> m0_axi_arburst == 1 && m0_axi_arsize == 2);
    assert property (m1_axi_awvalid |-> m1_axi_awburst == 1 && m1_axi_awsize == 2);
    assert property (m1_axi_wvalid |-> m1_axi_wstrb == 15);
    assert property ((mem_rd || mem_wr) && !ack && !timeout_edge |=> $stable({mem_rd,mem_wr,word_addr})
                     && (!mem_wr || $stable(wr_data)));
`ifdef RB_TARGET_TIMEOUT
    assert property ((mem_rd || mem_wr) && timeout_edge |=> !(mem_rd || mem_wr));
`endif
endinterface
