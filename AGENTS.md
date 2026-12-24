# ring_bus 项目约定

## 项目概况

ring_bus 是用 SystemVerilog 实现的片上环形总线 IP，主要用于配置寄存器，也支持 CPU 访问节点 Memory。双通道 DMA 负责在 DDR 与环上资源之间搬运数据。项目已有 RTL、验证环境、寄存器模型、软件驱动和集成示例。[产品范围](docs/spec/scope.md)列出了已交付的功能和集成方需要补充的内容。

系统集成从 [axi4_ring_dma](rtl/axi4/axi4_ring_dma.sv) 和[编译清单](rtl/axi4/axi4_ring_dma.f)开始。桥内有三个环网发起节点，对外提供一个 AXI4 从口和两个 AXI4 主口。

| 环上发起节点 | 功能 | AXI4 端口分工 |
| --- | --- | --- |
| 0 · CPU | 访问环上寄存器和 Memory，包括桥内 DMA 控制寄存器 | `s_axi_*` 从口接收 CPU 请求，桥将突发分解为逐字访问 |
| 1 · DMA IN | 从 DDR 读数据，写入环上目标 | M0 主口（`m0_axi_*`）读取搬入数据，还为 IN 和 OUT 两个通道读取描述符 |
| 2 · DMA OUT | 从环上目标读数据，写回 DDR | M1 主口（`m1_axi_*`）写回搬出数据，OUT 的描述符仍由 M0 读取 |

[桥内核心](rtl/axi_dma/axi_ring_dma.sv)分别例化 `dma_in` 和 `dma_out`。两者复用 `axi_ring_channel` 的模块定义，各有独立的控制状态，共享 DDR 读引擎。单独使用 `axi_ring_dma` 时，CPU 侧为 AXI4-Lite。

通用节点是 [node_biu](rtl/node_biu.sv)。当前[49 位逐包令牌协议](docs/spec/ring49.md)已取代全环单笔原型。桥和全环共用一个时钟域，在 `clk` 上升沿采样。`rst_n` 低有效，全环同步复位。已提交的写入在复位后保留。

## 先确认本轮任务

- **有明确请求时**，按用户指定的目标、范围和验收条件推进。用户限定只读、仅讨论或只做隔离原型时，保留正式环境原状。历史文档里的“下一步”不自动成为当前任务。
- **指定工单时**，按工单核对目标、验收条件、交接记录和阻塞原因。最近一次交接可能属于另一项任务。
- **只要求继续时**，先从对话和已有记录确认目标。若仍有多种可能，说明差异，请用户确认后再执行。

换工作区或接续旧会话时，重新核对本目录的 `AGENTS.md`、当前分支、提交和本地改动。工作树里的约定、技能、工单或验证证据可能没有随提交一起交付。遇到缺项，说明它影响哪项判断，继续有依据的部分。

## 公共开发约定

| 场景 | 在本项目中的用法 |
| --- | --- |
| 沟通与任务推进 | 默认用中文讲清结论和影响。讨论时先讨论，实现时完成相关验证。规格歧义会改变接口行为时，先请用户决定。 |
| RTL 设计与验证 | 复用前核对位宽、符号、复位、握手和周期延迟。修改共享模块时检查使用方。按行为选用例或断言，报告实际结果。解释时序时注明采样边沿和生效周期，引用波形时注明用例和时间段。 |
| 工具和证据 | 优先使用项目固定版本和脚本。确认源码、文件清单、用例和日志属于同一验证版本。分别记录实际通过、失败、受阻和未运行的项目。 |

## 按任务查资料

按当前问题选择入口。接口行为查现行规格，设计取舍查架构决策记录（ADR），验证结论查对应版本的运行记录。

| 要做的事 | 从哪里开始 | 需要核对什么 |
| --- | --- | --- |
| 接入 SoC 或修改 CPU 访问 | [集成指南](integration/README.md)、[AXI4 规格](docs/spec/axi4-bridge.md)、[桥的 ADR](docs/adr/axi4-bridge.md)、[桥回归](verification/axi4/README.md) | 地址映射、突发分解、反压和读写副作用。平台负责旧响应隔离 |
| 修改节点或排查环网阻塞 | [环网 ADR](docs/adr/ring49-packet.md)、[节点回归](verification/iso/README.md)、[旁路与超时](verification/timeout/README.md) | 区分设备超时、链路故障和 DDR 等待。设备超时默认关闭，启用后也不限制 DDR 等待时间 |
| 调试 DMA、描述符或故障恢复 | [DMA 规格](docs/spec/axi-dma.md)、[分工与仲裁](docs/adr/axi-dma.md)、[驱动恢复](sw/driver.md)、[DMA 回归](verification/axi_dma/README.md) | `PROGRESS` 只统计当前项已成功提交的整块。失败块可能已有部分写入，不能仅凭进度重放。对照 `block_error` 用例 |
| 使用 RALF 或验证后门 | [寄存器模型和后门](ral/README.md)、[术语表](docs/GLOSSARY.md) | 模型覆盖桥内两组 DMA 寄存器。外部节点字段由集成方定义。带命令语义的 `CTRL` 和 `IRQ_STATUS` 通过总线写入 |
| 规划验证或运行现有 UVMF 回归 | [验证计划](verification/uvmf/plan.md)、[运行说明](verification/uvmf/README.md)、[形式验证范围](verification/axi_formal/README.md) | 分别报告各仿真后端和形式验证结果。说明实际执行的配置、种子、假设、证明边界和未覆盖项 |
| 把组件接入已有 UVM 或 UVMF | [第三方 DV 接入](verification/dv/README.md)、[接入验证记录](verification/dv/RESULTS.md) | 每条通路只由一方驱动。预装、总线访问和回读共享同一份 DDR 状态。RAL 自动预测与显式预测二选一 |

规格和实现不一致时，保留双方的版本与复现证据，说明对外可见的差异。涉及接口兼容性、协议容错或产品功能取舍时，交用户决定。

## 开发工作流

只使用仓库内的 pstack 和硬件原则库，不向其他项目同步，也不修改用户级配置。

需求讨论、架构选择、实现、排错和评审从 [`$pstack:poteto-mode`](.agents/skills/poteto-mode/SKILL.md) 进入，按 [Codex 工具映射](.agents/skills/poteto-mode/references/codex-tools.md) 选择当前会话实际可用的工具。即使项目 [SessionStart Hook](.codex/hooks.json) 未获信任，也执行此约定。委派前写明任务范围与验收条件，无法完成独立评审时如实报告。

涉及可综合 RTL 时，按 [RTL Playbook](.agents/playbooks/rtl.md) 单列“硬件设计质量”。选架构或修复方案前用 [hardware-principles](.agents/skills/hardware-principles/SKILL.md) 查本地通用硬件原则和相关 RTL 专项。直接使用 Architect、Arena 或 Interrogate 也须执行。向实现者和独立评审者传递适用的精炼要求与验收点，交付前复核。纯软件、UVM 和资料维护跳过该维度。

在项目根运行 `bash tools/pstack.sh install` 恢复锁定版本，`bash tools/pstack.sh verify` 离线检查本地入口及流程引用。版本检查、升级和验证见[本地试点说明](docs/pstack.md)。

## 研发记录与交接

- 项目术语记入 [术语表](docs/GLOSSARY.md)，架构决策记入 [ADR](docs/adr/)。历史方案与现行规格不一致时，先核对适用版本。
- 用 [maintain-hardware-knowledge](.agents/skills/maintain-hardware-knowledge/SKILL.md) 维护[本地经验库](hardware-knowledge/README.md)。讨论原则本身时，从[硬件设计原则索引](hardware-knowledge/design-principles.md)接续。候选、原始依据和案例只供维护使用，原则逐条经工程师确认后发布。项目协议仍由规格确定。
- DV 依据规格、术语和公开接口规划验证、搭建环境。发现 RTL 缺陷时，在设计轨的工单中记录用例、seed 和波形时间点。
- 暂停前记录任务、分支、提交、实测结果、证据位置、未解决的问题和下一步。接手时先核对这些信息，再继续未完成的工作。
