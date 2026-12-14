module tb;
  bit clk, rst_n, ready, req_a, req_b;
  logic held, saved_b;
  wire valid = req_a || req_b;
  wire [7:0] recomputed = req_b ? 8'hBB : 8'hAA;
  wire [7:0] locked = (held ? saved_b : req_b) ? 8'hBB : 8'hAA;

  always #5 clk = !clk;

  always_ff @(posedge clk) begin
    if (!rst_n || ready)
      held <= 0;
    else if (valid && !held) begin
      held <= 1;
      saved_b <= req_b;
    end
  end

  initial begin
    @(negedge clk);
    rst_n = 1;
    req_a = 1;
    @(posedge clk);
    if (!valid || ready || recomputed != 8'hAA || locked != 8'hAA)
      $fatal(1, "T0: expected A stalled");

    @(negedge clk);
    req_b = 1;
    @(posedge clk);
    if (!valid || ready || recomputed != 8'hBB || locked != 8'hAA)
      $fatal(1, "T1: counterexample missing or lock broken");

    @(negedge clk);
    ready = 1;
    @(posedge clk);
    if (!valid || recomputed != 8'hBB || locked != 8'hAA)
      $fatal(1, "T2: wrong transfer at acceptance");
    $display("T0/T1/T2 recomputed=A/B/B locked=A/A/A");
    $finish;
  end
endmodule
