        task bad_response_id(direction_t ch);
            job_t j = '{64'h9_0000_0800,3,'h9010,1,32'hfedc_7312};
            configure(ch,j);
            if (ch == DMA_IN) begin
                io.ddr[j.ddr] = j.pattern;
                io.device[j.first] = ~j.pattern;
                mon.predict(DDR_AR,j.ddr,0,1);
                mon.predict(DDR_R,0,j.pattern,0,1);
                io.bad_rid = 1;
            end else begin
                io.ddr[j.ddr] = ~j.pattern;
                predict_job(ch,j);
                io.bad_bid = 1;
            end
            wr(base(ch),1);
            result(ch,0,0,3,j.ddr,j.first);
            io.bad_rid = 0;
            io.bad_bid = 0;
            if (ch == DMA_IN) equal("bad RID suppresses write",io.device[j.first],~j.pattern);
            else env.check_ddr(j.ddr,j.pattern);
            mon.check_empty("bad response ID");
        endtask

        task check_reset();
            mon.check_empty("before reset");
            io.rst_n = 0;
            io.expect_link_fault = 0;
            repeat (6) begin
                @(negedge io.clk);
                equal("response after reset",{io.s_axi_rvalid,io.s_axi_bvalid,io.m0_axi_rready,
                      io.m0_axi_arvalid,io.m1_axi_awvalid,io.m1_axi_wvalid,io.m1_axi_bready,
                      io.reg_rd,io.reg_wr,io.mem_rd,io.mem_wr,io.irq,io.link_fault,io.target_fault},0);
                io.rst_n = 1;
            end
            io.freeze = 0;
        endtask

        task cut_cpu(direction_t ch, int offset);
            cpu_addr_t csr = base(ch)+8;
            @(negedge io.clk);
            io.s_axi_awaddr = csr;
            io.s_axi_araddr = csr;
            io.s_axi_awlen = 0;
            io.s_axi_arlen = 0;
            io.s_axi_awburst = INCR;
            io.s_axi_arburst = INCR;
            io.s_axi_wstrb = 15;
            io.s_axi_wlast = 1;
            io.s_axi_wdata = '1;
            io.s_axi_arvalid = 1;
            io.s_axi_awvalid = 1;
            io.s_axi_wvalid = 1;
            @(posedge io.clk);
            equal("simultaneous AR/AW/W",{io.s_axi_arready,io.s_axi_awready,io.s_axi_wready},7);
            @(negedge io.clk);
            io.s_axi_arvalid = 0;
            io.s_axi_awvalid = 0;
            io.s_axi_wvalid = 0;
            repeat (offset) @(negedge io.clk);
            check_reset();
            rd(csr,0);
        endtask

        task cut_after_read(direction_t ch);
            job_t j = '{64'h8_ffff_e000,3,'hb000,1,32'hfe20_1234};
            io.device[j.first] = ~j.pattern;
            io.ddr[j.ddr] = j.pattern;
            io.hold_r = 1;
            if (ch == DMA_IN) begin
                configure(ch,j);
                mon.predict(DDR_AR,j.ddr,0,1);
                mon.predict(DDR_R,0,j.pattern,0,1);
                wr(base(ch),1);
            end else begin
                list_config(ch,64'h8_ffff_e100,1);
                descriptor(64'h8_ffff_e100,j,0);
                wr(base(ch),3);
            end
            io.hold_r = 0;
            do @(posedge io.clk); while (!(io.m0_axi_rvalid && io.m0_axi_rready && io.m0_axi_rlast));
            @(negedge io.clk);
            if (ch == DMA_OUT) @(negedge io.clk);
            check_reset();
            rd(base(ch)+4,0);
            env.check_ddr(j.ddr,j.pattern);
            equal("reset before ring command",io.device[j.first],~j.pattern);
        endtask

        task cut_ring(direction_t ch);
            job_t j = '{64'h8_ffff_f000,3,'ha000,8,32'h9876_5432};
            configure(ch,j);
            io.freeze = 1;
            for (int i=0;i<8;i++) begin
                io.ddr[j.ddr+4*i] = payload(j,i);
                io.device[j.first+i] = ~payload(j,i);
            end
            if (ch == DMA_IN) begin
                io.hold_r = 1;
                mon.predict(DDR_AR,j.ddr,0,8);
                for (int i=0;i<8;i++) mon.predict(DDR_R,0,payload(j,i),0,i==7);
            end
            mon.predict(ch == DMA_IN ? IN_REQ : OUT_REQ,{j.node,j.first},ch == DMA_IN,8);
            wr(base(ch),1);
            io.hold_r = 0;
            if (ch == DMA_IN) begin
                do @(posedge io.clk); while (io.ring_out[47:39] != {3'd2,6'd1});
                @(negedge io.clk);
            end else begin
                do @(posedge io.clk); while (!io.mem_rd);
                equal("read pending",{io.rst_n,io.mem_rd,io.ack},3'b110);
                @(negedge io.clk);
            end
            check_reset();
            rd(base(ch)+4,0);
            for (int i=0;i<8;i++) begin
                env.check_ddr(j.ddr+4*i,payload(j,i));
                equal("canceled ring write",io.device[j.first+i],~payload(j,i));
            end
            direct(ch,j);
        endtask

        task recovery_cases();
            for (int c=0; c<2; c++) begin
                direction_t ch = direction_t'(c);
                bad_response_id(ch);
                for (int n=0; n<CUT_EDGES; n++) cut_cpu(ch,n);
                cut_after_read(ch);
                cut_ring(ch);
            end
            `uvm_info("RECOVERY",$sformatf("bad RID/BID, CPU reset cuts=%0d after RLAST=2 ring reset cuts=2",2*CUT_EDGES),UVM_NONE)
        endtask
