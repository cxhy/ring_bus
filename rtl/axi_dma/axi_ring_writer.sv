`timescale 1ns/1ps
module axi_ring_writer (
    input  logic clk, rst_n,
    // The OUT channel owns this buffer and address through B handshake.
    input  logic store_req,
    input  logic [63:0] store_addr,
    input  logic [2:0] store_len,
    input  logic [255:0] store_data,
    output logic store_done,
    output logic store_error,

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
    logic active;
    logic [2:0] beat_index;

    assign m1_axi_awaddr = store_addr;
    assign m1_axi_awlen = {5'b0, store_len};
    assign m1_axi_awsize = 3'd2;
    assign m1_axi_awburst = 2'd1;
    assign m1_axi_wdata = store_data[{beat_index, 5'b0} +: 32];
    assign m1_axi_wstrb = 4'hf;
    assign m1_axi_wlast = beat_index == store_len;
    assign m1_axi_bready = active && !m1_axi_awvalid && !m1_axi_wvalid;
    assign store_done = m1_axi_bready && m1_axi_bvalid;
    assign store_error = m1_axi_bresp != 0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            active <= 1'b0;
            m1_axi_awvalid <= 1'b0;
            m1_axi_wvalid <= 1'b0;
            beat_index <= '0;
        end else if (!active) begin
            if (store_req) begin
                active <= 1'b1;
                m1_axi_awvalid <= 1'b1;
                m1_axi_wvalid <= 1'b1;
                beat_index <= '0;
            end
        end else begin
            if (m1_axi_awvalid && m1_axi_awready) m1_axi_awvalid <= 1'b0;
            if (m1_axi_wvalid && m1_axi_wready) begin
                if (m1_axi_wlast) m1_axi_wvalid <= 1'b0;
                else beat_index <= beat_index + 3'd1;
            end
            if (store_done) active <= 1'b0;
        end
    end
endmodule
