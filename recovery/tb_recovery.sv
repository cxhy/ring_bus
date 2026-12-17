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
    logic allow_mem_write, deny_word_one;
    assign vld_mem_wr_addr = allow_mem_write && !(deny_word_one && mem_addr == 1);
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
    logic [31:0] ram [logic [24:0]];
    assign bmi_rd_data_node = regs[bmi_addr_node];
    assign mem_rd_data = ram[{mem_sel,mem_addr}];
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
                    if (dev_rsp == 0) ram[{mem_sel,mem_addr}] = mem_wr_data;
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
        vld_mem_addr = 1; allow_mem_write = 1; deny_word_one = 0;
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

    task automatic response(input logic vc, input logic [2:0] status,
                            input logic [31:0] data = 0);
        cbc_ring_intf_s f;
        while (responses.size()==0) tick();
        f = responses.pop_front();
        if (!f.ST || !f.ET || f.len != 0 || f.bc || f.opcode[5] != vc ||
            f.opcode[4] || f.opcode[2:0] != status || f.data !== 256'(data))
            $fatal(1, "bad response op=%h data=%h expected VC=%b status=%h data=%h",
                   f.opcode,f.data,vc,status,data);
    endtask

    task automatic quiet();
        tick(20);
        if (responses.size() != 0 || emitted.size() != 0 || bsi_excpt)
            $fatal(1, "unexpected response, BSI packet or exception");
    endtask

    task automatic routing();
        reset_node();
        send(1, 'hfff, 'habcdef01);
        response(0,2);
        send(2, 'hfff);
        response(0,2,'habcdef01);
        send(1, 'hfff, 'h1111, 12);
        send('h81, 'hfff, 'h1111);
        disable_to_biu = 1;
        send(1, 'hfff, 'h1111);
        disable_to_biu = 0;
        bc_en = 0;
        send(1, 'hfff, 'h1111, 63);
        bc_en = 1;
        tick(20);
        if (forwarded.size()!=3 || rw!=1 || rr!=1 || regs['hfff]!='habcdef01)
            $fatal(1, "wrong target side effect");
        send(1, 'hfff, 'h55556666, 63);
        quiet();
        if (forwarded.size()!=4 || rw!=2 || regs['hfff]!='h55556666)
            $fatal(1, "broadcast delivery");
        vld_reg_wr_addr = 0; vld_reg_addr = 0;
        allow_mem_write = 0; vld_mem_addr = 0;
        send(1, 12); response(0,3);
        send(0, 12); response(0,3);
        send('h21, 'h1000); response(1,3);
        send('h20, 'h1000); response(1,3);
        vld_reg_wr_addr = 1; vld_reg_addr = 1;
        send('h41, 12); response(0,4);
        send('h07, 12); response(0,4);
        quiet();
        if (rr!=1 || rw!=2 || mr+mw!=0) $fatal(1, "illegal access");
        $display("PASS routing, broadcast, ECC read opcode, invalid requests");
    endtask

    task automatic memory_access();
        reset_node();
        send(1, 'h1ffffff, 'hdeadc0de);
        while (!bmi_wr) tick();
        repeat (7) begin
            if (!bmi_wr || {mem_sel,mem_addr}!='h1ffffff || mem_wr_data!='hdeadc0de ||
                responses.size()!=0) $fatal(1, "unstable write while stalled");
            tick();
        end
        dev_ack = 1; tick(); dev_ack = 0;
        response(0,2);
        send('h22, 'h1ffffff);
        while (!bmi_rd) tick();
        tick(3);
        if (!bmi_rd || {mem_sel,mem_addr}!='h1ffffff) $fatal(1, "read stalled");
        dev_ack = 1;
        response(1,2,'hdeadc0de);
        dev_rsp = 2;
        send('h21, 'h1000, 'h123); response(1,1);
        send(0, 'h1000); response(0,1);
        quiet();
        if (mr!=2 || mw!=2 || maddr[2]!='h1000 || maddr[3]!='h1000)
            $fatal(1, "device handshake count or address");
        dev_ack = 0;
        send(0, 'h1000);
        while (!bmi_rd) tick();
        reset_node();
        dev_ack = 1;
        quiet();
        if (mr+mw!=0 || bmi_rd || bmi_wr) $fatal(1, "reset replay");
        $display("PASS delayed ack, memory errors, reset cancellation");
    endtask

    task automatic dma_write();
        reset_node();
        dev_ack = 1;
        for (int n=2; n<=8; n++) begin
            for (int i=0;i<n;i++) begin
                send('h21,'h2000,'h10000*n+i,ID,i==0,i==n-1,3'(n-1));
                if (mw!=0) $fatal(1, "partial DMA write");
            end
            response(1,2);
            if (mw!=n) $fatal(1, "wrong burst count %0d vs %0d",mw,n);
            for (int i=0;i<n;i++) begin
                if (maddr[i] != 25'('h2000+i) || ram[25'('h2000+i)] != 'h10000*n+i)
                    $fatal(1, "bad DMA data/address %0d",i);
                send('h20,'h2000+i);
                response(1,2,'h10000*n+i);
            end
            quiet();
            reset_node(); dev_ack = 1;
        end
        // ET arrives one beat early. No partial writes may escape.
        send('h21,'h2000,1,ID,1,0,2);
        send('h21,'h2000,2,ID,0,1,2);
        response(1,4);
        tick(20);
        if (mw!=0 || bmi_wr) $fatal(1, "truncated write committed");
        $display("PASS VC1 DMA bursts 2..8, readback, early ET");
    endtask

    task automatic contention();
        reset_node();
        send('h21,'h2000,42);
        while (!bmi_wr) tick();
        for (int i=0;i<6;i++) begin
            send('h21,'h2010+i, 'h100+i);
            send(1, 'h100+i, 'h200+i);
        end
        dev_ack = 1;
        for (int i=0;i<40;i++) send(1, 32'(i), 'hfff, 9);
        if (responses.size()!=0 || forwarded.size()!=40) $fatal(1, "bypass arbitration");
        response(1,2);
        repeat (6) response(0,2);
        repeat (6) response(1,2);
        quiet();
        if (mw!=7 || rw!=6) $fatal(1, "lost or duplicate request");
        for (int i=0;i<6;i++) begin
            if (writes[i]!=12'('h100+i) || regs['h100+i]!='h200+i ||
                maddr[i+1]!=25'('h2010+i) || ram[25'('h2010+i)]!='h100+i)
                $fatal(1, "queue corruption");
        end
        $display("PASS concurrent VC queues under bypass and response stalls");
    endtask
    task automatic bsi_packets();
        logic [183:0] raw;
        logic [191:0] padded;
        cbc_ring_intf_s f;
        raw = 184'hfedcba98765432_ff_123456789abcde_ff_11223344556677;
        padded = {8'b0,raw[183:128],8'b0,raw[119:64],8'b0,raw[55:0]};
        reset_node();
        for (int n=1;n<=3;n++) begin
            bsi_wr_full_word = 2'(n); bsi_fifo_index = 5; bsi_wr_data = raw;
            bsi_wr = 1; tick(); bsi_wr = 0; bsi_wr_data = '1;
            tick(2);
            repeat (4) send(0, 0, 0, 12);
            tick(12);
            if (emitted.size()!=1+2*n) $fatal(1,"BSI beat count n=%0d got %0d",n,emitted.size());
            for (int i=0;i<=2*n;i++) begin
                f = emitted.pop_front();
                if (f.ST != (i==0) || f.ET != (i==2*n) || f.len!=3'(2*n-1) ||
                    f.opcode!=0 || f.bc) $fatal(1,"BSI framing");
                if (i==0) begin
                    if (f.addr!={3'b0,3'(2*n-1),22'b0,3'd5,1'b0}) $fatal(1,"BSI header");
                end else if (f.data!==256'(padded[(i-1)*32 +: 32]))
                    $fatal(1,"BSI payload n=%0d beat=%0d",n,i);
            end
        end
        quiet();
        if (bsi_dev_cred!=81 || bsi_xbc_cred!=33 || forwarded.size()!=12)
            $fatal(1,"credit accounting or bypass");
        $display("PASS BSI 1/2/3 lanes, payload integrity across preemption");
    endtask

    task automatic time_sync();
        reset_node();
        i_biu_delay = 1;
        send(3,0,'h12340000,ID,1,0);
        send(3,0,1,ID,0,1);
        if (ts_sns!==64'h1_12440000 || ts_ns!==64'h1_1244) $fatal(1,"time load");
        i_inc_value = 'h10000;
        tick(3);
        if (ts_ns!==64'h1_1247) $fatal(1,"time increment");
        i_ns_top = 'h11248;
        tick();
        if (ts_ns!==0) $fatal(1,"time rollover");
        quiet();
        if (rr+rw+mr+mw!=0) $fatal(1,"time packet side effect");
        $display("PASS timestamp load, compensation, increment and rollover");
    endtask

    task automatic bad_bursts();
        reset_node();
        dev_ack = 1;
        send(1,'h1000,1,ID,1,0,1);
        tick(20);
        if (mw!=0 || bmi_wr) $fatal(1, "incomplete VC0 header caused %0d writes",mw);
        response(0,4);
        send('h21,'h1fff,1,ID,1,0,1);
        send('h21,'h1fff,2,ID,0,1,1);
        response(1,3);
        send('h21,'h2000,1,ID,1,0,1);
        send('h21,'h2001,2,ID,0,1,1);
        response(1,4);
        send('h21,'h2000,1,ID,1,0,1);
        send('h21,'h2000,2,ID,0,0,1);
        response(1,4);
        if (mw!=0) $fatal(1,"bad DMA burst committed");
        $display("PASS malformed, cross-page, changed address and missing ET");
    endtask

    task automatic saturation();
        reset_node();
        send('h20,'h2000);
        while (!bmi_rd) tick();
        for (int i=0;i<9;i++) send(1,'h80+i,i+1);
        tick(2);
        if (!bsi_excpt) $fatal(1, "missing overflow report");
        dev_ack = 1;
        tick(100);
        if (rw!=8 || responses.size()!=9 || !bsi_excpt) $fatal(1, "overflow corrupts count");
        for (int i=0;i<8;i++)
            if (writes[i]!=12'('h80+i) || regs['h80+i]!=i+1) $fatal(1, "overflow overwrote head");
        reset_node();
        bsi_wr_full_word = 3;
        repeat (6) begin
            bsi_wr = 1; tick(); bsi_wr = 0; tick(10);
        end
        if (bsi_xbc_cred!=6 || bsi_cred || emitted.size()!=42 || bsi_excpt)
            $fatal(1, "long packet credit reservation");
        bsi_wr_full_word = 1;
        repeat (2) begin
            bsi_wr = 1; tick(); bsi_wr = 0; tick(5);
        end
        if (bsi_cred || bsi_xbc_cred!=0 || bsi_dev_cred!=48 || emitted.size()!=48 || bsi_excpt)
            $fatal(1,"BSI credit exhaustion");
        bsi_wr = 1; tick(8); bsi_wr = 0;
        if (emitted.size()!=48 || bsi_xbc_cred!=0) $fatal(1,"BSI credit underflow");
        $display("PASS full queue protection and BSI credit exhaustion");
    endtask

    task automatic isolation();
        reset_node();
        bsi_wr_full_word = 1;
        bsi_wr_data = 'h2222;
        bsi_wr = 1; tick(); bsi_wr = 0;
        tick();  // header granted
        disable_to_biu = 1;
        tick(5);
        if (bsi_cred || emitted.size()!=1 || forwarded.size()!=0 || bus_out!='0)
            $fatal(1,"BSI leaked during isolation");
        disable_to_biu = 0;
        tick(4);
        if (emitted.size()!=3 || emitted[1].data[31:0]!='h2222 || !emitted[2].ET)
            $fatal(1,"BSI did not resume at pending beat");
        disable_to_biu = 1;
        tick();
        if (bsi_cred) $fatal(1,"BSI ready during isolation");
        reset_node();
        // A BSI middle beat can carry all-zero data. Its repeated len is nonzero.
        send(0,0,0,9,0,0,5);
        send(0,0,'hf00d,9,0,0,5);
        if (forwarded.size()!=2 || forwarded[1].data[31:0]!='hf00d)
            $fatal(1,"dropped BSI middle beat");
        $display("PASS BSI isolation, resume and transit of zero-valued beats");
    endtask

    task automatic dma_faults();
        reset_node();
        send('h21,'h3000,1,ID,1,0,2);
        send('h21,'h3000,2,ID,0,0,2);
        send('h21,'h3000,3,ID,0,1,2);
        while (!bmi_wr) tick();
        dev_ack = 1; tick(); dev_ack = 0;
        repeat (4) begin
            if (!bmi_wr || mem_addr!=1 || mem_sel!=3 || mem_wr_data!=2)
                $fatal(1, "DMA changed stalled beat");
            tick();
        end
        dev_rsp = 1; dev_ack = 1;
        response(1,1);
        quiet();
        if (mw!=2 || ram[25'h3000]!=1) $fatal(1,"DMA failed to stop on error");
        reset_node();
        send('h21,'h2000,1,ID,1,0,1);
        tick(1);
        send('h21,'h2000,2,ID,0,1,1);
        dev_ack = 1;
        tick(20);
        if (mw!=0 || !bsi_excpt) $fatal(1,"gap in DMA silently accepted");
        send('h21,'h2000,3);
        response(1,2);
        if (mw!=1 || ram[25'h2000]!=3) $fatal(1,"failed to recover after gap");
        $display("PASS DMA stall, device fault, fragment cancellation and restart");
    endtask

    task automatic access_checks();
        reset_node();
        dev_ack = 1;
        deny_word_one = 1;
        send('h21,'h4000,1,ID,1,0,2);
        send('h21,'h4000,2,ID,0,0,2);
        send('h21,'h4000,3,ID,0,1,2);
        response(1,3);
        if (mw!=0) $fatal(1, "preflight failed to reject invalid second word");
        deny_word_one = 0;
        vld_reg_addr = 0;
        send(1, 'h001, 123); response(0,2);
        send(0, 'h001); response(0,3);
        vld_reg_wr_addr = 0; vld_reg_addr = 1;
        send(1, 'h001, 456); response(0,3);
        send(0, 'h001); response(0,2,123);
        vld_mem_addr = 0;
        send(1, 'h4001, 123); response(0,2);
        send(1, 'h5001, 456); response(0,2);
        send(0, 'h4001); response(0,3);
        vld_mem_addr = 1; allow_mem_write = 0;
        send(1, 'h4001, 0); response(0,3);
        send(0, 'h4001); response(0,2,123);
        send(0, 'h5001); response(0,2,456);
        quiet();
        if (mw!=2 || mr!=2 || rw!=1 || rr!=1) $fatal(1,"permission side effects");
        $display("PASS distinct register and memory permissions, page selects, DMA preflight");
    endtask

    task automatic full_replace();
        reset_node();
        send('h20,'h2000);
        while (!bmi_rd) tick();
        for (int i=0;i<8;i++) send(1,'h90+i,'h900+i);
        dev_ack = 1;
        tick(2); // device completion then response grant, executor returns to IDLE
        send(1,'h98,'h908);
        tick(60);
        if (rw!=9 || responses.size()!=10 || bsi_excpt) $fatal(1,"full pop/push lost a write");
        for (int i=0;i<9;i++)
            if (writes[i]!=12'('h90+i) || regs['h90+i]!='h900+i)
                $fatal(1,"full pop/push changed order or data");
        $display("PASS full queue simultaneous removal and replacement");
    endtask

    task automatic broadcast_device();
        reset_node();
        send(1,'h1234567,'hbeef,63);
        while (!bmi_wr) tick();
        repeat (3) begin
            if (!bmi_bc || !bmi_wr || o_bmi_req_out !==
                {8'h1,6'd63,3'd0,1'b1,30'h1234567,32'hbeef})
                $fatal(1,"broadcast request observation");
            tick();
        end
        dev_ack = 1;
        quiet();
        if (bmi_bc || mw!=1 || forwarded.size()!=1 || ram[25'h1234567]!='hbeef)
            $fatal(1,"broadcast delivery to device");
        $display("PASS broadcast device handshake and packed request monitor");
    endtask

    initial clk = 0;
    always #5 clk = !clk;
    initial begin
        string trace_path;
        if ($value$plusargs("vcd=%s", trace_path)) begin
            $dumpfile(trace_path);
            $dumpvars(1, tb_recovery);
        end
        probe();
        if (!$test$plusargs("baseline")) begin
            routing();
            memory_access();
            dma_write();
            contention();
            bsi_packets();
            time_sync();
            saturation();
            bad_bursts();
            dma_faults();
            isolation();
            access_checks();
            full_replace();
            broadcast_device();
            $display("PASS reconstruction suite");
        end
        $finish;
    end
endmodule
