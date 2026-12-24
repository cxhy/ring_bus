`timescale 1ns/1ps
package ring_vip_pkg;
    import uvm_pkg::*;
    import uvmf_base_pkg::*;
    import svt_uvm_pkg::*;
    import svt_axi_uvm_pkg::*;
    `include "uvm_macros.svh"

    class ddr_response extends svt_axi_slave_base_sequence;
        `uvm_object_utils(ddr_response)
        virtual rb_io io;
        bit write_port;

        function new(string name = "ddr_response");
            super.new(name);
        endfunction

        virtual task body();
            svt_axi_slave_transaction tr;
            svt_configuration base_cfg;
            p_sequencer.get_cfg(base_cfg);
            if (!$cast(cfg,base_cfg)) `uvm_fatal("DDR","Missing port configuration")
            sink_responses();
            forever begin
                p_sequencer.response_request_port.peek(tr);
                if (tr.get_transmitted_channel() !=
                    (write_port ? svt_axi_transaction::WRITE : svt_axi_transaction::READ))
                    `uvm_fatal("DDR_DIRECTION",get_full_name())
                if (tr.burst_type != svt_axi_transaction::INCR ||
                    tr.burst_size != svt_axi_transaction::BURST_SIZE_32BIT ||
                    tr.addr[1:0] != 0 || !(tr.burst_length inside {[1:8]}))
                    `uvm_fatal("DDR_REQUEST",tr.sprint())
                if (!tr.randomize() with {
                    bresp == svt_axi_transaction::OKAY;
                    foreach (rresp[i]) rresp[i] == svt_axi_transaction::OKAY;
                }) `uvm_fatal("DDR_RESPONSE",tr.sprint())
                if (write_port) begin
                    if (io.inject_b && io.error_addr == tr.addr) tr.bresp = svt_axi_transaction::SLVERR;
                end else begin
                    for (int i=0; i<tr.burst_length; i++) begin
                        bit [63:0] a = tr.addr + 4*i;
                        if (!io.ddr.exists(a)) `uvm_fatal("DDR_READ",$sformatf("uninitialized %h",a))
                        tr.data[i] = io.ddr[a];
                        if (io.inject_r && io.error_addr == a) tr.rresp[i] = svt_axi_transaction::SLVERR;
                    end
                end
                tr.suspend_response = write_port ? io.hold_b : io.hold_r;
                if (tr.suspend_response) begin
                    automatic svt_axi_slave_transaction held = tr;
                    fork
                        begin
                            wait (!io.rst_n || !(write_port ? io.hold_b : io.hold_r));
                            if (io.rst_n) held.suspend_response = 0;
                        end
                    join_none
                end
                start_item(tr);
                finish_item(tr);
            end
        endtask
    endclass

    class ring_env extends uvmf_environment_base #(svt_axi_system_configuration);
        `uvm_component_utils(ring_env)
        virtual rb_io io;
        svt_axi_system_env axi;
        ddr_response m0_read, m1_write;

        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction

        function void configure_port(svt_axi_port_configuration port_cfg, int addr_width);
            port_cfg.axi_interface_type = svt_axi_port_configuration::AXI4;
            port_cfg.is_active = 1;
            port_cfg.protocol_checks_enable = 1;
            port_cfg.addr_width = addr_width;
            port_cfg.data_width = 32;
            port_cfg.id_width = 4;
        endfunction

        function void build_phase(uvm_phase phase);
            svt_axi_system_configuration cfg;
            super.build_phase(phase);
            cfg = svt_axi_system_configuration::type_id::create("cfg");
            cfg.num_masters = 1;
            cfg.num_slaves = 2;
            cfg.system_monitor_enable = 0;
            cfg.create_sub_cfgs(1,2);
            configure_port(cfg.master_cfg[0],33);
            foreach (cfg.slave_cfg[i]) configure_port(cfg.slave_cfg[i],64);
            set_config(cfg);
            uvm_config_db#(svt_axi_system_configuration)::set(this,"axi","cfg",configuration);
            axi = svt_axi_system_env::type_id::create("axi",this);
            m0_read = ddr_response::type_id::create("m0_read");
            m1_write = ddr_response::type_id::create("m1_write");
            m0_read.io = io;
            m1_write.io = io;
            m1_write.write_port = 1;
        endfunction

        task run_phase(uvm_phase phase);
            fork
                m0_read.start(axi.slave[0].sequencer);
                m1_write.start(axi.slave[1].sequencer);
            join
        endtask
    endclass

    class cpu_burst extends svt_axi_master_base_sequence;
        `uvm_object_utils(cpu_burst)
        bit writing;
        bit [32:0] address;
        bit [3:0] axi_id = 4'h5;
        svt_axi_transaction::burst_type_enum burst = svt_axi_transaction::INCR;
        logic [31:0] words[];
        bit [3:0] strobes[];
        logic [1:0] responses[];

        function new(string name = "cpu_burst");
            super.new(name);
        endfunction

        virtual task body();
            svt_axi_master_transaction item, reply;
            svt_configuration base_cfg;
            p_sequencer.get_cfg(base_cfg);
            item = svt_axi_master_transaction::type_id::create("cpu_item");
            if (!$cast(item.port_cfg, base_cfg)) `uvm_fatal("CPU", "Missing AXI port configuration")
            if (!(words.size() inside {[1:256]})) `uvm_fatal("CPU", "Invalid number of AXI beats")
            if (strobes.size() && strobes.size() != words.size())
                `uvm_fatal("CPU", "Strobe count must match write beat count")
            item.xact_type = writing ? svt_axi_transaction::WRITE : svt_axi_transaction::READ;
            item.addr = address;
            item.id = axi_id;
            item.burst_type = burst;
            item.burst_size = svt_axi_transaction::BURST_SIZE_32BIT;
            item.burst_length = words.size();
            item.atomic_type = svt_axi_transaction::NORMAL;
            item.data = new[words.size()];
            item.data_user = new[words.size()];
            if (writing) begin
                item.wstrb = new[words.size()];
                item.wvalid_delay = new[words.size()];
                foreach (words[i]) begin
                    item.data[i] = words[i];
                    item.wstrb[i] = strobes.size() ? strobes[i] : 4'hf;
                end
            end else begin
                item.rresp = new[words.size()];
                item.rready_delay = new[words.size()];
            end
            start_item(item);
            finish_item(item);
            get_response(rsp);
            if (!$cast(reply, rsp)) `uvm_fatal("CPU", "Missing AXI response")
            if (reply.id != axi_id || (!writing && (reply.data.size() != words.size() ||
                reply.rresp.size() != words.size()))) `uvm_fatal("CPU","Response ID or length mismatch")
            responses = new[writing ? 1 : words.size()];
            if (writing) responses[0] = reply.bresp;
            else foreach (words[i]) begin
                words[i] = reply.data[i];
                responses[i] = reply.rresp[i];
            end
        endtask
    endclass

endpackage
