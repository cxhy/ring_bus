#ifndef RING_DMA_DRIVER_H
#define RING_DMA_DRIVER_H

#include "ring_dma.h"

#ifdef __cplusplus
extern "C" {
#endif

enum rb_dma_sync {
    RB_CLEAN, RB_PREPARE_OUTPUT, RB_RELEASE, RB_ACQUIRE, RB_INVALIDATE
};

struct rb_dma_ops {
    bool (*try_lock)(void *);
    void (*unlock)(void *);
    bool (*load)(void *, uint64_t offset, uint32_t *data);
    rb_dma_store store;
    bool (*sync)(void *, enum rb_dma_sync, uint64_t ddr, uint32_t bytes);
    bool (*reset_confirmed)(void *);
};

struct rb_dma_window { uint64_t first, last; };

struct rb_dma_job {
    enum rb_dma_start mode;
    struct rb_dma_desc direct;
    const uint8_t *table;  /* Immutable little-endian bytes mapped at table_ddr. */
    uint64_t table_ddr;
    uint32_t count;
};

struct rb_dma_snapshot {
    uint32_t status, index, progress, err_code, err_ring_word;
    uint64_t err_ddr;
    uint32_t irq_en, irq_status;
    bool complete;
};

enum rb_dma_result {
    RB_OK, RB_FAILED, RB_INVALID, RB_OCCUPIED, RB_IO,
    RB_TIMEOUT, RB_UNCERTAIN, RB_BLOCKED
};

struct rb_dma_driver {
    const struct rb_dma_ops *ops;
    void *bus;
    enum rb_dma_channel channel;
    unsigned nodes;
    uint64_t targets;
    struct rb_dma_window m0, m1;
    bool interrupt;
    /* Private state, initially zero. One persistent instance per channel. */
    bool quarantined;
    struct rb_dma_job held;
};

void rb_dma_encode(uint8_t out[16], const struct rb_dma_desc *desc);
enum rb_dma_result rb_dma_run(struct rb_dma_driver *driver, const struct rb_dma_job *job,
                              uint32_t polls, struct rb_dma_snapshot *snapshot);
enum rb_dma_result rb_dma_after_reset(struct rb_dma_driver *driver);

#ifdef __cplusplus
}
#endif
#endif
