# 容量配置整桥回归

在项目根目录运行。需要 Verilator、Make 和 C++17 编译器。

```bash
python3 verification/capacity/parameters.py
bash verification/capacity/run.sh
SEED=301 bash verification/capacity/run.sh PAGED
bash verification/capacity/negative.sh
```

在已配置 VCS 的环境中另跑 `bash verification/capacity/four_state.sh`。脚本先检查合法实例、容量换算和溢出，再逐项向 `DEVICES` 单比特参数、窗口、节点编号和容量注入 X 与 Z。每个非法实例都应在展开阶段触发相应的 `$fatal`，普通编译失败不能代替参数拒绝。诊断格式按 VCS W-2024.09-SP1 核验。

`parameters.py` 在生产顶层展开 14 种窗口和 14 种节点容量的所有组合，要求非法配置产生对应的参数诊断。仿真默认按下表各跑 301、302、303 三个种子，随机插入 AXI 和设备停顿。编译使用 `rtl/axi4/axi4_ring_dma.f`，通过 [参数覆盖](capacity_dut.svh) 例化生产桥。复用 `verification/axi4/axi4_tb.sv`、`verification/axi4/bus.hpp` 和 `sw/ring_dma.h` 中的寄存器定义。测试平台保留 33 位地址，断言检查有效地址在窗口内，然后连接实际宽度的从口。默认桥另跑 `bash verification/axi4/run.sh`。

| 模式 | CPU 窗口 | 节点 3 容量 | 节点 4 配置 | 节点 3 可选页 |
|---|---|---|---|---|
| DIRECT | 8 MiB | 64 KiB | 未列出 | 无 |
| PAGED | 8 MiB | 4 MiB | 256 KiB | 1 至 63 |
| MAX | 2 MiB | 128 MiB | 4 MiB | 1 至 8191 |

全环编号范围为 5。仅节点 3 接入业务 `node_biu`。节点 4 特意缺席，用于区分启动时的参数错误和运行时的环网地址错误。分页配置还检查两套独立的页寄存器。测试从节点外设接口核对实际物理字地址，从 DDR 侧核对 DMA 两个方向的描述符和数据访问。

- CPU 检查直映、固定区、动态页、末字、越界、空槽、选页错误和写失败后的排空。覆盖 W 先到、B 和 R 受阻、同步复位、FIXED、INCR 和 WRAP。
- 在 R 受阻时切页，原突发的后续数据仍从原页读取。另一个定向用例在无停顿时让 AW 和 W 同沿握手，下一上升沿执行选页并握手数据 AR，检查该读仍用旧页，之后的读使用新页。
- DMA 直接任务和描述符均检查末字、跨容量上界和大长度。非法任务返回 INVALID，无数据搬运。分页时 CPU 选择第 2 页，DMA 访问物理末页，再由 CPU 切至末页核对。
- `negative.sh` 只改临时副本，分别放行直映越界一字、截掉页号最高位、错误拒绝恰好到达容量末端的 DMA。必须命中指定检查，编译失败也会使脚本失败。
