`timescale 1ns/1ps
module host_tb #(parameter int NODES = 63) (
    input logic clk, rst_n,
    input logic cmd_valid, cmd_write,
    input logic [5:0] cmd_dst,
    input logic [24:0] cmd_addr,
    input logic [31:0] cmd_word,
    output logic cmd_ready, rsp_valid,
    output logic [1:0] rsp_status,
    output logic [31:0] rsp_word,
    input logic [32:0] s_axi_awaddr, s_axi_araddr,
    input logic [31:0] s_axi_wdata,
    input logic [3:0] s_axi_wstrb,
    input logic s_axi_awvalid, s_axi_wvalid, s_axi_arvalid, s_axi_bready, s_axi_rready,
    output logic s_axi_awready, s_axi_wready, s_axi_arready, s_axi_bvalid, s_axi_rvalid,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp, s_axi_bresp,
    output logic [63:0] m0_axi_araddr, m1_axi_awaddr,
    output logic [7:0] m0_axi_arlen, m1_axi_awlen,
    output logic [2:0] m0_axi_arsize, m1_axi_awsize,
    output logic [1:0] m0_axi_arburst, m1_axi_awburst,
    output logic m0_axi_arvalid, m0_axi_rready, m1_axi_awvalid, m1_axi_wvalid,
    output logic [31:0] m1_axi_wdata,
    output logic [3:0] m1_axi_wstrb,
    output logic m1_axi_wlast, m1_axi_bready,
    input logic m0_axi_arready, m0_axi_rvalid, m0_axi_rlast,
    input logic [31:0] m0_axi_rdata,
    input logic [1:0] m0_axi_rresp, m1_axi_bresp,
    input logic m1_axi_awready, m1_axi_wready, m1_axi_bvalid,
    output logic [1:0] irq,
    output logic fault,
    output logic reg_wr, reg_rd, mem_wr, mem_rd,
    output logic [24:0] word_addr,
    output logic [31:0] dev_wdata,
    input logic [31:0] dev_rdata
);
    logic [48:0] ring_in, ring_out;
    logic link_fault, target_fault;
    logic [11:0] reg_addr, mem_addr;
    logic [12:0] mem_sel;
    logic [31:0] reg_wdata, mem_wdata;

    logic [255:0] rsp_rdata;
    assign rsp_word = rsp_rdata[31:0];

    axi_ring_dma #(.NODES(NODES)) bridge (.*);
    node_biu #(.NODES(NODES), .ID(NODES-1)) target (
        .clk, .rst_n, .ring_in(ring_out), .ring_out(ring_in),
        .cmd_valid, .cmd_ready, .cmd_dst, .cmd_op({2'b0,cmd_write}),
        .cmd_addr, .cmd_len('0), .cmd_wdata({224'b0,cmd_word}),
        .rsp_ready(1'b1), .rsp_valid, .rsp_status, .rsp_rdata,
        .bmi_wr_node(reg_wr), .bmi_rd_node(reg_rd), .bmi_addr_node(reg_addr),
        .bmi_wr_data_node(reg_wdata), .bmi_rd_data_node(dev_rdata),
        .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
        .bmi_wr(mem_wr), .bmi_rd(mem_rd), .mem_sel, .mem_addr,
        .mem_wr_data(mem_wdata), .mem_rd_data(dev_rdata),
        .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
        .dev_ack(1'b1), .dev_rsp('0), .time_ticks(), .link_fault(target_fault)
    );
    assign fault = link_fault || target_fault;
    assign word_addr = reg_rd || reg_wr ? {13'b0, reg_addr} : {mem_sel, mem_addr};
    assign dev_wdata = reg_wr ? reg_wdata : mem_wdata;
endmodule
