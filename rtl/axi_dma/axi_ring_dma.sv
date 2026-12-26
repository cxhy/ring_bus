`timescale 1ns/1ps
module axi_ring_dma #(
    parameter int NODES = 5,
    parameter logic [63:0][27:0] CAP_BYTES = '0
) (
    input  logic clk, rst_n,
    input  logic [48:0] ring_in,
    output logic [48:0] ring_out,
    output logic link_fault,
    output logic [1:0] irq,

    input  logic [32:0] s_axi_awaddr,
    input  logic s_axi_awvalid,
    output logic s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    input  logic s_axi_wvalid,
    output logic s_axi_wready,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input  logic s_axi_bready,
    input  logic [32:0] s_axi_araddr,
    input  logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid,
    input  logic s_axi_rready,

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
    output logic m1_axi_bready
);
    if (NODES < 4 || NODES > 63) begin : g_bad_config
        initial $fatal(1, "Require 4 <= NODES <= 63");
    end

    logic [48:0] cpu_to_in, in_to_out;
    logic [2:0] faults;
    logic [63:0] in_addr, out_addr;
    logic [2:0] in_len, out_len, beat_index;
    logic in_req, out_req, in_beat, out_beat, burst_error;
    logic store_req, store_done, store_error;
    logic [255:0] store_data;

    assign link_fault = |faults;

    axi_ring_cpu #(.NODES(NODES)) cpu (
        .clk, .rst_n, .ring_in, .ring_out(cpu_to_in), .link_fault(faults[0]),
        .s_axi_awaddr, .s_axi_awvalid, .s_axi_awready,
        .s_axi_wdata, .s_axi_wstrb, .s_axi_wvalid, .s_axi_wready,
        .s_axi_bresp, .s_axi_bvalid, .s_axi_bready,
        .s_axi_araddr, .s_axi_arvalid, .s_axi_arready,
        .s_axi_rdata, .s_axi_rresp, .s_axi_rvalid, .s_axi_rready
    );

    axi_ring_channel #(.NODES(NODES), .CAP_BYTES(CAP_BYTES), .OUT(0)) dma_in (
        .clk, .rst_n, .ring_in(cpu_to_in), .ring_out(in_to_out),
        .link_fault(faults[1]), .irq(irq[0]),
        .burst_addr(in_addr), .burst_len(in_len), .read_req(in_req),
        .read_beat(in_beat), .beat_index, .read_data(m0_axi_rdata),
        .read_last(m0_axi_rlast), .read_error(burst_error),
        .store_req(), .block_data(), .store_done(1'b0), .store_error(1'b0)
    );

    axi_ring_channel #(.NODES(NODES), .CAP_BYTES(CAP_BYTES), .OUT(1)) dma_out (
        .clk, .rst_n, .ring_in(in_to_out), .ring_out,
        .link_fault(faults[2]), .irq(irq[1]),
        .burst_addr(out_addr), .burst_len(out_len), .read_req(out_req),
        .read_beat(out_beat), .beat_index, .read_data(m0_axi_rdata),
        .read_last(m0_axi_rlast), .read_error(burst_error),
        .store_req, .block_data(store_data), .store_done, .store_error
    );

    axi_ring_reader reader (
        .clk, .rst_n, .in_req, .out_req, .in_addr, .out_addr, .in_len,
        .in_beat, .out_beat, .beat_index, .burst_error,
        .m0_axi_araddr, .m0_axi_arlen, .m0_axi_arsize, .m0_axi_arburst,
        .m0_axi_arvalid, .m0_axi_arready,
        .m0_axi_rresp, .m0_axi_rlast, .m0_axi_rvalid, .m0_axi_rready
    );

    axi_ring_writer writer (
        .clk, .rst_n, .store_req, .store_addr(out_addr), .store_len(out_len),
        .store_data, .store_done, .store_error,
        .m1_axi_awaddr, .m1_axi_awlen, .m1_axi_awsize, .m1_axi_awburst,
        .m1_axi_awvalid, .m1_axi_awready,
        .m1_axi_wdata, .m1_axi_wstrb, .m1_axi_wlast, .m1_axi_wvalid, .m1_axi_wready,
        .m1_axi_bresp, .m1_axi_bvalid, .m1_axi_bready
    );
endmodule
