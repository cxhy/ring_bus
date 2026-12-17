`timescale 1ns/1ps
module timeout #(parameter int P=3, LIMIT=4, GAP=P);
    // P physical nodes, one unpopulated ID in 1..P.
    localparam int TARGET = (GAP==1) ? 2 : 1;
    logic clk=0, rst_n=0, offer=0, take=0, ack=0;
    logic [2:0] op, len;
    logic [5:0] dst;
    logic [24:0] address;
    logic [48:0] link [P];
    logic [P-1:0] ready, valid, fault, rd, wr, rr, rw;
    logic [1:0] status [P];
    logic [255:0] result [P];
    logic [11:0] offset [P];
    logic [31:0] word_out [P];
    logic [12:0] page [P];
    localparam logic [255:0] DATA = {32'd8,32'd7,32'd6,32'd5,32'd4,32'd3,32'd2,32'd1};
    int mem_edges, committed, regs, delivered;

    always #5 clk = !clk;
    for (genvar i=0; i<P; ++i) begin: nodes
        node_biu #(.NODES(P+1), .ID(i < GAP ? i : i+1), .DEV_TIMEOUT_CYCLES(LIMIT)) dut (
            .clk, .rst_n, .ring_in(link[(i+P-1)%P]), .ring_out(link[i]),
            .cmd_valid(i==0 && offer), .cmd_ready(ready[i]),
            .cmd_op(op), .cmd_dst(dst), .cmd_addr(address), .cmd_len(len), .cmd_wdata(DATA),
            .rsp_valid(valid[i]), .rsp_ready(take), .rsp_status(status[i]), .rsp_rdata(result[i]),
            .bmi_rd_node(rr[i]), .bmi_wr_node(rw[i]), .bmi_addr_node(), .bmi_wr_data_node(),
            .bmi_rd_data_node(32'hface1234), .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .bmi_rd(rd[i]), .bmi_wr(wr[i]), .mem_addr(offset[i]), .mem_sel(page[i]),
            .mem_wr_data(word_out[i]), .mem_rd_data(32'h12345678),
            .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .dev_ack(ack), .dev_rsp(2'b00), .link_fault(fault[i]), .time_ticks()
        );
    end
    always @(posedge clk) begin
        if (!rst_n) begin
            mem_edges<=0; committed<=0; regs<=0; delivered<=0;
        end else begin
            if (|fault || |valid[P-1:1]) $fatal(1,"fault or misrouted response");
            if (valid[0] && take) delivered<=delivered+1;
            if (|(rd|wr)) begin
                if (dst!=6'(TARGET) || !(rd[1] || wr[1]) || !$onehot({rd,wr}) ||
                    offset[1]!=12'(committed) || page[1]!=1 || wr[1]!=op[0] ||
                    (wr[1] && word_out[1]!=committed+1)) $fatal(1,"Memory beat");
                mem_edges<=mem_edges+1;
                if (ack) committed<=committed+1;
            end
            if (|(rr|rw)) begin
                if (address!=25'h28 || (op==0 && rr!=P'(2)) || (op==2 && !($onehot(rw) && rw[regs+1])))
                    $fatal(1,"misdirected register access");
                regs<=regs+1;
            end
        end
    end

    task automatic restart;
        rst_n=0; offer=0; take=0; ack=0;
        repeat (2) @(negedge clk);
        rst_n=1;
    endtask
    task automatic issue(input int operation, target, addr, words);
        op=3'(operation); dst=6'(target); address=25'(addr); len=3'(words-1);
        offer=1;
        do @(posedge clk); while (!ready[0]);
        @(negedge clk);
        offer=0;
    endtask
    task automatic finish_cmd(input logic [1:0] code, input logic [255:0] value);
        int prior;
        prior=delivered;
        while (!valid[0]) @(negedge clk);
        repeat (4) begin
            if (!valid[0] || ready[0] || status[0]!==code || result[0]!==value)
                $fatal(1,"expected code %0d, got %0d, result %h",code,status[0],result[0]);
            @(negedge clk);
        end
        take=1;
        @(negedge clk);
        take=0;
        if (valid[0] || delivered!=prior+1) $fatal(1,"completion count");
    endtask
    task automatic beat(input bit success);
        while (!(rd[1] || wr[1])) @(negedge clk);
        for (int n=1; n<=LIMIT; n++) begin
            if (!(rd[1] || wr[1])) $fatal(1,"early timeout cycle %0d",n);
            ack=success && n==LIMIT;
            @(negedge clk);
        end
        ack=0;
    endtask
    initial begin
        restart();
        issue(0,GAP,'h1000,8);
        finish_cmd(2,'0);
        for (int words=1; words<=8; ++words) begin
            issue(1,GAP,'h1000,words);
            repeat (P+words-1) begin
                if (valid[0]) $fatal(1,"incomplete return");
                @(negedge clk);
            end
            @(negedge clk);
            if (!valid[0]) $fatal(1,"missing full-tour resolution");
            finish_cmd(2,'0);
        end
        if (mem_edges!=0 || regs!=0) $fatal(1,"unmatched access");
        issue(2,63,'h28,1);
        finish_cmd(2,'0);
        if (regs!=P-1) $fatal(1,"broadcast skipped live target");

        restart();
        issue(1,TARGET,'h1000,8);
        repeat (2) beat(1);
        beat(0);
        if (wr[1] || committed!=2 || mem_edges!=3*LIMIT) $fatal(1,"word timeout boundary");
        ack=1;
        finish_cmd(3,'0);
        issue(0,TARGET,'h1000,1);
        finish_cmd(3,'0);
        if (mem_edges!=3*LIMIT) $fatal(1,"late ack reached another operation");
        issue(0,TARGET,'h28,1);
        finish_cmd(0,256'hface1234);
        if (regs!=1) $fatal(1,"register after timeout");

        restart();
        issue(0,TARGET,'h1000,8);
        beat(1);
        beat(0);
        if (rd[1] || committed!=1 || mem_edges!=2*LIMIT) $fatal(1,"read timeout boundary");
        finish_cmd(3,'0);

        restart();
        issue(1,TARGET,'h1000,8);
        repeat (8) beat(1);
        finish_cmd(0,'0);
        if (committed!=8 || mem_edges!=8*LIMIT) $fatal(1,"last-cycle ack");
        $display("PASS P=%0d gap=%0d timeout=%0d missing target, final-edge ack, stall, reset, late ack",P,GAP,LIMIT);
        $finish;
    end
    initial begin
        repeat (10000+32*LIMIT) @(posedge clk);
        $fatal(1,"test watchdog");
    end
endmodule
