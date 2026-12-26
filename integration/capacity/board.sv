`timescale 1ns/1ps
// Elaboration example only. Connect the bridge ports in the SoC wrapper.
module board;
    import capacity::*;
    axi4_ring_dma #(
        .NODES(8), .ID_WIDTH(4),
        .WINDOW_BYTES(size(8, MiB)),
        .DEVICES({dev(4, 128, KiB), dev(7, 4, MiB)})
    ) u_ring ();
endmodule
