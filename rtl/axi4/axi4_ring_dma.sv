`timescale 1ns/1ps
module axi4_ring_dma #(
    parameter int NODES = 5,
    parameter int ID_WIDTH = 4,
    parameter capacity::count_t WINDOW_BYTES = capacity::size(8, capacity::GiB),
    parameter DEVICES = 1'b0,
    localparam bit VALID_WINDOW = !$isunknown(WINDOW_BYTES) && $onehot(WINDOW_BYTES) &&
                                  WINDOW_BYTES >= 64'd1048576 && WINDOW_BYTES <= 64'd8589934592,
    localparam int AXI_BITS = VALID_WINDOW ? $clog2(WINDOW_BYTES) : 20
) (
    input  logic clk, rst_n,
    input  logic [48:0] ring_in,
    output logic [48:0] ring_out,
    output logic link_fault,
    output logic [1:0] irq,

    input  logic [ID_WIDTH-1:0] s_axi_awid,
    input  logic [AXI_BITS-1:0] s_axi_awaddr,
    input  logic [7:0] s_axi_awlen,
    input  logic [2:0] s_axi_awsize,
    input  logic [1:0] s_axi_awburst,
    input  logic s_axi_awlock,
    input  logic [3:0] s_axi_awcache,
    input  logic [2:0] s_axi_awprot,
    input  logic [3:0] s_axi_awqos, s_axi_awregion,
    input  logic s_axi_awvalid,
    output logic s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    input  logic s_axi_wvalid, s_axi_wlast,
    output logic s_axi_wready,
    output logic [ID_WIDTH-1:0] s_axi_bid,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input  logic s_axi_bready,
    input  logic [ID_WIDTH-1:0] s_axi_arid,
    input  logic [AXI_BITS-1:0] s_axi_araddr,
    input  logic [7:0] s_axi_arlen,
    input  logic [2:0] s_axi_arsize,
    input  logic [1:0] s_axi_arburst,
    input  logic s_axi_arlock,
    input  logic [3:0] s_axi_arcache,
    input  logic [2:0] s_axi_arprot,
    input  logic [3:0] s_axi_arqos, s_axi_arregion,
    input  logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [ID_WIDTH-1:0] s_axi_rid,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid, s_axi_rlast,
    input  logic s_axi_rready,

    output logic [ID_WIDTH-1:0] m0_axi_arid,
    output logic m0_axi_arlock,
    output logic [3:0] m0_axi_arcache, m0_axi_arqos, m0_axi_arregion,
    output logic [2:0] m0_axi_arprot,
    input  logic [ID_WIDTH-1:0] m0_axi_rid,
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

    output logic [ID_WIDTH-1:0] m1_axi_awid,
    output logic m1_axi_awlock,
    output logic [3:0] m1_axi_awcache, m1_axi_awqos, m1_axi_awregion,
    output logic [2:0] m1_axi_awprot,
    input  logic [ID_WIDTH-1:0] m1_axi_bid,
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
    if (ID_WIDTH < 1 || ID_WIDTH > 16) begin : g_bad_id
        initial $fatal(1, "Require 1 <= ID_WIDTH <= 16");
    end

    localparam int SHIFT = AXI_BITS - 7;
    localparam int DEVICE_COUNT = $bits(DEVICES) / $bits(capacity::device_t);
    localparam bit LEGACY = $bits(DEVICES) == 1 && DEVICES === '0;
    localparam capacity::layout_t LAYOUT = capacity::layout(
        WINDOW_BYTES, capacity::list_t'(DEVICES), DEVICE_COUNT);
    localparam logic [63:0][27:0] CAP_BYTES = LAYOUT.bytes;
    localparam logic [63:0][3:0] SEL_BITS = LAYOUT.selectors;

    if (!VALID_WINDOW) begin : bad_window
        $fatal(1, "WINDOW_BYTES=%0d must be a power of two in [1 MiB, 8 GiB]", WINDOW_BYTES);
    end
    if (LEGACY) begin : legacy_window
        if (AXI_BITS != 33) begin : missing_devices
            $fatal(1, "Specify DEVICES for a window smaller than 8 GiB");
        end
    end else if (DEVICE_COUNT < 1 || DEVICE_COUNT > 60 ||
                 $bits(DEVICES) % $bits(capacity::device_t) != 0) begin : bad_count
        $fatal(1, "DEVICES must contain 1 to 60 dev() entries");
    end else if (LAYOUT.bad_entry != 0) begin : bad_device
        localparam capacity::list_t INPUTS = capacity::list_t'(DEVICES);
        localparam capacity::device_t BAD = INPUTS[DEVICE_COUNT - LAYOUT.bad_entry];
        if (LAYOUT.problem == capacity::BAD_ID) begin : bad_id
            $fatal(1, "Device #%0d ID=%0d: use unique increasing IDs 3..62", LAYOUT.bad_entry, BAD.id);
        end else if (LAYOUT.problem == capacity::BAD_SIZE) begin : bad_size
            $fatal(1, "Node %0d capacity=%0d bytes: use a power of two in [16 KiB, 128 MiB]", BAD.id, BAD.bytes);
        end else begin : small_window
            $fatal(1, "Node %0d needs paging: increase WINDOW_BYTES to at least 2 MiB", BAD.id);
        end
    end
    for (genvar k = 3; k <= 62; k++) begin : check_node
        if (k >= NODES && CAP_BYTES[k] != 0) begin : outside_topology
            $fatal(1, "Node %0d must be below NODES=%0d", k, NODES);
        end
    end

    logic [32:0] lite_awaddr;
    logic lite_awvalid;
    logic lite_awready;
    logic [31:0] lite_wdata;
    logic [3:0] lite_wstrb;
    logic lite_wvalid;
    logic lite_wready;
    logic [1:0] lite_bresp;
    logic lite_bvalid;
    logic lite_bready;
    logic [32:0] lite_araddr;
    logic lite_arvalid;
    logic lite_arready;
    logic [31:0] lite_rdata;
    logic [1:0] lite_rresp;
    logic lite_rvalid;
    logic lite_rready;

    assign m0_axi_arid = '0;
    assign m0_axi_arlock = 1'b0;
    assign m0_axi_arcache = '0;
    assign m0_axi_arprot = '0;
    assign m0_axi_arqos = '0;
    assign m0_axi_arregion = '0;
    assign m1_axi_awid = '0;
    assign m1_axi_awlock = 1'b0;
    assign m1_axi_awcache = '0;
    assign m1_axi_awprot = '0;
    assign m1_axi_awqos = '0;
    assign m1_axi_awregion = '0;

    axi4_ring_slave #(
        .ID_WIDTH(ID_WIDTH), .AXI_BITS(AXI_BITS), .SHIFT(SHIFT),
        .CAP_BYTES(CAP_BYTES), .SEL_BITS(SEL_BITS)
    ) slave (.*);

    axi_ring_dma #(.NODES(NODES), .CAP_BYTES(CAP_BYTES)) core (
        .s_axi_awaddr(lite_awaddr),
        .s_axi_awvalid(lite_awvalid),
        .s_axi_awready(lite_awready),
        .s_axi_wdata(lite_wdata),
        .s_axi_wstrb(lite_wstrb),
        .s_axi_wvalid(lite_wvalid),
        .s_axi_wready(lite_wready),
        .s_axi_bresp(lite_bresp),
        .s_axi_bvalid(lite_bvalid),
        .s_axi_bready(lite_bready),
        .s_axi_araddr(lite_araddr),
        .s_axi_arvalid(lite_arvalid),
        .s_axi_arready(lite_arready),
        .s_axi_rdata(lite_rdata),
        .s_axi_rresp(lite_rresp),
        .s_axi_rvalid(lite_rvalid),
        .s_axi_rready(lite_rready),
        .m0_axi_rresp(m0_axi_rid == '0 ? m0_axi_rresp : 2'b10),
        .m1_axi_bresp(m1_axi_bid == '0 ? m1_axi_bresp : 2'b10),
        .*
    );
endmodule
