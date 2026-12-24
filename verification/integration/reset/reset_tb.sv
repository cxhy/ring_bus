`timescale 1ns/1ps
module reset_tb;
    logic clk, reset_req, clear_req, rst_n;
    logic [3:0] clear_ack;
    ring_reset dut (.*);

    task automatic step(input logic reset, input logic [3:0] ack,
                        input logic expect_clear, expect_run);
        reset_req = reset;
        clear_ack = ack;
        #4 clk = 1;
        #1;
        if ({clear_req, rst_n} !== {expect_clear, expect_run})
            $fatal(1, "t=%0t req=%b ack=%h clear/run=%b%b expected=%b%b",
                   $time, reset_req, clear_ack, clear_req, rst_n, expect_clear, expect_run);
        #5 clk = 0;
    endtask

    initial begin
        clk = 0;
        repeat (4) step(1, 4'h0, 0, 0);
`ifndef VERILATOR
        step(0, 4'b00x0, 0, 0);
        step(0, 4'h0, 1, 0);
        step(0, 4'b1x11, 1, 0);
        step(0, 4'hf, 0, 0);
        step(0, 4'b000x, 0, 0);
        step(1, 4'h0, 0, 0);
        $display("PASS four-state acknowledgement holds each wait");
`endif
        repeat (256) step(0, 4'hf, 0, 0);
        step(0, 4'h2, 0, 0);
        step(0, 4'h0, 1, 0);
        step(0, 4'h1, 1, 0);
        repeat (256) step(0, 4'h7, 1, 0);
        step(0, 4'hf, 0, 0);
        repeat (256) step(0, 4'h8, 0, 0);
        repeat (4) step(0, 4'h0, 0, 1);
        repeat (3) begin
            step(1, 4'h0, 0, 0);
            step(0, 4'h0, 1, 0);
            step(1, 4'hf, 0, 0);
            step(0, 4'hf, 0, 0);
            step(0, 4'h0, 1, 0);
            step(0, 4'hf, 0, 0);
            step(1, 4'h0, 0, 0);
            step(0, 4'h0, 1, 0);
            step(0, 4'hf, 0, 0);
            step(0, 4'h0, 0, 1);
        end
        $display("PASS reset stale acknowledgement, three long stalls and reset re-entry");
        $finish;
    end
endmodule
