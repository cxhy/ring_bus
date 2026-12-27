# ring_bus

[![Verilator 3/3 seeds](docs/status/sim.svg)](docs/verification.md) [![pins line 86.73%](docs/status/line.svg)](docs/verification.md) [![pins branch 81.86%](docs/status/branch.svg)](docs/verification.md) [![license GPL-3.0-only](docs/status/license.svg)](LICENSE)

**面向分布式寄存器和本地存储器的片上环形互连 IP**

ring_bus 是可综合的 SystemVerilog 软 IP。CPU 通过一个 AXI4 从口访问多个模块的寄存器和本地存储器。各模块通过 `node_biu` 接入环网，无需分别实现 AXI4 从口。两路 DMA 可并发工作，在系统存储器和业务节点之间搬运配置表与采样数据。

[快速开始](#快速开始) · [用户手册](docs/user/README.md) · [RTL 清单](rtl/axi4/axi4_ring_dma.f) · [系统集成](docs/user/integrate.md) · [接口参考](docs/user/interfaces.md) · [验证报告](docs/verification.md) · [使用限制](docs/user/limits.md) · [寄存器接入](#从寄存器描述接入业务节点)

![系统连接示例。CPU、DMA IN 和 DMA OUT 位于桥内，49 位环线依次连接业务节点 3、4、5，再返回桥。](docs/ring-bus.svg)

图中绿色箭头表示逐跳传输方向，蓝色箭头表示 CPU 请求和 DMA 数据方向。编号 3 至 5 是接入示例。下方首仿只接节点 3，直接将它的输出接回桥的 `ring_in`。

## 何时选择环形互连

当多个处理模块分散在芯片各处，CPU 主要做初始化、状态查询和故障诊断，偶尔还要装载查找表或读回统计数据时，可以把寄存器和 RAM 留在各自的模块旁边。

| 集成任务 | 集中译码、星形连接的共享总线 | ring_bus |
| --- | --- | --- |
| 连接分散的模块 | 从中心向各模块分发访问请求，汇集读数据和响应 | 每段只连接相邻节点，环线固定为 49 位。设计人员可按模块位置安排编号 |
| 新增一个设备 | 扩展中心地址译码与返回选择，接入一条设备支路 | 在相邻节点间串入 `node_biu`，更新拓扑和容量表。设备只需实现本地译码与应答 |
| 遇到慢设备 | 若总线一次只允许一笔未完成访问，后续请求要等待 | 令牌按包交还。目标等待设备应答期间，其他发起方仍可访问其他目标 |

这种连接方式适合减少回到中心的长距离支路。代价是每个节点都有转发和缓存逻辑，访问还要等待令牌并逐跳传输。同一发起方或同一目标仍可能阻塞。要求固定响应周期、多个主机持续并行传输大块数据时，应同时评估专用通道或交叉开关。

**综合参考**　默认 `axi4_ring_dma`（`NODES=5`，`ID_WIDTH=4`）包含三个桥内节点。Yosys 通用综合得到 20,572 个单元，其中 3,445 个触发器，最长拓扑路径为 38 级。统计不含外接业务节点和 RAM。项目尚无相同负载下与集中总线的布局布线对照，不能据此推断面积、频率或功耗优势。[验证条件](docs/verification.md)

## 快速开始

在 Linux 上准备 Bash、GNU coreutils、GNU Make、支持 C++17 的 G++ 和 Verilator。示例使用 Verilator 5.052，不需要商业 VIP 或物理 DDR。

从 GitHub 获取源码时，在空目录中使用 Git 执行以下命令。已有独立 IP 包的用户可跳过这一步，先[校验并解压](docs/user/start.md)。

```bash
git clone https://github.com/cxhy/ring_bus.git
cd ring_bus
```

在仓库或 IP 包根目录运行[最小示例](verification/axi4/example.cpp)。

```bash
TEST_CPP="$PWD/verification/axi4/example.cpp" ID_WIDTH=4 SEED=1 bash verification/axi4/run.sh
```

脚本成功退出时，最后一行应为

```text
PASS AXI4 example, register 42, burst 10/20, DMA IN 99
```

CPU 先写入寄存器并读回 42，再以两拍突发写入并读回 10 和 20。最后，DMA IN 从 DDR 模型搬入 4 字节，将同一寄存器改为 99。若输出不同，按[首次仿真指南](docs/user/start.md)核对命令、工具和读回值。

有 VCS 时，可运行 [纯 SystemVerilog 系统示例](examples/vcs/README.md)。在根目录执行 `make -C examples/vcs sim`，依次验证寄存器、Memory、DMA IN、DMA OUT 和描述符列表，无需 UVM 或商业 VIP。

## 集成条件

按 [RTL 清单](rtl/axi4/axi4_ring_dma.f) 编译，例化 [axi4_ring_dma](rtl/axi4/axi4_ring_dma.sv)。桥与所有节点共用一个时钟和低有效同步复位。

| 接口 | 用途 | 接入要求 |
| --- | --- | --- |
| AXI4 S | CPU 访问节点并配置 DMA | 20 至 33 位局部字节地址，仅支持对齐的 32 位整字访问 |
| AXI4 M0 | 读取 IN 数据和两个通道的描述符 | 64 位地址，32 位数据。即使只运行 OUT 列表，也需要接通 M0 |
| AXI4 M1 | 写回 OUT 数据 | 64 位地址，32 位数据。收到成功写响应后才确认该块完成 |
| 环网 | 连接业务节点 | `NODES` 为编号上界，取 4 至 63。业务节点从 3 起按编号递增串接，允许缺号 |

平台负责设备权限、DDR 地址隔离、缓存维护和复位时的旧事务清除。设备与 DDR 的等待时间会影响传输延迟。若系统要求固定完成周期或节点独立复位，请先核对[适用条件](docs/user/overview.md)。

## 容量与寻址

默认 CPU 窗口为 8 GiB。显式配置时，用 `WINDOW_BYTES` 指定 1 MiB 至 8 GiB 的窗口，用 `DEVICES` 按编号列出各节点的容量。每个节点可配 16 KiB 至 128 MiB，窗口和容量均取 2 的整数次幂。1 MiB 窗口仅支持 16 KiB 节点。

桥根据这两项参数推导地址布局。[8 MiB 示例](integration/capacity/board.sv)中，每个地址槽占 128 KiB。

| 业务节点 | 物理容量 | CPU 访问方式 |
| --- | --- | --- |
| 4 | 128 KiB | 整个节点直接映射 |
| 7 | 4 MiB | 前 64 KiB 固定映射，后 64 KiB 窗口切换到指定页 |

CPU 切页后须等选页写响应成功，再访问动态窗口。DMA 始终使用节点内物理字地址。按[实例导出指南](integration/capacity/README.md)生成同一配置的地址表、驱动、RALF 和 DV 参数。

## 从寄存器描述接入业务节点

已有 SystemRDL 寄存器表时，可以用开源的 `systemrdl-compiler` 展开地址和访问属性，再生成本地译码。下面以[节点示例](examples/node/device.sv)的 32 位可读写寄存器为例。将这段描述保存为 `device.rdl`。

```systemrdl
addrmap device {
    reg {
        field { sw = rw; hw = r; } value[31:0];
    } control @ 0x14;
};
```

在同一目录用 `uv` 运行以下可选示例。首次运行需下载 Python 包。

```bash
uv run --no-project --with systemrdl-compiler==1.33.0 python - <<'PYTHON'
from systemrdl import RDLCompiler
rdl = RDLCompiler()
rdl.compile_file("device.rdl")
block = rdl.elaborate().top
for reg in block.registers():
    offset = reg.absolute_address - block.absolute_address
    if reg.size != 4 or offset % 4 or offset >= 0x4000:
        raise ValueError(reg.inst_name)
    print(f"assign hit_{reg.inst_name} = bmi_addr_node == 12'd{offset // 4};")
PYTHON
```

输出为 `assign hit_control = bmi_addr_node == 12'd5;`。SystemRDL 使用字节偏移，节点寄存器口使用字索引。这里的 `0x14` 相对节点起点，不能直接用作 CPU 物理地址。

- 本例只有一个 RW 寄存器，`hit_control` 同时接 `vld_reg_addr` 和 `vld_reg_wr_addr`。多寄存器时按读写权限分别合并命中信号，只读地址不得产生写许可。
- 权限信号须由地址组合产生，不能等读写使能拉高。读数据在 `bmi_rd_node` 有效的当拍返回，写操作在 `rst_n && bmi_wr_node` 有效的上升沿提交。寄存器口没有等待握手，不能直接连接带等待周期的总线从口。
- 这段脚本仅生成地址比较。字段写掩码、清零副作用和复位值仍需在设备中实现。可按[节点指南](docs/user/node.md)验证读写及非法地址。桥内 DMA 寄存器继续使用随包交付的 [RALF](ral/ring_dma.ralf)。

## 工程入口

| 任务 | 指南与示例 |
| --- | --- |
| 集成业务节点 | [节点读写时序与集成示例](docs/user/node.md#节点读写时序) · [设备 RTL](examples/node/device.sv) · [环网协议](docs/spec/ring49.md) |
| 开发软件 | [地址换算与选页](docs/user/capacity.md) · [C11 驱动](docs/user/software.md) · [寄存器](docs/user/registers.md) |
| 搬运与恢复 | [单任务与描述符列表](docs/user/dma.md) · [故障注入示例](examples/dma/recover.cpp) · [部分写入处理](docs/user/recovery.md) |
| 验证系统 | [参考工程](docs/user/examples.md) · [IP 与 DV 验配](integration/README.md) · [UVM 接入](docs/user/verify.md) |

**DMA 错误恢复**　`PROGRESS` 只统计当前任务项已成功完成的整块字节数。即使进度为零，部分写入也可能已生效。重试前先核对设备状态。

## 验证与覆盖率

首页徽章取自 [`5e8b34b` 的验证快照](docs/verification.md)。行和分支覆盖率来自 VCS pins 默认配置的五个种子。商业 VIP 独立运行，未合并计数。

| 验证项目 | 已验证范围 |
| --- | --- |
| 开源回归 | [Verilator AXI4 回归](integration/axi4_coverage.py)、C11 驱动、直接与分页访问、双向 DMA、IP 与 DV 配对 |
| 商业仿真 | VCS 与 UVMF 两组 pins 各通过 5 个种子，AMBA SVT 另通过 5 个种子 |
| 形式验证与综合 | [复位控制器](verification/integration/reset/README.md)指定性质、默认配置 FSM 检查及 Yosys 通用综合 |

仍有 123 个分支向量未命中。计数口径、复跑命令与未覆盖项见[验证报告](docs/verification.md)。目标芯片的时序、功耗和系统级验证由集成团队负责。

## 许可证

ring_bus 采用 [GNU General Public License 第 3 版](LICENSE)（`GPL-3.0-only`）。第三方工具、UVMF 和商业 VIP 由各自的许可条款约束。

## 开发文档

[慢设备隔离实验](verification/iso/README.md) · [逐包令牌机制](docs/adr/ring49-packet.md) · [桥综合脚本](verification/axi_formal/resource/measure.sh)

以下入口适用于完整仓库。

- [项目范围](docs/spec/scope.md) · [AXI4 桥](docs/spec/axi4-bridge.md) · [DMA 规格](docs/spec/axi-dma.md)
- [AXI4 回归](verification/axi4/README.md) · [容量测试](verification/capacity/README.md) · [形式验证范围](verification/axi_formal/README.md)
- [事务 API](verification/dv/API.md) · [被动观察](verification/dv/OBSERVE.md) · [寄存器模型](ral/README.md)


## 反馈与贡献

提交问题时请附上 Git 提交号或包内 `REVISION`、工具版本、实例参数、复现命令、种子、预期结果和首条异常。请使用可公开的最小用例，移除私有 SoC 文件与商业 VIP 源码。

修改 RTL 或驱动时，请附上能复现问题的测试和修复后的结果。可用[开源回归脚本](verification/integration/ci.sh)核对干净提交。
