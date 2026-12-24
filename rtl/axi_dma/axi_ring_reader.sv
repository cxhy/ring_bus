`timescale 1ns/1ps
module axi_ring_reader (
    input  logic clk, rst_n,

    // Each requesting channel reserves a block and holds its request
    // until its own final beat. OUT only fetches four-word descriptors.
    input  logic in_req, out_req,
    input  logic [63:0] in_addr, out_addr,
    input  logic [2:0] in_len,
    output logic in_beat, out_beat,
    output logic [2:0] beat_index,
    output logic burst_error,

    output logic [63:0] m0_axi_araddr,
    output logic [7:0] m0_axi_arlen,
    output logic [2:0] m0_axi_arsize,
    output logic [1:0] m0_axi_arburst,
    output logic m0_axi_arvalid,
    input  logic m0_axi_arready,
    input  logic [1:0] m0_axi_rresp,
    input  logic m0_axi_rlast, m0_axi_rvalid,
    output logic m0_axi_rready
);
    logic owner_out, select_out, earlier_error;
    assign select_out = out_req && (!in_req || !owner_out);
    assign m0_axi_arsize  = 3'd2;
    assign m0_axi_arburst = 2'd1;
    assign in_beat  = m0_axi_rready && m0_axi_rvalid && !owner_out;
    assign out_beat = m0_axi_rready && m0_axi_rvalid && owner_out;
    assign burst_error = earlier_error || m0_axi_rresp != 0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            owner_out <= 1'b1;
            m0_axi_araddr <= '0;
            m0_axi_arlen <= '0;
            m0_axi_arvalid <= 1'b0;
            m0_axi_rready <= 1'b0;
            beat_index <= '0;
            earlier_error <= 1'b0;
        end else if (m0_axi_arvalid) begin
            if (m0_axi_arready) begin
                m0_axi_arvalid <= 1'b0;
                m0_axi_rready <= 1'b1;
            end
        end else if (m0_axi_rready) begin
            if (m0_axi_rvalid) begin
                earlier_error <= burst_error;
                if (m0_axi_rlast) m0_axi_rready <= 1'b0;
                else beat_index <= beat_index + 3'd1;
            end
        end else if (in_req || out_req) begin
            owner_out <= select_out;
            m0_axi_araddr <= select_out ? out_addr : in_addr;
            m0_axi_arlen <= {5'b0, select_out ? 3'd3 : in_len};
            m0_axi_arvalid <= 1'b1;
            beat_index <= '0;
            earlier_error <= 1'b0;
        end
    end

`ifdef RING_ASSERT
    always_ff @(posedge clk) if (rst_n) begin
        if (m0_axi_arvalid || m0_axi_rready) assert (owner_out ? out_req : in_req);
        if (in_beat || out_beat) assert (m0_axi_rlast == (beat_index == m0_axi_arlen[2:0]));
    end
`endif
endmodule
