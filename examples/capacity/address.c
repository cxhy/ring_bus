#include "rb_capacity.h"
#include <stdio.h>

int main(void)
{
    struct rb_location loc;
    struct rb_dma_desc desc;
    if (rb_dma_offset(RB_DMA_IN, RB_STATUS) != 0x20004 ||
        !rb_locate(4, 0x1fffc, &loc) || loc.page || loc.offset != 0x9fffc ||
        rb_locate(4, 0x20000, &loc) || rb_locate(5, 0, &loc) ||
        !rb_locate(7, 0xfffc, &loc) || loc.page || loc.offset != 0xefffc ||
        !rb_locate(7, 0x10000, &loc) || loc.page != 1 || loc.offset != 0xf0000 ||
        !rb_locate(7, 0x3ffffc, &loc) || loc.page != 63 || loc.offset != 0xffffc ||
        rb_locate(7, 0x400000, &loc) || rb_locate(7, 3, &loc)) {
        fputs("FAIL CPU address boundaries\n", stderr);
        return 1;
    }
    uint64_t ddr = UINT64_C(0x100000000);
    if (!rb_capacity_prepare(&desc, 8, 7, 0xfffff, ddr, 4) ||
        rb_capacity_prepare(&desc, 8, 7, 0xfffff, ddr, 8)) {
        fputs("FAIL DMA length at last word\n", stderr);
        return 1;
    }

    uint32_t x = 0x210004;
    if (!rb_locate(7, x, &loc) || loc.page != 33 || loc.offset != 0xf0004 ||
        loc.selector_offset != 0x1c ||
        !rb_capacity_prepare(&desc, 8, 7, x / 4, ddr, 4) ||
        desc.target != ((7u << 25) | 0x84001u)) {
        fputs("FAIL node 7 page 33\n", stderr);
        return 1;
    }
    printf("PASS page=%u offset=0x%llx word=0x%x\n", loc.page,
           (unsigned long long)loc.offset, desc.target & 0x1ffffffu);
    return 0;
}
