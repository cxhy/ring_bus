`timescale 1ns/1ps
module soc_top;
    import uvm_pkg::*;
    import soc_pkg::*;
    import ring_dv_pkg::*;
    ring_addr base = 64'h8_0000_0000;
    bit clk;
    always #5 clk = ~clk;
    rb_io io(clk);
    ring_tap tap(clk);

    assign tap.rst_n = io.rst_n;
    assign tap.link_fault = io.link_fault;
    assign tap.ring_out = io.ring_out;
    assign tap.irq = io.irq;
    assign tap.reg_rd = io.reg_rd;
    assign tap.reg_wr = io.reg_wr;
    assign tap.mem_rd = io.mem_rd;
    assign tap.mem_wr = io.mem_wr;
    assign tap.ack = io.ack;
    assign tap.dev_rsp = io.dev_rsp;
    assign tap.word_addr = io.word_addr;
    assign tap.wr_data = io.wr_data;
    assign tap.rd_data = io.rd_data;
    assign tap.m0_axi_arvalid = io.m0_axi_arvalid;
    assign tap.m0_axi_arready = io.m0_axi_arready;
    assign tap.m0_axi_rvalid = io.m0_axi_rvalid;
    assign tap.m0_axi_rready = io.m0_axi_rready;
    assign tap.m0_axi_rlast = io.m0_axi_rlast;
    assign tap.m1_axi_awvalid = io.m1_axi_awvalid;
    assign tap.m1_axi_awready = io.m1_axi_awready;
    assign tap.m1_axi_wvalid = io.m1_axi_wvalid;
    assign tap.m1_axi_wready = io.m1_axi_wready;
    assign tap.m1_axi_wlast = io.m1_axi_wlast;
    assign tap.m1_axi_bvalid = io.m1_axi_bvalid;
    assign tap.m1_axi_bready = io.m1_axi_bready;
    assign tap.m0_axi_arid = 16'(io.m0_axi_arid);
    assign tap.m0_axi_rid = 16'(io.m0_axi_rid);
    assign tap.m1_axi_awid = 16'(io.m1_axi_awid);
    assign tap.m1_axi_bid = 16'(io.m1_axi_bid);
    assign tap.m0_axi_araddr = io.m0_axi_araddr;
    assign tap.m1_axi_awaddr = io.m1_axi_awaddr;
    assign tap.m0_axi_arlen = io.m0_axi_arlen;
    assign tap.m1_axi_awlen = io.m1_axi_awlen;
    assign tap.m0_axi_arsize = io.m0_axi_arsize;
    assign tap.m1_axi_awsize = io.m1_axi_awsize;
    assign tap.m0_axi_arburst = io.m0_axi_arburst;
    assign tap.m1_axi_awburst = io.m1_axi_awburst;
    assign tap.m0_axi_rresp = io.m0_axi_rresp;
    assign tap.m1_axi_bresp = io.m1_axi_bresp;
    assign tap.m0_axi_rdata = io.m0_axi_rdata;
    assign tap.m1_axi_wdata = io.m1_axi_wdata;
    assign tap.m1_axi_wstrb = io.m1_axi_wstrb;

`ifdef DV_ALT
    if (1) begin : cluster
`endif
    axi4_tb fixture (
        .peer(io),
        .clk(io.clk),
        .rst_n(io.rst_n),
        .ring_out(io.ring_out),
        .link_fault(io.link_fault),
        .irq(io.irq),
        .s_axi_awid(io.s_axi_awid),
        .s_axi_awaddr(io.s_axi_awaddr),
        .s_axi_awlen(io.s_axi_awlen),
        .s_axi_awsize(io.s_axi_awsize),
        .s_axi_awburst(io.s_axi_awburst),
        .s_axi_awlock(io.s_axi_awlock),
        .s_axi_awcache(io.s_axi_awcache),
        .s_axi_awprot(io.s_axi_awprot),
        .s_axi_awqos(io.s_axi_awqos),
        .s_axi_awregion(io.s_axi_awregion),
        .s_axi_awvalid(io.s_axi_awvalid),
        .s_axi_awready(io.s_axi_awready),
        .s_axi_wdata(io.s_axi_wdata),
        .s_axi_wstrb(io.s_axi_wstrb),
        .s_axi_wvalid(io.s_axi_wvalid),
        .s_axi_wlast(io.s_axi_wlast),
        .s_axi_wready(io.s_axi_wready),
        .s_axi_bid(io.s_axi_bid),
        .s_axi_bresp(io.s_axi_bresp),
        .s_axi_bvalid(io.s_axi_bvalid),
        .s_axi_bready(io.s_axi_bready),
        .s_axi_arid(io.s_axi_arid),
        .s_axi_araddr(io.s_axi_araddr),
        .s_axi_arlen(io.s_axi_arlen),
        .s_axi_arsize(io.s_axi_arsize),
        .s_axi_arburst(io.s_axi_arburst),
        .s_axi_arlock(io.s_axi_arlock),
        .s_axi_arcache(io.s_axi_arcache),
        .s_axi_arprot(io.s_axi_arprot),
        .s_axi_arqos(io.s_axi_arqos),
        .s_axi_arregion(io.s_axi_arregion),
        .s_axi_arvalid(io.s_axi_arvalid),
        .s_axi_arready(io.s_axi_arready),
        .s_axi_rdata(io.s_axi_rdata),
        .s_axi_rid(io.s_axi_rid),
        .s_axi_rresp(io.s_axi_rresp),
        .s_axi_rvalid(io.s_axi_rvalid),
        .s_axi_rlast(io.s_axi_rlast),
        .s_axi_rready(io.s_axi_rready),
        .m0_axi_arid(io.m0_axi_arid),
        .m0_axi_arlock(io.m0_axi_arlock),
        .m0_axi_arcache(io.m0_axi_arcache),
        .m0_axi_arqos(io.m0_axi_arqos),
        .m0_axi_arregion(io.m0_axi_arregion),
        .m0_axi_arprot(io.m0_axi_arprot),
        .m0_axi_rid(io.m0_axi_rid),
        .m0_axi_araddr(io.m0_axi_araddr),
        .m0_axi_arlen(io.m0_axi_arlen),
        .m0_axi_arsize(io.m0_axi_arsize),
        .m0_axi_arburst(io.m0_axi_arburst),
        .m0_axi_arvalid(io.m0_axi_arvalid),
        .m0_axi_arready(io.m0_axi_arready),
        .m0_axi_rdata(io.m0_axi_rdata),
        .m0_axi_rresp(io.m0_axi_rresp),
        .m0_axi_rlast(io.m0_axi_rlast),
        .m0_axi_rvalid(io.m0_axi_rvalid),
        .m0_axi_rready(io.m0_axi_rready),
        .m1_axi_awid(io.m1_axi_awid),
        .m1_axi_awlock(io.m1_axi_awlock),
        .m1_axi_awcache(io.m1_axi_awcache),
        .m1_axi_awqos(io.m1_axi_awqos),
        .m1_axi_awregion(io.m1_axi_awregion),
        .m1_axi_awprot(io.m1_axi_awprot),
        .m1_axi_bid(io.m1_axi_bid),
        .m1_axi_awaddr(io.m1_axi_awaddr),
        .m1_axi_awlen(io.m1_axi_awlen),
        .m1_axi_awsize(io.m1_axi_awsize),
        .m1_axi_awburst(io.m1_axi_awburst),
        .m1_axi_awvalid(io.m1_axi_awvalid),
        .m1_axi_awready(io.m1_axi_awready),
        .m1_axi_wdata(io.m1_axi_wdata),
        .m1_axi_wstrb(io.m1_axi_wstrb),
        .m1_axi_wlast(io.m1_axi_wlast),
        .m1_axi_wvalid(io.m1_axi_wvalid),
        .m1_axi_wready(io.m1_axi_wready),
        .m1_axi_bresp(io.m1_axi_bresp),
        .m1_axi_bvalid(io.m1_axi_bvalid),
        .m1_axi_bready(io.m1_axi_bready),
        .target_fault(io.target_fault),
        .reg_rd(io.reg_rd),
        .reg_wr(io.reg_wr),
        .mem_rd(io.mem_rd),
        .mem_wr(io.mem_wr),
        .word_addr(io.word_addr),
        .wr_data(io.wr_data),
        .rd_data(io.rd_data),
        .permitted(io.permitted),
        .ack(io.ack),
        .dev_rsp(io.dev_rsp)
    );

`ifdef DV_ALT
    end
`endif
`ifdef RB_SVT
    `include "rb_links.svh"
`endif
`ifdef DV_RAL
    import ring_ral_pkg::*;
    ring_ral ral;
`ifdef DV_ALT
    `define RING_DMA_DUT cluster.fixture.dut
    `define RING_DMA_PATH "soc_top.cluster.fixture.dut"
`else
    `define RING_DMA_DUT fixture.dut
    `define RING_DMA_PATH "soc_top.fixture.dut"
`endif
    `include "ring_backdoor.svh"
`endif

    initial begin
        string path = "uvm_test_top.host";
        void'($value$plusargs("BASE=%h",base));
        uvm_config_db#(ring_addr)::set(null,path,"base",base);
        uvm_config_db#(virtual rb_io)::set(null,path,"io",io);
        uvm_config_db#(virtual ring_tap)::set(null,path,"tap",tap);
`ifdef RB_SVT
        uvm_config_db#(svt_axi_vif)::set(null,{path,".vip.axi"},"vif",axi);
`endif
`ifdef DV_RAL
        ral = new();
        ral.build(base,$test$plusargs("SUBMAP"));
        dma_connect_backdoor(ral.model);
        uvm_config_db#(ring_ral)::set(null,path,"ral",ral);
`endif
        run_test("soc_test");
    end

    initial #2ms $fatal(1,"soc_test timeout");
endmodule
