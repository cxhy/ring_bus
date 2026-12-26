class ring_api extends uvm_object;
    typedef enum bit [1:0] {FREE, RUNNING, SAMPLED, UNCERTAIN} phase_t;
    local ring_config cfg;
    local semaphore cpu_lock, memory_lock, owner[2];
    local phase_t state[2];
    local int unsigned generation[2];
    local ring_addr table_base[2];
    local ring_job submitted[2][];
    local bit listed[2];

    function new(ring_config cfg);
        super.new("ring_api");
        this.cfg = cfg;
        cpu_lock = new(1);
        memory_lock = new(1);
        foreach (owner[d]) owner[d] = new(1);
    endfunction

    local function ring_status begin_call(output int unsigned tag);
        if (cfg == null) return RB_INVALID;
        if (cfg.mode != UVM_ACTIVE) return RB_PASSIVE;
        if (!cfg.valid()) return RB_INVALID;
        tag = cfg.signals.epoch();
        return cfg.signals.in_reset() ? RB_RESET : RB_OK;
    endfunction

    local function bit reset_since(int unsigned tag);
        return cfg.signals.in_reset() || cfg.signals.epoch() != tag;
    endfunction

    local function bit target_ok(int unsigned node, first, count);
        int unsigned words;
        if (node < 3 || node >= cfg.nodes || !cfg.targets[node]) return 0;
        words = cfg.capacity_bytes == '0 ? (1<<25) : cfg.capacity_bytes[node]/4;
        return first < words && count > 0 && count <= words-first &&
               (first >= 4096 || count == 1);
    endfunction

    local function bit inside_window(ring_dir dir, ring_addr addr, int unsigned bytes);
        ring_addr lo = dir == RB_IN ? cfg.m0_first : cfg.m1_first;
        ring_addr hi = dir == RB_IN ? cfg.m0_last : cfg.m1_last;
        return addr[1:0] == 0 && bytes != 0 && bytes[1:0] == 0 &&
               addr >= lo && addr <= hi && bytes-1 <= hi-addr;
    endfunction

    local function bit overlaps(ring_addr base, int unsigned count, ring_addr addr, int unsigned bytes);
        return addr <= base+(16*count-1) && base <= addr+(bytes-1);
    endfunction

    local task transfer(input bit ddr, wr, input ring_addr addr, inout ring_word data,
                        input int unsigned tag, inout ring_status rc, input int unsigned node = 0);
        semaphore mutex = ddr ? memory_lock : cpu_lock;
        if (rc != RB_OK) return;
        mutex.get();
        if (reset_since(tag)) rc = RB_RESET;
        else if (ddr) cfg.mem.access(wr, addr, data, rc);
        else begin
            ring_addr slot = cfg.slot_bytes();
            ring_addr half_slot = slot / 2;
            ring_addr offset = addr;
            if (cfg.capacity_bytes[node] > slot && addr >= half_slot) begin
                ring_word page = addr / half_slot;
                cfg.cpu.access(1, cfg.base + 4*node, page, rc);
                if (reset_since(tag)) rc = RB_RESET;
                offset = half_slot + addr % half_slot;
            end
            if (rc == RB_OK) cfg.cpu.access(wr, cfg.base + node*slot + offset, data, rc);
        end
        if (reset_since(tag)) rc = RB_RESET;
        else if (rc == RB_OK && !wr && $isunknown(data)) rc = RB_BUS_ERROR;
        mutex.put();
    endtask

    local task node_access(input bit memory, wr, input int unsigned node, first,
                           inout ring_word data[], output ring_status rc);
        int unsigned tag;
        rc = begin_call(tag);
        if (!wr) foreach (data[i]) data[i] = 'x;
        if (rc != RB_OK) return;
        if (memory != (first >= 4096) || !target_ok(node,first,data.size())) begin
            rc = RB_INVALID;
            return;
        end
        if (wr) foreach (data[i])
            if ($isunknown(data[i])) begin rc = RB_INVALID; return; end
        foreach (data[i]) begin
            transfer(0,wr,4*(first+i),data[i],tag,rc,node);
            if (rc != RB_OK) begin
                if (!wr) data[i] = 'x;
                return;
            end
        end
    endtask

    task reg_write(input int unsigned node, first, input ring_word data, output ring_status rc);
        ring_word one[] = '{data};
        node_access(0,1,node,first,one,rc);
    endtask

    task reg_read(input int unsigned node, first, output ring_word data, output ring_status rc);
        ring_word one[] = new[1];
        node_access(0,0,node,first,one,rc);
        data = one[0];
    endtask

    task mem_write(input int unsigned node, first, input ring_word data[], output ring_status rc);
        node_access(1,1,node,first,data,rc);
    endtask

    task mem_read(input int unsigned node, first, inout ring_word data[], output ring_status rc);
        node_access(1,0,node,first,data,rc);
    endtask

    task ddr_write(input ring_addr addr, input ring_word data, output ring_status rc);
        int unsigned tag;
        rc = begin_call(tag);
        if (rc != RB_OK) return;
        if (cfg.mem == null || !inside_window(RB_IN,addr,4) || $isunknown(data)) rc = RB_INVALID;
        foreach (state[d])
            if (rc == RB_OK && state[d] != FREE && generation[d] == tag && listed[d] &&
                overlaps(table_base[d],submitted[d].size(),addr,4)) rc = RB_BUSY;
        transfer(1,1,addr,data,tag,rc);
    endtask

    task ddr_read(input ring_addr addr, output ring_word data, output ring_status rc);
        int unsigned tag;
        data = 'x;
        rc = begin_call(tag);
        if (rc != RB_OK) return;
        if (cfg.mem == null || !(inside_window(RB_IN,addr,4) || inside_window(RB_OUT,addr,4)))
            rc = RB_INVALID;
        transfer(1,0,addr,data,tag,rc);
        if (rc != RB_OK) data = 'x;
    endtask

    local task read_csr(input ring_dir dir, input int unsigned offset, output ring_word data,
                        input int unsigned tag, inout ring_status rc);
        transfer(0,0,offset,data,tag,rc,1+dir);
    endtask

    local task write_csr(input ring_dir dir, input int unsigned offset, input ring_word data,
                         input int unsigned tag, inout ring_status rc);
        transfer(0,1,offset,data,tag,rc,1+dir);
    endtask

    local function ring_status validate(ring_dir dir, bit list_mode, ring_addr desc,
                                        ring_job jobs[], int unsigned tag);
        int n = jobs.size();
        int peer = 1-dir;
        bit other = state[peer] != FREE && generation[peer] == tag;
        if (!(n inside {[1:65535]})) return RB_INVALID;
        if (list_mode && (cfg.mem == null || desc[3:0] != 0 ||
                          !inside_window(RB_IN,desc,16*n))) return RB_INVALID;
        foreach (jobs[i]) begin
            ring_job j = jobs[i];
            if (!target_ok(j.node,j.first,j.bytes/4) || !inside_window(dir,j.ddr,j.bytes))
                return RB_INVALID;
            if (list_mode && overlaps(desc,n,j.ddr,j.bytes)) return RB_INVALID;
            if (other && listed[peer] &&
                overlaps(table_base[peer],submitted[peer].size(),j.ddr,j.bytes)) return RB_BUSY;
        end
        if (other && list_mode) begin
            if (listed[peer] && overlaps(desc,n,table_base[peer],16*submitted[peer].size()))
                return RB_BUSY;
            for (int i=0; i<submitted[peer].size(); i++)
                if (overlaps(desc,n,submitted[peer][i].ddr,submitted[peer][i].bytes)) return RB_BUSY;
        end
        return RB_OK;
    endfunction

    local task submit(input ring_dir dir, input bit list_mode, input ring_addr desc,
                      input ring_job jobs[], input int unsigned tag, output ring_status rc);
        ring_word status, pending;
        if (state[dir] == UNCERTAIN) begin rc = RB_BLOCKED; return; end
        if (state[dir] != FREE) begin rc = RB_BUSY; return; end
        rc = validate(dir,list_mode,desc,jobs,tag);
        if (rc != RB_OK) return;
        listed[dir] = list_mode;
        table_base[dir] = desc;
        submitted[dir] = jobs;
        state[dir] = RUNNING;
        read_csr(dir,'h04,status,tag,rc);
        read_csr(dir,'h28,pending,tag,rc);
        if (rc == RB_OK && (!(status inside {0,1,2,4}) || pending > 1)) rc = RB_BUS_ERROR;
        if (rc == RB_OK && (status[0] || pending != 0)) rc = RB_BUSY;
        if (rc == RB_OK && list_mode) foreach (jobs[i]) begin
            ring_word words[4] = '{jobs[i].ddr[31:0], jobs[i].ddr[63:32],
                                  {1'b0,jobs[i].node[5:0],jobs[i].first[24:0]}, jobs[i].bytes};
            foreach (words[k]) transfer(1,1,desc+16*i+4*k,words[k],tag,rc);
            if (rc != RB_OK) break;
        end
        if (rc != RB_OK) begin state[dir] = FREE; return; end

        // A failed write response cannot prove that the write had no effect.
        state[dir] = UNCERTAIN;
        write_csr(dir,'h24,1,tag,rc);
        if (list_mode) begin
            write_csr(dir,'h2c,desc[31:0],tag,rc);
            write_csr(dir,'h30,desc[63:32],tag,rc);
            write_csr(dir,'h34,jobs.size(),tag,rc);
        end else begin
            write_csr(dir,'h08,jobs[0].ddr[31:0],tag,rc);
            write_csr(dir,'h0c,jobs[0].ddr[63:32],tag,rc);
            write_csr(dir,'h10,jobs[0].node,tag,rc);
            write_csr(dir,'h14,jobs[0].first,tag,rc);
            write_csr(dir,'h18,jobs[0].bytes,tag,rc);
        end
        write_csr(dir,'h00,list_mode ? 3 : 1,tag,rc);
        if (rc == RB_OK) state[dir] = RUNNING;
    endtask

    local function ring_status claim(ring_dir dir, bit fresh, output int unsigned tag);
        ring_status rc = begin_call(tag);
        if (rc != RB_OK) return rc;
        if (!owner[dir].try_get()) return RB_BUSY;
        if (generation[dir] != tag) begin
            generation[dir] = tag;
            state[dir] = FREE;
            submitted[dir].delete();
            if (!fresh) begin owner[dir].put(); return RB_RESET; end
        end
        return RB_OK;
    endfunction

    task start(input ring_dir dir, input ring_job job, output ring_status rc);
        int unsigned tag;
        ring_job jobs[] = '{job};
        rc = claim(dir,1,tag);
        if (rc != RB_OK) return;
        submit(dir,0,0,jobs,tag,rc);
        owner[dir].put();
    endtask

    task list_start(input ring_dir dir, input ring_addr desc, input ring_job jobs[],
                    output ring_status rc);
        int unsigned tag;
        rc = claim(dir,1,tag);
        if (rc != RB_OK) return;
        submit(dir,1,desc,jobs,tag,rc);
        owner[dir].put();
    endtask

    local task capture(input ring_dir dir, input int unsigned tag,
                       inout ring_result result, inout ring_status rc);
        read_csr(dir,'h1c,result.progress,tag,rc);
        read_csr(dir,'h38,result.index,tag,rc);
        read_csr(dir,'h20,result.code,tag,rc);
        read_csr(dir,'h3c,result.error_ddr[31:0],tag,rc);
        read_csr(dir,'h40,result.error_ddr[63:32],tag,rc);
        read_csr(dir,'h44,result.error_word,tag,rc);
        read_csr(dir,'h24,result.irq_en,tag,rc);
        read_csr(dir,'h28,result.pending,tag,rc);
        result.complete = rc == RB_OK;
    endtask

    task snapshot(input ring_dir dir, output ring_result result, output ring_status rc);
        int unsigned tag;
        result = '{default:0};
        rc = claim(dir,1,tag);
        if (rc != RB_OK) return;
        read_csr(dir,'h04,result.status,tag,rc);
        if (rc == RB_OK && result.status[0]) rc = RB_BUSY;
        if (rc == RB_OK) capture(dir,tag,result,rc);
        owner[dir].put();
    endtask

    task irq_check(input ring_dir dir, input bit expected, output ring_status rc);
        int unsigned tag;
        logic [1:0] pins;
        rc = begin_call(tag);
        if (rc != RB_OK) return;
        pins = cfg.signals.irq();
        if (pins[dir] !== expected) rc = RB_BUS_ERROR;
    endtask

    local function bit valid_result(ring_dir dir, ring_result r);
        int n = submitted[dir].size();
        if (r.pending != 1 || r.irq_en != 1 || r.index >= n || r.progress[1:0] != 0) return 0;
        if (r.status == 2)
            return r.code == 0 && r.error_ddr == 0 && r.error_word == 0 &&
                   r.index == n-1 && r.progress == submitted[dir][n-1].bytes;
        return (r.code inside {1,2,3,5,6,7}) && r.progress < submitted[dir][r.index].bytes;
    endfunction

    task wait_done(input ring_dir dir, input int unsigned polls,
                   output ring_result result, output ring_status rc);
        int unsigned tag;
        result = '{default:0};
        rc = claim(dir,0,tag);
        if (rc != RB_OK) return;
        if (!polls) rc = RB_INVALID;
        else if (state[dir] != RUNNING) rc = RB_BLOCKED;
        else begin
            repeat (polls) begin
                read_csr(dir,'h04,result.status,tag,rc);
                if (rc != RB_OK || result.status != 1) break;
            end
            if (rc == RB_OK && result.status == 1) rc = RB_TIMEOUT;
            if (rc == RB_OK && !(result.status inside {2,4})) rc = RB_BUS_ERROR;
            if (rc == RB_OK) begin
                capture(dir,tag,result,rc);
                if (rc == RB_OK) irq_check(dir,1,rc);
                if (rc == RB_OK && !valid_result(dir,result)) rc = RB_BUS_ERROR;
                if (rc == RB_OK) begin
                    state[dir] = SAMPLED;
                    if (result.status == 4) rc = RB_DMA_ERROR;
                end
            end
        end
        owner[dir].put();
    endtask

    task irq_clear(input ring_dir dir, output ring_status rc);
        int unsigned tag;
        ring_word pending;
        rc = claim(dir,0,tag);
        if (rc != RB_OK) return;
        if (state[dir] != SAMPLED) rc = RB_BLOCKED;
        else begin
            state[dir] = UNCERTAIN;
            write_csr(dir,'h28,1,tag,rc);
            read_csr(dir,'h28,pending,tag,rc);
            if (rc == RB_OK && pending != 0) rc = RB_BUS_ERROR;
            if (rc == RB_OK) irq_check(dir,0,rc);
            if (rc == RB_OK) begin
                state[dir] = FREE;
                submitted[dir].delete();
            end
        end
        owner[dir].put();
    endtask

    task dma_in(input ring_job job, input int unsigned polls,
                output ring_result result, output ring_status rc);
        result = '{default:0};
        if (!polls) begin rc = RB_INVALID; return; end
        start(RB_IN,job,rc);
        if (rc == RB_OK) wait_done(RB_IN,polls,result,rc);
    endtask

    task dma_out(input ring_job job, input int unsigned polls,
                 output ring_result result, output ring_status rc);
        result = '{default:0};
        if (!polls) begin rc = RB_INVALID; return; end
        start(RB_OUT,job,rc);
        if (rc == RB_OK) wait_done(RB_OUT,polls,result,rc);
    endtask

    task dma_list(input ring_dir dir, input ring_addr desc, input ring_job jobs[],
                  input int unsigned polls, output ring_result result, output ring_status rc);
        result = '{default:0};
        if (!polls) begin rc = RB_INVALID; return; end
        list_start(dir,desc,jobs,rc);
        if (rc == RB_OK) wait_done(dir,polls,result,rc);
    endtask
endclass
