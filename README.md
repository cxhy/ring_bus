# ring_bus

ring_bus 是一个用 SystemVerilog 实现的片上环形总线 IP。CPU 通过一个 AXI4 从口访问各节点的寄存器和 Memory。两路 DMA 可并发运行，在 DDR 与环上节点之间搬运数据，支持寄存器直接启动和 DDR 描述符列表。

[用户手册](docs/user/README.md) · [选型与限制](docs/user/overview.md) · [系统集成](docs/user/integrate.md) · [接口](docs/user/interfaces.md) · [寄存器](docs/user/registers.md) · [故障恢复](docs/user/recovery.md)

## 快速开始

准备 Linux、Bash、GNU coreutils、Make、G++ 及 Verilator。用 Verilator 5.052 和 C++17 测过。独立包请先[核对摘要](docs/user/start.md)。在仓库或 IP 包根目录运行

```bash
TEST_CPP="$PWD/verification/axi4/example.cpp" ID_WIDTH=4 SEED=1 bash verification/axi4/run.sh
```

```text
PASS AXI4 example, register 42, burst 10/20, DMA IN 99
```

[示例程序](verification/axi4/example.cpp)先读回 CPU 写入的 42，再核对两拍突发，最后用 DMA IN 将同一个寄存器改成 99。检查失败时，按[首次仿真](docs/user/start.md)逐步排查。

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

CPU 访问的局部字节偏移由总窗口和节点容量决定。默认 8 GiB 窗口下，节点 3 的第一个 Memory 字在 `0x18004000`。DMA 访问同一位置时始终使用节点 3、物理字地址 4096。

用 [8 MiB 容量示例](docs/user/capacity.md)配置 `WINDOW_BYTES` 和 `DEVICES`，查看直映和分页结果，导出对应驱动、RALF 和 DV 参数。切换页号后先等写响应成功，再发数据访问。

## 集成与验证

| 目标 | 从这里开始 |
| --- | --- |
| 集成 AXI4 桥 | [接线与复位](docs/user/integrate.md) · [核心清单](rtl/axi4/axi4_ring_dma.f) |
| 给节点接寄存器和 RAM | [逐拍验证反压、空洞和复位](docs/user/node.md) |
| 开发软件 | [C11 驱动](docs/user/software.md) · [双向描述符搬运](docs/user/dma.md) |
| 定位部分写入 | [第三字失败后为什么进度仍为零](docs/user/recovery.md) |
| 接入验证环境 | [开源检查与配对 DV 包](docs/user/verify.md) · [参考工程](docs/user/examples.md) |
| 升级已有系统 | [限制与版本核对](docs/user/limits.md) |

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
