// Abstract ring, one transition per cycle. Inputs are unconstrained choices.
// B is the assumed upper bound from injection to release in this model only.
module permit #(parameter integer B = 7) (input clk, input [2:0] want, finish);
    localparam integer W = $clog2(B+1);
    reg [2:0] free = 3'b001;
    reg [2:0] busy = 3'b000;
    reg [W-1:0] age = 0;
    wire [2:0] acquire = free & want;
    wire [2:0] release_now = busy & (finish | {3{age == B-1}});
    wire [2:0] advance = (free & ~want) | release_now;
    wire [2:0] free_next = {advance[1:0],advance[2]};
    wire [2:0] busy_next = (busy & ~release_now) | acquire;
    wire [W-1:0] age_next = |(busy & ~release_now) ? age + 1'b1 : 0;

    // Cycles remaining until the permit reaches node 0. Relabel for other nodes.
    function automatic [5:0] rank(input [2:0] f, b, input [W-1:0] a);
        if (f[0]) rank = 0;
        else if (f[1]) rank = 2*(B+1);
        else if (f[2]) rank = B+1;
        else if (b[0]) rank = 2*(B+1) + B - a;
        else if (b[1]) rank = (B+1) + B - a;
        else rank = B - a;
    endfunction

    always @(posedge clk) begin
        free <= free_next;
        busy <= busy_next;
        age <= age_next;
    end
    always @* begin
        assert ($onehot({free,busy}));
        assert (age < B && (!free || age == 0));
        assert (rank(free,busy,age) <= 3*(B+1)-1);
        if (!free[0])
            assert (rank(free_next,busy_next,age_next) < rank(free,busy,age));
        if (free[0] && want[0]) assert (busy_next[0]);
    end
endmodule
