#include "Vconsumer.h"
#include "ring_dma_driver.h"
#include "soc.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>

struct Register {
    rb_dma_reg reg;
    uint32_t offset;
    uint32_t mask;
    bool writable;
};
#include "offsets.inc"

static Vconsumer dut;
static unsigned cycles, accesses;

static void check(bool ok, const char *message) {
    if (!ok) {
        std::fprintf(stderr, "FAIL cycle=%u addr=0x%llx %s\n", cycles,
                     static_cast<unsigned long long>(dut.cpu_addr), message);
        std::exit(1);
    }
}

// Drive with the clock low and take all transfers from the same sampling edge.
static void tick() {
    check(++cycles < 50000, "timeout");
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
    if (dut.rst_n) check(!dut.fault, "link fault");
}

static uint32_t access(bool write, uint64_t addr, uint32_t value = 0, int resp = 0) {
    dut.cpu_addr = dut.cpu_base + addr;
    dut.eval();
    check(dut.cpu_hit, "CPU aperture");
    dut.wdata = value;
    dut.awvalid = dut.wvalid = write;
    dut.arvalid = !write;
    for (;;) {
        dut.eval();
        bool aw = dut.awready, w = dut.wready, ar = dut.arready;
        bool done = write ? dut.bvalid : dut.rvalid;
        int status = write ? dut.bresp : dut.rresp;
        uint32_t data = dut.rdata;
        check(!(write ? dut.rvalid : dut.bvalid), "unexpected response");
        tick();
        if (aw) dut.awvalid = 0;
        if (w) dut.wvalid = 0;
        if (ar) dut.arvalid = 0;
        if (done) {
            check(!dut.awvalid && !dut.wvalid && !dut.arvalid && status == resp, "AXI response");
            ++accesses;
            return data;
        }
    }
}

static bool locked, reset_done, use_list;
static rb_dma_driver drivers[2]{};

static bool store(void *bus, uint64_t offset, uint32_t data) {
    if (bus) {
        auto ch = static_cast<rb_dma_driver *>(bus)->channel;
        if (offset == rb_dma_offset(ch, RB_IRQ_STATUS))
            check(dut.irq == (ch == RB_DMA_IN ? 1 : 2), "IRQ routing before W1C");
    }
    access(true, offset, data);
    return true;
}

static bool coherent_memory_sync(void *, rb_dma_sync op, uint64_t addr, uint32_t bytes) {
    if (!locked) return false;
    if (op == RB_RELEASE || op == RB_ACQUIRE) return addr == 0 && bytes == 0;
    if (op == RB_CLEAN)
        return (addr == UINT64_C(0x100000020) && bytes == 32) ||
               (use_list && addr == UINT64_C(0x100001000) && bytes == 16);
    return (op == RB_PREPARE_OUTPUT || op == RB_INVALIDATE) &&
           addr == UINT64_C(0x200000040) && bytes == 32;
}

static const rb_dma_ops ops = {
    [](void *) { if (locked) return false; locked = true; return true; },
    [](void *) { locked = false; },
    [](void *, uint64_t offset, uint32_t *value) { *value = access(false, offset); return true; },
    store,
    coherent_memory_sync,
    [](void *) { return reset_done; }
};

static void transfer(rb_dma_channel ch, uint64_t ddr, bool interrupt = false) {
    auto &driver = drivers[ch - 1];
    rb_dma_job job{};
    rb_dma_desc task{};
    check(rb_dma_prepare(&task, driver.nodes, dut.target_id, 4096, ddr, 32), "prepare");
    job.mode = use_list ? RB_LIST : RB_DIRECT;
    job.direct = task;
    alignas(16) uint8_t table[16]{};
    if (use_list) {
        rb_dma_encode(table, &task);
        for (int i = 0; i < 4; ++i) {
            uint32_t word = 0;
            for (int b = 0; b < 4; ++b) word |= uint32_t(table[i*4+b]) << (8*b);
            dut.descriptor[i] = word;
        }
        job.table = table;
        job.table_ddr = UINT64_C(0x100001000);
        job.count = 1;
    }
    rb_dma_snapshot snapshot{};
    reset_done = false;
    auto result = rb_dma_run(&driver, &job, 16, &snapshot);
    check(!locked, "lock leak");
    if (interrupt) {
        check(result == RB_TIMEOUT && !use_list, "DDR timeout");
        check(ch == RB_DMA_IN ? dut.read_pending : dut.write_pending, "no pending response");
        unsigned before = accesses;
        check(rb_dma_run(&driver, &job, 16, &snapshot) == RB_BLOCKED, "automatic retry");
        check(rb_dma_after_reset(&driver) == RB_BLOCKED && before == accesses, "premature unlock");
        return;
    }
    check(snapshot.complete && snapshot.irq_status == 1 && !dut.irq, "IRQ snapshot / W1C");
    if (dut.fail_third) {
        check(result == RB_FAILED && snapshot.status == RB_ERROR && snapshot.err_code == 7 &&
              snapshot.err_ddr == ddr && snapshot.err_ring_word == 4096 &&
              snapshot.progress == 0 && dut.committed == 2, "partial write diagnosis");
    } else {
        check(result == RB_OK && snapshot.status == RB_DONE && snapshot.progress == 32,
              "transfer completion");
    }
}

static void reset(unsigned pending = 0) {
    dut.reset_req = 1;
    dut.clear_ack = 15;
    tick();
    tick();
    dut.reset_req = 0;
    tick();
    check(!dut.clear_req && !dut.rst_n, "stale clear acknowledgement");
    dut.clear_ack = 0;
    while (!dut.clear_req) tick();
    dut.clear_ack = 15 ^ pending;
    if (pending) {
        dut.hold_response = 0;
        for (unsigned n = 0; n < 256; ++n) {
            tick();
            check(!dut.rst_n && dut.clear_req && !dut.irq, "released before cancel");
            check(pending == 2 ? dut.read_pending : dut.write_pending, "lost queued response");
        }
    }
    dut.clear_ack = 15;
    while (dut.clear_req) tick();
    check(!dut.read_pending && !dut.write_pending && !dut.rst_n, "uncleared responses");
    dut.clear_ack = 0;
    while (!dut.rst_n) tick();
    tick();
    if (pending) {
        reset_done = true;
        check(rb_dma_after_reset(&drivers[pending == 2 ? 0 : 1]) == RB_OK, "reset recovery");
        reset_done = false;
    }
}

static void denied(rb_dma_channel ch, bool list, uint64_t addr) {
    auto reg = [ch](rb_dma_reg i) { return rb_dma_offset(ch, i); };
    reset();
    store(nullptr, reg(RB_IRQ_EN), 1);
    if (list) {
        check(rb_dma_list(store, nullptr, ch, addr, 1), "start denied list");
    } else {
        rb_dma_desc task{};
        check(rb_dma_prepare(&task, dut.target_id + 1, dut.target_id, 4096, addr, 32), "task");
        check(rb_dma_direct(store, nullptr, ch, &task), "start denied direct");
    }
    while (!dut.irq) tick();
    check(!dut.ddr_seen && access(false, reg(RB_STATUS)) == RB_ERROR, "DDR isolation");
    check(access(false, reg(RB_ERR_CODE)) == (list ? 2 : 3), "route error code");
    check(!access(false, reg(RB_PROGRESS)), "denied progress");
    if (ch == RB_DMA_OUT)
        check(!access(false, rb_dma_offset(RB_DMA_IN, RB_IRQ_EN)), "OUT self write");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    dut.clk = dut.awvalid = dut.wvalid = dut.arvalid = dut.hold_response = 0;
    dut.w_before_aw = argc == 2 && std::strcmp(argv[1], "+wfirst") == 0;
    use_list = argc == 2 && std::strcmp(argv[1], "+list") == 0;
    dut.fail_third = 0;
    reset();
    check(dut.cpu_base == RB_SOC_CPU_BASE && dut.target_id == RB_SOC_NODE_0, "manifest mismatch");
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        auto &d = drivers[ch - 1];
        d.ops = &ops;
        d.bus = &d;
        d.nodes = RB_SOC_NODES;
        d.channel = ch;
        d.targets = RB_SOC_TARGETS;
        d.m0 = {RB_SOC_M0_FIRST, RB_SOC_M0_LAST};
        d.m1 = {RB_SOC_M1_FIRST, RB_SOC_M1_LAST};
        d.interrupt = true;
    }
    if (argc == 2 && std::strcmp(argv[1], "+partial") == 0) {
        dut.fail_third = 1;
        transfer(RB_DMA_IN, UINT64_C(0x100000020));
        dut.fail_third = 0;
        std::puts("PASS third word failed, two committed, progress=0, snapshot before W1C");
        reset();
    }
    if (argc == 2 && std::strcmp(argv[1], "+routes") == 0) {
        for (uint64_t addr : {dut.cpu_base - 1, dut.cpu_base + (UINT64_C(1) << 33)}) {
            dut.cpu_addr = addr;
            dut.awvalid = dut.wvalid = dut.arvalid = 1;
            dut.eval();
            check(!dut.awready && !dut.wready && !dut.arready, "CPU miss handshake");
            dut.awvalid = dut.wvalid = dut.arvalid = 0;
            check(!dut.cpu_hit, "CPU alias");
        }
        for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
            denied(ch, true, dut.cpu_base);
            denied(ch, false, dut.cpu_base + rb_dma_offset(RB_DMA_IN, RB_IRQ_EN));
            denied(ch, false, UINT64_C(0x300000000));
        }
        std::puts("PASS CPU aperture, denied both descriptor sources and payloads, no DDR handshakes");
        reset();
    }
    if (argc == 2 && std::strcmp(argv[1], "+reset") == 0) {
        dut.hold_response = 1;
        transfer(RB_DMA_IN, UINT64_C(0x100000020), true);
        reset(2);
        transfer(RB_DMA_IN, UINT64_C(0x100000020));
        dut.hold_response = 1;
        transfer(RB_DMA_OUT, UINT64_C(0x200000040), true);
        reset(4);
        std::puts("PASS pending R and B each kept in reset for 256 clocks, then canceled");
    }
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        const uint64_t base = (ch == RB_DMA_IN ? DMA_IN : DMA_OUT);
        for (const auto &r : regs) {
            check(rb_dma_offset(ch, r.reg) == base + r.offset, "header/RALF offset mismatch");
            check(!access(false, base + r.offset), "CSR reset");
        }
        for (const auto &r : regs) {
            if (r.reg == RB_CTRL || r.reg == RB_IRQ_STATUS) continue;
            access(true, base + r.offset, ~0u, r.writable ? 0 : 2);
            check(access(false, base + r.offset) == (r.writable ? r.mask : 0), "CSR mask");
            if (r.writable) store(nullptr, base + r.offset, 0);
        }
        check(!access(false, base + 0x48, 0, 2), "unmapped CSR");
    }
    transfer(RB_DMA_IN, UINT64_C(0x100000020));
    uint64_t mem = (uint64_t(dut.target_id) << 27) + 0x4000;
    if (argc == 2 && std::strcmp(argv[1], "+truncate") == 0) {
        check(mem > UINT32_MAX, "need node 32 or above");
        mem = uint32_t(mem);
        check(!access(false, mem, 0, 2), "truncated read leaked data");
        std::printf("PASS truncated read hit missing node %u, SLVERR with zero data\n",
                    unsigned(mem >> 27));
        dut.final();
        return 0;
    }
    for (uint32_t i = 0; i < 8; ++i)
        check(access(false, mem + 4 * i) == (0x87654321u ^ (0x11000001u * i)), "peer readback");
    check(!access(false, mem + 32, 0, 2), "peer permission");
    transfer(RB_DMA_OUT, UINT64_C(0x200000040));
    check(dut.fetched == (use_list ? 2 : 0), "descriptor reads");
    check(dut.complete, "missing DMA or target beats");
    dut.final();
    std::printf("PASS target=%u cycles=%u accesses=%u csr_reset=36 DMA_IN=32 DMA_OUT=32 IRQ_W1C=2\n",
                unsigned(dut.target_id), cycles, accesses);
}
