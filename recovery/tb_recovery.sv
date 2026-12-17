`timescale 1ns/1ps
module tb_recovery;
    localparam logic [5:0] ID = 6'h05;
    logic        clk, gated_clk, rst_n;
    cbc_ring_intf_s bus_in, bus_out;
    logic        dev_ack;
    logic [1:0]  dev_rsp;
    logic        bmi_rd, bmi_wr;
    logic [11:0] mem_addr;
    logic [31:0] mem_rd_data, mem_wr_data;
    logic        bmi_bc;
    logic        bsi_wr;
    logic [183:0] bsi_wr_data;
    logic [1:0]  bsi_wr_full_word;
    logic [2:0]  bsi_fifo_index;
    logic        bsi_cred, bsi_excpt;
    logic [$clog2(97)-1:0] bsi_dev_cred;
    logic [$clog2(49)-1:0] bsi_xbc_cred;
    logic [5:0]  node_id;
    logic        disable_to_biu;
    logic [63:0] ts_ns, ts_sns;
    logic        bmi_rd_node, bmi_wr_node;
    logic [11:0] bmi_addr_node;
    logic [31:0] bmi_wr_data_node, bmi_rd_data_node;
    logic [79:0] o_bmi_req_out;
    logic        vld_reg_addr, vld_mem_addr;
    logic        vld_reg_wr_addr, vld_mem_wr_addr;
    logic [12:0] mem_sel;
    logic [19:0] i_biu_delay;
    logic [28:0] i_inc_value;
    logic [31:0] i_ns_top;
    logic [4:0]  right_shift;
    logic        bc_en;
    assign gated_clk = clk;
    node_biu dut (.*);

    // Peripheral models and scoreboard sample DUT outputs before the NBA update.
    logic [31:0] regs [4096];
    logic [31:0] ram [4096];
    assign bmi_rd_data_node = regs[bmi_addr_node];
    assign mem_rd_data = ram[mem_addr];
    int rr, rw, mr, mw, cycles;
    cbc_ring_intf_s responses[$], emitted[$], forwarded[$];
    logic [11:0] writes[$];
    logic [24:0] maddr[$];

    function automatic logic parity(input cbc_ring_intf_s f);
        return ^{f.ET,f.ST,f.opcode,f.node_id,f.len,f.bc,f.addr,f.data[31:0]};
    endfunction

    always @(posedge clk) begin
        cycles++;
        if (cycles > 50000) $fatal(1, "watchdog");
        if (!rst_n) begin
            rr = 0; rw = 0; mr = 0; mw = 0;
            responses.delete(); emitted.delete(); forwarded.delete();
            writes.delete(); maddr.delete();
        end else begin
            if (!$onehot0({bmi_rd_node,bmi_wr_node,bmi_rd,bmi_wr}))
                $fatal(1, "overlapping accesses at %0t", $time);
            if (bmi_wr_node) begin
                regs[bmi_addr_node] <= bmi_wr_data_node;
                writes.push_back(bmi_addr_node);
                rw++;
            end
            if (bmi_rd_node) rr++;
            if ((bmi_rd || bmi_wr) && dev_ack) begin
                maddr.push_back({mem_sel,mem_addr});
                if (bmi_wr) begin
                    if (dev_rsp == 0) ram[mem_addr] <= mem_wr_data;
                    mw++;
                end else mr++;
            end
            if (bus_out != '0) begin
                if (bus_out.last !== parity(bus_out)) $fatal(1, "parity at %0t", $time);
                if (bus_out.node_id != ID || disable_to_biu) forwarded.push_back(bus_out);
                else if (bus_out.opcode[7]) responses.push_back(bus_out);
                else emitted.push_back(bus_out);
            end
            if (bsi_dev_cred > 96 || bsi_xbc_cred > 48) $fatal(1, "credit overflow");
        end
    end

    task automatic tick(input int n = 1);
        repeat (n) @(negedge clk);
    endtask

    task automatic reset_node();
        rst_n = 0; bus_in = '0; node_id = ID;
        dev_ack = 0; dev_rsp = 0;
        bsi_wr = 0; bsi_wr_data = 0; bsi_wr_full_word = 0; bsi_fifo_index = 0;
        disable_to_biu = 0; bc_en = 1;
        vld_reg_addr = 1; vld_reg_wr_addr = 1;
        vld_mem_addr = 1; vld_mem_wr_addr = 1;
        i_inc_value = 0; i_biu_delay = 0; i_ns_top = 1_000_000_000; right_shift = 0;
        tick(3);
        rst_n = 1;
        tick();
        if (bsi_excpt || bsi_dev_cred != 96 || bsi_xbc_cred != 48)
            $fatal(1, "reset credits");
    endtask

    task automatic send(input logic [7:0] op, input logic [31:0] addr,
                        input logic [31:0] data = 0, input logic [5:0] dest = ID,
                        input logic st = 1, input logic et = 1, input logic [2:0] len = 0);
        bus_in = '0;
        bus_in.ST = st; bus_in.ET = et; bus_in.len = len;
        bus_in.opcode = op; bus_in.addr = addr; bus_in.node_id = dest;
        bus_in.bc = (dest == 63);
        bus_in.data[31:0] = data;
        tick();
        bus_in = '0;
    endtask

    task automatic probe();
        reset_node();
        send(1, 'h28, 'hca_fe_ba_be);
        tick(30);
        send(0, 'h28);
        tick(30);
        dev_ack = 1;
        send('h21, 'h1234, 'h87654321);
        tick(30);
        send('h20, 'h1234);
        tick(30);
        send(1, 'h28, 0, 10);
        tick(5);
        $display("PROBE reg_wr=%0d reg_rd=%0d mem_wr=%0d mem_rd=%0d responses=%0d bypass=%0d",
                 rw,rr,mw,mr,responses.size(),forwarded.size());
        if (forwarded.size() != 1 || forwarded[0].addr != 'h28) $fatal(1, "bypass control");
        if ($test$plusargs("baseline")) begin
            if (rr+rw+mr+mw+responses.size() != 0) $fatal(1, "reference behavior changed");
        end else begin
            if (rr != 1 || rw != 1 || mr != 1 || mw != 1 || responses.size() != 4)
                $fatal(1, "missing or repeated transaction");
            if (responses[1].data[31:0] !== 'hcafebabe || responses[3].data[31:0] !== 'h87654321)
                $fatal(1, "wrong readback");
        end
    endtask

    initial clk = 0;
    always #5 clk = !clk;
    initial begin
        probe();
        $finish;
    end
endmodule
