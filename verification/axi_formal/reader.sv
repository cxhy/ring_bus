module reader (
    input clk, rst_n, in_req, out_req,
    input [63:0] in_addr, out_addr,
    input [2:0] in_len,
    input m0_axi_arready, m0_axi_rvalid, m0_axi_rlast,
    input [1:0] m0_axi_rresp,
    output reg witness = 0
);
    wire in_beat, out_beat, burst_error;
    wire [2:0] beat_index, m0_axi_arsize;
    wire [63:0] m0_axi_araddr;
    wire [7:0] m0_axi_arlen;
    wire [1:0] m0_axi_arburst;
    wire m0_axi_arvalid, m0_axi_rready;
    axi_ring_reader dut (.*);

    localparam [1:0] IN = 1, OUT = 2;
    reg [1:0] owner;
    reg prefer_out, addressed, failed;
    reg [2:0] index;
    wire [2:0] len = owner == OUT ? 3'd3 : in_len;
    wire transfer = m0_axi_rvalid && m0_axi_rready;
    wire finish = transfer && index == len;
    wire error = failed || m0_axi_rresp != 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            owner <= 0;
            prefer_out <= 0;
            addressed <= 0;
            failed <= 0;
            index <= 0;
        end else if (!owner) begin
            case ({out_req, in_req})
                2'b01: owner <= IN;
                2'b10: owner <= OUT;
                2'b11: owner <= prefer_out ? OUT : IN;
            endcase
        end else if (finish) begin
            owner <= 0;
            prefer_out <= owner == IN;
            addressed <= 0;
            failed <= 0;
            index <= 0;
        end else begin
            if (m0_axi_arvalid && m0_axi_arready) addressed <= 1;
            if (transfer) begin
                index <= index + 1'b1;
                failed <= error;
            end
        end

        if (rst_n && $past(rst_n)) begin
            if ($past(in_req && !(finish && owner == IN)))
                assume (in_req && $stable({in_addr, in_len}));
            if ($past(out_req && !(finish && owner == OUT)))
                assume (out_req && $stable(out_addr));
            if ($past(m0_axi_rvalid && !m0_axi_rready))
                assume (m0_axi_rvalid && $stable({m0_axi_rresp, m0_axi_rlast}));
        end
    end

    always @(posedge clk) if (rst_n) begin
        if (m0_axi_rvalid) assume (addressed && m0_axi_rlast == (index == len));
        assert (m0_axi_arvalid == (|owner && !addressed));
        assert (m0_axi_rready == addressed);
        if (m0_axi_arvalid) begin
            assert (m0_axi_araddr == (owner == OUT ? out_addr : in_addr));
            assert (m0_axi_arlen == {5'd0, len});
            assert (m0_axi_arsize == 2 && m0_axi_arburst == 1);
        end
        assert ({out_beat, in_beat} == (transfer ? owner : 2'b00));
        if (transfer) begin
            assert (beat_index == index);
            assert (burst_error == error);
        end
    end

    reg saw_in;
    always @(posedge clk)
        if (!rst_n) saw_in <= 0;
        else if (finish && in_beat && index == 7 && out_req) saw_in <= 1;
    always @(posedge clk)
        witness <= rst_n && saw_in && finish && out_beat &&
                   failed && m0_axi_rresp == 0 && burst_error;
endmodule
