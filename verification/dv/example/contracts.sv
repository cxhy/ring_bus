`timescale 1ns/1ps
module contract_top;
    import ring_dv_pkg::*;
    import uvm_pkg::*;
    import ring_observer_pkg::*;
    `include "uvm_macros.svh"
    class mock_state extends ring_state;
        logic [1:0] pins;
        bit reset;
        int unsigned seq;
        virtual function bit in_reset(); return reset; endfunction
        virtual function int unsigned epoch(); return seq; endfunction
        virtual function logic [1:0] irq(); return pins; endfunction
    endclass

    class mock_memory extends ring_memory;
        ring_word m[ring_addr];
        int hits;
        bit fault;
        virtual task access(input bit wr, input ring_addr addr, inout ring_word data,
                            output ring_status status);
            hits++;
            #1ns;
            status = fault ? RB_BUS_ERROR : RB_OK;
            if (wr) m[addr] = data;
            else data = m[addr];
        endtask
    endclass

    class mock_cpu extends ring_cpu;
        mock_state signals;
        mock_memory memory;
        ring_addr base;
        ring_addr slot = 'h0800_0000;
        ring_addr addresses[$];
        ring_word values[$];
        ring_word m[ring_addr];
        bit in_use, freeze, drop, keep, badread;
        int count;
        function void rst();
            signals.pins = 0;
            signals.seq++;
            m.delete();
        endfunction
        virtual task access(input bit wr, input ring_addr addr, inout ring_word data,
                            output ring_status status);
            int unsigned n;
            ring_addr table_addr;
            int last;
            if (addr < base || in_use) $fatal(1, "access %h",addr);
            count++;
            in_use = 1;
            #1ns;
            in_use = 0;
            n = (addr-base)/slot;
            addresses.push_back(addr);
            values.push_back(data);
            status = RB_OK;
            if (wr) begin
                m[addr] = data;
                if (n == 0 && drop) status = RB_BUS_ERROR;
                if (n inside {1,2}) begin
                    if ((addr-base)%slot == 0) begin
                        if (drop) status = RB_BUS_ERROR;
                        m[addr+4] = freeze ? 1 : 2;
                        if (!freeze) begin
                            if (data == 3) begin
                                table_addr = {m[addr+'h30],m[addr+'h2c]};
                                last = m[addr+'h34]-1;
                                m[addr+'h38] = last;
                                m[addr+'h1c] = memory.m[table_addr+16*last+12];
                            end else begin
                                m[addr+'h38] = 0;
                                m[addr+'h1c] = m[addr+'h18];
                            end
                            m[addr+'h28] = 1;
                            m[addr+'h20] = 0;
                            m[addr+'h3c] = 0;
                            m[addr+'h40] = 0;
                            m[addr+'h44] = 0;
                            signals.pins[n-1] = 1;
                        end
                    end
                    if ((addr-base)%slot == 'h28 && !keep) begin
                        signals.pins[n-1] = 0;
                        m[addr] = 0;
                    end
                end
            end else begin
                data = m.exists(addr) ? m[addr] : 0;
                if (badread) data = 'x;
            end
        endtask
    endclass

    localparam ring_addr BASE = 64'h8_0000_0000, SRC = 64'h11_0010_0000, DESC = SRC+'h1000, DEST = SRC+'h2000;
    localparam ring_addr IN = BASE+'h0800_0000, OUT = BASE+'h1000_0000;
    ring_api api;
    mock_state signals = new;
    mock_memory memory = new;
    mock_cpu bus = new;
    ring_config cfg = new;
    ring_status rc, r2;
    ring_result r, other;
    ring_job j = '{SRC,62,'h1000,16}, o = '{DEST,3,0,4};
    ring_job jobs[] = '{j,o};
    ring_word w, words[] = '{1,2,3,4};
    int n, m, checks;
    task automatic check_api(input logic good);
       checks++;
       if (good !== 1) $fatal(1,"check = %0d rc = %s",checks,rc.name());
    endtask
    task automatic exercise_api();
        api = new(cfg);
        api.reg_read(3,0,w,rc);
        check_api(rc == RB_PASSIVE);
        api.ddr_write(SRC,1,rc);
        check_api(rc == RB_PASSIVE);
        api.irq_check(RB_IN,0,rc);
        check_api(rc == RB_PASSIVE);
        api.start(RB_IN,j,rc);
        check_api(rc == RB_PASSIVE);
        cfg.mode = UVM_ACTIVE; cfg.cpu = bus; cfg.signals = signals;
        cfg.targets = (64'd1<<62)|8; cfg.nodes = 63;
        cfg.m0_first = SRC; cfg.m1_first = SRC; cfg.m0_last = '1;cfg.m1_last = '1;
        bus.signals = signals; bus.memory = memory; bus.base = BASE; cfg.base = BASE; bus.rst();
        api = new(cfg);
        api.ddr_read(SRC,w,rc);
        check_api(rc == RB_INVALID);
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_INVALID);
        cfg.mem = memory; api = new(cfg);
        api.reg_write(62,5,77,rc);
        check_api(rc == RB_OK && bus.m[BASE+(64'd62<<27)+20] == 77);
        api.reg_read(62,5,w,rc);
        check_api(rc == RB_OK && w == 77);
        api.mem_write(62,'h1fffffc,words,rc);
        check_api(rc == RB_OK);
        words = new[4]; api.mem_read(62,'h1fffffc,words,rc);
        check_api(rc == RB_OK && words[3] == 4);
        n = bus.count; m = memory.hits;
        words[3] = 'x;
        api.mem_write(62,'h1000,words,rc);
        check_api(rc == RB_INVALID);
        api.mem_write(62,'h1fffffd,words,rc);
        check_api(rc == RB_INVALID);
        api.mem_read(62,0,words,rc);
        check_api(rc == RB_INVALID);
        api.reg_read(4,1,w,rc);
        check_api(rc == RB_INVALID);
        api.reg_write(2,0,32'b1,rc);
        check_api(rc == RB_INVALID);
        api.reg_read(62,'h1000,w,rc);
        check_api(rc == RB_INVALID);
        api.ddr_write(SRC-4,0,rc);
        check_api(rc == RB_INVALID);
        api.ddr_read(SRC+1,w,rc);
        check_api(rc == RB_INVALID);
        jobs[1].bytes = 8;
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_INVALID);
        jobs[1] = o; jobs[1].ddr = DESC;
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_INVALID);
        jobs[1] = o; jobs[0].ddr = 64'hffff_ffff_ffff_fffc;
        api.list_start(RB_OUT,DESC,jobs,rc);
        check_api(rc == RB_INVALID);
        jobs[0] = j;
        api.list_start(RB_OUT,DESC+4,jobs,rc);
        check_api(rc == RB_INVALID);
        api.dma_list(RB_IN,DESC,jobs,0,r,rc);
        check_api(rc == RB_INVALID && !r.complete);
        check_api(bus.count == n && memory.hits == m);
        api.ddr_write(64'hffff_ffff_ffff_fffc,7,rc);
        check_api(rc == RB_OK);
        api.ddr_read(64'hffff_ffff_ffff_fffc,w,rc);
        check_api(rc == RB_OK&&w == 7);
        bus.badread = 1; api.reg_read(62,5,w,rc);
        check_api(rc == RB_BUS_ERROR&&$isunknown(w)); bus.badread = 0;
        fork
            api.dma_in(j,1,r,rc);
            api.dma_out(o,1,other,r2);
        join
        check_api(rc == RB_OK && r2 == RB_OK && r.complete && other.complete && signals.pins == 3);
        check_api(bus.m[IN+'h0c] == 17 && bus.m[OUT+'h08] == DEST[31:0]);
        api.start(RB_IN,j,rc);
        check_api(rc == RB_BUSY);
        api.snapshot(RB_OUT,r,rc);
        check_api(rc == RB_OK && r.complete && r.progress == 4);
        api.irq_clear(RB_OUT,rc);
        check_api(rc == RB_OK);
        api.irq_clear(RB_IN,rc);
        check_api(rc == RB_OK);
        api.list_start(RB_OUT,DESC,jobs,rc);
        check_api(rc == RB_OK);
        check_api(memory.m[DESC+4] == 17 && memory.m[DESC+8] == ((62<<25)|'h1000) && memory.m[DESC+28] == 4);
        api.ddr_write(DESC,0,rc);
        check_api(rc == RB_BUSY);
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_BUSY);
        api.irq_clear(RB_OUT,rc);
        check_api(rc == RB_BLOCKED);
        api.wait_done(RB_OUT,1,r,rc);
        check_api(rc == RB_OK && r.index == 1 && r.progress == 4);
        api.irq_clear(RB_OUT,rc);
        check_api(rc == RB_OK);
        memory.fault = 1; api.list_start(RB_OUT,DESC,jobs,rc);
        check_api(rc == RB_BUS_ERROR); memory.fault = 0;
        api.dma_list(RB_OUT,DESC,jobs,1,r,rc);
        check_api(rc == RB_OK && r.complete);
        api.irq_clear(RB_OUT,rc);
        check_api(rc == RB_OK);
        bus.freeze = 1; api.dma_in(j,2,r,rc);
        check_api(rc == RB_TIMEOUT && !r.complete);
        api.snapshot(RB_IN,r,rc);
        check_api(rc == RB_BUSY && r.status == 1);
        api.start(RB_IN,j,rc);
        check_api(rc == RB_BUSY);
        bus.freeze = 0; bus.m[IN+4] = 4; bus.m[IN+'h20] = 7;bus.m[IN+'h28] = 1;bus.m[IN+'h1c] = 0;
        bus.m[IN+'h3c] = j.ddr[31:0];bus.m[IN+'h40] = j.ddr[63:32]; bus.m[IN+'h44] = j.first;signals.pins[0] = 1;
        api.wait_done(RB_IN,2,r,rc);
        check_api(rc == RB_DMA_ERROR && r.error_ddr == SRC && r.code == 7);
        bus.keep = 1; api.irq_clear(RB_IN,rc);
        check_api(rc == RB_BUS_ERROR); bus.keep = 0;
        api.start(RB_IN,j,rc);
        check_api(rc == RB_BLOCKED);
        bus.rst(); bus.drop = 1; api.start(RB_IN,j,rc);
        check_api(rc == RB_BUS_ERROR); bus.drop = 0;
        api.start(RB_IN,j,rc);
        check_api(rc == RB_BLOCKED);
        api.wait_done(RB_IN,2,r,rc);
        check_api(rc == RB_BLOCKED);
        bus.rst(); api.wait_done(RB_IN,2,r,rc);
        check_api(rc == RB_RESET);
        signals.reset = 1; api.reg_read(3,0,w,rc);
        check_api(rc == RB_RESET); signals.reset = 0;
        fork
            api.start(RB_IN,j,rc);
            begin #1.5ns; api.start(RB_IN,j,r2); end
            begin #2.5ns; bus.rst(); end
        join
        check_api(rc == RB_RESET && r2 == RB_BUSY);
        api.start(RB_IN,j,rc);
        check_api(rc == RB_OK);
        signals.pins[0] = 'x;
        api.wait_done(RB_IN,1,r,rc);
        check_api(rc == RB_BUS_ERROR);
        signals.pins[0] = 1;
        bus.m[IN+'h1c] = 12;
        api.wait_done(RB_IN,1,r,rc);
        check_api(rc == RB_BUS_ERROR);
        bus.m[IN+'h1c] = 16;
        api.wait_done(RB_IN,1,r,rc);
        check_api(rc == RB_OK);
        api.irq_clear(RB_IN,rc);
        check_api(rc == RB_OK);
        api.list_start(RB_OUT,64'hffff_ffff_ffff_fff0,jobs,rc);
        check_api(rc == RB_INVALID);
        api.dma_list(RB_IN,64'hffff_ffff_ffff_ffe0,jobs,1,r,rc);
        check_api(rc == RB_OK);
        api.irq_clear(RB_IN,rc);
        check_api(rc == RB_OK);
        m = memory.hits; n = bus.count;
        jobs = new[65536];
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_INVALID && memory.hits == m && bus.count == n);
        jobs = new[65535];
        foreach(jobs[i]) jobs[i] = j;
        jobs[65534].bytes = 3;
        api.list_start(RB_IN,DESC,jobs,rc);
        check_api(rc == RB_INVALID && memory.hits == m && bus.count == n);
        jobs[65534] = j;
        api.dma_list(RB_IN,DESC,jobs,1,r,rc);
        check_api(rc == RB_OK && r.index == 65534 && memory.hits == m+4*65535);
        api.irq_clear(RB_IN,rc);
        check_api(rc == RB_OK);
        $display("API PASS %0d checks",checks);
    endtask

    task automatic exercise_capacity();
        localparam ring_addr B = BASE+'h1000, SELECT7 = B+'h1c, DYNAMIC7 = B+'hf0000;
        ring_job last = '{SRC,7,'hfffff,4};
        ring_job over = '{DEST,7,'hfffff,8};
        ring_job pair[] = '{last,over};
        ring_word two[] = new[2], a[] = '{33}, b[] = '{44};
        int start_checks = checks;
        cfg = new;
        bus = new;
        memory = new;
        bus.base = B; bus.slot = 'h20000;
        bus.signals = signals; bus.memory = memory; bus.rst();
        cfg.mode = UVM_ACTIVE; cfg.cpu = bus; cfg.signals = signals; cfg.mem = memory;
        cfg.m0_first = B+'h800000; cfg.m1_first = SRC; cfg.m0_last = '1; cfg.m1_last = '1;
        cfg.base = B; cfg.nodes = 8; cfg.targets = 'h90;
        cfg.window_bytes = 'h800000;
        check_api(!cfg.valid());
        cfg.capacity_bytes[4] = 'h20000;
        check_api(!cfg.valid());
        cfg.capacity_bytes[7] = 'h400000;
        check_api(cfg.valid());
        cfg.m0_first -= 4;
        check_api(!cfg.valid());
        cfg.m0_first += 4;
        cfg.window_bytes = 'h100000;
        check_api(!cfg.valid());
        cfg.window_bytes = 'h800000;
        cfg.capacity_bytes[5] = 'h18000;
        check_api(!cfg.valid());
        cfg.capacity_bytes[5] = 0;
        check_api(ring_config::valid_base(64'hffff_ffff_ff80_0000,cfg.window_bytes) &&
                  !ring_config::valid_base(64'hffff_ffff_ff80_1000,cfg.window_bytes));
        api = new(cfg);
        api.reg_read(3,0,w,rc);
        check_api(rc == RB_INVALID);
        api.mem_read(4,'h7fff,two,rc);
        check_api(rc == RB_INVALID && $isunknown(two[0]));
        api.mem_write(7,'h100000,a,rc);
        check_api(rc == RB_INVALID);
        api.start(RB_IN,over,rc);
        check_api(rc == RB_INVALID);
        api.list_start(RB_OUT,DESC,pair,rc);
        check_api(rc == RB_INVALID && !bus.count && !memory.hits);

        api.mem_write(4,'h7fff,a,rc);
        check_api(rc == RB_OK && bus.count == 1 && bus.m[B+'h9fffc] == 33);
        two = '{11,22};
        api.mem_write(7,'h3fff,two,rc);
        check_api(rc == RB_OK && bus.count == 4 && bus.m[DYNAMIC7-4] == 11 &&
                  bus.m[SELECT7] == 1 && bus.m[DYNAMIC7] == 22);
        n = bus.count;
        fork
            api.mem_write(7,'h8000,a,rc);
            begin #0.5ns; api.mem_write(7,'hc000,b,r2); end
        join
        check_api(rc == RB_OK && r2 == RB_OK && bus.count == n+4 &&
                  bus.addresses[n] == SELECT7 && bus.values[n] == 2 &&
                  bus.addresses[n+1] == DYNAMIC7 && bus.values[n+1] == 33 &&
                  bus.addresses[n+2] == SELECT7 && bus.values[n+2] == 3 &&
                  bus.addresses[n+3] == DYNAMIC7 && bus.values[n+3] == 44);
        bus.m[DYNAMIC7+'hfffc] = 55;
        api.mem_read(7,last.first,a,rc);
        check_api(rc == RB_OK && a[0] == 55 && bus.m[SELECT7] == 63);
        bus.drop = 1;
        n = bus.count;
        api.mem_read(7,'h4000,a,rc);
        check_api(rc == RB_BUS_ERROR && bus.count == n+1 && $isunknown(a[0]));
        bus.drop = 0;
        fork
            api.mem_write(7,'h4000,b,rc);
            begin #0.5ns; bus.rst(); end
        join
        check_api(rc == RB_RESET && bus.count == n+2);

        bus.m[SELECT7] = 47;
        api.dma_in(last,1,r,rc);
        check_api(rc == RB_OK && r.complete && bus.m[SELECT7] == 47 &&
                  bus.m[B+'h20010] == 7 && bus.m[B+'h20014] == last.first);
        api.irq_clear(RB_IN,rc);
        check_api(rc == RB_OK);
        pair[1] = '{DEST,4,'h7fff,4};
        api.dma_list(RB_OUT,DESC,pair,1,r,rc);
        check_api(rc == RB_OK && r.complete && bus.m[B+'h40000] == 3 &&
                  memory.m[DESC+8] == ((7<<25)|'hfffff) && bus.m[SELECT7] == 47);
        api.irq_clear(RB_OUT,rc);
        check_api(rc == RB_OK);

        cfg.window_bytes = 'h200000;
        bus.slot = 'h8000;
        cfg.capacity_bytes[7] = 'h8000000;
        api = new(cfg);
        api.mem_write(7,'h1ffffff,b,rc);
        check_api(rc == RB_OK && bus.m[SELECT7] == 8191 && bus.m[B+'h3fffc] == 44);
        over.first = 'h1ffffff;
        over.bytes = 'hffff_fffc;
        n = bus.count;
        api.start(RB_OUT,over,rc);
        check_api(rc == RB_INVALID && bus.count == n);
        $display("CAPACITY PASS %0d checks",checks-start_checks);
    endtask

    class custom_traffic extends uvm_test;
        `uvm_component_utils(custom_traffic)
        uvm_analysis_port #(ring_event) ap;
        ring_scoreboard sb;
        function new(string name,uvm_component parent);
            super.new(name,parent);
            ap = new("ap",this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sb = ring_scoreboard::type_id::create("sb",this);
        endfunction
        function void connect_phase(uvm_phase phase);
            ap.connect(sb.actual);
        endfunction
        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            exercise_api();
            exercise_capacity();
            sb.predict(DDR_W,0,'h75,0,1);
            sb.predict(DDR_B);
            sb.cancel_on_reset(DDR_B,1);
            ap.write('{DDR_W,0,'h75,0,1,0});
            ap.write('{RESET,0,0,0,0,0});
            sb.check_empty();
            if (sb.matched[DDR_W] != 1 || sb.canceled[DDR_B] != 1)
               `uvm_fatal("CUSTOM","TLM count")
            `uvm_info("CUSTOM","PASS TLM without pins or monitor",UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
    initial run_test("custom_traffic");
endmodule
