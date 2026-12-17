`timescale 1ns/1ps
module invalid;
    logic clk=0, rst_n=0, offer=0;
    logic [48:0] send, recv;
    int scenario;
    logic fault, valid, rd, wr, rr, rw;
    logic [1:0] status;
    always #5 clk=!clk;
    localparam logic [48:0] TOKEN = {1'b1, 3'd1, 45'd0};
    node_biu #(.NODES(4),.ID(1)) dut (
        .clk, .rst_n,.ring_in(send),.ring_out(recv),.cmd_valid(offer),
        .cmd_op(3'd1),.cmd_dst(6'd3),.cmd_addr(25'h1000),.cmd_len(3'd7),.cmd_wdata(256'h55667788),.cmd_ready(),
        .rsp_valid(valid),.rsp_ready(1'b0),.rsp_status(status),.rsp_rdata(),
        .bmi_rd_node(rr),.bmi_wr_node(rw),.bmi_addr_node(),.bmi_wr_data_node(),
        .bmi_rd_data_node('0),.vld_reg_addr(1'b1),.vld_reg_wr_addr(1'b1),
        .bmi_rd(rd),.bmi_wr(wr),.mem_addr(),.mem_sel(),.mem_wr_data(),.mem_rd_data('0),
        .vld_mem_addr(1'b1),.vld_mem_wr_addr(1'b1),.dev_ack(1'b1),.dev_rsp('0),.time_ticks(),.link_fault(fault)
    );
    task automatic tick(input logic [48:0] bits);
        send=bits;
        @(negedge clk);
        if(rd||wr||rr||rw||valid) $fatal(1,"side effect before completion");
    endtask
    task automatic bad(input logic [48:0] bits);
        tick(bits);
        if(!fault || recv!=0) $fatal(1,"case %0d accepted invalid return %h",scenario,bits);
        tick(TOKEN);
        if(!fault || recv!=0) $fatal(1,"not sticky");
    endtask
    initial begin
        logic [48:0] req, first;
        for(int t=0;t<=13;t++) begin
            scenario=t;
            rst_n=0;
            tick(0);
            rst_n=1;
            offer=1;
            tick(TOKEN);
            offer=0;
            req=recv;
            if(t==0) begin
                bad(req);
                continue;
            end
            tick(0);
            first=recv;
            if(fault) $fatal(1,"launch");
            case(t)
                1: bad(req ^ 49'd3);
                2: bad(req ^ (49'd3<<2));
                3: bad(req ^ (49'd3<<27));
                4: bad(req ^ (49'd1<<30) ^ (49'd1<<48));
                5: bad(req ^ (49'd1<<33) ^ (49'd1<<48));
                6: bad(req ^ (49'd1<<45) ^ (49'd1<<48));
                7: begin tick(0); tick(0); bad(req); end
                default: begin
                    tick(req);
                    if(fault) $fatal(1,"valid return rejected");
                    case(t)
                        8: bad(first ^ 49'd3);
                        9: bad(first ^ (49'd3<<42));
                        10: bad(first ^ (49'd3<<32));
                        11: bad(0);
                        12: bad(TOKEN);
                        13: bad(first ^ 49'd1);
                    endcase
                end
            endcase
        end
        $display("PASS malformed self returns, no strobe, sticky fault");
        $finish;
    end
endmodule
