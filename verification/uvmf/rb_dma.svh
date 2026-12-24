        typedef enum {NORMAL, DENIED, DEVICE_ERROR, NO_NODE, BAD_DDR} fault_t;

        function word_t payload(job_t j, int i);
            return j.pattern ^ (32'h0102_0409 * i);
        endfunction

        task configure(direction_t ch, job_t j);
            cpu_addr_t b = base(ch);
            wr(b+'h08,j.ddr[31:0]);
            wr(b+'h0c,j.ddr[63:32]);
            wr(b+'h10,j.node);
            wr(b+'h14,j.first);
            wr(b+'h18,j.count*4);
            wr(b+'h24,1);
        endtask

        task predict_job(direction_t ch, job_t j, fault_t fault = NORMAL, int bad = -1);
            int i = 0;
            for (int k=0; k<j.count; k++) begin
                if (ch == DMA_IN) io.ddr[j.ddr+4*k] = payload(j,k);
                if (j.node == 3) io.device[j.first+k] = ch == DMA_IN ? ~payload(j,k) : payload(j,k);
            end
            while (i < j.count) begin
                ddr_addr_t addr = j.ddr+4*i;
                index_t first = j.first+i;
                int n = 1;
                bit hit, ddr_error;
                while (i+n < j.count && n<8 && (first+n)%4096 != 0 && (addr+4*n)%4096 != 0)
                    n++;
                hit = bad >= i && bad < i+n;
                ddr_error = hit && fault == BAD_DDR;
                if (ch == DMA_IN) begin
                    mon.predict(DDR_AR,addr,0,n);
                    for (int k=0;k<n;k++)
                        mon.predict(DDR_R,0,payload(j,i+k),0,k==n-1,ddr_error && i+k==bad ? 2 : 0);
                    if (ddr_error) return;
                end
                mon.predict(ch == DMA_IN ? IN_REQ : OUT_REQ, {j.node,first}, ch == DMA_IN, n);
                if (hit && fault inside {NO_NODE,DENIED}) return;
                for (int k=0;k<n;k++) begin
                    bit failed = fault == DEVICE_ERROR && i+k == bad;
                    mon.predict(ch == DMA_IN ? DEVICE_WR : DEVICE_RD,
                                first+k,payload(j,i+k),0,0,failed ? 2 : 0);
                    if (failed) return;
                end
                if (ch == DMA_OUT) begin
                    mon.predict(DDR_AW,addr,0,n);
                    for (int k=0;k<n;k++) mon.predict(DDR_W,0,payload(j,i+k),0,k==n-1);
                    mon.predict(DDR_B,0,0,0,0,ddr_error ? 2 : 0);
                    if (ddr_error) return;
                end
                i += n;
            end
        endtask

        task result(direction_t ch, int progress, int idx = 0, int code = 0,
                    ddr_addr_t bad_ddr = 0, index_t bad_ring = 0);
            cpu_addr_t b = base(ch);
            repeat (10000) begin
                @(negedge io.clk);
                if (io.irq[ch]) break;
            end
            equal("IRQ asserted",io.irq[ch],1);
            rd(b+4,code ? 4 : 2);
            rd(b+'h1c,progress);
            rd(b+'h20,code);
            rd(b+'h38,idx);
            rd(b+'h3c,bad_ddr[31:0]);
            rd(b+'h40,bad_ddr[63:32]);
            rd(b+'h44,bad_ring);
            wr(b+'h24,0);
            equal("IRQ masked",io.irq[ch],0);
            rd(b+'h28,1);
            wr(b+'h28,0);
            wr(b+'h24,1);
            equal("IRQ pending",io.irq[ch],1);
            wr(b+'h28,1);
            equal("IRQ W1C",io.irq[ch],0);
            rd(b+'h28,0);
            rd(b+4,code ? 4 : 2);
            outcome_cg.sample(ch,code);
            code_hits[ch][code] = 1;
            transfers++;
        endtask

        task contents(direction_t ch, job_t j, bit list_mode);
            for (int k=0; k<j.count; k++) begin
                if (ch == DMA_OUT) env.check_ddr(j.ddr+4*k,payload(j,k));
                else equal("IN data",io.device[j.first+k],payload(j,k));
            end
            if (!mon.observed_mem[ch == DMA_IN].exists(j.first))
                `uvm_fatal("DEVICE_PORT","no device strobe for completed job")
            task_cg.sample(ch,list_mode,mon.observed_mem[ch == DMA_IN][j.first]);
            mode_hits[{ch,list_mode,mon.observed_mem[ch == DMA_IN][j.first]}] = 1;
            if (j.count > 8) begin
                int words = mon.block_words[ch][j.first];
                bit ddr_end = int'(j.ddr[11:0])+4*words == 4096;
                bit ring_end = int'(j.first[11:0])+words == 4096;
                if (!(words inside {[1:8]})) `uvm_fatal("BLOCK","missing first ring request")
                split_cg.sample(ch,ddr_end,ring_end);
                split_hits[{ch,ddr_end,ring_end}] = 1;
            end
        endtask

        task direct(direction_t ch, job_t j);
            configure(ch,j);
            predict_job(ch,j);
            wr(base(ch),1);
            result(ch,j.count*4);
            mon.check_empty("direct");
            contents(ch,j,0);
        endtask

        task descriptor(ddr_addr_t addr, job_t j, bit reserved, int error_beat = -1);
            word_t d[4] = '{j.ddr[31:0],j.ddr[63:32],{reserved,j.node,j.first},j.count*4};
            mon.predict(DDR_AR,addr,0,4);
            foreach (d[k]) begin
                io.ddr[addr+4*k] = d[k];
                mon.predict(DDR_R,0,d[k],0,k==3,k == error_beat ? 2 : 0);
            end
        endtask

        task bad_descriptor(direction_t ch, int beat);
            cpu_addr_t b = base(ch);
            ddr_addr_t a = 64'h7_ffff_fff0;
            wr(b+'h2c,a[31:0]);
            wr(b+'h30,a[63:32]);
            wr(b+'h34,2);
            wr(b+'h24,1);
            descriptor(a,'{64'h1000,3,42,1,0},0,beat);
            io.error_addr = a+beat*4;
            io.inject_r = 1;
            wr(b,3);
            result(ch,0,0,2,a,0);
            io.inject_r = 0;
            mon.check_empty("descriptor RRESP");
        endtask

        task list_test(direction_t ch, bit invalid);
            cpu_addr_t b = base(ch);
            ddr_addr_t table_addr = 64'h5_ffff_fff0;
            job_t a = '{64'h2_ffff_fff8,3,'h1ffc,13,$urandom};
            job_t z = '{64'h3_0000_4000,3,'h42,1,$urandom};
            wr(b+'h24,1);
            wr(b+'h2c,table_addr[31:0]);
            wr(b+'h30,table_addr[63:32]);
            wr(b+'h34,invalid ? 3 : 2);
            descriptor(table_addr,a,0);
            predict_job(ch,a);
            descriptor(table_addr+16,z,invalid);
            if (!invalid) predict_job(ch,z);
            wr(b,3);
            if (invalid) result(ch,0,1,1,z.ddr,z.first);
            else result(ch,4,1);
            mon.check_empty("list");
            contents(ch,a,1);
            if (!invalid) contents(ch,z,1);
        endtask

        task fault_test(direction_t ch, fault_t fault);
            job_t j = '{64'h1_4000_0000,3,'h3000,24,$urandom};
            int bad = fault == NO_NODE ? 0 : 10;
            int completed = bad == 0 ? 0 : 8;
            int code;
            if (fault == NO_NODE) j.node = 4;
            case (fault)
                DENIED, NO_NODE: code = 6;
                DEVICE_ERROR: code = 7;
                BAD_DDR: code = 3;
                default: `uvm_fatal("CONFIG","invalid fault")
            endcase
            configure(ch,j);
            predict_job(ch,j,fault,bad);
            if (ch == DMA_OUT)
                for (int i=0;i<j.count;i++) io.ddr[j.ddr+4*i] = ~payload(j,i);
            io.fault_word = j.first+bad;
            io.deny = fault == DENIED;
            io.fail = fault == DEVICE_ERROR;
            io.error_addr = j.ddr+4*(ch == DMA_IN ? bad : completed);
            io.inject_r = fault == BAD_DDR && ch == DMA_IN;
            io.inject_b = fault == BAD_DDR && ch == DMA_OUT;
            wr(base(ch),1);
            result(ch,completed*4,0,code,j.ddr+4*completed,j.first+completed);
            mon.check_empty("failed block");
            if (ch == DMA_IN && j.node == 3) begin
                int committed = fault == DEVICE_ERROR ? bad : completed;
                for (int i=0;i<j.count;i++)
                    equal("committed prefix",io.device[j.first+i],i<committed ? payload(j,i) : ~payload(j,i));
            end else if (ch == DMA_OUT) begin
                int accepted = fault == BAD_DDR ? completed+8 : completed;
                for (int i=0;i<j.count;i++)
                    env.check_ddr(j.ddr+4*i,i<accepted ? payload(j,i) : ~payload(j,i));
            end
            io.deny = 0;
            io.fail = 0;
            io.inject_r = 0;
            io.inject_b = 0;
        endtask

        task overlap();
            job_t a = '{64'h1_fffc,3,'h9ffa,19,$urandom};
            job_t b = '{64'h2_1ff4,3,'h7ffc,17,$urandom};
            configure(DMA_IN,a);
            configure(DMA_OUT,b);
            predict_job(DMA_IN,a);
            predict_job(DMA_OUT,b);
            io.freeze = 1;
            wr(base(DMA_IN),1);
            wr(base(DMA_OUT),1);
            for (int c=0;c<2;c++) begin
                cpu_addr_t csr = base(direction_t'(c));
                rd(csr+4,1);
                wr(csr,1,2);
                wr(csr+8,0,2);
                wr(csr+'h24,1);
                wr(csr+'h28,1);
                rd(csr+'h1c,0);
            end
            equal("no premature IRQ",io.irq,0);
            if (!(io.mem_rd || io.mem_wr)) `uvm_fatal("OVERLAP","no pending device request")
            io.freeze = 0;
            result(DMA_IN,a.count*4);
            result(DMA_OUT,b.count*4);
            mon.check_empty("concurrent DMA");
            contents(DMA_IN,a,0);
            contents(DMA_OUT,b,0);
        endtask

        task concurrent_lists();
            job_t a = '{64'h5_0000_1ffc,3,'h4ffe,10,$urandom};
            job_t b = '{64'h6_0000_3000,3,'h6010,8,$urandom};
            int ar_before = mon.sb[DDR_AR].match_count;
            for (int c=0;c<2;c++) begin
                cpu_addr_t csr = base(direction_t'(c));
                wr(csr+'h24,1);
                wr(csr+'h2c,c ? 'h5000 : 'h4000);
                wr(csr+'h30,0);
                wr(csr+'h34,1);
            end
            descriptor('h5000,b,0);
            descriptor('h4000,a,0);
            io.hold_r = 1;
            io.hold_b = 1;
            wr(base(DMA_OUT),3);
            wait (mon.sb[DDR_AR].match_count > ar_before);
            wr(base(DMA_IN),3);
            rd(base(DMA_OUT)+4,1);
            rd(base(DMA_IN)+4,1);
            mon.predict(CPU_REQ,{6'd3,25'h27},1,1);
            mon.predict(DEVICE_WR,'h27,32'h7311_9082);
            wr(33'h1800_009c,32'h7311_9082);
            equal("m0 owner held",mon.sb[DDR_AR].match_count,ar_before+1);
            equal("both channels waiting",io.irq,0);
            predict_job(DMA_IN,a);
            predict_job(DMA_OUT,b);
            io.hold_r = 0;
            do @(posedge io.clk); while (!(io.m1_axi_wvalid && io.m1_axi_wready && io.m1_axi_wlast));
            repeat (5) @(negedge io.clk);
            rd(base(DMA_OUT)+4,1);
            rd(base(DMA_OUT)+'h1c,0);
            rd(base(DMA_OUT)+'h28,0);
            equal("waiting for B",io.irq[1],0);
            result(DMA_IN,a.count*4);
            io.hold_b = 0;
            result(DMA_OUT,b.count*4);
            mon.check_empty("dual lists");
            contents(DMA_IN,a,1);
            contents(DMA_OUT,b,1);
        endtask

        task cancel();
            job_t j = '{64'h4_0000_1000,3,'h1234,2,$urandom};
            configure(DMA_IN,j);
            predict_job(DMA_IN,j);
            fork
                begin
                    do @(posedge io.clk); while (!(io.mem_wr && io.ack));
                    @(negedge io.clk);
                    io.freeze = 1;
                end
                wr(base(DMA_IN),1);
            join
            repeat (3) @(negedge io.clk);
            if (!io.mem_wr || io.ack || io.word_addr != j.first+1 ||
                mon.sb[DEVICE_WR].expected_results_q.size() != 1)
                `uvm_fatal("CANCEL","second device write did not stall")
            io.reset();
            io.freeze = 0;
            equal("reset IRQ",io.irq,0);
            for (int k=0; k<2; k++) begin
                word_t expected = k == 0 ? payload(j,0) : ~payload(j,1);
                index_t addr = j.first+k;
                mon.predict(CPU_REQ,{6'd3,addr},0,1);
                mon.predict(DEVICE_RD,addr,expected);
                rd({6'd3,addr,2'b0},expected);
            end
            rd(base(DMA_IN)+4,0);
            rd(base(DMA_IN)+8,0);
            mon.check_empty("post-reset prefix");
            direct(DMA_IN,j);
        endtask

        task reset_before_b();
            job_t j = '{64'h3_0000_0ff0,3,'h1ffc,4,$urandom};
            cpu_addr_t b = base(DMA_OUT);
            configure(DMA_OUT,j);
            predict_job(DMA_OUT,j);
            for (int i=0;i<j.count;i++) io.ddr[j.ddr+4*i] = ~payload(j,i);
            io.hold_b = 1;
            wr(b,1);
            repeat (10000) begin
                @(negedge io.clk);
                if (io.m1_axi_bready) break;
            end
            equal("OUT waiting for B",{io.m1_axi_bready,io.m1_axi_bvalid,io.irq[1]},3'b100);
            equal("AW accepted",mon.sb[DDR_AW].expected_results_q.size(),0);
            equal("all W accepted",mon.sb[DDR_W].expected_results_q.size(),0);
            equal("B outstanding",mon.sb[DDR_B].expected_results_q.size(),1);
            for (int i=0;i<j.count;i++) env.check_ddr(j.ddr+4*i,payload(j,i));
            rd(b+4,1);
            rd(b+'h1c,0);
            io.reset();
            io.hold_b = 0;
            rd(b+4,0);
            rd(b+'h1c,0);
            rd(b+'h28,0);
            equal("OUT reset",{io.m1_axi_bvalid,io.irq},0);
            equal("B canceled",mon.canceled[DDR_B],1);
            for (int i=0;i<j.count;i++) env.check_ddr(j.ddr+4*i,payload(j,i));
            mon.check_empty("reset before B");
            j.pattern = ~j.pattern;
            direct(DMA_OUT,j);
        endtask

        task dma_tests();
            for (int c=0;c<2;c++) begin
                direction_t ch = direction_t'(c);
                job_t invalid = '{64'h1_0000_0000,3,'h28,2,$urandom};
                configure(ch,invalid);
                wr(base(ch),1);
                result(ch,0,0,1,invalid.ddr,invalid.first);
                direct(ch,'{64'hffff_ffff_ffff_fffc,3,'hfff,1,$urandom});
                direct(ch,'{64'hffff_ffff_ffff_fffc,3,'h1ff_ffff,1,$urandom});
                direct(ch,'{64'h3_0000_0ff0,3,'h1ffc,9,$urandom});
                for (int n=1; n<=9; n++) direct(ch,'{64'h2_0000_0100,3,'h4000,n,$urandom});
                repeat (6) begin
                    job_t j;
                    j.ddr = 64'h8_0000_1000 - 4*$urandom_range(12,1);
                    j.first = 'h6000 - $urandom_range(12,1);
                    j.node = 3;
                    j.count = $urandom_range(63,13);
                    j.pattern = $urandom;
                    direct(ch,j);
                end
                list_test(ch,0);
                list_test(ch,1);
                fault_test(ch,DENIED);
                fault_test(ch,DEVICE_ERROR);
                fault_test(ch,NO_NODE);
                fault_test(ch,BAD_DDR);
                for (int i=0; i<4; i++) bad_descriptor(ch,i);
            end
            overlap();
            concurrent_lists();
            cancel();
            reset_before_b();
        endtask
