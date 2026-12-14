# ring_bus 项目约定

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

## 当前工作流

本项目在 Codex 中试用 [Michael Denyer 版 pstack-claude](https://github.com/michael-denyer/pstack-claude)。pstack、RTL 评判流程和硬件经验库仅在 `ring_bus` 内运行。本节优先于母板的共享技能和经验库约定。读写均使用项目副本，不回退到母板，不同步到其他项目，不执行用户级安装或 `setup-pstack`。Matt 和[原融合计划](ref/xx)继续暂停。

需求讨论、架构选择、实现、排错和评审从 [`$pstack:poteto-mode`](.agents/skills/poteto-mode/SKILL.md) 进入，按 [Codex 工具映射](.agents/skills/poteto-mode/references/codex-tools.md) 选择当前会话实际可用的工具。即使项目 [SessionStart Hook](.codex/hooks.json) 未获信任，也执行此约定。委派前写明任务范围与验收条件，无法完成独立评审时如实报告。

涉及可综合 RTL 时，按 [RTL Playbook](.agents/playbooks/rtl.md) 单列“硬件设计质量”。选架构或修复方案前用 [hardware-principles](.agents/skills/hardware-principles/SKILL.md) 查本地通用硬件原则和相关 RTL 专项。直接使用 Architect、Arena 或 Interrogate 也须执行。向实现者和独立评审者传递适用的精炼要求与验收点，交付前复核。纯软件、UVM 和资料维护跳过该维度。

在项目根运行 `bash tools/pstack.sh install` 恢复锁定版本，`bash tools/pstack.sh verify` 离线检查本地入口及流程引用。版本检查、升级和验证见[本地试点说明](docs/pstack.md)。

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

- 用 [maintain-hardware-knowledge](.agents/skills/maintain-hardware-knowledge/SKILL.md) 维护[本地经验库](hardware-knowledge/README.md)。讨论原则本身时，从[硬件设计原则索引](hardware-knowledge/design-principles.md)接续。候选、原始依据和案例只供维护使用，原则逐条经工程师确认后发布。项目协议仍由规格确定。
- 历史 RTL 和测试报告见[参考资料](ref/README.md)。项目术语记入 `docs/GLOSSARY.md`，架构决策记入 `docs/adr/`。
- DV 依据规格、术语和公开接口规划验证、搭建环境。发现 RTL 缺陷时，在设计轨的工单中记录用例、seed 和波形时间点。
- 从本目录或其子目录直接运行 `codex`。本机已将 `.ring-bus-root` 识别为项目边界。试点期间保留用户配置原状。
