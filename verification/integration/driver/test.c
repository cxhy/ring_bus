#include "ring_dma_driver.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

#define BASE UINT64_C(0x100000000)
#define LAST (BASE + 0xffff)

static struct rb_dma_driver driver;
static struct rb_dma_job direct;
static struct rb_dma_snapshot snapshot;
static struct {
    bool locked, confirmed, inject_owner, error, lose_start, bad_w1c;
    uint32_t regs[18], starts, clears, busy_reads, diagnostics, loads;
    unsigned fail_read, fail_sync;
    char events[128];
    uint64_t addr[128];
    uint32_t bytes[128];
} hw;

static bool try_lock(void *bus)
{
    assert(bus == &hw);
    if (hw.locked)
        return false;
    hw.locked = true;
    return true;
}

static void unlock(void *bus)
{
    assert(bus == &hw && hw.locked);
    hw.locked = false;
}

static bool confirmed(void *bus)
{
    assert(bus == &hw && hw.locked);
    return hw.confirmed;
}

static void record(char event, uint64_t addr, uint32_t bytes)
{
    size_t i = strlen(hw.events);
    assert(i + 1 < sizeof hw.events);
    hw.events[i] = event;
    hw.addr[i] = addr;
    hw.bytes[i] = bytes;
}

static bool sync_memory(void *bus, enum rb_dma_sync op, uint64_t addr, uint32_t bytes)
{
    assert(bus == &hw && hw.locked);
    record("CPRAI"[op], addr, bytes);
    return hw.fail_sync != (unsigned)op + 1;
}

static unsigned reg_offset(void *bus, uint64_t offset)
{
    assert(bus == &hw && hw.locked);
    assert((offset >> 27) == driver.channel);
    assert((offset & 0x7ffffffu) <= 0x44 && !(offset & 3));
    return offset & 0x7ffffffu;
}

static bool store(void *bus, uint64_t offset, uint32_t value)
{
    unsigned reg = reg_offset(bus, offset);
    if (hw.inject_owner && reg == RB_DDR_LO) {
        hw.inject_owner = false;
        struct rb_dma_snapshot other;
        struct rb_dma_job conflict = direct;
        conflict.direct.ddr_lo = 0x2220;
        assert(rb_dma_run(&driver, &conflict, 2, &other) == RB_OCCUPIED);
    }
    if (reg == RB_CTRL) {
        assert(value == RB_DIRECT || value == RB_LIST);
        record('S', 0, 0);
        ++hw.starts;
        hw.regs[RB_STATUS / 4] = RB_BUSY;
        hw.diagnostics = 0;
        return !hw.lose_start;
    }
    if (reg == RB_IRQ_STATUS) {
        assert(value == 1 && hw.regs[reg / 4] == 1 && hw.diagnostics == 0xff);
        ++hw.clears;
        record('W', 0, 0);
        value = hw.bad_w1c;
    }
    hw.regs[reg / 4] = value;
    return true;
}

static bool load(void *bus, uint64_t offset, uint32_t *value)
{
    unsigned reg = reg_offset(bus, offset);
    ++hw.loads;
    if (hw.starts && hw.fail_read == reg)
        return false;
    bool running = reg == RB_STATUS && hw.regs[reg / 4] == RB_BUSY && hw.starts;
    if (running && hw.busy_reads) {
        --hw.busy_reads;
    } else if (running) {
        hw.regs[reg / 4] = hw.error ? RB_ERROR : RB_DONE;
        hw.regs[RB_IRQ_STATUS / 4] = 1;
        hw.regs[RB_PROGRESS / 4] = hw.error ? 0 : 32;
        if (hw.error) {
            hw.regs[RB_INDEX / 4] = 1;
            hw.regs[RB_ERR_CODE / 4] = 7;
            hw.regs[RB_ERR_DDR_LO / 4] = 0xffe0;
            hw.regs[RB_ERR_DDR_HI / 4] = 1;
            hw.regs[RB_ERR_RING_WORD / 4] = 4096;
        }
    }
    static const unsigned diag[] = {RB_INDEX, RB_PROGRESS, RB_ERR_CODE, RB_ERR_DDR_LO,
                                    RB_ERR_DDR_HI, RB_ERR_RING_WORD, RB_IRQ_EN, RB_IRQ_STATUS};
    if (hw.regs[RB_IRQ_STATUS / 4])
        for (unsigned i = 0; i < 8; ++i)
            if (reg == diag[i])
                hw.diagnostics |= 1u << i;
    *value = hw.regs[reg / 4];
    return true;
}

static const struct rb_dma_ops ops = {try_lock, unlock, load, store, sync_memory, confirmed};

static void setup(enum rb_dma_channel channel)
{
    memset(&hw, 0, sizeof hw);
    driver = (struct rb_dma_driver){
        .ops = &ops, .bus = &hw, .channel = channel, .nodes = 63,
        .targets = UINT64_C(1) << 62, .m0 = {BASE, LAST}, .m1 = {BASE + 256, LAST},
        .interrupt = true
    };
    direct = (struct rb_dma_job){.mode = RB_DIRECT};
    assert(rb_dma_prepare(&direct.direct, 63, 62, 4096, LAST - 31, 32));
}

static enum rb_dma_result run(const struct rb_dma_job *job)
{
    enum rb_dma_result result = rb_dma_run(&driver, job, 3, &snapshot);
    assert(!hw.locked);
    return result;
}

static void test_direct(void)
{
    setup(RB_DMA_IN);
    hw.inject_owner = true;
    hw.busy_reads = 2;
    assert(run(&direct) == RB_OK);
    assert(!hw.inject_owner && hw.regs[RB_DDR_LO / 4] == 0xffe0);
    assert(hw.starts == 1 && hw.clears == 1 && !strcmp(hw.events, "CRSAW"));
    assert(snapshot.complete && snapshot.status == RB_DONE && snapshot.progress == 32);
    assert(snapshot.irq_en && snapshot.irq_status && !hw.regs[RB_IRQ_STATUS / 4]);
    uint32_t loads = hw.loads;
    assert(rb_dma_run(&driver, &direct, 0, &snapshot) == RB_INVALID);
    assert(!snapshot.complete && !snapshot.status && !snapshot.progress);
    assert(hw.loads == loads && hw.starts == 1 && hw.clears == 1);

    setup(RB_DMA_OUT);
    driver.interrupt = false;
    assert(run(&direct) == RB_OK && !snapshot.irq_en);
    assert(!strcmp(hw.events, "PRSAIW") && hw.addr[4] == LAST - 31 && hw.bytes[4] == 32);
    loads = hw.loads;
    assert(rb_dma_run(&driver, NULL, 1, &snapshot) == RB_INVALID);
    assert(!snapshot.complete && !snapshot.status && !snapshot.progress);
    assert(hw.loads == loads && hw.starts == 1 && hw.clears == 1);

    setup(RB_DMA_IN);
    hw.regs[RB_IRQ_STATUS / 4] = 1;
    assert(run(&direct) == RB_OCCUPIED);
    hw.regs[RB_IRQ_STATUS / 4] = 0;
    hw.regs[RB_STATUS / 4] = RB_BUSY;
    assert(run(&direct) == RB_OCCUPIED && !hw.starts && !hw.clears && !hw.events[0]);
}

static void test_list(void)
{
    setup(RB_DMA_OUT);
    uint8_t bytes[32];
    struct rb_dma_job list = {.mode = RB_LIST, .table = bytes, .table_ddr = BASE, .count = 2};
    struct rb_dma_desc first = direct.direct;
    first.ddr_lo = 0x100;
    rb_dma_encode(bytes, &first);
    rb_dma_encode(bytes + 16, &direct.direct);
    const uint8_t expected[] = {0,1,0,0, 1,0,0,0, 0,16,0,124, 32,0,0,0};
    assert(!memcmp(bytes, expected, 16));
    hw.error = true;
    assert(run(&list) == RB_FAILED && hw.starts == 1 && hw.clears == 1);
    assert(!strcmp(hw.events, "PPCRSAIIW"));
    assert(hw.addr[2] == BASE && hw.bytes[2] == 32 && hw.addr[6] == BASE + 256);
    assert(hw.addr[7] == LAST - 31 && hw.regs[RB_DESC_COUNT / 4] == 2);
    assert(snapshot.complete && snapshot.status == RB_ERROR && snapshot.index == 1);
    assert(!snapshot.progress && snapshot.err_ddr == LAST - 31);
    assert(snapshot.err_ring_word == 4096 && snapshot.err_code == 7);

    setup(RB_DMA_IN);
    assert(run(&list) == RB_OK && !strcmp(hw.events, "CCCRSAW"));
    setup(RB_DMA_OUT);
    bytes[27] |= 0x80;
    assert(run(&list) == RB_INVALID);
    bytes[27] &= 0x7f;
    list.table_ddr = BASE + 0x110;
    assert(run(&list) == RB_INVALID);
    list.table_ddr = LAST - 15;
    assert(run(&list) == RB_INVALID);
    list.table_ddr = BASE + 4;
    assert(run(&list) == RB_INVALID);
    list.table_ddr = BASE;
    list.count = 65536;
    assert(run(&list) == RB_INVALID);
    list.count = 0;
    assert(run(&list) == RB_INVALID);
    assert(!hw.loads && !hw.events[0] && !hw.starts);
}

static void test_bounds(void)
{
    setup(RB_DMA_OUT);
    struct rb_dma_job invalid = direct;
    invalid.direct.target = (30u << 25) | 4096;
    assert(run(&invalid) == RB_INVALID);
    invalid.direct.target = (62u << 25) | 4095;
    assert(run(&invalid) == RB_INVALID);
    invalid = direct;
    invalid.direct.ddr_lo = 0;
    assert(run(&invalid) == RB_INVALID);
    invalid.direct.ddr_lo = 0xffe4;
    assert(run(&invalid) == RB_INVALID);
    invalid.direct.ddr_lo = 0xffdf;
    assert(run(&invalid) == RB_INVALID);
    driver.m1.last = UINT64_MAX;
    invalid.direct.ddr_hi = UINT32_MAX;
    invalid.direct.ddr_lo = UINT32_MAX - 27;
    assert(run(&invalid) == RB_INVALID && !hw.loads && !hw.events[0]);
    invalid.direct.ddr_lo = UINT32_MAX - 31;
    assert(run(&invalid) == RB_OK);
}

static void test_recovery(void)
{
    setup(RB_DMA_OUT);
    hw.busy_reads = 3;
    assert(run(&direct) == RB_TIMEOUT && !snapshot.complete);
    assert(hw.starts == 1 && !hw.clears && !strcmp(hw.events, "PRS"));
    unsigned loads = hw.loads;
    assert(run(&direct) == RB_BLOCKED && hw.starts == 1 && hw.loads == loads);
    assert(rb_dma_after_reset(&driver) == RB_BLOCKED);
    hw.confirmed = true;
    hw.busy_reads = 1;
    assert(rb_dma_after_reset(&driver) == RB_BLOCKED);
    memset(hw.regs, 0, sizeof hw.regs);
    direct.direct.ddr_lo = 0x400;
    assert(rb_dma_after_reset(&driver) == RB_OK && !strcmp(hw.events, "PRSAI"));
    assert(hw.addr[4] == LAST - 31 && hw.starts == 1);
    assert(run(&direct) == RB_OK && hw.starts == 2);

    setup(RB_DMA_IN);
    hw.lose_start = true;
    assert(run(&direct) == RB_UNCERTAIN && hw.starts == 1);
    assert(run(&direct) == RB_BLOCKED && hw.starts == 1);

    setup(RB_DMA_IN);
    hw.fail_read = RB_ERR_DDR_HI;
    assert(run(&direct) == RB_UNCERTAIN && !snapshot.complete && !hw.clears);
    assert(run(&direct) == RB_BLOCKED);

    setup(RB_DMA_OUT);
    hw.fail_sync = RB_RELEASE + 1;
    assert(run(&direct) == RB_IO && !hw.starts);
    hw.fail_sync = RB_INVALIDATE + 1;
    assert(run(&direct) == RB_UNCERTAIN && snapshot.complete && !hw.clears);
    assert(run(&direct) == RB_BLOCKED);

    setup(RB_DMA_IN);
    hw.bad_w1c = true;
    assert(run(&direct) == RB_UNCERTAIN && snapshot.complete && hw.clears == 1);
    assert(run(&direct) == RB_BLOCKED && hw.starts == 1);
}

int main(void)
{
    test_direct();
    test_list();
    test_bounds();
    test_recovery();
    puts("PASS DMA direct/list, ownership, windows, cache order, diagnostics and quarantine");
}
