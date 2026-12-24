#include "ring_dma.h"
#include <assert.h>
#include <stddef.h>

_Static_assert(sizeof(struct rb_dma_desc) == 16, "descriptor stride");

extern bool host_write(void *, uint64_t, uint32_t);
extern void ddr_store(void *, uint64_t, uint32_t);

void submit_table(void *bus, int export_data)
{
    enum rb_dma_channel channel = export_data ? RB_DMA_OUT : RB_DMA_IN;
    uint64_t list = export_data ? UINT64_MAX - 31 : UINT64_C(0x2fffffff0);
    uint64_t data = export_data ? UINT64_C(0x400000ff4) : UINT64_C(0x1fffffff8);
    struct rb_dma_desc desc[2];
    assert(rb_dma_prepare(&desc[0], 63, 62, 0x1ffc, data, 80));
    assert(rb_dma_prepare(&desc[1], 63, 62, 0x28, data + 80, 4));
    for (unsigned i = 0; i < 2; ++i) {
        uint64_t at = list + 16 * i;
        ddr_store(bus, at, desc[i].ddr_lo);
        ddr_store(bus, at + 4, desc[i].ddr_hi);
        ddr_store(bus, at + 8, desc[i].target);
        ddr_store(bus, at + 12, desc[i].length_bytes);
    }
    assert(host_write(bus, rb_dma_offset(channel, RB_IRQ_EN), 1));
    assert(rb_dma_list(host_write, bus, channel, list, 2));
}

void submit_last_word(void *bus, int export_data)
{
    struct rb_dma_desc task;
    enum rb_dma_channel channel = export_data ? RB_DMA_OUT : RB_DMA_IN;
    assert(!rb_dma_prepare(&task, 63, 62, 0x1ffffff, 0, 8));
    assert(!rb_dma_prepare(&task, 63, 62, 0x1000, UINT64_MAX - 3, 8));
    assert(!rb_dma_prepare(&task, 63, 62, 0x28, 0, 8));
    assert(!rb_dma_prepare(&task, 63, 63, 0x28, 0, 4));
    assert(!rb_dma_list(host_write, bus, channel, UINT64_MAX - 15, 2));
    assert(rb_dma_prepare(&task, 63, 62, 0x1ffffff, UINT64_MAX - 3, 4));
    assert(rb_dma_direct(host_write, bus, channel, &task));
}
