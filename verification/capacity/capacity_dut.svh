    import capacity::*;
`ifdef RB_CAPACITY_DIRECT
    localparam WINDOW = size(8, MiB);
    localparam DEV = dev(3, 64, KiB);
`elsif RB_CAPACITY_MAX
    localparam WINDOW = size(2, MiB);
    localparam DEV = {dev(3, 128, MiB), dev(4, 4, MiB)};
`else
    localparam WINDOW = size(8, MiB);
    localparam DEV = {dev(3, 4, MiB), dev(4, 256, KiB)};
`endif
    localparam int ABITS = $clog2(WINDOW);

    // Keep the common BFM's 33-bit ports. Reject truncation of valid requests.
    assert property (@(posedge clk) disable iff (!rst_n)
                     s_axi_arvalid |-> 64'(s_axi_araddr) < WINDOW);
    assert property (@(posedge clk) disable iff (!rst_n)
                     s_axi_awvalid |-> 64'(s_axi_awaddr) < WINDOW);

    axi4_ring_dma #(
        .NODES(5), .ID_WIDTH(ID_WIDTH), .WINDOW_BYTES(WINDOW), .DEVICES(DEV)
    ) dut (
        .s_axi_araddr(s_axi_araddr[ABITS-1:0]),
        .s_axi_awaddr(s_axi_awaddr[ABITS-1:0]), .*
    );
