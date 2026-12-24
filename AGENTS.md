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
- **指定工单时**，按下文的 [Beads 约定](#用-beads-管理研发任务和进度)确认账本，核对该单的交接记录、验收条件、阻塞原因和已有证据。若 pstack 最近一次交接指向另一张单，回到指定工单查找对应记录。
- **只要求继续时**，先从当前对话和交接记录确认目标。`bd ready` 表示可领取，`in_progress` 表示已认领，最近一次交接只说明上次在哪暂停。若仍有多个可能的任务，简要列出差异，请用户确认后再认领或执行。

换工作区或接续旧会话时，重新核对本目录的 `AGENTS.md`、当前分支、提交和本地改动。工作树里的约定、技能、工单或验证证据可能没有随提交一起交付。遇到缺项，说明它影响哪项判断，继续有依据的部分。

<!-- COMMON TEMPLATE START -->

## 公共开发约定

本项目采用[母板 AGENTS.md](../../AGENTS.md) 中的公共规则。进入项目时先读母板，再按当前任务读取下表中的说明。

| 场景 | 在本项目中的用法 |
| --- | --- |
| 沟通与任务推进 | 默认用中文讲清结论和影响。讨论时先讨论，实现时完成相关验证。规格歧义会改变接口行为时，先请用户决定。 |
| RTL 设计与验证 | 复用前核对位宽、符号、复位、握手和周期延迟。修改共享模块时检查使用方。按行为选用例或断言，报告实际结果。解释时序时注明采样边沿和生效周期，引用波形时注明用例和时间段。 |
| 开发环境 | 工具路径、uv、nvm、Verilator 和 cocotb 沿用母板的工具约定，项目固定版本优先。使用商业 EDA 前读 [Synopsys 工具说明](../../docs/agents/synopsys-tools.md)。 |
| 辅助工具 | 使用 Beads、记忆、代码图或 xverif 前读 [Agent 辅助工具说明](../../docs/agents/agent-tools.md)。核对数据库、设计版本、filelist 和波形归属。 |
| 术语与分诊 | 术语与 ADR 的维护方式见[领域文档约定](../../docs/agents/domain.md)，分诊角色见[公共标签说明](../../docs/agents/triage-labels.md)。具体项目的账本和术语表位置见下文。 |

<!-- COMMON TEMPLATE END -->

<!-- PROJECT SPECIFIC -->

## 按任务查资料

按当前问题选择入口。接口行为查现行规格，设计取舍查架构决策记录（ADR），验证结论查对应版本的运行记录。

| 要做的事 | 从哪里开始 | 需要核对什么 |
| --- | --- | --- |
| 接入 SoC 或修改 CPU 访问 | [集成指南](integration/README.md)、[AXI4 规格](docs/spec/axi4-bridge.md)、[桥的 ADR](docs/adr/axi4-bridge.md)、[桥回归](verification/axi4/README.md) | 地址映射、突发分解、反压和读写副作用。平台负责旧响应隔离 |
| 修改节点或排查环网阻塞 | [环网 ADR](docs/adr/ring49-packet.md)、[节点回归](verification/iso/README.md)、[旁路与超时](verification/timeout/README.md) | 区分设备超时、链路故障和 DDR 等待。设备超时默认关闭，启用后也不限制 DDR 等待时间 |
| 调试 DMA、描述符或故障恢复 | [DMA 规格](docs/spec/axi-dma.md)、[分工与仲裁](docs/adr/axi-dma.md)、[驱动恢复](sw/driver.md)、[DMA 回归](verification/axi_dma/README.md) | `PROGRESS` 只统计当前项已成功提交的整块。失败块可能已有部分写入，不能仅凭进度重放。对照 `block_error` 用例 |
| 使用 RALF 或验证后门 | [寄存器模型和后门](ral/README.md)、[术语表](docs/GLOSSARY.md) | 模型覆盖桥内两组 DMA 寄存器。外部节点字段由集成方定义。带命令语义的 `CTRL` 和 `IRQ_STATUS` 通过总线写入 |
| 规划验证或运行现有 UVMF 回归 | [验证计划](verification/uvmf/plan.md)、[运行说明](verification/uvmf/README.md)、[形式验证范围](verification/axi_formal/README.md) | 分开报告 pins、SVT 和形式验证结果。说明实际执行的配置、种子、假设、证明边界和未覆盖项 |
| 把组件接入已有 UVM 或 UVMF | [第三方 DV 接入](verification/dv/README.md)、[接入验证记录](verification/dv/RESULTS.md) | 每条通路只由一方驱动。预装、总线访问和回读共享同一份 DDR 状态。RAL 自动预测与显式预测二选一 |

规格和实现不一致时，保留双方的版本与复现证据，说明对外可见的差异。涉及接口兼容性、协议容错或产品功能取舍时，交用户决定。

## 当前工作流

讨论中出现新术语、歧义、改名或定义变化时，按需读取 [`$domain-modeling`](.agents/skills/domain-modeling/SKILL.md)。已确认的定义自动更新到 `docs/GLOSSARY.md`，冲突先问，明确只读或仅讨论时不写。单纯使用已有术语无需加载。独立自动维护仅限术语表。

用户明确要从零确定产品需求、敲定规格或重新定义接口行为时，自动进入 [`$grill-with-docs`](.agents/skills/grill-with-docs/SKILL.md)。同一访谈直接续接。解释、分析、评审、排错、按规格实现及讨论工具流程时不自动启动，局部歧义只问必要问题。[`$grilling`](.agents/skills/grilling/SKILL.md) 作为独立入口仅手动调用。

本项目在 Codex 中试用 [Michael Denyer 版 pstack-claude](https://github.com/michael-denyer/pstack-claude)。pstack、RTL 评判流程和硬件经验库仅在 `ring_bus` 内运行。本节优先于母板的共享技能和经验库约定。读写均使用项目副本，不回退到母板，不同步到其他项目，不执行用户级安装或 `setup-pstack`。Matt 仅启用上述三个技能，[原融合计划](ref/xx)继续暂停。

需求讨论、架构选择、实现、排错和评审从 [`$pstack:poteto-mode`](.agents/skills/poteto-mode/SKILL.md) 进入，按 [Codex 工具映射](.agents/skills/poteto-mode/references/codex-tools.md) 选择当前会话实际可用的工具。即使项目 [SessionStart Hook](.codex/hooks.json) 未获信任，也执行此约定。委派前写明任务范围与验收条件，无法完成独立评审时如实报告。

涉及可综合 RTL 时，按 [RTL Playbook](.agents/playbooks/rtl.md) 单列“硬件设计质量”。选架构或修复方案前用 [hardware-principles](.agents/skills/hardware-principles/SKILL.md) 查本地通用硬件原则和相关 RTL 专项。直接使用 Architect、Arena 或 Interrogate 也须执行。向实现者和独立评审者传递适用的精炼要求与验收点，交付前复核。纯软件、UVM 和资料维护跳过该维度。

在项目根运行 `bash tools/pstack.sh install` 恢复锁定版本，`bash tools/pstack.sh verify` 离线检查本地入口及流程引用。版本检查、升级和验证见[本地试点说明](docs/pstack.md)。

### AMBA VIP 授权异常期间的仿真

仅当 SVT 在 `0 ps` 同时报出以下两条 `[LICENSING]` 诊断时，按[已知授权问题](verification/svt_checkout/README.md)处理。

1. `UVM_ERROR` 包含 `Invalid (inconsistent) license key`。
2. `UVM_FATAL` 包含 `License checkout failure` 和 `AMBA VIP`。

- 由 IT 处理授权，沿用工单 `ring_bus-a4d`。保留失败日志，不重复排查同一授权问题，也不等待 IT 回复。
- 立即用同一 seed 继续 pins 独立回归，并推进其他不依赖 SVT 的验证。例如 SVT 在 seed 184 受阻时，运行 `SEED=184 bash verification/uvmf/run.sh pins`。按实际失败的 seed 替换示例值，未设置 `SEED` 时脚本默认跑 1。分别报告 pins 结果和 SVT 受阻状态，授权恢复后补跑 SVT。
- 这项例外只影响任务调度。保留原始报错和失败判定，不能将未运行的 SVT 用例计为通过。其他 `UVM_FATAL`（包括 `DDR_WSTRB`）仍按正常流程排查。

## 用 Beads 管理研发任务和进度

每项研发任务用 Beads 工单记录目标、负责人、依赖、进度和验收结果。操作工单前，在项目根目录运行 `bd where --json`，确认账本属于 `ring_bus`。若找不到项目账本，先核对工作区配置，再决定是否初始化本项目的账本。

1. **建单。** 用 `bd create "任务标题" --acceptance "可核验的完成条件"` 记录任务。RTL 和 UVM 分轨建单。如果 B 依赖 A，运行 `bd dep add B --blocked-by A`，其中 B、A 是对应的工单 ID。
2. **认领。** 用 `bd ready` 查看可以开始的工单，用 `bd update <ID> --claim` 认领。认领后状态为 `in_progress`。
3. **更新进度。** 取得验证结果、遇到阻塞或下一步发生变化时，用 `bd note <ID> "进展说明"` 追加记录。写明已验证的结果、证据位置和下一步。用 `bd list --status in_progress` 查看在做的任务，用 `bd show <ID>` 查看单项详情。
4. **验收关闭。** 达到工单的验收条件后，用 `bd close <ID> --reason "验收结果及证据位置"` 关闭工单。

### 跨会话交接

- **暂停时**，按原版 [Pause safely](.agents/skills/poteto-mode/playbooks/pause-safely.md) 写交接记录，选择下次会话仍可读取的路径。记录工单 ID、当前分支、已验证的结果、未解决的问题和接手后的第一步。回读记录后，用 `bd note` 把具体路径写回同一张工单。
- **接手时**，从 `ring_bus` 目录启动新会话，指定工单 ID，按 [Session pickup](.agents/skills/poteto-mode/playbooks/session-pickup.md) 接手。用 `bd show <ID>` 找到这张单的交接记录，核对分支、当前代码和验证证据，再继续未完成的工作。

## ring_bus 的入口

- 按[研发指南](docs/README.md)界定本轮任务范围、验收和交接方式。开篇的单节点和多节点候选属于立项背景，当前交付范围以[产品范围](docs/spec/scope.md)为准。按需查[工单](docs/agents/issue-tracker.md)、[分诊](docs/agents/triage-labels.md)和[领域文档](docs/agents/domain.md)。
- 用 [maintain-hardware-knowledge](.agents/skills/maintain-hardware-knowledge/SKILL.md) 维护[本地经验库](hardware-knowledge/README.md)。讨论原则本身时，从[硬件设计原则索引](hardware-knowledge/design-principles.md)接续。候选、原始依据和案例只供维护使用，原则逐条经工程师确认后发布。项目协议仍由规格确定。
- 历史 RTL 和测试报告见[参考资料](ref/README.md)。项目术语记入 `docs/GLOSSARY.md`，架构决策记入 `docs/adr/`。
- DV 依据规格、术语和公开接口规划验证、搭建环境。发现 RTL 缺陷时，在设计轨的工单中记录用例、seed 和波形时间点。
- 从本目录或其子目录直接运行 `codex`。本机已将 `.ring-bus-root` 识别为项目边界。试点期间保留用户配置原状。
