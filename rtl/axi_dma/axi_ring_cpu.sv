`timescale 1ns/1ps
module axi_ring_cpu #(
    parameter int NODES = 5
) (
    input  logic clk, rst_n,
    input  logic [48:0] ring_in,
    output logic [48:0] ring_out,
    output logic link_fault,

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
    input  logic s_axi_rready
);
    localparam logic [1:0] OKAY = 2'd0, SLVERR = 2'd2;

    logic have_aw, have_w, have_ar, full_strobe;
    logic [32:0] awaddr, araddr;
    logic [32:2] cmd_address;
    logic [31:0] wdata;
    logic write_turn, take_write, take_read;
    logic cmd_valid, cmd_ready, rsp_valid, rsp_ready;
    logic [1:0] rsp_status;
    logic [255:0] rsp_rdata;

    // Keep one slot per direction through its AXI response. A missing
    // write half or a stalled B/R cannot claim the shared ring source.
    assign s_axi_awready = !have_aw;
    assign s_axi_wready  = !have_w;
    assign s_axi_arready = !have_ar;
    assign take_write = have_aw && have_w && !s_axi_bvalid;
    assign take_read  = have_ar && !s_axi_rvalid;
    assign cmd_address = write_turn ? awaddr[32:2] : araddr[32:2];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cmd_valid <= 1'b0;
            rsp_ready <= 1'b0;
            have_aw <= 1'b0;
            have_w <= 1'b0;
            have_ar <= 1'b0;
            full_strobe <= 1'b0;
            awaddr <= '0;
            araddr <= '0;
            wdata <= '0;
            write_turn <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp <= OKAY;
            s_axi_rvalid <= 1'b0;
            s_axi_rresp <= OKAY;
            s_axi_rdata <= '0;
        end else begin
            if (s_axi_awvalid && s_axi_awready) begin
                awaddr <= s_axi_awaddr;
                have_aw <= 1'b1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                wdata <= s_axi_wdata;
                full_strobe <= &s_axi_wstrb;
                have_w <= 1'b1;
            end
            if (s_axi_arvalid && s_axi_arready) begin
                araddr <= s_axi_araddr;
                have_ar <= 1'b1;
            end
            if (s_axi_bvalid && s_axi_bready) begin
                have_aw <= 1'b0;
                have_w <= 1'b0;
                s_axi_bvalid <= 1'b0;
            end
            if (s_axi_rvalid && s_axi_rready) begin
                have_ar <= 1'b0;
                s_axi_rvalid <= 1'b0;
            end

            if (cmd_valid) begin
                if (cmd_ready) begin
                    cmd_valid <= 1'b0;
                    rsp_ready <= 1'b1;
                end
            end else if (rsp_ready) begin
                if (rsp_valid) begin
                    rsp_ready <= 1'b0;
                    if (write_turn) begin
                        s_axi_bresp <= rsp_status == 0 ? OKAY : SLVERR;
                        s_axi_bvalid <= 1'b1;
                    end else begin
                        s_axi_rdata <= rsp_status == 0 ? rsp_rdata[31:0] : 32'b0;
                        s_axi_rresp <= rsp_status == 0 ? OKAY : SLVERR;
                        s_axi_rvalid <= 1'b1;
                    end
                end
            end else if (take_write && (!take_read || !write_turn)) begin
                write_turn <= 1'b1;
                if (awaddr[1:0] != 0 || !full_strobe) begin
                    s_axi_bresp <= SLVERR;
                    s_axi_bvalid <= 1'b1;
                end else cmd_valid <= 1'b1;
            end else if (take_read) begin
                write_turn <= 1'b0;
                if (araddr[1:0] != 0) begin
                    s_axi_rdata <= '0;
                    s_axi_rresp <= SLVERR;
                    s_axi_rvalid <= 1'b1;
                end else cmd_valid <= 1'b1;
            end
        end
    end

`ifdef RING_ASSERT
    always_ff @(posedge clk) if (rst_n) begin
        assert (!(cmd_valid && rsp_ready));
        if (cmd_valid || rsp_ready) assert (write_turn ? take_write : take_read);
        if (rsp_valid) assert (rsp_ready && rsp_rdata[255:32] == 0);
    end
`endif

    node_biu #(.NODES(NODES), .ID(0), .SRC_UNICAST_ONLY(1'b1)) cpu_node (
        .clk, .rst_n, .ring_in, .ring_out, .link_fault,
        .cmd_valid, .cmd_ready,
        .cmd_op({2'b0, write_turn}), .cmd_dst(cmd_address[32:27]),
        .cmd_addr(cmd_address[26:2]), .cmd_len(3'b0), .cmd_wdata({224'b0, write_turn ? wdata : 32'b0}),
        .rsp_valid, .rsp_ready, .rsp_status, .rsp_rdata,
        .bmi_rd_node(), .bmi_wr_node(), .bmi_addr_node(), .bmi_wr_data_node(),
        .bmi_rd_data_node(32'b0), .vld_reg_addr(1'b0), .vld_reg_wr_addr(1'b0),
        .bmi_rd(), .bmi_wr(), .mem_addr(), .mem_sel(), .mem_wr_data(),
        .mem_rd_data(32'b0), .vld_mem_addr(1'b0), .vld_mem_wr_addr(1'b0),
        .dev_ack(1'b0), .dev_rsp(2'b0), .time_ticks()
    );
endmodule
