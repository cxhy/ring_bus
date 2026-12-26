# 用描述符把 32 字节搬到节点再读回 DDR

用 IN 将 DDR 的 8 个字写到节点 4。等 IN 成功，先用 CPU 核对这 8 个字，再用 OUT 把它们写回另一段 DDR。两个方向各用一张单项表。**两次取表都走 M0，只有 OUT 的数据写回走 M1。**

## 运行示例

按[快速开始](start.md)准备仿真工具，另需 Python 3.10+、GCC、awk、sed、grep 和 cmp。在 IP 根目录执行以下命令。

<!-- check: dma -->
```bash
bash examples/dma/run.sh
```

[脚本](../../examples/dma/run.sh)先运行[集成用例](../../verification/ip_review/integration/run.sh)，再用该次构建的主机单独运行一次 `+list`，最后运行[列表失败后的补写示例](../../examples/dma/recover.cpp)。等脚本退出码为 0，并核对以下结果。集成用例还会测试其他节点和参数。

| 场景 | 日志片段 | 验证内容 |
| --- | --- | --- |
| 节点 4，`+reset` | `PASS pending R and B each kept in reset for 256 clocks, then canceled` | 分别保留旧 R 和旧 B，取消后恢复传输 |
| 节点 4，`+partial` | `PASS third word failed, two committed, progress=0, snapshot before W1C` | 单任务 IN 的第三字报错。撤销注错并复位后，再做完整往返 |
| 节点 4，`+list` | `PASS node 4 +list round trip, DMA_IN=32 DMA_OUT=32 IRQ_W1C=2` | 两个方向各读取一个描述符，检查 CPU 读回和 DDR 写数据 |
| 节点 3，列表补写 | `PASS list recovery: 2 committed, 6 repaired, 8 returned` | 用可安全读回的 RAM 验证前两字已提交，再单独补写后六字 |

多个场景都会打印相同的往返结果。请核对单独一行的 `node 4 +list round trip`，不能凭任意一条 `target=4` 判断列表测试成功。[host.cpp](../../verification/ip_review/integration/host.cpp) 用 `use_list` 选择模式，核对列表往返的 `dut.fetched == 2`，单任务则要求为 0。以下步骤对应节点 4 的 `+list`。

## 准备表和载荷

1. 按[软件编程](software.md)准备两个通道和回调。核对目标为已授权的业务节点，编号在 3 至 `NODES - 1` 之间。
2. 为表分配 M0 可读的连续 DDR 空间。DMA 总线基址须按 16 字节对齐。表有 1 至 65535 项，每项 16 字节。CPU 指针 `table` 和 DMA 地址 `table_ddr` 必须映射到同一份内容。
3. 将 IN 源数据放在 M0 可读区，给 OUT 分配 M1 可写区。保证整段均在窗口内，末字节不溢出 64 位地址。OUT 数据不能覆盖描述符表。
4. 用环网物理字地址指定目标，CPU 选页不影响 DMA。DDR 起始地址和长度都须按 4 字节对齐，长度大于零。寄存器区的物理字地址小于 4096，每项只能传 4 字节。Memory 从字地址 4096 开始，核对整个区间的容量和权限。

本例复用表地址 `0x100001000`。IN 成功并交还表后，才可改写成 OUT 表。[仿真应答器](../../verification/ip_review/integration/consumer.sv)直接从 `descriptor` 取表，从 `sample` 生成数据。实际平台须发布真实 DDR 内容。

| 项内字节偏移 | 32 位字段 | IN 表 | OUT 表 |
| --- | --- | --- | --- |
| `0x0` | 载荷 DDR 字节地址低 32 位 | `0x00000020` | `0x00000040` |
| `0x4` | 载荷 DDR 字节地址高 32 位 | `0x00000001` | `0x00000002` |
| `0x8` | `[31]` 为 0，`[30:25]` 为节点号，`[24:0]` 为物理字地址 | `0x08001000` | `0x08001000` |
| `0xC` | 载荷字节数 | `0x00000020` | `0x00000020` |

用 `rb_dma_encode` 按小端写入每个字段。核对 IN 表的 16 字节，按 DDR 地址递增应读到以下内容。

```text
20 00 00 00  01 00 00 00  00 10 00 08  20 00 00 00
```

## 提交 IN 并检查目标

以下 C11 片段使用默认配置下的 `in` 上下文。调用前让 `uint8_t *table` 指向已分配的表。保留映射和存储，直到驱动交还所有权。

```c
struct rb_dma_desc desc;
struct rb_dma_job job = {
	.mode = RB_LIST, .table = table,
	.table_ddr = UINT64_C(0x100001000), .count = 1
};
struct rb_dma_snapshot snapshot = {0};
enum rb_dma_result rc = RB_INVALID;
if (rb_dma_prepare(&desc, in.nodes, 4, 4096, UINT64_C(0x100000020), 32)) {
	rb_dma_encode(table, &desc);
	rc = rb_dma_run(&in, &job, 16, &snapshot);
}
```

显式容量组改用 `rb_capacity_prepare`，参数顺序相同。多项表逐项准备，在 `table + 16 * i` 编码第 `i` 项。首次失败立即停止准备，不提交不完整的表。

1. 保存返回值和快照。若 `rc != RB_OK`，停止后续步骤，按[诊断与恢复](recovery.md)处理。
2. 核对本例 `snapshot.status == RB_DONE`、`snapshot.progress == 32`、`snapshot.irq_status == 1`。快照记录清除前的中断待处理位。驱动写 1 清除该位，再读回确认。
3. 在默认窗口中，从 CPU 局部字节偏移 `0x20004000` 开始逐字读回。第 `i` 个字位于该偏移加 `4 * i`，对应节点 4 的物理字地址 `4096 + i`。本例的 RAM 允许无副作用读回。

按地址递增，CPU 应依次读到下列 8 个 32 位字。实际设备若有读清或出队行为，改用设备提供的提交记录。

```text
0x87654321  0x96654320  0xa5654323  0xb4654322
0xc3654325  0xd2654324  0xe1654327  0xf0654326
```

## 提交 OUT 并检查写回

1. 把上述片段中的 `in.nodes` 和 `&in` 分别换成 `out.nodes` 和 `&out`。把载荷地址改成 `UINT64_C(0x200000040)`，表地址不变。重新编码并提交。
2. 等 `RB_OK` 后核对 OUT 快照。确认同步完成，再比较 DDR 目标的 8 个字与 CPU 读回的 8 个字。仿真中 `consumer.sv` 在 M1 写握手时检查每拍数据、选通和最后一拍，另检查写响应已被接收。
3. 若使用多项表，按最后一项核对 `INDEX` 和 `PROGRESS`。前一项全部成功后硬件才取下一项，全部成功才置 DONE。首错终止该通道，后续项不执行。

排查长传输时，按[DMA 分块规则](../spec/axi-dma.md)核对每块。块长取剩余字数、8、距 DDR 下一个 4 KiB 边界的字数、距节点下一个 4096 字页边界的字数四者中的最小值。IN 先读齐 DDR 再写环。OUT 先读齐环上数据再写 DDR，收到成功 B 响应才算该块完成。`PROGRESS` 只累计当前项已完成的整块字节数。
