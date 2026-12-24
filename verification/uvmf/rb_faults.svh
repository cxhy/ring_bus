        task inject_flit(logic [48:0] flit, int hops);
            if ($isunknown(io.target_tx)) `uvm_fatal("LINK","unknown target output")
            io.damage = io.target_tx ^ flit;
            for (int k=0; k<=hops; k++) begin
                @(negedge io.clk);
                io.damage = 0;
                io.expect_link_fault = k == hops;
                equal("fault arrival",io.link_fault,k == hops);
            end
            repeat (8) begin
                equal("sticky link fault",{io.link_fault,io.target_fault},2);
                equal("no false completion",{io.s_axi_rvalid,io.s_axi_bvalid,io.irq,
                      io.m1_axi_awvalid,io.m1_axi_wvalid,io.reg_wr,io.mem_wr},0);
                @(negedge io.clk);
            end
            check_reset();
        endtask

        task corrupt_response(int node, bit corrupt_data = 0);
            job_t j = '{64'ha_0123_4000,3,'h9234,1,32'h857e_130b};
            cpu_addr_t addr = {j.node,j.first,2'b00};
            direction_t ch = node == 1 ? DMA_IN : DMA_OUT;
            logic [47:0] header = {3'd3,j.node,6'(node),2'b0,node == 1,3'd0,j.first,2'b0};
            io.device[j.first] = j.pattern;
            io.ddr[j.ddr] = ~j.pattern;
            io.freeze = 1;
            if (node == 1) begin
                configure(ch,j);
                predict_job(ch,j);
                wr(base(ch),1);
            end else begin
                mon.predict(node == 0 ? CPU_REQ : OUT_REQ,{j.node,j.first},0,1);
                mon.predict(DEVICE_RD,j.first,j.pattern);
                if (node == 0) begin
                    @(negedge io.clk);
                    io.s_axi_araddr = addr;
                    io.s_axi_arburst = INCR;
                    io.s_axi_arlen = 0;
                    io.s_axi_arvalid = 1;
                    do @(posedge io.clk); while (!io.s_axi_arready);
                    @(negedge io.clk);
                    io.s_axi_arvalid = 0;
                end else begin
                    configure(ch,j);
                    wr(base(ch),1);
                end
            end
            io.freeze = 0;
            do @(negedge io.clk); while (io.target_tx[47:45] != 3'd3);
            if (io.target_tx !== {^header,header}) `uvm_fatal("LINK","unexpected response before corruption")
            if (corrupt_data) begin
                @(negedge io.clk);
                if (io.target_tx[47:0] !== {3'd4,13'd0,j.pattern})
                    `uvm_fatal("LINK","unexpected DATA before corruption")
                header = io.target_tx[47:0];
                header[node == 0 ? 42 : 32] = 1;
                inject_flit({^header,header},0);
            end else begin
                header[2] = ~header[2];
                inject_flit({^header,header},node);
            end
            equal("device value after reset",io.device[j.first],j.pattern);
            env.check_ddr(j.ddr,node == 1 ? j.pattern : ~j.pattern);
            if (node == 0) begin
                mon.predict(CPU_REQ,{j.node,j.first},0,1);
                mon.predict(DEVICE_RD,j.first,j.pattern);
                rd(addr,j.pattern);
                mon.check_empty("CPU recovery");
            end else begin
                rd(base(ch)+4,0);
                rd(base(ch)+'h28,0);
                j.pattern = ~j.pattern;
                direct(ch,j);
            end
        endtask

        task link_cases();
            int before_resets = mon.resets;
            logic [47:0] frame;
            for (int id=0; id<3; id++) begin
                frame = {3'd3,6'd3,6'(id),3'b0,3'b0,25'h5123,2'd2};
                inject_flit({^frame,frame},id);
                fault_cg.sample(id,ORPHAN_RSP);
                frame = {3'd2,6'(id),6'd4,3'b0,3'b0,25'h5123,2'd0};
                inject_flit({^frame,frame},id);
                fault_cg.sample(id,ORPHAN_RETURN);
                corrupt_response(id);
                fault_cg.sample(id,WRONG_ADDRESS);
            end
            corrupt_response(0,1);
            corrupt_response(2,1);
            inject_flit({1'b1,48'b0},0);
            frame = {3'd7,45'b0};
            inject_flit({^frame,frame},0);
            frame = {3'd1,44'b0,1'b1};
            inject_flit({^frame,frame},0);
            equal("link fault resets",mon.resets-before_resets,FAULT_RESETS);
            `uvm_info("LINK_CASES","three destinations, orphan responses and returns, wrong addresses, DATA sequence, parity, kind and reserved bits",UVM_NONE)
        endtask
