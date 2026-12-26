# ring_bus

ring_bus 是一个用 SystemVerilog 实现的片上环形总线 IP。CPU 通过一个 AXI4 从口访问各节点的寄存器和 Memory。两路 DMA 可并发运行，在 DDR 与环上节点之间搬运数据，支持寄存器直接启动和 DDR 描述符列表。

[快速开始](#快速开始) · [系统结构](#系统结构) · [地址映射](#地址映射) · [集成与验证](#集成与验证) · [开发文档](#开发文档)

接入 SoC 时，从 [`axi4_ring_dma`](rtl/axi4/axi4_ring_dma.sv) 和[集成指南](integration/README.md)开始。已有环网需要增加业务节点时，使用通用节点 [`node_biu`](rtl/node_biu.sv)。业务节点的寄存器字段、设备模型和访问权限由集成方定义。

## 快速开始

在仓库根目录运行[最小示例](verification/axi4/example.cpp)。需要 Linux、Bash、GNU Make、支持 C++17 的 G++ 和 Verilator。以下命令使用 Verilator 5.052 验证，无需 UVM、商业仿真工具或物理 DDR。

```bash
VERILATOR="$(command -v verilator)" \
  TEST_CPP="$PWD/verification/axi4/example.cpp" SEED=1 \
  bash verification/axi4/run.sh
```

[仿真顶层](verification/axi4/axi4_tb.sv)把桥内三个节点和业务节点 3 接成一个环。示例用同一个寄存器串起 CPU 访问和 DMA 搬运。

1. CPU 向节点 3 的寄存器 1 写入 `42`，再读回核对。
2. CPU 从节点 3 的第一个 Memory 字开始，用两拍 INCR 写入 `10`、`20`，再逐拍核对读响应和数据。
3. 在 DDR 模型的字节地址 `0x1000` 预置 `99`。启动 DMA IN 搬运 4 字节，等待 `DONE`，检查同一个寄存器的值已变为 `99`。

运行成功后，终端最后一行会显示检查结果。

```text
PASS AXI4 example, register 42, burst 10/20, DMA IN 99
```

要继续检查反压、错误响应、复位和双向 DMA，可用 seed 301 运行一次[集成回归](verification/axi4/README.md)。

```bash
VERILATOR="$(command -v verilator)" ID_WIDTH=4 SEED=301 \
  bash verification/axi4/run.sh
```

成功时输出包含 `PASS axi4 ID_WIDTH=4 seed=301`。

## 系统结构

桥内三个节点分别发起 CPU、DMA IN 和 DMA OUT 的环网请求。下图是快速开始使用的四节点环。业务节点按编号递增串接，最后一个节点通过 49 位链路接回桥的 `ring_in`。

```text
       +------------- axi4_ring_dma -------------+           +-- node_biu --+
       |                                         | ring_out  |              |
   +-->|  0 CPU ----> 1 DMA IN ----> 2 DMA OUT   |---------->|       3      |---+
   |   |                                         |           |              |   |
   |   +-----------------------------------------+           +--------------+   |
   +--- ring_in <---------------------------------------------------------------+
```

| AXI4 接口 | 桥的角色 | 地址 / 数据宽度 | 用途 |
| --- | --- | --- | --- |
| `s_axi_*` | 从口 | 20 至 33 / 32 位 | CPU 局部字节地址。将 FIXED、INCR、WRAP 突发分解为逐字访问 |
| `m0_axi_*` | 只读主口，AR/R | 64 / 32 位 | 从 DDR 读取 DMA IN 数据及两个方向的描述符 |
| `m1_axi_*` | 只写主口，AW/W/B | 64 / 32 位 | 将 DMA OUT 数据写回 DDR |

[桥内核心](rtl/axi_dma/axi_ring_dma.sv)包含两个独立的通道控制器和一个共享的 DDR 读引擎。两个主口各允许一个未完成的 INCR 突发，每次最多 8 拍。CPU 侧支持对齐的 32 位整字访问。窄传输和部分字节写入返回 `SLVERR`，`WSTRB=0` 跳过该拍。完整限制见 [AXI4 接口规格](docs/spec/axi4-bridge.md)。

`NODES` 定义节点编号空间，桥顶层支持 4 至 63，默认 5。有效编号小于 `NODES`，允许缺号。快速开始的示例只连接 0、1、2、3，保留 4 作为未实现目标。`ID_WIDTH` 支持 1 至 16，默认 4。

集成时选用 `axi4_ring_dma`。若单独例化内部的 `axi_ring_dma`，CPU 侧只提供 AXI4-Lite 单字访问。

## 地址映射

给 CPU 分配较小的地址窗口时，直接在 `axi4_ring_dma` 上配置总窗口和各业务节点的容量。下面的实例使用 8 MiB 窗口，CPU 字节地址为 23 位。节点 4 直接映射，节点 7 通过选页访问全部 4 MiB。

```systemverilog
import capacity::*;
axi4_ring_dma #(
    .NODES(8), .ID_WIDTH(4),
    .WINDOW_BYTES(size(8, MiB)),
    .DEVICES({dev(4, 128, KiB), dev(7, 4, MiB)})
) u_ring (.*);
```

按 [RTL 清单](rtl/axi4/axi4_ring_dma.f) 编译即可。窗口和容量只接受 2 的整数次幂。详见[地址与选页规则](docs/spec/axi4-bridge.md#容量参数)和[从例化参数导出 C、RALF 和 DV 文件](integration/capacity/README.md)。

**默认映射**沿用 8 GiB 窗口。下表和快速开始均使用默认配置。互连先判定窗口命中，再减去系统基址。CPU 使用 **字节偏移**，DMA 配置中的 `RING_WORD` 使用 **32 位字索引**。相邻节点编号的窗口基址相差 128 MiB。计算偏移时请使用至少 33 位的无符号数，例如 C 中的 `uint64_t`。

```text
CPU 局部字节偏移 = (node × 0x0800_0000) + (word × 4)
```

| 访问目标 | 节点号 | 节点内字索引 | CPU 局部字节偏移 |
| --- | ---: | ---: | ---: |
| DMA IN 的 `STATUS` | 1 | 1 | `0x0800_0004` |
| DMA OUT 的 `STATUS` | 2 | 1 | `0x1000_0004` |
| 示例中的寄存器 | 3 | 1 | `0x1800_0004` |
| 示例中的第一个 Memory 字 | 3 | 4096 | `0x1800_4000` |

业务节点的前 4096 个字属于寄存器区，其后为 Memory。示例最后一步使用 `NODE=3`、`RING_WORD=1`、`LENGTH_BYTES=4`。软件可用 [C11 驱动](sw/driver.md)提交任务并查询结果，寄存器偏移和错误码见 [DMA 规格](docs/spec/axi-dma.md)。

## 集成与验证

先用[核心文件清单](rtl/axi4/axi4_ring_dma.f)对顶层做静态检查。

```bash
verilator --lint-only --top-module axi4_ring_dma -f rtl/axi4/axi4_ring_dma.f
```

要验证实际接线，再运行[独立集成示例](verification/ip_review/integration/README.md)。除快速开始所需工具外，还需要 Python 3.10 或更新版本、GCC、GNU coreutils 和 awk。脚本检查三组合法参数、地址路由、驱动、寄存器偏移和故障恢复。负例会故意提供非法参数或缺失文件，脚本识别预期错误后才算通过。

```bash
bash integration/verify.sh
```

需要同时交付 IP 和 DV 时，按[双包验配步骤](integration/README.md#同时交付-ip-和-dv)操作。单包摘要通过只能说明这个包与自己的清单一致。不要把两份包解压到同一目录。

维护者可在干净的 Git 检出中运行 `bash verification/integration/ci.sh`。这条[开源检查命令](integration/README.md#维护者复验)还需要 Git、GNU tar、Yosys 和 yosys-abc。脚本在本地生成记录，不上传文件。

接入目标 SoC 前，请核对以下条件。

- **时钟和复位**。桥和所有节点共用 `clk`，在上升沿采样。低有效同步复位 `rst_n` 至少覆盖一个上升沿。平台需协调全环复位，清除或隔离旧的 R、B 和设备应答。已提交的写入不会回滚。
- **地址与等待**。互连应限制两个主口可访问的 DDR 窗口。设备不能依赖同一队列后方的请求产生当前应答。节点的 Memory 超时默认关闭，启用后也不覆盖 DDR 等待。
- **容量与寻址**。节点间距为 `WINDOW_BYTES / 64`，与节点数量无关。保留减基址后的全部局部地址位。DMA 始终使用物理字地址。软件应序列化同一节点的选页和访问。
- **完成与恢复**。向 `CTRL` 写入启动命令后，轮询 `STATUS` 或在中断时读取状态，以 `DONE` 和 `ERROR` 判断结果。`irq[0]` 对应 IN，`irq[1]` 对应 OUT。`PROGRESS` 只统计当前项成功提交的整块。失败块可能已有部分写入，不能仅按进度自动重放。

上述示例验证参考配置。目标互连、缓存一致性、复位清理和工艺时序仍需在平台上验证。各仿真后端的事务回归分别验收。历史结果及限制见[独立 IP 验证记录](docs/handoffs/ip-p0-min4.md)和 [DV 接入记录](verification/dv/RESULTS.md)。

## 开发文档

| 你要做的事 | 推荐入口 |
| --- | --- |
| 确认交付内容和协议版本 | [产品范围](docs/spec/scope.md) · [术语表](docs/GLOSSARY.md) · [架构决策](docs/adr/) |
| 开发环网节点 | [49 位逐包令牌协议](docs/spec/ring49.md) · [节点回归](verification/iso/README.md) · [旁路与超时](verification/timeout/README.md) |
| 移植驱动或配置 DMA | [驱动与恢复](sw/driver.md) · [低层调用示例](sw/README.md) · [DMA 用例](verification/axi_dma/README.md) |
| 使用寄存器模型 | [桥内 DMA 的 RALF 和验证后门](ral/README.md) · [接入上层 RAL](verification/dv/ral/RAL.md) |
| 验证 RTL | [UVMF 验证计划](verification/uvmf/plan.md) · [运行回归](verification/uvmf/README.md) · [DDR 引擎有界形式检查](verification/axi_formal/README.md) |
| 接入已有 UVM 或 UVMF 工程 | [第三方 DV 接入指南](verification/dv/README.md) · [公共 API](verification/dv/API.md) · [被动检查接口](verification/dv/OBSERVE.md) |
| 参与仓库开发 | [项目开发约定](AGENTS.md) · [集成验收与交付打包](integration/README.md) |
