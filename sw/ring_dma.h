#ifndef RING_DMA_H
#define RING_DMA_H

#include <stdbool.h>
#include <stdint.h>

#define RB_SLOT_BYTES UINT64_C(134217728)

enum rb_dma_channel { RB_DMA_IN = 1, RB_DMA_OUT = 2 };
enum rb_dma_reg {
    RB_CTRL = 0x00, RB_STATUS = 0x04, RB_DDR_LO = 0x08, RB_DDR_HI = 0x0c,
    RB_NODE = 0x10, RB_RING_WORD = 0x14, RB_LENGTH_BYTES = 0x18, RB_PROGRESS = 0x1c,
    RB_ERR_CODE = 0x20, RB_IRQ_EN = 0x24, RB_IRQ_STATUS = 0x28, RB_DESC_LO = 0x2c,
    RB_DESC_HI = 0x30, RB_DESC_COUNT = 0x34, RB_INDEX = 0x38, RB_ERR_DDR_LO = 0x3c,
    RB_ERR_DDR_HI = 0x40, RB_ERR_RING_WORD = 0x44
};
enum rb_dma_status { RB_BUSY = 1, RB_DONE = 2, RB_ERROR = 4 };
enum rb_dma_start { RB_DIRECT = 1, RB_LIST = 3 };

static inline uint64_t rb_dma_offset(enum rb_dma_channel channel, enum rb_dma_reg reg)
{
    return (uint64_t)channel * RB_SLOT_BYTES + reg;
}

/* Store each word little-endian. Align the array's DDR address to 16 bytes. */
struct rb_dma_desc {
    uint32_t ddr_lo, ddr_hi, target, length_bytes;
};

static inline bool rb_dma_prepare(struct rb_dma_desc *desc, unsigned nodes,
                                  unsigned node, uint32_t word, uint64_t ddr,
                                  uint32_t bytes)
{
    if (nodes < 4 || nodes > 63 || node < 3 || node >= nodes ||
        bytes == 0 || (bytes & 3) || (ddr & 3) ||
        (word < 4096 && bytes != 4) ||
        ddr > UINT64_MAX - (bytes - 1) ||
        (uint64_t)word + bytes / 4 > (UINT64_C(1) << 25))
        return false;

    desc->ddr_lo = (uint32_t)ddr;
    desc->ddr_hi = (uint32_t)(ddr >> 32);
    desc->target = (node << 25) | word;
    desc->length_bytes = bytes;
    return true;
}

/* The caller serializes channel configuration. Each store waits for BRESP. */
typedef bool (*rb_dma_store)(void *bus, uint64_t offset, uint32_t value);

static inline bool rb_dma_direct(rb_dma_store store, void *bus, enum rb_dma_channel ch,
                                 const struct rb_dma_desc *task)
{
    return store(bus, rb_dma_offset(ch, RB_DDR_LO), task->ddr_lo) &&
           store(bus, rb_dma_offset(ch, RB_DDR_HI), task->ddr_hi) &&
           store(bus, rb_dma_offset(ch, RB_NODE), task->target >> 25) &&
           store(bus, rb_dma_offset(ch, RB_RING_WORD), task->target & 0x1ffffffu) &&
           store(bus, rb_dma_offset(ch, RB_LENGTH_BYTES), task->length_bytes) &&
           store(bus, rb_dma_offset(ch, RB_CTRL), RB_DIRECT);
}

static inline bool rb_dma_list(rb_dma_store store, void *bus, enum rb_dma_channel ch,
                               uint64_t base, uint32_t count)
{
    if ((base & 15) || count == 0 || count > 65535 ||
        base > UINT64_MAX - (16 * count - 1))
        return false;

    return store(bus, rb_dma_offset(ch, RB_DESC_LO), (uint32_t)base) &&
           store(bus, rb_dma_offset(ch, RB_DESC_HI), (uint32_t)(base >> 32)) &&
           store(bus, rb_dma_offset(ch, RB_DESC_COUNT), count) &&
           store(bus, rb_dma_offset(ch, RB_CTRL), RB_LIST);
}

#endif
