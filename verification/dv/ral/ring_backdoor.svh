// Include once in each host HDL scope, after importing uvm_pkg and ring_ral_pkg
// and defining RING_DMA_DUT (relative instance) and RING_DMA_PATH (full name).
`include "dma_backdoor.svh"
`include "dma_uvm.svh"
`undef RING_DMA_DUT
`undef RING_DMA_PATH
