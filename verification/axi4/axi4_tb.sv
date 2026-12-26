`timescale 1ns/1ps
module axi4_tb #(parameter int ID_WIDTH=4) (
`ifdef RB_UVMF
    rb_io peer,
`endif
    input  logic clk, rst_n,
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
    output logic m1_axi_bready,

    output logic target_fault,
    output logic reg_rd, reg_wr, mem_rd, mem_wr,
    output logic [24:0] word_addr,
    output logic [31:0] wr_data,
    input  logic [31:0] rd_data,
    input  logic permitted, ack,
    input  logic [1:0] dev_rsp
);
    logic [48:0] ring_in;
    logic [48:0] target_tx;
`ifdef RB_UVMF
    assign peer.target_tx = target_tx;
    assign ring_in = target_tx ^ peer.damage;
`else
    assign ring_in = target_tx;
`endif
    logic [11:0] reg_addr, mem_addr;
    logic [12:0] page;
    logic [31:0] reg_data, mem_data;

`ifdef RB_CAPACITY_TEST
    `include "capacity_dut.svh"
`else
    axi4_ring_dma #(.NODES(5), .ID_WIDTH(ID_WIDTH)) dut (.*);
`endif
    node_biu #(
`ifdef RB_TARGET_TIMEOUT
        .DEV_TIMEOUT_CYCLES(`RB_TARGET_TIMEOUT),
`endif
        .NODES(5), .ID(3)
    ) target (
        .clk, .rst_n, .ring_in(ring_out), .ring_out(target_tx),
`ifdef RB_UVMF
        .cmd_valid(peer.cmd_valid), .cmd_ready(peer.cmd_ready), .cmd_op(peer.cmd_op),
        .cmd_dst(peer.cmd_dst), .cmd_addr(peer.cmd_addr), .cmd_len(peer.cmd_len),
        .cmd_wdata(peer.cmd_wdata), .rsp_valid(peer.rsp_valid), .rsp_ready(peer.rsp_ready),
        .rsp_status(peer.rsp_status), .rsp_rdata(peer.rsp_rdata), .time_ticks(peer.time_ticks),
`else
        .cmd_valid(1'b0), .cmd_ready(), .cmd_op('0), .cmd_dst('0), .cmd_addr('0),
        .cmd_len('0), .cmd_wdata('0), .rsp_valid(), .rsp_ready(1'b1),
        .rsp_status(), .rsp_rdata(), .time_ticks(),
`endif
        .link_fault(target_fault),
        .bmi_rd_node(reg_rd), .bmi_wr_node(reg_wr), .bmi_addr_node(reg_addr),
        .bmi_wr_data_node(reg_data), .bmi_rd_data_node(rd_data),
        .vld_reg_addr(permitted), .vld_reg_wr_addr(permitted),
        .bmi_rd(mem_rd), .bmi_wr(mem_wr), .mem_sel(page), .mem_addr,
        .mem_wr_data(mem_data), .mem_rd_data(rd_data),
        .vld_mem_addr(permitted), .vld_mem_wr_addr(permitted),
        .dev_ack(ack), .dev_rsp
    );
    assign word_addr = {page, page == 0 ? reg_addr : mem_addr};
    assign wr_data = page == 0 ? reg_data : mem_data;

    default clocking cb @(posedge clk); endclocking
    default disable iff (!rst_n);
    assert property ($onehot0({reg_wr, reg_rd, mem_wr, mem_rd}));
    assert property ({m0_axi_arid, m0_axi_arlock, m0_axi_arcache, m0_axi_arprot,
                      m0_axi_arqos, m0_axi_arregion, m1_axi_awid, m1_axi_awlock,
                      m1_axi_awcache, m1_axi_awprot, m1_axi_awqos, m1_axi_awregion} == 0);
    assert property (s_axi_bvalid && !s_axi_bready |=>
                     s_axi_bvalid && $stable({s_axi_bid, s_axi_bresp}));
    assert property (s_axi_rvalid && !s_axi_rready |=>
                     s_axi_rvalid && $stable({s_axi_rid, s_axi_rresp, s_axi_rdata, s_axi_rlast}));
    assert property (m0_axi_arvalid && !m0_axi_arready |=>
                     m0_axi_arvalid && $stable({m0_axi_araddr, m0_axi_arlen,
                                               m0_axi_arsize, m0_axi_arburst}));
    assert property (m1_axi_awvalid && !m1_axi_awready |=>
                     m1_axi_awvalid && $stable({m1_axi_awaddr, m1_axi_awlen,
                                               m1_axi_awsize, m1_axi_awburst}));
    assert property (m1_axi_wvalid && !m1_axi_wready |=>
                     m1_axi_wvalid && $stable({m1_axi_wdata, m1_axi_wlast, m1_axi_wstrb}));
endmodule
