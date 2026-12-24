module reset_check (
    input logic clk, reset_req,
    input logic [3:0] clear_ack
);
    wire clear_req, rst_n;
    ring_reset dut (.*);

    logic started = 1'b0;
    logic cleared;
    always @(posedge clk) begin
        if (reset_req) begin
            started <= 1'b1;
            cleared <= 1'b0;
        end else if (clear_req && &clear_ack) begin
            cleared <= 1'b1;
        end

        if (started) begin
            assert (!(clear_req && rst_n));
            if (rst_n) assert (cleared);
            if ($past(reset_req)) begin
                assert (!clear_req && !rst_n);
            end else if ($past(rst_n)) begin
                assert (rst_n);
            end else if ($past(clear_req)) begin
                assert (!rst_n);
                assert (clear_req == !$past(&clear_ack));
            end else if ($past(|clear_ack)) begin
                assert (!clear_req && !rst_n);
            end else begin
                assert (rst_n == cleared);
                assert (clear_req != cleared);
            end
        end
    end
endmodule
