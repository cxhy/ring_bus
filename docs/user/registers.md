# DMA 寄存器与选页寄存器

CPU 地址 = 平台基址 + 通道基址 + 表中相对字节偏移。默认 IN 为 `0x08000000`，OUT 为 `0x10000000`。8 MiB 示例为 `0x20000` 和 `0x40000`。默认 IN 的 `IRQ_STATUS` 位于窗口偏移 `0x08000028`。选择器 `PAGE_7` 是窗口偏移 `0x1c`，别加通道基址。若再加通道基址，就会访问该通道的 PROGRESS。

DMA 两组字段相同，复位均为 0。32 位整字。RO 只读，RW 读写，WO 写命令且读零，W1C 读状态并写 1 清除。保留位读零、写忽略。写 RO、未定义地址均报错。字段取自 [默认 RALF](../../ral/ring_dma.ralf)，偏移对照 [默认 C 头文件](../../sw/ring_dma.h)。

<!-- generated -->
| 相对字节 | 寄存器 | 字段 [位] 与访问 |
|---|---|---|
| 0x00 | CTRL | START [0] WO, LIST [1] WO |
| 0x04 | STATUS | BUSY [0] RO, DONE [1] RO, ERROR [2] RO |
| 0x08 | DDR_LO | VALUE [31:0] RW |
| 0x0c | DDR_HI | VALUE [31:0] RW |
| 0x10 | NODE | VALUE [5:0] RW |
| 0x14 | RING_WORD | VALUE [24:0] RW |
| 0x18 | LENGTH_BYTES | VALUE [31:0] RW |
| 0x1c | PROGRESS | VALUE [31:0] RO |
| 0x20 | ERR_CODE | VALUE [2:0] RO |
| 0x24 | IRQ_EN | ENABLE [0] RW |
| 0x28 | IRQ_STATUS | PENDING [0] W1C |
| 0x2c | DESC_LO | VALUE [31:0] RW |
| 0x30 | DESC_HI | VALUE [31:0] RW |
| 0x34 | DESC_COUNT | VALUE [31:0] RW |
| 0x38 | INDEX | VALUE [15:0] RO |
| 0x3c | ERR_DDR_LO | VALUE [31:0] RO |
| 0x40 | ERR_DDR_HI | VALUE [31:0] RO |
| 0x44 | ERR_RING_WORD | VALUE [24:0] RO |
<!-- end -->

## 从读数判断下一步

| 读到的 STATUS | 本次启动后的含义 | 处理 |
| --- | --- | --- |
| 0x0 | 尚无结果，可能发生过复位 | 确认基址、启动写响应与复位记录，不凭此值重发 |
| 0x1 | BUSY | 在软件时限内继续等待，保持表和缓冲区归设备所有 |
| 0x2 | DONE | 保存状态，完成必要的缓存同步和数据核对 |
| 0x4 | ERROR | 先保存 INDEX、PROGRESS 与错误现场，再按[恢复步骤](recovery.md)处理 |

## 命令与诊断

- CTRL 写 1 启动单任务，写 3 启动列表。启动清除上次结果、进度、错误和待处理中断。BUSY 时仅允许写 IRQ_EN 和 IRQ_STATUS。DONE 和 ERROR 保持至下次启动或复位。
- DDR 和 DESC 为低、高两字组成的 64 位字节地址。NODE 为物理 ID，RING_WORD 为物理字地址。LENGTH_BYTES 为字节数。DESC_COUNT 为 1 至 65535。INDEX 从 0 开始，单任务为 0。PROGRESS 仅累计当前项成功整块的字节数。
- `irq[0]` 对应 IN，`irq[1]` 对应 OUT。输出为 ENABLE 与 PENDING 的逻辑与。成功和失败都置位。先保存现场，整字写 1 清 PENDING，读回确认。同沿新事件优先。驱动已负责清位时，ISR 不再写。
- ERR_CODE 为 1 表示参数或范围错误，2 表示取表失败，3 表示载荷 DDR 错误，5、6、7 分别表示环网格式、地址、设备错误。0 为无错。取表失败时 ERR_DDR 指该项，ERR_RING_WORD 为零。载荷失败看两端块首地址，不能推断块内已提交字数。详见[部分完成与恢复](recovery.md)。
- [8 MiB 示例](capacity.md)的 PAGE_7 是独立 RW 字段 [5:0]，复位 1。只接受 1 至 63，写非法页保持原值。其余实例请查导出的 RALF。外部节点字段由业务方定义。

任务提交步骤见[描述符示例](dma.md)。位定义及错误现场的详细规则见 [DMA 规格](../spec/axi-dma.md)。
