module tb;
  bit clk, valid, valid_q, valid_qq;
  bit [7:0] data, data_q, data_qq;
  always #5 clk = !clk;

  always_ff @(posedge clk) begin
    {valid_q, data_q}   <= {valid, data};
    {valid_qq, data_qq} <= {valid_q, data_q};
  end

  initial begin
    @(negedge clk);
    valid = 1;
    data = "A";
    @(posedge clk);
    if (valid_q || valid_qq) $fatal(1, "T0: expected empty pipeline");
    @(negedge clk);
    data = "B";
    @(posedge clk);
    if (!valid_q || data_q != "A" || valid_qq) $fatal(1, "T1: expected A/-");
    @(negedge clk);
    valid = 0;
    @(posedge clk);
    if (!valid_q || data_q != "B" || !valid_qq || data_qq != "A")
      $fatal(1, "T2: expected B/A");
    @(posedge clk);
    if (valid_q || !valid_qq || data_qq != "B") $fatal(1, "T3: expected -/B");
    $display("T1/T2/T3 expected=A/B/- extra=-/A/B");
    $finish;
  end
endmodule
