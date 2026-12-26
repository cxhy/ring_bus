# 从 CPU 启动搬运

新集成优先使用[通道独占驱动](driver.md)。本页的低层配置接口仍供已有调用方与测试使用。

默认配置的 [AXI4 顶层](../docs/spec/axi4-bridge.md)与原有单字入口使用相同的局部字节偏移。显式配置容量时请用[实例导出目录](../integration/capacity/README.md)中的头文件和驱动。验证时可直接用 [C++ 总线后端](../verification/axi4/example.cpp) 的 `Bus::store` 作为写回调。

[ring_dma.h](ring_dma.h) 提供字节偏移、任务编码和启动写序列。两种模式都使用相同的方向约定。IN 从 DDR 搬入环上资源，OUT 将数据搬回 DDR。详见[寄存器和错误码](../docs/spec/axi-dma.md)。

实现 `rb_dma_store` 时，将系统分配的 Slave 基址加上函数传入的偏移，写入一个完整的 32 位字。收到成功写响应才返回 true。以下示例用 `store` 和 `bus` 代表该函数和平台上下文。一个通道同一时刻只交给一个软件调用方。确认通道空闲后再配置。

## 读回状态寄存器

节点 3 的环网字地址 0x28 对应节点内字节偏移 0xA0。以下任务将读出的 32 位值写入 DDR 总线地址 0x100000000。

```c
struct rb_dma_desc task;
bool started = rb_dma_prepare(&task, 5, 3, 0x28, UINT64_C(0x100000000), 4) &&
               rb_dma_direct(store, bus, RB_DMA_OUT, &task);
```

`started` 表示启动写入成功。通过 `rb_dma_offset(RB_DMA_OUT, RB_STATUS)` 查询结果。看到 RB_DONE 后按平台要求完成缓存同步，再读取 DDR。若返回 RB_ERROR，先保存错误地址和进度，防止下一次启动清除现场。

## 先写表再启用

假设节点 3 的表从字地址 0x1000 开始，节点 4 的寄存器 0x28 控制启用。DDR 数据区已准备好表内容和独立的启用值。把以下数组放在 16 字节对齐的 DDR 地址 `list_bus_addr`，每个 32 位字段用小端存放。

```c
struct rb_dma_desc list[2];
bool valid = rb_dma_prepare(&list[0], 5, 3, 0x1000, table_bus_addr, 128) &&
             rb_dma_prepare(&list[1], 5, 4, 0x28, enable_bus_addr, 4);
```

仅当 valid 为 true 时才把列表发布给 DMA。确认数据和描述符已对 DMA 可见，按平台要求执行屏障，然后调用 `rb_dma_list(store, bus, RB_DMA_IN, list_bus_addr, 2)`。表内容搬运失败时，控制器不会执行启用写。表的已提交前缀仍可能生效。需要原子切换时由目标提供备用表。

`rb_dma_prepare` 检查编号、地址、长度和整字边界。它不能检查目标是否实例化、寄存器是否有副作用或地址是否有权限。列表和输出缓冲区需分开，避免覆盖仍未读取的描述符。DDR 总线地址由平台提供，不能直接使用 CPU 虚拟地址。

[可执行示例](../verification/axi_host/calls.c) 使用 C11 构造任务。[引脚模型](../verification/axi_host/host.cpp) 实现写回调和 DDR 应答。在项目根运行 `bash verification/axi_host/run.sh` 可验证实际寄存器访问及双向数据读回。
