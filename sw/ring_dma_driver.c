#include "ring_dma_driver.h"
#ifdef RB_DMA_HAS_CAPACITY
#include "rb_capacity.h"
#define prepare_target rb_capacity_prepare
#else
#define prepare_target rb_dma_prepare
#endif

void rb_dma_encode(uint8_t out[16], const struct rb_dma_desc *desc)
{
    uint32_t words[] = {desc->ddr_lo, desc->ddr_hi, desc->target, desc->length_bytes};
    for (unsigned i = 0; i < 16; ++i)
        out[i] = (uint8_t)(words[i / 4] >> (8 * (i % 4)));
}

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static struct rb_dma_desc item(const struct rb_dma_job *job, uint32_t index)
{
    if (job->mode == RB_DIRECT)
        return job->direct;
    const uint8_t *p = job->table + 16u * index;
    return (struct rb_dma_desc){le32(p), le32(p + 4), le32(p + 8), le32(p + 12)};
}

static uint64_t address(struct rb_dma_desc desc)
{
    return ((uint64_t)desc.ddr_hi << 32) | desc.ddr_lo;
}

static bool contains(struct rb_dma_window window, uint64_t first, uint32_t bytes)
{
    return bytes && first >= window.first && first <= window.last &&
           bytes - 1u <= window.last - first;
}

static bool valid_job(const struct rb_dma_driver *d, const struct rb_dma_job *job)
{
    if (job->mode == RB_LIST) {
        if (!job->table || !job->count || job->count > 65535 || (job->table_ddr & 15) ||
            !contains(d->m0, job->table_ddr, job->count * 16u))
            return false;
    } else if (job->mode != RB_DIRECT) {
        return false;
    }
    bool out = d->channel == RB_DMA_OUT;
    for (uint32_t i = 0; i < job->count; ++i) {
        struct rb_dma_desc desc = item(job, i), checked;
        unsigned node = desc.target >> 25;
        uint64_t addr = address(desc);
        if (!prepare_target(&checked, d->nodes, node, desc.target & 0x1ffffffu,
                            addr, desc.length_bytes) ||
            !(d->targets & (UINT64_C(1) << node)) ||
            !contains(out ? d->m1 : d->m0, addr, desc.length_bytes))
            return false;
        if (out && job->mode == RB_LIST &&
            addr <= job->table_ddr + (16u * job->count - 1u) &&
            job->table_ddr <= addr + (desc.length_bytes - 1u))
            return false;
    }
    return true;
}

static bool sync_payloads(struct rb_dma_driver *d, const struct rb_dma_job *job,
                          enum rb_dma_sync op)
{
    for (uint32_t i = 0; i < job->count; ++i) {
        struct rb_dma_desc desc = item(job, i);
        if (!d->ops->sync(d->bus, op, address(desc), desc.length_bytes))
            return false;
    }
    return true;
}

static bool acquire(struct rb_dma_driver *d)
{
    return d->ops->sync(d->bus, RB_ACQUIRE, 0, 0) &&
           (d->channel == RB_DMA_IN || sync_payloads(d, &d->held, RB_INVALIDATE));
}

static bool load(struct rb_dma_driver *d, enum rb_dma_reg reg, uint32_t *value)
{
    return d->ops->load(d->bus, rb_dma_offset(d->channel, reg), value);
}

static bool store(struct rb_dma_driver *d, enum rb_dma_reg reg, uint32_t value)
{
    return d->ops->store(d->bus, rb_dma_offset(d->channel, reg), value);
}

static bool capture(struct rb_dma_driver *d, struct rb_dma_snapshot *s)
{
    uint32_t lo, hi;
    if (!load(d, RB_INDEX, &s->index) || !load(d, RB_PROGRESS, &s->progress) ||
        !load(d, RB_ERR_CODE, &s->err_code) || !load(d, RB_ERR_DDR_LO, &lo) ||
        !load(d, RB_ERR_DDR_HI, &hi) || !load(d, RB_ERR_RING_WORD, &s->err_ring_word) ||
        !load(d, RB_IRQ_EN, &s->irq_en) || !load(d, RB_IRQ_STATUS, &s->irq_status))
        return false;
    s->err_ddr = ((uint64_t)hi << 32) | lo;
    s->complete = true;
    return true;
}

static enum rb_dma_result submit(struct rb_dma_driver *d, struct rb_dma_job job,
                                 uint32_t polls, struct rb_dma_snapshot *s)
{
    uint32_t status, pending;
    if (d->quarantined)
        return RB_BLOCKED;
    if (job.mode == RB_DIRECT)
        job.count = 1;
    if (!valid_job(d, &job))
        return RB_INVALID;
    if (!load(d, RB_STATUS, &status) || !load(d, RB_IRQ_STATUS, &pending))
        return RB_IO;
    if ((status & RB_BUSY) || pending)
        return RB_OCCUPIED;

    const struct rb_dma_ops *ops = d->ops;
    if (!sync_payloads(d, &job, d->channel == RB_DMA_IN ? RB_CLEAN : RB_PREPARE_OUTPUT) ||
        (job.mode == RB_LIST && !ops->sync(d->bus, RB_CLEAN, job.table_ddr, job.count * 16u)) ||
        !ops->sync(d->bus, RB_RELEASE, 0, 0))
        return RB_IO;

    /* A store can take effect even when its response never arrives. */
    d->held = job;
    d->quarantined = true;
    if (!store(d, RB_IRQ_EN, d->interrupt))
        return RB_UNCERTAIN;
    bool started = job.mode == RB_DIRECT
        ? rb_dma_direct(ops->store, d->bus, d->channel, &job.direct)
        : rb_dma_list(ops->store, d->bus, d->channel, job.table_ddr, job.count);
    if (!started)
        return RB_UNCERTAIN;

    for (uint32_t i = 0; i < polls; ++i) {
        if (!load(d, RB_STATUS, &s->status))
            return RB_UNCERTAIN;
        if (s->status == RB_BUSY)
            continue;
        if ((s->status != RB_DONE && s->status != RB_ERROR) ||
            !capture(d, s) || s->irq_status != 1 || s->irq_en != d->interrupt ||
            !acquire(d) || !store(d, RB_IRQ_STATUS, 1) ||
            !load(d, RB_IRQ_STATUS, &pending) || pending)
            return RB_UNCERTAIN;
        d->quarantined = false;
        return s->status == RB_DONE ? RB_OK : RB_FAILED;
    }
    return RB_TIMEOUT;
}

static bool configured(const struct rb_dma_driver *d)
{
    return d && d->ops && d->ops->try_lock && d->ops->unlock &&
           d->ops->load && d->ops->store && d->ops->sync && d->ops->reset_confirmed &&
           (d->channel == RB_DMA_IN || d->channel == RB_DMA_OUT);
}

enum rb_dma_result rb_dma_run(struct rb_dma_driver *d, const struct rb_dma_job *job,
                              uint32_t polls, struct rb_dma_snapshot *s)
{
    if (!s)
        return RB_INVALID;
    *s = (struct rb_dma_snapshot){0};
    if (!configured(d) || !job || !polls)
        return RB_INVALID;
    if (!d->ops->try_lock(d->bus))
        return RB_OCCUPIED;
    enum rb_dma_result result = submit(d, *job, polls, s);
    d->ops->unlock(d->bus);
    return result;
}

enum rb_dma_result rb_dma_after_reset(struct rb_dma_driver *d)
{
    if (!configured(d))
        return RB_INVALID;
    if (!d->ops->try_lock(d->bus))
        return RB_OCCUPIED;
    enum rb_dma_result result = RB_BLOCKED;
    uint32_t status, pending;
    if (!d->quarantined) {
        result = RB_OK;
    } else if (d->ops->reset_confirmed(d->bus) &&
               load(d, RB_STATUS, &status) && !status &&
               load(d, RB_IRQ_STATUS, &pending) && !pending && acquire(d)) {
        d->quarantined = false;
        result = RB_OK;
    }
    d->ops->unlock(d->bus);
    return result;
}
