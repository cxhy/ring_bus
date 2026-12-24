module writer (
    input clk, rst_n, store_req,
    input [63:0] store_addr,
    input [2:0] store_len,
    input [255:0] store_data,
    input m1_axi_awready, m1_axi_wready, m1_axi_bvalid,
    input [1:0] m1_axi_bresp,
    output reg witness = 0
);
    wire store_done, store_error, m1_axi_awvalid, m1_axi_wvalid, m1_axi_wlast, m1_axi_bready;
    wire [63:0] m1_axi_awaddr;
    wire [7:0] m1_axi_awlen;
    wire [2:0] m1_axi_awsize;
    wire [1:0] m1_axi_awburst;
    wire [3:0] m1_axi_wstrb;
    wire [31:0] m1_axi_wdata;
    axi_ring_writer dut (.*);

    reg pending, addressed;
    reg [3:0] count;
    wire data_done = count > {1'b0, store_len};
    wire expect_b = pending && addressed && data_done;
    wire finish = m1_axi_bvalid && m1_axi_bready;
    always @(posedge clk) begin
        if (!rst_n || finish) begin
            pending <= 0;
            addressed <= 0;
            count <= 0;
        end else begin
            if (store_req) pending <= 1;
            if (m1_axi_awvalid && m1_axi_awready) addressed <= 1;
            if (m1_axi_wvalid && m1_axi_wready) count <= count + 1'b1;
        end

        if (rst_n && $past(rst_n)) begin
            if ($past(store_req && !finish))
                assume (store_req && $stable({store_addr, store_len, store_data}));
            if ($past(m1_axi_bvalid && !m1_axi_bready))
                assume (m1_axi_bvalid && $stable(m1_axi_bresp));
        end
    end

    always @(posedge clk) if (rst_n) begin
        if (m1_axi_bvalid) assume (expect_b);
        assert (m1_axi_awvalid == (pending && !addressed));
        assert (m1_axi_wvalid == (pending && !data_done));
        assert (m1_axi_bready == expect_b);
        assert (store_done == finish);
        if (finish) assert (store_error == (m1_axi_bresp != 0));
        if (m1_axi_awvalid) begin
            assert (m1_axi_awaddr == store_addr && m1_axi_awlen == {5'd0, store_len});
            assert (m1_axi_awsize == 2 && m1_axi_awburst == 1);
        end
        if (m1_axi_wvalid) begin
            assert (m1_axi_wstrb == 4'hf);
            assert (m1_axi_wlast == (count == {1'b0, store_len}));
            assert (m1_axi_wdata == store_data[count*32 +: 32]);
        end
    end

    reg data_first;
    always @(posedge clk)
        if (!rst_n || finish) data_first <= 0;
        else if (count == 8 && !addressed) data_first <= 1;
    always @(posedge clk) witness <= rst_n && data_first && store_done && store_error;
endmodule
