module tb;
  bit clk, push, pop, valid, pop_first_valid;
  bit [7:0] data, saved;
  always #5 clk = !clk;

  always_ff @(posedge clk) begin
    if (push) saved <= data;
    if (push || pop) valid <= push;
    if (pop) pop_first_valid <= 0;
    else if (push) pop_first_valid <= 1;
  end

  initial begin
    @(negedge clk);
    push = 1;
    data = "A";
    @(posedge clk);
    if (valid || pop_first_valid) $fatal(1, "T0: expected empty buffer");
    @(negedge clk);
    pop = 1;
    data = "B";
    @(posedge clk);
    if (!valid || !pop_first_valid || saved != "A") $fatal(1, "T1: expected A");
    @(negedge clk);
    pop = 0;
    push = 0;
    @(posedge clk);
    if (!valid || saved != "B" || pop_first_valid) $fatal(1, "T2: replacement lost or counterexample missing");
    $display("T1=A T2 pop_first=empty replace=B");
    $finish;
  end
endmodule
