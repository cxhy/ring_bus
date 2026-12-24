function automatic void require_status(string operation, ring_status got, expected = RB_OK);
    if (got != expected)
        `uvm_fatal("CLIENT",$sformatf("%s got %s expected %s",operation,got.name(),expected.name()))
endfunction

task automatic missing_node(soc_vseqr v);
    virtual rb_io io = v.io;
    v.sb.predict(PEER_RETURN,{6'd4,25'h2000},1,8);
    @(negedge io.clk);
    io.cmd_valid = 1;
    io.cmd_op = 1;
    io.cmd_dst = 4;
    io.cmd_addr = 'h2000;
    io.cmd_len = 7;
    io.cmd_wdata = 'h55aa;
    do @(posedge io.clk); while (io.cmd_ready !== 1);
    @(negedge io.clk);
    io.cmd_valid = 0;
    while (!io.rsp_valid) @(negedge io.clk);
    repeat (3) begin
        if ({io.rsp_valid,io.rsp_status,io.rsp_rdata} !== {1'b1,2'd2,256'b0})
            `uvm_fatal("PEER","Missing-node response not held under backpressure")
        @(negedge io.clk);
    end
    io.rsp_ready = 1;
    @(negedge io.clk);
    io.rsp_ready = 0;
    if (io.rsp_valid !== 0) `uvm_fatal("PEER","Stuck peer response")
endtask

task automatic retire(ring_api api, ring_dir dir);
    ring_status rc;
    api.irq_check(dir,1,rc);
    require_status("irq asserted",rc);
    api.irq_clear(dir,rc);
    require_status("clear and read back",rc);
    api.irq_check(dir,0,rc);
    require_status("irq released",rc);
endtask

task automatic cpu_roundtrip(soc_vseqr v);
    ring_word one[] = '{32'h1234_5678};
    ring_word data[] = '{32'hffff_0000,32'h8000_1234,32'h2345_6789};
    ring_word got[] = new[data.size()];
    ring_word value;
    ring_status rc;
    v.model.cpu(1,42,one);
    v.api.reg_write(3,42,one[0],rc);
    require_status("reg_write",rc);
    v.model.cpu(0,42,one);
    v.api.reg_read(3,42,value,rc);
    require_status("reg_read",rc);
    if (value !== one[0]) `uvm_fatal("CPU","Register read mismatch")
    v.model.cpu(1,'h3ffe,data);
    v.api.mem_write(3,'h3ffe,data,rc);
    require_status("mem_write",rc);
    v.model.cpu(0,'h3ffe,data);
    v.api.mem_read(3,'h3ffe,got,rc);
    require_status("mem_read",rc);
    foreach (data[i]) if (got[i] !== data[i]) `uvm_fatal("CPU","Memory read mismatch")
    v.sb.check_empty();
endtask

task automatic roundtrip(soc_vseqr v, bit listed);
    ring_addr desc = 64'h10_0000_7000;
    ring_job jobs[] = new[listed ? 2 : 1];
    ring_word payload[][];
    ring_word got[], word;
    ring_status rc;
    ring_result result;
    int unsigned seed = 1;
    void'($value$plusargs("ntb_random_seed=%d",seed));
    payload = new[jobs.size()];
    foreach (jobs[i]) begin
        jobs[i] = '{64'h10_0000_0ff8+4096*i,3,'h1ffd+4096*i,52-32*i};
        payload[i] = new[jobs[i].bytes/4];
        for (int k=0; k<payload[i].size(); k++) begin
            payload[i][k] = (seed * 32'h1090_0179) ^ {listed,7'b0,i[7:0],k[15:0]} ^ (k * 32'h9e37_79b9);
            v.api.ddr_write(jobs[i].ddr+4*k,payload[i][k],rc);
            require_status("load DDR",rc);
        end
        if (listed) v.model.descriptor(desc+16*i,jobs[i]);
        v.model.dma(RB_IN,jobs[i],payload[i]);
    end
    if ($test$plusargs("CORRUPT")) v.io.ddr[jobs[0].ddr] ^= 1;
    if (listed) v.api.dma_list(RB_IN,desc,jobs,128,result,rc);
    else v.api.dma_in(jobs[0],128,result,rc);
    require_status("DMA IN",rc);
    retire(v.api,RB_IN);
    v.sb.check_empty();
    foreach (jobs[i]) begin
        got = new[payload[i].size()];
        v.model.cpu(0,jobs[i].first,payload[i]);
        v.api.mem_read(3,jobs[i].first,got,rc);
        require_status("read IN result",rc);
        foreach (got[k]) if (got[k] !== payload[i][k]) `uvm_fatal("IN","Device data mismatch")
    end
    foreach (jobs[i]) begin
        jobs[i].ddr += 'h10000;
        if (listed) v.model.descriptor(desc+16*i,jobs[i]);
        v.model.dma(RB_OUT,jobs[i],payload[i]);
    end
    if (listed) v.api.dma_list(RB_OUT,desc,jobs,128,result,rc);
    else v.api.dma_out(jobs[0],128,result,rc);
    require_status("DMA OUT",rc);
    retire(v.api,RB_OUT);
    foreach (jobs[i]) begin
        for (int k=0; k<payload[i].size(); k++) begin
            v.api.ddr_read(jobs[i].ddr+4*k,word,rc);
            require_status("read OUT result",rc);
            if (word !== payload[i][k]) `uvm_fatal("OUT","DDR data mismatch")
        end
    end
    v.sb.check_empty();
endtask

task automatic exceptional(soc_vseqr v);
    ring_job job = '{64'h10_0000_2000,3,'h9000,4};
    ring_job other = '{64'h10_0000_3000,3,'h3ffe,4};
    ring_word source[] = '{32'habc0_0001};
    ring_word sink[] = '{32'hffff_0000};
    ring_status rc;
    ring_result result;
    v.api.ddr_write(job.ddr,source[0],rc);
    require_status("fault data",rc);
    v.io.error_addr = job.ddr;
    v.io.inject_r = 1;
    v.sb.predict(DDR_AR,job.ddr,0,1);
    v.sb.predict(DDR_R,0,source[0],0,1,2);
    v.api.dma_in(job,128,result,rc);
    require_status("SLVERR",rc,RB_DMA_ERROR);
    v.io.inject_r = 0;
    v.api.snapshot(RB_IN,result,rc);
    require_status("error query",rc);
    if (!result.complete || result.status !== 4 || result.code !== 3 ||
        result.progress !== 0 || result.error_ddr !== job.ddr || result.error_word !== job.first)
        `uvm_fatal("FAULT","Wrong error location")
    retire(v.api,RB_IN);
    v.sb.check_empty();
    `uvm_info("FAULT_CHECK","SLVERR code=3 address and IRQ verified",UVM_LOW)
`ifndef RB_SVT
    v.io.hold_r = 1;
    v.model.dma(RB_IN,job,source);
    v.api.start(RB_IN,job,rc);
    require_status("start IN",rc);
    v.api.start(RB_IN,job,rc);
    require_status("same direction",rc,RB_BUSY);
    v.api.wait_done(RB_IN,1,result,rc);
    require_status("stalled",rc,RB_TIMEOUT);
    v.model.dma(RB_OUT,other,sink);
    v.api.start(RB_OUT,other,rc);
    require_status("concurrent OUT",rc);
    v.api.wait_done(RB_OUT,128,result,rc);
    require_status("OUT completes despite R stall",rc);
    retire(v.api,RB_OUT);
    v.io.hold_r = 0;
    v.api.wait_done(RB_IN,128,result,rc);
    require_status("resume IN",rc);
    retire(v.api,RB_IN);
    v.sb.check_empty();
    v.io.hold_r = 1;
    v.sb.predict(DDR_AR,job.ddr,0,1);
    v.sb.predict(DDR_R,0,source[0],0,1);
    if (!$test$plusargs("BAD_RESET")) v.sb.cancel_on_reset(DDR_R,1);
    v.api.start(RB_IN,job,rc);
    require_status("reset job",rc);
    wait (v.io.m0_axi_rready);
    fork
        v.io.reset();
        begin
            @(negedge v.io.rst_n);
            v.api.start(RB_IN,job,rc);
            require_status("during reset",rc,RB_RESET);
        end
    join
    v.reset_mirror();
    v.io.hold_r = 0;
    v.api.wait_done(RB_IN,1,result,rc);
    require_status("old job",rc,RB_RESET);
    if (v.sb.canceled[DDR_R] != 1) `uvm_fatal("RESET","Missing cancellation")
    v.model.dma(RB_IN,job,source);
    v.api.dma_in(job,128,result,rc);
    require_status("restart after reset",rc);
    retire(v.api,RB_IN);
    `uvm_info("FAULT_CHECK","busy, timeout, concurrent OUT, resume and reset verified",UVM_LOW)
`endif
endtask

task automatic run_scenarios(soc_vseqr v);
    cpu_roundtrip(v);
    missing_node(v);
    roundtrip(v,0);
    roundtrip(v,1);
    exceptional(v);
    if ($test$plusargs("MISSING")) v.sb.predict(DDR_B);
    if ($test$plusargs("DUP")) v.sb.write('{DDR_B,0,0,0,0,0});
endtask

class soc_smoke extends uvm_sequence #(uvm_sequence_item);
    `uvm_object_utils(soc_smoke)
    `uvm_declare_p_sequencer(soc_vseqr)
    function new(string name = "soc_smoke");
        super.new(name);
    endfunction
    task body();
        run_scenarios(p_sequencer);
    endtask
endclass
