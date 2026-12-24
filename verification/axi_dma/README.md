# AXI DMA 闭环回归

在项目根运行 `bash verification/axi_dma/check.sh` 可执行三组参数的 lint、主机联调、五节点计分板、双向最长列表、两项反例、[读写引擎有界检查](../axi_formal/README.md)和综合后回归。需要 Verilator 5.052、GCC、Make、系统 Yosys 0.52 及 uv。脚本用 uv 运行 Python 3.13 和 YoWASP Yosys 0.72。可用 `VERILATOR` 指定可执行文件路径。首次运行需能取得相应软件包。

```bash
SEED="$(seq -s' ' 1 256)" bash verification/axi_dma/check.sh
```

上面的设置只改变五节点 RTL 常规回归种子。最长列表固定用 184，网表用 184 至 188。两个反例各自应打印一条指定的 FAIL，脚本识别后输出 PASS。整个脚本以 `PASS AXI DMA regression` 结束并返回 0。[四态检查](../axi_four/README.md)依赖单独的仿真器，分开运行。

## 主机与外部节点

`bash verification/axi_host/run.sh` 在同一测试顶层分别检查两个编号范围。

- `NODES=63` 实际接入 0、1、2、62。[C11 调用](../../sw/README.md)驱动 AXI 引脚，验证跨页表和单寄存器的双向往返、末地址与中断。另检查 CPU 和两路 DMA 访问缺失节点 61，以及 B、R 各自停顿时另一方向仍可完成。
- `NODES=4` 由节点 3 主动配置和启动两路 DMA。阻塞 DDR 的读数据或写响应时，检查 CPU 和节点 3 写忙通道、屏蔽和清除中断。对每个方向的描述符四拍分别注入 RRESP 错误，检查故障地址、进度和目标访问次数。

## 五节点计分板

在项目根运行。默认使用 Verilator 5.052、`rtl/axi_dma/*.sv` 和种子 184、185、186。可指定候选 RTL 目录。编译产物在退出时清理。

```bash
bash verification/axi_dma/run.sh
SEED="17 184" bash verification/axi_dma/run.sh rtl/axi_dma
```

每个种子单独运行。失败时按日志中的 `seed`、`case`、`cycle` 定位。`cycle` 是已经过的时钟上升沿数，包含同步复位沿。普通等待超过 20000 拍判为用例超时，这个阈值只用于发现仿真挂起。

### 检查范围

`dma_tb.sv` 用两个原版 `node_biu` 连接 DUT 的环输出和输入。全环共五个节点，节点 3 和 4 的 Memory 每字超时为 1024 拍。激励在上升沿前稳定，握手按该沿采样值记账，沿后检查中断和复位。断言检查 AXI 停顿时的 VALID 和载荷。

`scoreboard.cpp` 按软件任务为 CPU、IN、OUT 各建一条预期事务队列。它从端口核对 DDR 突发、环请求、目标逐字访问及回包。数据与反压分别使用独立的随机序列。

| 用例 | 检查内容 |
| --- | --- |
| `cpu` | 两种写半包顺序、半包未齐时读、持续读写竞争、B 和 R 停顿、对齐、WSTRB、地址及权限错误 |
| `direct`、`invalid` | 两方向的寄存器和 Memory、1 至 16 字、DDR 4 KiB 和环 4096 字页界、地址上限、非法任务及列表范围 |
| `list_error`、`list_limit`、`concurrent_lists` | 双列表与 CPU 并发、跨节点、描述符保留位和长度、取数错误、停止位置及禁止预取。常规模式下最大计数只检查首项取数 |
| `block_error` | 第二块的权限拒绝、设备错误、超时、R 或 B 错误。核对已写字保留、进度及错误地址 |
| `start_mask_busy`、`slow_target`、`held_B`、`IRQ_W1C` | 忙时保护、其他源继续执行、等待写响应、屏蔽与挂起、改变 W1C 与完成事件的相对时间 |
| `cancel`、`link_parity` | DDR、目标或 CPU 有在途事务时全环复位、链路奇偶故障上报及复位后重启 |

DDR 遵守 AXI 的突发长度和 RLAST。模型在设备失败字上不提交写入。W1C 扫描检查完成事件可见。针对本实现的同沿冲突由下方优先级反例复核。

## 扩展检查

```bash
MAX_LIST=1 SEED=184 bash verification/axi_dma/run.sh
bash verification/axi_dma/negative.sh
bash verification/axi_host/negative.sh
bash verification/axi_dma/synth.sh
```

`MAX_LIST=1` 增加两路并发的完整 65535 项列表。OUT 的最后一个描述符结束于 DDR 地址上限。检查所有预期访问、两个最终索引和突发数。这个场景的总等待预算为每项 256 拍。

两个反例脚本分别在临时副本中颠倒中断清除优先级和翻转写回数据位。脚本要求观察到特定数据或事件不匹配。编译失败或无关报错均视为验证失败。

`synth.sh` 用 YoWASP Yosys 的 read_slang 前端综合包括三个内部节点的桥。检查逻辑环，再用相同激励验证五节点配置。外接节点仍用 RTL。通用逻辑级数和单元计数不能代替工艺时序和面积报告。
