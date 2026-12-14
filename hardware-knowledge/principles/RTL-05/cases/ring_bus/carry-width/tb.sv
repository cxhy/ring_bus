module tb;
  bit [3:0] a, b;
  wire [3:0] narrow = a + b;
  wire [4:0] late_extend = {1'b0, narrow};
  wire [4:0] full_sum = {1'b0, a} + {1'b0, b};

  initial begin
    a = 4'd7;
    b = 4'd1;
    #1;
    if (late_extend != 8 || full_sum != 8) $fatal(1, "control failed");
    a = 4'd15;
    #1;
    if (late_extend != 0 || full_sum != 16) $fatal(1, "carry check failed");
    $display("7+1 narrow=8 full=8; 15+1 narrow=0 full=16");
    $finish;
  end
endmodule
