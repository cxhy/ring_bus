// Isolated TX cost experiment: resident eight-word buffer, indexed extraction,
// one registered output. In a short final group the unused lanes are padding.
module serializer #(parameter integer LANES=1) (
    input wire clk, load, send,
    input wire [255:0] words,
    input wire [2:0] group_index,
    output reg [16+32*LANES:0] out
);
    localparam integer W = LANES*32;
    reg [255:0] payload;
    wire [W-1:0] data = payload[group_index*W +: W];
    wire [W+15:0] beat = {3'd4, group_index, 10'd0, data};
    always @(posedge clk) begin
        if (load) payload <= words;
        if (send) out <= {^beat, beat};
    end
endmodule
