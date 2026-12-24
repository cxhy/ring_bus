        task invalid_direct(direction_t ch, ddr_addr_t addr, bit [5:0] node,
                            index_t first, word_t bytes);
            cpu_addr_t b = base(ch);
            job_t j = '{addr,node,first,bytes>>2,0};
            configure(ch,j);
            if (bytes[1:0] != 0) wr(b+'h18,bytes);
            rd(b+'h18,bytes);
            wr(b,1);
            result(ch,0,0,1,addr,first);
            mon.check_empty("invalid direct");
        endtask

        task list_config(direction_t ch, ddr_addr_t addr, word_t entries);
            cpu_addr_t b = base(ch);
            wr(b+'h24,1);
            wr(b+'h2c,addr[31:0]);
            wr(b+'h30,addr[63:32]);
            wr(b+'h34,entries);
            rd(b+'h2c,addr[31:0]);
            rd(b+'h30,addr[63:32]);
            rd(b+'h34,entries);
        endtask

        task invalid_list(direction_t ch, ddr_addr_t addr, word_t entries);
            list_config(ch,addr,entries);
            wr(base(ch),3);
            result(ch,0,0,1,addr,0);
            mon.check_empty("invalid list header");
        endtask

        task dma_cases();
            ddr_addr_t top_entry = 64'hffff_ffff_ffff_fff0;
            ddr_addr_t table_addr = top_entry-16*16;
            ddr_addr_t max_table = 64'hffff_ffff_fff0_0010;
            ddr_addr_t data_addr = 64'h8080_1234_0000_8000;
            int before_cases = transfers;
            for (int c=0;c<2;c++) begin
                direction_t ch = direction_t'(c);
                job_t jobs[17];
                job_t bad = '{data_addr,3,'h2000,1,0};

                direct(ch,'{64'h6_ffff_ffe0,3,'h5ffe,10,$urandom});
                invalid_direct(ch,data_addr+3,3,'h2000,4);
                invalid_direct(ch,data_addr,3,'h2000,0);
                invalid_direct(ch,data_addr,3,'h2000,7);
                invalid_direct(ch,data_addr,3,'h2000,32'hffff_fffc);
                invalid_direct(ch,data_addr,2,'h2000,4);
                invalid_direct(ch,data_addr,5,'h2000,4);
                invalid_direct(ch,64'hffff_ffff_ffff_fffc,3,'h2000,8);
                invalid_direct(ch,data_addr,3,25'h1ff_ffff,8);

                invalid_list(ch,64'h100f,1);
                invalid_list(ch,64'h1000,0);
                invalid_list(ch,64'h1000,65536);
                invalid_list(ch,64'h1000,32'hffff_ffff);
                invalid_list(ch,top_entry,2);

                list_config(ch,max_table,65535);
                descriptor(max_table,bad,1);
                wr(base(ch),3);
                result(ch,0,0,1,bad.ddr,bad.first);
                mon.check_empty("maximum list stops at invalid entry zero");

                list_config(ch,table_addr,17);
                foreach (jobs[i]) begin
                    jobs[i] = '{64'hffff_ffff_fffe_fde0+32*i,3,25'h1ff_ff78+8*i,8,$urandom};
                    descriptor(table_addr+16*i,jobs[i],0);
                    predict_job(ch,jobs[i]);
                end
                wr(base(ch),3);
                result(ch,32,16);
                mon.check_empty("last descriptor at address limit");
                foreach (jobs[i]) contents(ch,jobs[i],1);
            end
            equal("DMA boundary results",transfers-before_cases,32);
            `uvm_info("DMA_BOUNDARY","both directions: invalid jobs, list limits and final descriptor",UVM_NONE)
        endtask
