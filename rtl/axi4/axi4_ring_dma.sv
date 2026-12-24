`timescale 1ns/1ps
module axi4_ring_dma #(
    parameter int NODES = 5,
    parameter int ID_WIDTH = 4
) (
    input  logic clk, rst_n,
    input  logic [48:0] ring_in,
    output logic [48:0] ring_out,
    output logic link_fault,
    output logic [1:0] irq,

    input  logic [ID_WIDTH-1:0] s_axi_awid,
    input  logic [32:0] s_axi_awaddr,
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
    input  logic s_axi_wvalid, s_axi_wlast,
    output logic s_axi_wready,
    output logic [ID_WIDTH-1:0] s_axi_bid,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input  logic s_axi_bready,
    input  logic [ID_WIDTH-1:0] s_axi_arid,
    input  logic [32:0] s_axi_araddr,
    input  logic [7:0] s_axi_arlen,
    input  logic [2:0] s_axi_arsize,
    input  logic [1:0] s_axi_arburst,
    input  logic s_axi_arlock,
    input  logic [3:0] s_axi_arcache,
    input  logic [2:0] s_axi_arprot,
    input  logic [3:0] s_axi_arqos, s_axi_arregion,
    input  logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [ID_WIDTH-1:0] s_axi_rid,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid, s_axi_rlast,
    input  logic s_axi_rready,

    output logic [ID_WIDTH-1:0] m0_axi_arid,
    output logic m0_axi_arlock,
    output logic [3:0] m0_axi_arcache, m0_axi_arqos, m0_axi_arregion,
    output logic [2:0] m0_axi_arprot,
    input  logic [ID_WIDTH-1:0] m0_axi_rid,
    output logic [63:0] m0_axi_araddr,
    output logic [7:0] m0_axi_arlen,
    output logic [2:0] m0_axi_arsize,
    output logic [1:0] m0_axi_arburst,
    output logic m0_axi_arvalid,
    input  logic m0_axi_arready,
    input  logic [31:0] m0_axi_rdata,
    input  logic [1:0] m0_axi_rresp,
    input  logic m0_axi_rlast, m0_axi_rvalid,
    output logic m0_axi_rready,

    output logic [ID_WIDTH-1:0] m1_axi_awid,
    output logic m1_axi_awlock,
    output logic [3:0] m1_axi_awcache, m1_axi_awqos, m1_axi_awregion,
    output logic [2:0] m1_axi_awprot,
    input  logic [ID_WIDTH-1:0] m1_axi_bid,
    output logic [63:0] m1_axi_awaddr,
    output logic [7:0] m1_axi_awlen,
    output logic [2:0] m1_axi_awsize,
    output logic [1:0] m1_axi_awburst,
    output logic m1_axi_awvalid,
    input  logic m1_axi_awready,
    output logic [31:0] m1_axi_wdata,
    output logic [3:0] m1_axi_wstrb,
    output logic m1_axi_wlast, m1_axi_wvalid,
    input  logic m1_axi_wready,
    input  logic [1:0] m1_axi_bresp,
    input  logic m1_axi_bvalid,
    output logic m1_axi_bready
);
    if (ID_WIDTH < 1 || ID_WIDTH > 16) begin : g_bad_id
        initial $fatal(1, "Require 1 <= ID_WIDTH <= 16");
    end

    logic [32:0] lite_awaddr;
    logic lite_awvalid;
    logic lite_awready;
    logic [31:0] lite_wdata;
    logic [3:0] lite_wstrb;
    logic lite_wvalid;
    logic lite_wready;
    logic [1:0] lite_bresp;
    logic lite_bvalid;
    logic lite_bready;
    logic [32:0] lite_araddr;
    logic lite_arvalid;
    logic lite_arready;
    logic [31:0] lite_rdata;
    logic [1:0] lite_rresp;
    logic lite_rvalid;
    logic lite_rready;

    assign m0_axi_arid = '0;
    assign m0_axi_arlock = 1'b0;
    assign m0_axi_arcache = '0;
    assign m0_axi_arprot = '0;
    assign m0_axi_arqos = '0;
    assign m0_axi_arregion = '0;
    assign m1_axi_awid = '0;
    assign m1_axi_awlock = 1'b0;
    assign m1_axi_awcache = '0;
    assign m1_axi_awprot = '0;
    assign m1_axi_awqos = '0;
    assign m1_axi_awregion = '0;

    axi4_ring_slave #(.ID_WIDTH(ID_WIDTH)) slave (.*);

    axi_ring_dma #(.NODES(NODES)) core (
        .s_axi_awaddr(lite_awaddr),
        .s_axi_awvalid(lite_awvalid),
        .s_axi_awready(lite_awready),
        .s_axi_wdata(lite_wdata),
        .s_axi_wstrb(lite_wstrb),
        .s_axi_wvalid(lite_wvalid),
        .s_axi_wready(lite_wready),
        .s_axi_bresp(lite_bresp),
        .s_axi_bvalid(lite_bvalid),
        .s_axi_bready(lite_bready),
        .s_axi_araddr(lite_araddr),
        .s_axi_arvalid(lite_arvalid),
        .s_axi_arready(lite_arready),
        .s_axi_rdata(lite_rdata),
        .s_axi_rresp(lite_rresp),
        .s_axi_rvalid(lite_rvalid),
        .s_axi_rready(lite_rready),
        .m0_axi_rresp(m0_axi_rid == '0 ? m0_axi_rresp : 2'b10),
        .m1_axi_bresp(m1_axi_bid == '0 ? m1_axi_bresp : 2'b10),
        .*
    );
endmodule
