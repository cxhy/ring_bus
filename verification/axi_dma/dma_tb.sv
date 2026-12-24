`timescale 1ns/1ps
module dma_tb (
    input  logic clk, rst_n,
    output logic link_fault,
    output logic [1:0] irq,

    input  logic [32:0] s_axi_awaddr, s_axi_araddr,
    input  logic s_axi_awvalid, s_axi_arvalid,
    output logic s_axi_awready, s_axi_arready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    input  logic s_axi_wvalid,
    output logic s_axi_wready,
    output logic [1:0] s_axi_bresp, s_axi_rresp,
    output logic s_axi_bvalid, s_axi_rvalid,
    input  logic s_axi_bready, s_axi_rready,
    output logic [31:0] s_axi_rdata,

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

    output logic [48:0] ring_out, ring_in,
    output logic [1:0] target_fault,
    output logic [1:0] reg_rd, reg_wr, mem_rd, mem_wr,
    output logic [24:0] word_addr [2],
    output logic [31:0] wr_data [2],
    input  logic [31:0] rd_data [2],
    input  logic [1:0] permitted, ack,
    input  logic [1:0] dev_rsp [2],
    input  logic flip_parity
);
    axi_ring_dma #(.NODES(5)) dut (.*);

    logic [48:0] link [3];
    assign link[0] = ring_out;
    assign ring_in = link[2] ^ {flip_parity, 48'd0};
    for (genvar i = 0; i < 2; i++) begin : targets
        logic [11:0] reg_addr, mem_addr;
        logic [12:0] page;
        logic [31:0] reg_data, mem_data;
        assign word_addr[i] = {page, page == 0 ? reg_addr : mem_addr};
        assign wr_data[i] = page == 0 ? reg_data : mem_data;

        node_biu #(.NODES(5), .ID(i+3), .DEV_TIMEOUT_CYCLES(1024)) target (
            .clk, .rst_n, .ring_in(link[i]), .ring_out(link[i+1]),
            .cmd_valid(1'b0), .cmd_ready(), .cmd_op('0), .cmd_dst('0), .cmd_addr('0),
            .cmd_len('0), .cmd_wdata('0), .rsp_valid(), .rsp_ready(1'b1),
            .rsp_status(), .rsp_rdata(), .time_ticks(), .link_fault(target_fault[i]),
            .bmi_rd_node(reg_rd[i]), .bmi_wr_node(reg_wr[i]), .bmi_addr_node(reg_addr),
            .bmi_wr_data_node(reg_data), .bmi_rd_data_node(rd_data[i]),
            .vld_reg_addr(permitted[i]), .vld_reg_wr_addr(permitted[i]),
            .bmi_rd(mem_rd[i]), .bmi_wr(mem_wr[i]), .mem_sel(page), .mem_addr,
            .mem_wr_data(mem_data), .mem_rd_data(rd_data[i]),
            .vld_mem_addr(permitted[i]), .vld_mem_wr_addr(permitted[i]),
            .dev_ack(ack[i]), .dev_rsp(dev_rsp[i])
        );

        always_ff @(posedge clk) if (rst_n)
            assert ($onehot0({reg_wr[i], reg_rd[i], mem_wr[i], mem_rd[i]}));
    end

    default clocking cb @(posedge clk); endclocking
    default disable iff (!rst_n);
    assert property (s_axi_bvalid && !s_axi_bready |=>
                     s_axi_bvalid && $stable(s_axi_bresp));
    assert property (s_axi_rvalid && !s_axi_rready |=>
                     s_axi_rvalid && $stable({s_axi_rresp, s_axi_rdata}));
    assert property (m0_axi_arvalid && !m0_axi_arready |=>
                     m0_axi_arvalid && $stable({m0_axi_araddr, m0_axi_arlen,
                                               m0_axi_arsize, m0_axi_arburst}));
    assert property (m1_axi_awvalid && !m1_axi_awready |=>
                     m1_axi_awvalid && $stable({m1_axi_awaddr, m1_axi_awlen,
                                               m1_axi_awsize, m1_axi_awburst}));
    assert property (m1_axi_wvalid && !m1_axi_wready |=>
                     m1_axi_wvalid && $stable({m1_axi_wdata, m1_axi_wlast, m1_axi_wstrb}));
endmodule
