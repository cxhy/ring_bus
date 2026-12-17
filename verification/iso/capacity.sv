`timescale 1ns/1ps
module capacity #(parameter int N=5);
    localparam logic [N-1:0] PEERS = {{N-1{1'b1}}, 1'b0};
    logic clk=0, rst_n=0, release_device=0, release_responses=0;
    logic [48:0] link [N];
    logic [N-1:0] request, ready, valid, wr, fault;
    logic [31:0] wd [N];
    logic [12:0] sel [N];
    logic waiting;
    logic [11:0] address [N];
    logic [1:0] status [N];
    int accepted[N], responses[N], transferred;
    always #5 clk = !clk;
    for (genvar node=0; node<N; node++) begin : gen_node
        node_biu #(.NODES(N), .ID(node)) dut(
            .clk, .rst_n, .ring_in(link[(node+N-1)%N]), .ring_out(link[node]),
            .cmd_valid(request[node]), .cmd_ready(ready[node]),
            .cmd_op(3'd1), .cmd_dst(6'd0), .cmd_addr(25'h1010 + 25'(8*node)), .cmd_len(3'd7),
            .cmd_wdata({32'(8*node+7),32'(8*node+6),32'(8*node+5),32'(8*node+4),
                        32'(8*node+3),32'(8*node+2),32'(8*node+1),32'(8*node)}),
            .rsp_valid(valid[node]), .rsp_ready(release_responses), .rsp_status(status[node]), .rsp_rdata(),
            .bmi_rd_node(), .bmi_wr_node(), .bmi_addr_node(), .bmi_wr_data_node(), .bmi_rd_data_node('0),
            .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .bmi_rd(), .bmi_wr(wr[node]), .mem_addr(address[node]), .mem_sel(sel[node]), .mem_wr_data(wd[node]),
            .mem_rd_data('0), .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .dev_ack(release_device), .dev_rsp('0), .time_ticks(), .link_fault(fault[node])
        );
        always @(posedge clk) begin
            if (!rst_n) begin
                accepted[node] <= 0;
                responses[node] <= 0;
            end else begin
                if (request[node] && ready[node]) accepted[node] <= accepted[node]+1;
                if (valid[node] && release_responses) responses[node] <= responses[node]+1;
                if (fault[node] || (valid[node] && status[node]!=0) || (node!=0 && wr[node]))
                    $fatal(1, "unexpected event at node %0d", node);
            end
        end
    end
    always @(posedge clk) begin
        waiting <= rst_n && wr[0] && !release_device;
        if (!rst_n) transferred <= 0;
        if (rst_n && waiting && !wr[0]) $fatal(1,"withdrew stalled write");
        if (rst_n && wr[0]) begin
            if (sel[0]!=1 || wd[0] != 32'(transferred+8) || address[0] != 12'(transferred+24))
                $fatal(1,"unstable or misordered word at %0d: got %h %h",transferred,wd[0],address[0]);
            if (release_device) transferred <= transferred+1;
        end
    end
    initial begin
        repeat (3) @(negedge clk);
        rst_n=1;
        request=PEERS;
        repeat (12*N+20) begin
            @(negedge clk);
            for (int node=1;node<N;node++)
                if (accepted[node] != 0) request[node]=0;
        end
        if (request!='0 || !wr[0] || transferred!=0 || valid!='0) $fatal(1,"capacity during stall");
        release_device=1;
        repeat (N*(N+20)) @(negedge clk);
        if (valid!=PEERS || transferred!=(N-1)*8) $fatal(1,"responses stalled or dropped");
        release_responses=1;
        repeat (20) @(negedge clk);
        for (int node=1;node<N;node++)
            if (accepted[node]!=1 || responses[node]!=1) $fatal(1,"exactly-once failure");
        $display("PASS N=%0d retained %0d words at one stalled target and drained once",N,transferred);
        $finish;
    end
endmodule
