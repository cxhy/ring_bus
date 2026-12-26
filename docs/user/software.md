# 接入 C11 驱动

每个物理 DMA 通道保留一个 `struct rb_dma_driver`。用 `rb_dma_run` 提交并等待，按返回值决定能否收回缓冲区。调用已返回、锁已释放或中断已撤销，都不足以证明 DMA 已停止。

## 选择与桥匹配的文件

| 桥配置 | 编译和包含的文件 |
| --- | --- |
| 默认窗口，未指定 `DEVICES` | 按 C11 编译 [ring_dma_driver.c](../../sw/ring_dma_driver.c)。C 和 C++ 调用方包含 [ring_dma_driver.h](../../sw/ring_dma_driver.h)，该头文件引入 [ring_dma.h](../../sw/ring_dma.h) |
| 显式指定 `DEVICES` | 按[容量配置](capacity.md)导出实际实例。在同一输出目录编译驱动并使用配套头文件。C11 调用方另包含 `rb_capacity.h`，用 `rb_capacity_prepare` 检查物理范围 |

生成的 `rb_capacity.h` 使用 C 的指定下标初始化，G++ 14.2 以 C++17 编译时会拒绝它。需要在 C++ 中调用容量助手时，把调用封装在 C11 文件中，并给包装函数声明 C 链接。

两套文件的名称相同。混用时，软件可能把启动写发到错误的节点。用 `rb_dma_offset(channel, reg)` 计算相对 CPU 窗口起点的字节偏移。默认配置下 `rb_dma_offset(RB_DMA_IN, RB_STATUS)` 为 `0x08000004`。显式配置请按实例核对[寄存器地址](registers.md)。

## 实现平台回调

在 `struct rb_dma_ops` 中填齐下列回调。驱动把通道的 `bus` 指针传给每个回调。布尔型回调在操作成功后返回 `true`。

| 调用 | 平台要做的事 |
| --- | --- |
| `try_lock(bus)`、`unlock(bus)` | 独占该通道，覆盖预检、配置、轮询、保存现场和清中断。复位后的恢复也用这把锁 |
| `load(bus, offset, &value)` | 用系统基址加上完整的 64 位偏移，按序读一个 32 位字。检查读响应后再使用数据 |
| `store(bus, offset, value)` | 按同一规则整字写入，使用全部字节选通。等每笔 B 响应为 OKAY 再返回成功 |
| `sync(bus, op, ddr, bytes)` | 根据 DMA 总线地址找到 CPU 映射，按下表做缓存维护和排序。允许重复执行 |
| `reset_confirmed(bus)` | 仅在本次故障后的[全环复位与旧事务清除](recovery.md)已完成时返回真 |

从可等待的任务上下文调用驱动。限制每次 MMIO 的等待时间。若 CPU 访问可能永久挂起，平台还需提供环外监控和复位路径。

从预检开始固定 DMA 映射，独占表和数据涉及的全部缓存行。保持表和 IN 源数据不变，禁止 CPU 访问 OUT 目标。排除跨通道、表与缓冲区之间的物理别名。两通道的锁不能替代同一业务地址上的读写排序。

| `op` | 执行时机和范围 |
| --- | --- |
| `RB_CLEAN` | 启动前逐项发布 IN 源数据。两个方向的列表还要发布整张表 |
| `RB_PREPARE_OUTPUT` | 启动前逐项准备 OUT 目标，防止 CPU 脏行随后覆盖 DMA 写入 |
| `RB_RELEASE` | 首次配置写前，保证先前内存操作对 DMA 可见。地址和长度均为零 |
| `RB_ACQUIRE` | 取得终态或确认复位清旧后，保证后续 CPU 操作能观察到 DMA 的写入。地址和长度均为零 |
| `RB_INVALIDATE` | 在 `RB_ACQUIRE` 后逐项同步 OUT 全部目标区间，失败时也包括可能只写了一部分的区间 |

## 初始化并提交单任务

以下 C11 片段沿用[示例平台](../../integration/example.json)的地址和权限。系统基址为 `0x800000000`。`m0` 给出读窗口，`m1` 给出写窗口，两者均含首尾字节。`NODES=5` 是编号上界，平台只接入业务节点 4，所以 `targets` 仅将第 4 位置 1。按实际方向收紧授权，另查节点内部空洞、页权限和读写副作用。

首次使用前清零上下文。示例用静态初始化完成这一步。`ops` 是平台已实现的回调表，`in_bus` 是平台为 IN 准备的上下文。两者须长期有效。

```c
static struct rb_dma_driver in = {
	.ops = &ops, .bus = &in_bus, .channel = RB_DMA_IN,
	.nodes = 5, .targets = UINT64_C(1) << 4,
	.m0 = {UINT64_C(0x100000000), UINT64_C(0x2ffffffff)},
	.m1 = {UINT64_C(0x100000000), UINT64_C(0x2ffffffff)},
	.interrupt = true
};
```

给 OUT 另建上下文，设置 `channel = RB_DMA_OUT` 和对应的 `bus`。保持配置不变。禁止其他 CPU、调试器和环上写者绕开锁改写通道寄存器。即使 `interrupt = true`，驱动仍轮询 `STATUS`。由提交方保存并清除事件，中断处理程序不能抢先清位或启动下一笔。

准备好源数据后，在函数内调用以下代码。它从 DDR 字节地址 `0x100000020` 取 32 字节，写到节点 4 的物理字地址 4096。给每次调用单独留出快照空间，不能与表和数据重叠。

```c
struct rb_dma_job job = {.mode = RB_DIRECT};
struct rb_dma_snapshot snapshot = {0};
enum rb_dma_result rc = RB_INVALID;
if (rb_dma_prepare(&job.direct, in.nodes, 4, 4096, UINT64_C(0x100000020), 32))
	rc = rb_dma_run(&in, &job, 16, &snapshot);
```

`16` 是本例启动后最多读取 `STATUS` 的次数。平台应根据实际等待预算设置非零值。写 `CTRL` 成功只表示启动写生效。低层接口 `rb_dma_direct` 和 `rb_dma_list` 只发配置和启动写，不能据其返回值判断搬运完成。

## 按返回值处理所有权

先保存 `rc` 和 `snapshot`。再次调用 `rb_dma_run` 会清零传入的快照。检查 `snapshot.complete` 判断诊断是否齐全，按下表处理本次提交。

| 返回值 | 下一步 |
| --- | --- |
| `RB_OK` | 硬件报告 DONE，驱动已同步并确认中断待处理位清零。可收回本次缓冲区 |
| `RB_FAILED` | 硬件报告 ERROR，驱动已同步并清除事件。可接管缓冲区，先核对部分写入和读副作用，再决定如何使用数据 |
| `RB_INVALID` | 未发配置写。检查上下文、回调、任务、地址范围和轮询次数 |
| `RB_OCCUPIED` | 未发配置写。检查锁、BUSY 和未处理事件，保留原任务的所有权 |
| `RB_IO` | 未发配置写。检查预检读和启动前的缓存操作，处理已经执行的同步操作 |
| `RB_TIMEOUT` | 轮询次数用尽。保留原上下文、映射、表和所有缓冲区，停止两通道提交 |
| `RB_UNCERTAIN` | 配置写、等待、采集、同步或清中断的结果不确定。即使快照完整也按隔离处理 |
| `RB_BLOCKED` | 通道仍在隔离。继续保留原任务资源，禁止重建上下文或重试提交 |

隔离后按[诊断与恢复](recovery.md)处理。若要一次提交多个任务，见[使用描述符列表](dma.md)。

## 运行驱动测试

在 IP 根目录用 Bash、C11 和 C++17 编译器执行以下命令。

<!-- check: driver -->
```bash
bash verification/integration/driver/run.sh
```

退出码应为 0，输出应含 `PASS DMA direct/list, ownership, windows, cache order, diagnostics and quarantine`。[测试](../../verification/integration/driver/test.c)用回调模拟锁冲突、启动写响应丢失和清中断失败。实际互连的错误返回、缓存一致性和跨核互斥仍需在目标平台验证。
