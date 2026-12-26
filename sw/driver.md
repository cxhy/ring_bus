# 双 DMA 的独占提交与故障恢复

默认配置把 [ring_dma_driver.c](ring_dma_driver.c) 按 C11 编译。C 和 C++ 调用方都包含 [ring_dma_driver.h](ring_dma_driver.h)。每个物理通道只建立一个长期存在的 `rb_dma_driver`，初次使用前清零。调用 `rb_dma_run` 同步等待，返回值决定何时可以收回 DMA 缓冲区。

若指定了 `DEVICES`，请先[按实际桥实例导出](../integration/capacity/README.md)，在同一输出目录编译驱动并取用头文件。该驱动按实例计算 DMA 寄存器地址，并在提交前检查全部描述符的物理范围。直接调用 `rb_dma_prepare` 只校验协议格式。需要容量预检时用 `rb_capacity_prepare`。不要混用默认头文件和实例驱动。

## 接入平台

1. 填写 `channel`、`nodes` 和 `targets`。位图的第 n 位允许访问业务节点 n。只开放实际存在且允许该方向访问的节点。平台另行检查目标页权限、寄存器读写副作用和多通道操作顺序。
2. 将 M0 的读窗口和 M1 的写窗口填入 `m0`、`m1`。每个窗口都用包含首尾字节的 64 位 DMA 总线地址表示。窗口须与互连的 DDR 路由一致。两个方向都从 M0 读取描述符。驱动检查每一项的完整数据范围，OUT 与本次表的任何字节重叠都会被拒绝。
3. 设置 `ops` 和 `bus`。所有回调共用本通道的 `bus`。配置和回调在上下文存续期间保持不变。平台通过 `try_lock` 和 `unlock` 串行化该通道，锁覆盖预检、设置、等待、采错、清中断和恢复。使用可等待的任务上下文。禁止其他 CPU、调试器和环上写者绕过该锁直接配置通道。
4. `load` 和 `store` 将完整局部字节偏移加到系统基址上，按顺序访问 32 位整字。每笔得到成功总线响应才返回 true。写 CTRL 的响应丢失时，任务可能已经启动。平台应限制每笔 MMIO 等待时间。若 CPU 访问可能永久挂起，另设独立的监控和复位路径。
5. `interrupt` 控制 IRQ_EN。驱动会轮询 STATUS，即使开启中断也由提交方读取并清除事件。中断处理程序不得抢先清位或启动下一笔。可在等待期间屏蔽中断线，避免电平持续触发。

`sync(bus, op, ddr, bytes)` 在相应操作完成后返回 true。平台负责 DMA 地址与 CPU 映射的对应关系。提交前固定映射并独占所有相关缓存行，直至任务和故障恢复结束。不同通道之间、表与缓冲区之间的物理别名由平台排除。回调只做缓存维护和排序，允许重复调用。

| 操作 | 触发点和平台责任 |
| --- | --- |
| `RB_CLEAN` | 启动前逐项发布 IN 源数据，列表模式另发布整张表 |
| `RB_PREPARE_OUTPUT` | 启动前逐项准备 OUT 目标，防止 CPU 脏行稍后覆盖 DMA 写入 |
| `RB_RELEASE` | 在首次配置写前保证先前内存操作对 DMA 可见，地址和长度均为零 |
| `RB_ACQUIRE` | 读取终态后或确认复位清旧后，确保 DMA 写入对后续 CPU 操作可见，地址和长度均为零 |
| `RB_INVALIDATE` | 在 `RB_ACQUIRE` 后同步全部 OUT 区间，包括失败时可能只写了一部分的区间 |

## 提交

以下示例将节点 4 的八个字搬到 DDR。平台已按上节初始化 OUT 上下文 `out`，并授权这段目标地址。

```c
struct rb_dma_job job = {.mode = RB_DIRECT};
struct rb_dma_snapshot snapshot;
if (rb_dma_prepare(&job.direct, out.nodes, 4, 4096, UINT64_C(0x200000040), 32)) {
    enum rb_dma_result rc = rb_dma_run(&out, &job, 1024, &snapshot);
    /* Handle rc and save snapshot before issuing another transfer. */
}
```

轮询预算 1024 仅表示最多读取 1024 次启动后的 STATUS。实际时间还取决于锁、缓存维护和 MMIO 延迟。

列表模式设置 `mode = RB_LIST`、`count`、`table` 和 `table_ddr`。在 16 字节对齐的 DMA 基址分配连续的 `16 * count` 字节。用 `rb_dma_encode(table + 16 * i, &desc)` 逐项写入小端字节。表和所有源数据从预检开始冻结，OUT 目标也禁止 CPU 访问。提交时为本次调用单独分配 `snapshot`，与表和数据分开。

## 按返回值处理

| 返回值 | 处理 |
| --- | --- |
| `RB_OK` | 已收到 DONE 并完成同步，保存现场后可以收回本次缓冲区 |
| `RB_FAILED` | 硬件报告 ERROR，已同步缓冲区。先核对部分副作用，由业务层决定补偿 |
| `RB_INVALID`、`RB_OCCUPIED`、`RB_IO` | 本次没有发出配置写。分别检查参数、锁及已有 BUSY 或 pending、预检读和缓存回调。保留原任务的所有权 |
| `RB_TIMEOUT`、`RB_UNCERTAIN` | 轮询预算用尽，或配置写、等待、采错、同步、清中断及读回结果不确定。保留表、映射和全部缓冲区，进入隔离 |
| `RB_BLOCKED` | 仍在隔离，不能提交或收回原任务的缓冲区 |

只有 `snapshot.complete` 为真时，才取得了完整的 STATUS、INDEX、PROGRESS、ERR_CODE、ERR_DDR、ERR_RING_WORD、IRQ_EN 和 IRQ_STATUS。驱动先采集这些值，再写 IRQ_STATUS 清 pending 并读回检查。即使采集完整，后续步骤仍可能失败，缓冲区归属以返回值为准。PROGRESS 只统计当前项已确认的整块。第三字失败时，前两字可能已经写入，进度仍为零。驱动不会重放失败块。

隔离时禁止重新初始化上下文。平台先停止两个通道的提交，协调全环同步复位、取消在途访问并清除旧的 R、B 和设备 ACK。只在确认**本次故障之后**的清理完成后，`reset_confirmed(bus)` 才可返回 true。保持确认有效直至恢复结束，下次故障必须重新确认。旧确认、仅观察空闲或固定等待时间都不够。分别调用两个上下文的 `rb_dma_after_reset`，隔离中的通道还会检查 STATUS 和 pending 均为零，并同步 OUT 缓冲区。全部返回 `RB_OK` 后才恢复提交。复位不会撤销已经生效的写入。
