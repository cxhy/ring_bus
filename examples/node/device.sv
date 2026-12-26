`timescale 1ns/1ps
module device (
    input  logic        clk, rst_n,
    input  logic        bmi_rd_node, bmi_wr_node,
    input  logic [11:0] bmi_addr_node,
    input  logic [31:0] bmi_wr_data_node,
    output logic [31:0] bmi_rd_data_node,
    output logic        vld_reg_addr, vld_reg_wr_addr,

    input  logic        bmi_rd, bmi_wr,
    input  logic [12:0] mem_sel,
    input  logic [11:0] mem_addr,
    input  logic [31:0] mem_wr_data,
    output logic [31:0] mem_rd_data,
    output logic        vld_mem_addr, vld_mem_wr_addr,
    input  logic        mem_ready,
    output logic        dev_ack,
    output logic [1:0]  dev_rsp
);
    logic [31:0] csr;
    logic [31:0] ram [0:1];

    assign vld_reg_addr    = bmi_addr_node == 12'd5;
    assign vld_reg_wr_addr = vld_reg_addr;
    assign vld_mem_addr    = mem_sel == 13'd1 && mem_addr < 12'd2;
    assign vld_mem_wr_addr = vld_mem_addr;

    assign bmi_rd_data_node = bmi_rd_node ? csr : 32'd0;
    assign dev_ack = rst_n && (bmi_rd || bmi_wr) && mem_ready;
    assign dev_rsp = 2'd0;
    assign mem_rd_data = (bmi_rd && dev_ack) ? ram[mem_addr[0]] : 32'd0;

    always_ff @(posedge clk) begin
        if (rst_n && bmi_wr_node) csr <= bmi_wr_data_node;
        if (bmi_wr && dev_ack) ram[mem_addr[0]] <= mem_wr_data;
    end
endmodule
