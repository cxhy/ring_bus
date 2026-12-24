class soc_state extends ring_state;
    virtual rb_io io;
    int unsigned stamp;

    function new(virtual rb_io io);
        this.io = io;
    endfunction

    virtual function bit in_reset();
        return io.rst_n !== 1;
    endfunction
    virtual function int unsigned epoch();
        return stamp;
    endfunction
    virtual function logic [1:0] irq();
        return io.irq;
    endfunction
    task track();
        forever begin
            @(negedge io.rst_n);
            stamp++;
        end
    endtask
endclass

class soc_memory extends ring_memory;
    virtual rb_io io;
    int unsigned reads, writes;

    function new(virtual rb_io io);
        this.io = io;
    endfunction

    virtual task access(input bit wr, input ring_addr addr,
                        inout ring_word data, output ring_status status);
        status = RB_OK;
        if (wr) begin
            io.ddr[addr] = data;
            writes++;
        end else if (io.ddr.exists(addr)) begin
            data = io.ddr[addr];
            reads++;
        end else status = RB_BUS_ERROR;
    endtask
endclass

class soc_cpu extends ring_cpu;
    virtual rb_io io;
    ring_addr base;
    ring_state signals;
    int unsigned transfers;
    int unsigned seed = 1;
    local semaphore bus = new(1);
`ifdef RB_SVT
    ring_vip_pkg::ring_env vip;
`endif

    function new(virtual rb_io io, ring_addr base, ring_state signals);
        this.signals = signals;
        this.io = io;
        this.base = base;
        void'($value$plusargs("ntb_random_seed=%d",seed));
    endfunction

    virtual task access(input bit wr, input ring_addr addr,
                        inout ring_word data, output ring_status status);
        ring_word words[] = '{data};
        bit [3:0] masks[] = '{4'hf};
        logic [1:0] reply[] = new[1];
        logic [1:0] resp;
        ring_addr offset = addr - base;
        int unsigned generation = signals.epoch();
        status = RB_INVALID;
        if (addr < base || offset[63:33] != 0 || offset[1:0] != 0) return;
        bus.get();
        if (io.rst_n !== 1 || generation != signals.epoch()) begin
            status = RB_RESET;
            bus.put();
            return;
        end
        transfers++;
        if ($test$plusargs("TRACE_CPU"))
            $display("HOST_CPU %0d %b %016h",transfers,wr,addr);
`ifdef RB_SVT
        begin
            ring_vip_pkg::cpu_burst transaction = new("bridge_access");
            transaction.address = offset[32:0];
            transaction.writing = wr;
            transaction.words = words;
            transaction.strobes = masks;
            transaction.start(vip.axi.master[0].sequencer);
            resp = transaction.responses[0];
            words = transaction.words;
        end
`else
        fork
            begin
                fork
                    begin
                        process caller = process::self();
                        caller.srandom(seed + transfers);
                        if (wr) io.cpu_write(offset[32:0], 1, 5, words, masks, resp);
                        else begin
                            io.cpu_read(offset[32:0], 1, 5, words, reply);
                            resp = reply[0];
                        end
                    end
                    @(negedge io.rst_n);
                join_any
                disable fork;
            end
        join
        if (!io.rst_n) begin
            io.s_axi_awvalid = 0;
            io.s_axi_wvalid = 0;
            io.s_axi_arvalid = 0;
            io.s_axi_bready = 0;
            io.s_axi_rready = 0;
        end
`endif
        if (!wr) data = words[0];
        if (io.rst_n !== 1 || generation != signals.epoch()) status = RB_RESET;
        else status = resp === 2'b00 ? RB_OK : RB_BUS_ERROR;
        bus.put();
    endtask
endclass

class soc_driver extends uvm_driver #(ring_bus_item);
    `uvm_component_utils(soc_driver)
    soc_cpu port;
    int unsigned requests, discarded;
    uvm_analysis_port #(ring_bus_item) completed;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        completed = new("completed",this);
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            seq_item_port.get_next_item(req);
            if (req.canceled()) begin
                req.status = RB_RESET;
                discarded++;
            end else port.access(req.wr, req.addr, req.data, req.status);
            if (req.status == RB_OK && !$isunknown(req.data)) completed.write(req);
            requests++;
            seq_item_port.item_done();
        end
    endtask
endclass
