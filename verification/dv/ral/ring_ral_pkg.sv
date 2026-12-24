`timescale 1ns/1ps
package ring_ral_pkg;
    import uvm_pkg::*;
    import ring_dv_pkg::*;
    `include "uvm_macros.svh"
    `include "ring_ral_model.svh"

    class ring_reg_adapter extends uvm_reg_adapter;
        local ring_state signals;

        function new(ring_state signals, string name = "ring_reg_adapter");
            super.new(name);
            this.signals = signals;
            provides_responses = 0;
            supports_byte_enable = 0;
        endfunction

        virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
            ring_bus_item req = ring_bus_item::type_id::create("req");
            if (rw.n_bits != 32 || rw.addr[1:0] != 0 || rw.byte_en[3:0] != 4'hf)
                `uvm_fatal("RING_RAL", "DMA CSR access requires an aligned full word")
            req.stamp(signals);
            req.wr = (rw.kind == UVM_WRITE);
            req.addr = rw.addr;
            req.data = rw.data[31:0];
            return req;
        endfunction

        virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
            ring_bus_item req;
            if (bus_item == null || !$cast(req, bus_item))
                `uvm_fatal("RING_RAL", "Expected ring_bus_item")
            rw.kind = req.wr ? UVM_WRITE : UVM_READ;
            rw.addr = req.addr;
            rw.data = req.data;
            rw.n_bits = 32;
            rw.byte_en = 'hf;
            rw.status = (req.status != RB_OK) ? UVM_NOT_OK :
                        ($isunknown(req.data) ? UVM_HAS_X : UVM_IS_OK);
        endfunction
    endclass

    function automatic void check_ring_base(ring_addr base);
        if ($bits(uvm_reg_addr_t) != 64 || !ring_config::valid_base(base))
            `uvm_fatal("RING_RAL", "Expected a page-aligned ring window in 64-bit address space")
    endfunction

    function automatic ral_sys_ring_dma add_ring_submap(uvm_reg_map parent_map,
                                                       uvm_reg_addr_t offset,
                                                       string name = "ring_dma");
        ral_sys_ring_dma model = new(name);
        if (parent_map == null || parent_map.get_parent().is_locked() ||
            parent_map.get_addr_unit_bytes() != 1 || parent_map.get_n_bytes(UVM_NO_HIER) != 4)
            `uvm_fatal("RING_RAL", "Expected an unlocked 32-bit byte-addressed map")
        if (offset > ~parent_map.get_base_addr() || offset[1:0] != 0)
            `uvm_fatal("RING_RAL", "Submap offset overflow or alignment error")
        check_ring_base(parent_map.get_base_addr() + offset);
        model.configure(parent_map.get_parent());
        model.build();
        parent_map.add_submap(model.default_map, offset);
        return model;
    endfunction

    class ring_parent_block extends uvm_reg_block;
        function new(string name);
            super.new(name);
            default_map = create_map("cpu", 0, 4, UVM_LITTLE_ENDIAN, 1);
        endfunction
    endclass

    class ring_ral extends uvm_object;
        ral_sys_ring_dma model;
        uvm_reg_block root;
        local ring_reg_adapter adapter;
        local ring_addr base;
        local bit nested;

        function new(string name = "ring_ral");
            super.new(name);
        endfunction

        function void build(ring_addr cpu_base, bit as_submap = 0);
            ring_parent_block parent;
            if (model != null)
                `uvm_fatal("RING_RAL", "Model already built")
            check_ring_base(cpu_base);
            base = cpu_base;
            nested = as_submap;
            if (nested) begin
                parent = new(get_name());
                root = parent;
                model = add_ring_submap(root.default_map, base);
            end else begin
                model = new(get_name());
                model.build();
                model.default_map.set_base_addr(base);
                root = model;
            end
            root.lock_model();
            root.reset();
        endfunction

        function void connect(uvm_sequencer #(ring_bus_item) seqr, ring_state signals, bit auto_predict = 1);
            if (root == null || adapter != null || seqr == null || signals == null)
                `uvm_fatal("RING_RAL", "Build first and connect one CPU sequencer exactly once")
            adapter = new(signals);
            root.default_map.set_sequencer(seqr, adapter);
            root.default_map.set_auto_predict(auto_predict);
        endfunction

        local task reject_poke(uvm_reg rg);
            uvm_status_e st;
            uvm_reg_data_t prior, actual;
            rg.peek(st, prior);
            if (st != UVM_IS_OK || prior !== 0)
                `uvm_fatal("RING_RAL", {"Unexpected reset state: ", rg.get_full_name()})
            rg.poke(st, 1);
            if (st != UVM_NOT_OK)
                `uvm_fatal("RING_RAL", {"Unprotected backdoor: ", rg.get_full_name()})
            // UVM 1.2 can predict a failed poke. Re-read the actual state.
            rg.peek(st, actual);
            if (st != UVM_IS_OK || actual !== prior || rg.get_mirrored_value() !== actual)
                `uvm_fatal("RING_RAL", {"Rejected poke changed state: ", rg.get_full_name()})
        endtask

        local task exercise(ral_block_dma_channel bank, ring_addr offset, bit [31:0] marker);
            uvm_status_e st;
            uvm_reg_data_t data;
            bit [31:0] changed = ~marker;
            uvm_reg rg = bank.DDR_LO;
            if (rg.get_address() != base + offset || rg.get_backdoor() == null)
                `uvm_fatal("RING_RAL", {"Address or backdoor mismatch: ", rg.get_full_name()})
            rg.write(st, marker, UVM_FRONTDOOR);
            if (st != UVM_IS_OK || rg.get_mirrored_value() !== marker)
                `uvm_fatal("RING_RAL", "Frontdoor write or prediction failed")
            rg.peek(st, data);
            if (st != UVM_IS_OK || data !== marker)
                `uvm_fatal("RING_RAL", "Backdoor did not see frontdoor write")
            rg.poke(st, changed);
            if (st != UVM_IS_OK)
                `uvm_fatal("RING_RAL", "Idle configuration poke failed")
            rg.read(st, data, UVM_FRONTDOOR);
            if (st != UVM_IS_OK || data !== changed)
                `uvm_fatal("RING_RAL", "Frontdoor did not see backdoor write")
            rg.write(st, 0, UVM_FRONTDOOR);
            if (st != UVM_IS_OK)
                `uvm_fatal("RING_RAL", "Configuration restore failed")
            rg.peek(st, data);
            if (st != UVM_IS_OK || data !== 0)
                `uvm_fatal("RING_RAL", "Configuration was not restored")
            reject_poke(bank.CTRL);
            reject_poke(bank.IRQ_STATUS);
            reject_poke(bank.STATUS);
        endtask

        task smoke(uvm_reg_predictor #(ring_bus_item) predictor = null);
            if (adapter == null || root.default_map.get_auto_predict() != (predictor == null))
                `uvm_fatal("RING_RAL", "Smoke requires exactly one prediction path")
            if (predictor != null && (predictor.map != root.default_map || predictor.adapter == null))
                `uvm_fatal("RING_RAL", "Predictor is not connected to this map")
            exercise(model.DMA_IN,  'h0800_0008, 32'h1357_2468);
            exercise(model.DMA_OUT, 'h1000_0008, 32'hace0_fdb9);
            `uvm_info("RING_RAL", $sformatf("PASS submap=%0b base=%016h frontdoor=6", nested, base), UVM_NONE)
        endtask
    endclass
endpackage
