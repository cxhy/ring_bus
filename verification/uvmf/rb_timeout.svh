        task timeout_case(direction_t ch);
            job_t j = '{64'h9_0000_4000,3,'hc010,2,32'h1527_369a};
            cpu_addr_t addr = {j.node,j.first,2'b00};
            int old_delay = io.delay_cycles;
            int before_stalls = mon.stalls;
            configure(ch,j);
            for (int k=0; k<2; k++) begin
                io.ddr[j.ddr+4*k] = ch == DMA_IN ? payload(j,k) : ~payload(j,k);
                io.device[j.first+k] = ch == DMA_IN ? ~payload(j,k) : payload(j,k);
            end
            if (ch == DMA_IN) begin
                mon.predict(DDR_AR,j.ddr,0,2);
                for (int k=0; k<2; k++) mon.predict(DDR_R,0,payload(j,k),0,k==1);
            end
            mon.predict(ch == DMA_IN ? IN_REQ : OUT_REQ,{j.node,j.first},ch == DMA_IN,2);
            mon.predict(ch == DMA_IN ? DEVICE_WR : DEVICE_RD,j.first,payload(j,0));
            io.delay_cycles = `RB_TARGET_TIMEOUT-1;
            fork
                wr(base(ch),1);
                begin
                    do @(negedge io.clk); while (!(io.mem_rd || io.mem_wr));
                    for (int k=0; k<2; k++) begin
                        for (int t=1; t<=`RB_TARGET_TIMEOUT; t++) begin
                            @(posedge io.clk);
                            equal("device direction",{io.mem_wr,io.mem_rd},ch == DMA_IN ? 2 : 1);
                            equal("device address",io.word_addr,j.first+k);
                            equal("ack at T",io.ack,k==0 && t==`RB_TARGET_TIMEOUT);
                        end
                        @(negedge io.clk);
                        io.delay_cycles = `RB_TARGET_TIMEOUT;
                    end
                    @(posedge io.clk);
                    equal("late ack ignored",{io.mem_wr,io.mem_rd,io.ack},3'b001);
                end
            join
            @(negedge io.clk);
            io.delay_cycles = old_delay;
            result(ch,0,0,7,j.ddr,j.first);
            mon.check_empty("timeout");
            if (ch == DMA_IN) begin
                equal("committed prefix",io.device[j.first],payload(j,0));
                equal("timed out word",io.device[j.first+1],~payload(j,1));
            end else begin
                for (int k=0; k<2; k++) env.check_ddr(j.ddr+4*k,~payload(j,k));
            end
            mon.predict(CPU_REQ,{j.node,j.first},1,1);
            wr(addr,0,2);
            mon.predict(CPU_REQ,{j.node,j.first},0,1);
            rd(addr,0,2);
            mon.predict(CPU_REQ,{j.node,25'h28},1,1);
            mon.predict(DEVICE_WR,'h28,j.pattern);
            wr(33'h1800_00a0,j.pattern);
            mon.predict(CPU_REQ,{j.node,25'h28},0,1);
            mon.predict(DEVICE_RD,'h28,j.pattern);
            rd(33'h1800_00a0,j.pattern);
            equal("stall count through isolation",mon.stalls-before_stalls,2*`RB_TARGET_TIMEOUT-1);
            check_reset();
            direct(ch,j);
            `uvm_info("TIMEOUT",$sformatf("%s T=%0d late ack, isolation, reset and retry",ch.name(),`RB_TARGET_TIMEOUT),UVM_NONE)
        endtask
