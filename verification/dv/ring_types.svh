typedef enum {RB_OK, RB_INVALID, RB_PASSIVE, RB_BUSY, RB_RESET, RB_TIMEOUT,
              RB_BUS_ERROR, RB_DMA_ERROR, RB_BLOCKED} ring_status;
typedef enum bit {RB_IN, RB_OUT} ring_dir;
typedef logic [31:0] ring_word;
typedef bit [63:0] ring_addr;
typedef struct {
    ring_addr ddr;
    int unsigned node;
    int unsigned first;
    int unsigned bytes;
} ring_job;
typedef struct {
    bit complete;
    ring_word status, progress, index, code, error_word, irq_en, pending;
    logic [63:0] error_ddr;
} ring_result;

virtual class ring_state;
    pure virtual function bit in_reset();
    pure virtual function int unsigned epoch();
    pure virtual function logic [1:0] irq();
endclass

class ring_bus_item extends uvm_sequence_item;
    `uvm_object_utils(ring_bus_item)
    bit wr;
    ring_addr addr;
    ring_word data;
    ring_status status = RB_BUS_ERROR;
    local ring_state source;
    local int unsigned generation;
    local bit during_reset;

    function void stamp(ring_state signals);
        if (signals == null) `uvm_fatal("RB_SEQ","Missing reset source")
        source = signals;
        generation = source.epoch();
        during_reset = source.in_reset();
    endfunction

    function bit canceled();
        if (source == null) `uvm_fatal("RB_SEQ","Missing reset stamp on CPU item")
        return during_reset || source.in_reset() || source.epoch() != generation;
    endfunction

    function new(string name = "ring_bus_item");
        super.new(name);
    endfunction
endclass

virtual class ring_cpu;
    pure virtual task access(input bit wr, input ring_addr addr,
                             inout ring_word data, output ring_status status);
endclass

virtual class ring_memory;
    pure virtual task access(input bit wr, input ring_addr addr,
                             inout ring_word data, output ring_status status);
endclass

class ring_config extends uvm_object;
    `uvm_object_utils(ring_config)
    uvm_active_passive_enum mode = UVM_PASSIVE;
    ring_cpu cpu;
    ring_memory mem;
    ring_state signals;
    ring_addr base;
    int unsigned nodes = 5;
    bit [63:0] targets = 64'h8;
    ring_addr m0_first, m0_last, m1_first, m1_last;

    static function bit valid_base(ring_addr addr);
        return addr[11:0] == 0 && addr <= 64'hffff_fffe_0000_0000;
    endfunction

    function bit valid();
        ring_addr last;
        if (mode == UVM_PASSIVE) return cpu == null && mem == null;
        if (cpu == null || signals == null || nodes < 4 || nodes > 63 ||
            (targets >> nodes) != 0 || targets[2:0] != 0 || !valid_base(base)) return 0;
        last = base + 64'h1_ffff_ffff;
        return valid_window(m0_first, m0_last, last) && valid_window(m1_first, m1_last, last);
    endfunction

    local function bit valid_window(ring_addr lo, ring_addr hi, ring_addr last);
        return lo <= hi && lo[1:0] == 0 && hi[1:0] == 3 && (hi < base || lo > last);
    endfunction

    function new(string name = "ring_config");
        super.new(name);
    endfunction
endclass
