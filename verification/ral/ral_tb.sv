`timescale 1ns/1ps
`ifdef RING_DMA_UVM
    `include "uvm_macros.svh"
    `include "ral_ring_dma.sv"
`endif
module ral_tb;
    bit clk, rst_n;
    always #5 clk = ~clk;
    logic [48:0] ring;
    logic [1:0] irq;
    logic link_fault;
    logic [32:0] awaddr, araddr;
    logic [31:0] wdata, rdata;
    bit awvalid, arvalid, wvalid;
    logic awready, arready, wready, rvalid, bvalid, rlast;
    logic [3:0] rid, bid;
    logic [1:0] rresp, bresp;

    axi4_ring_dma #(.NODES(4)) dut (
        .clk, .rst_n, .ring_in(ring), .ring_out(ring), .irq, .link_fault,
        .s_axi_awid(4'd6), .s_axi_awaddr(awaddr), .s_axi_awlen('0), .s_axi_awsize(3'd2),
        .s_axi_awburst(2'd1), .s_axi_awlock('0), .s_axi_awcache('0), .s_axi_awprot('0),
        .s_axi_awregion('0), .s_axi_awqos('0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wvalid(wvalid), .s_axi_wready(wready), .s_axi_wdata(wdata),
        .s_axi_wstrb(4'hf), .s_axi_wlast(1'b1),
        .s_axi_bvalid(bvalid), .s_axi_bready(1'b1), .s_axi_bresp(bresp), .s_axi_bid(bid),
        .s_axi_arid(4'd9), .s_axi_araddr(araddr), .s_axi_arlen('0), .s_axi_arsize(3'd2),
        .s_axi_arburst(2'd1), .s_axi_arlock('0), .s_axi_arcache('0), .s_axi_arprot('0),
        .s_axi_arregion('0), .s_axi_arqos('0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rvalid(rvalid), .s_axi_rready(1'b1), .s_axi_rdata(rdata),
        .s_axi_rresp(rresp), .s_axi_rid(rid), .s_axi_rlast(rlast),
        .m0_axi_arid(), .m0_axi_araddr(), .m0_axi_arlen(), .m0_axi_arsize(),
        .m0_axi_arburst(), .m0_axi_arlock(), .m0_axi_arcache(), .m0_axi_arprot(),
        .m0_axi_arqos(), .m0_axi_arregion(), .m0_axi_arvalid(), .m0_axi_arready('0),
        .m0_axi_rid('0), .m0_axi_rdata('0), .m0_axi_rresp('0),
        .m0_axi_rvalid('0), .m0_axi_rlast('0), .m0_axi_rready(),
        .m1_axi_awid(), .m1_axi_awaddr(), .m1_axi_awlen(), .m1_axi_awsize(),
        .m1_axi_awburst(), .m1_axi_awlock(), .m1_axi_awcache(), .m1_axi_awprot(),
        .m1_axi_awqos(), .m1_axi_awregion(), .m1_axi_awvalid(), .m1_axi_awready('0),
        .m1_axi_wdata(), .m1_axi_wstrb(), .m1_axi_wlast(), .m1_axi_wvalid(),
        .m1_axi_wready('0), .m1_axi_bid('0), .m1_axi_bvalid('0), .m1_axi_bresp('0),
        .m1_axi_bready()
    );
    `define RING_DMA_DUT dut
    `define RING_DMA_PATH "ral_tb.dut"
    `include "dma_backdoor.svh"
    `undef RING_DMA_DUT
    `undef RING_DMA_PATH
`ifdef RING_DMA_UVM
    import uvm_pkg::*;
    `include "dma_uvm.svh"
    ral_sys_ring_dma model;
`endif

    task automatic write_word(input logic [32:0] addr, input logic [31:0] value, input logic [1:0] resp);
        bit aw, w;
        @(negedge clk);
        awaddr = addr;
        wdata = value;
        awvalid = 1;
        wvalid = 1;
        while (awvalid || wvalid) begin
            @(posedge clk);
            aw = awready;
            w = wready;
            @(negedge clk);
            if (aw) awvalid = 0;
            if (w) wvalid = 0;
        end
        do @(posedge clk); while (!bvalid);
        if (bresp !== resp || bid !== 6) $fatal(1, "write %h resp %h", addr, bresp);
    endtask

    task automatic compare_word(input logic [32:0] addr, input logic [31:0] expected);
        logic [31:0] view;
        bit ok;
        @(negedge clk);
        araddr = addr;
        arvalid = 1;
        do @(posedge clk); while (!arready);
        @(negedge clk);
        arvalid = 0;
        do @(posedge clk); while (!rvalid);
        dma_peek(addr, view, ok);
        if (!ok || rresp !== 0 || rid !== 9 || rlast !== 1 ||
            view !== expected || rdata !== expected)
            $fatal(1, "read %h expect %h AXI %h peek %h", addr, expected, rdata, view);
    endtask

    typedef enum {RO, RW, WO, W1C} policy_t;
    task automatic check_register(input logic [32:0] addr, input logic [31:0] mask, input policy_t policy);
        bit ok;
`ifdef RING_DMA_UVM
        uvm_reg rg;
        uvm_status_e status;
        uvm_reg_data_t data;
        uvm_reg_field fields[$];
        logic [31:0] implemented;
        rg = model.default_map.get_reg_by_offset(addr, policy != WO);
        if (rg == null || rg.get_address() != addr || rg.get_n_bits() != 32)
            $fatal(1, "model address %h", addr);
        implemented = '0;
        rg.get_fields(fields);
        foreach (fields[i]) begin
            if (fields[i].get_access() != policy.name() ||
                !fields[i].has_reset() || fields[i].get_reset() != 0 ||
                fields[i].is_volatile() != (policy inside {RO, W1C}))
                $fatal(1, "model field %s", fields[i].get_full_name());
            implemented |= (32'hffff_ffff >> (32 - fields[i].get_n_bits()))
                         << fields[i].get_lsb_pos();
        end
        if (implemented !== mask) $fatal(1, "model mask %h", addr);
`endif
        compare_word(addr, 0);
        @(negedge clk);
        dma_poke(addr, 32'ha5a5_5a5b, ok);
        if (ok != (policy == RW)) $fatal(1, "poke access %h", addr);
        if (policy == RW) compare_word(addr, 32'ha5a5_5a5b & mask);
        write_word(addr, policy == WO ? 0 : '1, policy == RO ? 2 : 0);
        compare_word(addr, policy == RW ? mask : 0);
`ifdef RING_DMA_UVM
        rg.peek(status, data);
        if (status != UVM_IS_OK || data !== (policy == RW ? mask : 0))
            $fatal(1, "UVM peek %h", addr);
        if (policy == RW) begin
            @(negedge clk);
            rg.poke(status, 32'h7153_865d);
            if (status != UVM_IS_OK) $fatal(1, "UVM poke %h", addr);
            compare_word(addr, 32'h7153_865d & mask);
        end
`endif
        if (policy == RW) write_word(addr, 0, 0);
    endtask

    task automatic check_command(input logic [32:0] base, input int channel);
        bit ok;
        write_word(base+'h24, 1, 0);
        write_word(base+'h08, 'h8000, 0);
        write_word(base+'h14, 'h300, 0);
        write_word(base, 1, 0);
        compare_word(base, 0);
        compare_word(base+4, 4);
        compare_word(base+'h20, 1);
        compare_word(base+'h3c, 'h8000);
        compare_word(base+'h44, 'h300);
        compare_word(base+'h28, 1);
        if (irq[channel] !== 1) $fatal(1, "IRQ missing");
        write_word(base+'h28, 0, 0);
        compare_word(base+'h28, 1);
        write_word(base+'h28, 1, 0);
        compare_word(base+'h28, 0);
        if (irq[channel] !== 0) $fatal(1, "IRQ stuck");
        write_word(base+'h34, 1, 0);
        write_word(base, 3, 0);
        compare_word(base+4, 1);
        @(negedge clk);
        dma_poke(base+8, 7, ok);
        if (ok) $fatal(1, "busy deposit accepted");
        compare_word(base+8, 'h8000);
        compare_word(base+'h3c, 0);
    endtask

    initial begin
        bit ok;
        logic [31:0] view;
        repeat (3) @(negedge clk);
        dma_poke(33'h08000008, 1, ok);
        if (ok) $fatal(1, "reset deposit");
        rst_n = 1;
`ifdef RING_DMA_UVM
        model = new("bridge");
        model.build();
        model.lock_model();
        model.reset();
        dma_connect_backdoor(model);
`endif
        `include "map.svh"
`ifdef RING_DMA_UVM
        $display("PASS UVM RAL map, readback and writable configuration");
`endif
        @(negedge clk);
        dma_poke(33'h0800000c, 'h11223344, ok);
        if (!ok) $fatal(1, "upper address");
        dma_poke(33'h08000008, 'h55667788, ok);
        if (!ok) $fatal(1, "lower address");
        compare_word(33'h0800000c, 'h11223344);
        compare_word(33'h08000008, 'h55667788);
        write_word(33'h0800000c, 0, 0);
        dma_peek(33'h08000009, view, ok);
        if (ok) $fatal(1, "unaligned peek");
        dma_poke(33'h18000008, 7, ok);
        if (ok) $fatal(1, "invalid bank");
        check_command(33'h08000000, 0);
        check_command(33'h10000000, 1);
        if (link_fault !== 0) $fatal(1, "ring fault");
        $display("PASS 36 RALF registers, AXI4 vs backdoor, IRQ W1C, busy and reset protection");
        $finish;
    end
    initial #500000 $fatal(1, "timeout");
endmodule
