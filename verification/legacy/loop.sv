`timescale 1ns/1ps
// Structural lint only. Leave unrelated ports open and expose both links.
module legacy_loop (
    input logic clk, rst_n,
    output cbc_ring_intf_s first, second
);
    node_biu a (.node_id(6'd1), .bus_in(second), .bus_out(first),
                .clk, .gated_clk(clk), .rst_n, .disable_to_biu(1'b0));
    node_biu b (.node_id(6'd2), .bus_in(first), .bus_out(second),
                .clk, .gated_clk(clk), .rst_n, .disable_to_biu(1'b0));
endmodule
