// Include alongside dma_backdoor.svh inside the testbench scope.
class dma_reg_backdoor extends uvm_reg_backdoor;
    local logic [32:0] addr;

    function new(logic [32:0] addr);
        super.new("dma_reg_backdoor");
        this.addr = addr;
    endfunction

    virtual task read(uvm_reg_item rw);
        bit ok;
        logic [31:0] data;
        do_pre_read(rw);
        dma_peek(addr, data, ok);
        rw.value[0] = data;
        rw.status = ok ? UVM_IS_OK : UVM_NOT_OK;
        do_post_read(rw);
    endtask

    virtual task write(uvm_reg_item rw);
        bit ok;
        do_pre_write(rw);
        dma_poke(addr, rw.value[0][31:0], ok);
        rw.status = ok ? UVM_IS_OK : UVM_NOT_OK;
        do_post_write(rw);
    endtask
endclass

function automatic void dma_connect_backdoor(ral_sys_ring_dma model);
    uvm_reg regs[$];
    model.get_registers(regs);
    foreach (regs[i]) begin
        uvm_reg_addr_t offset;
        dma_reg_backdoor bd;
        offset = regs[i].get_address(model.default_map) - model.default_map.get_base_addr();
        bd = new(offset[32:0]);
        regs[i].set_backdoor(bd);
    end
endfunction
