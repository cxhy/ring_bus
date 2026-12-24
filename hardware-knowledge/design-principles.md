# 硬件设计原则索引

## 第一版选择

2026-12-14 · `ring_bus-efi` 确定范围，`ring_bus-59m` 按确认的分工录入 A 至 F 共 21 条。原 G 组的 `RTL-STALL-HOLD` 归入 [RTL-08 的反压案例](#用-rtl-08-区分行为要求和实现选择)，不单独加载。

点击编号查看 `principle.toml`。正文、适用条件和例外只在条目中维护。用 `./hardware-knowledge/knowledge.py status` 核对状态，日常设计与评审只查[已生效原则](README.md#查询已生效原则)。

## 第一版本地试用

2026-12-14，项目用户在第一版入库后决定“先接入进来吧”，并说明“后面我们找时间再去评估”。原始决定见工单 `ring_bus-3rf`。试用仅限 `ring_bus`，范围为提交 `241a5a1` 的 H-01 至 H-05、RTL-01 至 RTL-16。沿用该版等级，RTL-02、RTL-05、RTL-07、RTL-08 为 MUST，其余 17 条为 SHOULD。

各条目的 `approval.toml` 记录本次授权范围和版本摘要。新增或改版需另行确认。实际设计效果留待[后续评估](#如何判断一条原则值得保留)。

## 通用硬件设计哲学

A 组讨论跨模块、跨协议的设计取舍。

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [H-01 周期优先](principles/H-01/principle.toml) | 在组织逻辑前需要确定哪些采样沿和生效周期？ | [依据](principles/H-01/rationale.md) |
| [H-02 状态最小化](principles/H-02/principle.toml) | 哪些状态可推导，哪些副本有独立用途？ | [依据](principles/H-02/rationale.md) |
| [H-03 由数据流推导控制](principles/H-03/principle.toml) | 每笔数据存在哪里，何时可以覆盖或释放？ | [依据](principles/H-03/rationale.md) |
| [H-04 物理实现意识](principles/H-04/principle.toml) | 哪些路径和负载值得在物理实现时重点检查？ | [依据](principles/H-04/rationale.md) |
| [H-05 显式表达时序](principles/H-05/principle.toml) | 能否从代码追踪数据与控制的周期关系？ | [依据](principles/H-05/rationale.md) |

## RTL 专项原则

### B 微架构设计

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [RTL-01 先设计电路](principles/RTL-01/principle.toml) | 组合通路、寄存器和控制边界如何划分？ | [依据](principles/RTL-01/rationale.md) |
| [RTL-02 周期契约](principles/RTL-02/principle.toml) | 对端在哪个周期观察到传输与完成？ | [依据](principles/RTL-02/rationale.md) · [复现](principles/RTL-02/cases/ring_bus/one-cycle/README.md) |
| [RTL-03 状态归属](principles/RTL-03/principle.toml) | 谁负责更新、保持和清除状态？ | [依据](principles/RTL-03/rationale.md) |
| [RTL-04 并行性与优先级](principles/RTL-04/principle.toml) | 哪些事件并发，哪些冲突需要裁决？ | [依据](principles/RTL-04/rationale.md) |

### C 数据与控制正确性

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [RTL-05 位宽与符号](principles/RTL-05/principle.toml) | 中间结果是否保留所需的范围和符号？ | [依据](principles/RTL-05/rationale.md) · [复现](principles/RTL-05/cases/ring_bus/carry-width/README.md) |
| [RTL-06 完整组合逻辑](principles/RTL-06/principle.toml) | 每条路径都赋值了吗？反馈是否经过状态元件？ | [依据](principles/RTL-06/rationale.md) |
| [RTL-07 事务守恒](principles/RTL-07/principle.toml) | 每笔已接收事务最终去了哪里？ | [依据](principles/RTL-07/rationale.md) · [复现](principles/RTL-07/cases/ring_bus/pop-push/README.md) |
| [RTL-08 反压正确性](principles/RTL-08/principle.toml) | 停顿时对端看到什么，哪些状态仍能推进？ | [依据](principles/RTL-08/rationale.md) · [复现](principles/RTL-08/cases/ring_bus/grant-switch/README.md) |

### D 时钟、复位与可靠性

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [RTL-09 复位属于架构设计](principles/RTL-09/principle.toml) | 在途事务如何处置，何时恢复服务？ | [依据](principles/RTL-09/rationale.md) |
| [RTL-10 跨时钟域与复位域](principles/RTL-10/principle.toml) | 如何传递一次事件或同一笔多位数据？ | [依据](principles/RTL-10/rationale.md) |
| [RTL-11 X 传播](principles/RTL-11/principle.toml) | 未知值有机会影响有效行为吗？ | [依据](principles/RTL-11/rationale.md) |

### E 可实现性与复用

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [RTL-12 面向时序设计](principles/RTL-12/principle.toml) | 关键路径经过哪些逻辑级和反压链？ | [依据](principles/RTL-12/rationale.md) |
| [RTL-13 区分代码复用与硬件共享](principles/RTL-13/principle.toml) | 给定吞吐约束，能否共用同一份硬件？ | [依据](principles/RTL-13/rationale.md) |
| [RTL-14 参数化契约](principles/RTL-14/principle.toml) | 最小配置和非二次幂边界如何处理？ | [依据](principles/RTL-14/rationale.md) |

### F 可验证性

| 编号与正文 | 设计问题 | 维护资料 |
| --- | --- | --- |
| [RTL-15 设计不变量](principles/RTL-15/principle.toml) | 哪些关系能写成可检查的属性？ | [依据](principles/RTL-15/rationale.md) |
| [RTL-16 安全性与活性](principles/RTL-16/principle.toml) | 什么永远不能发生，什么必须在给定假设下完成？ | [依据](principles/RTL-16/rationale.md) |

## 两组原则如何分工

假设两路输入在无反压时每个上升沿各接收一笔，都要在下一上升沿交付结果。

- **RTL-02 与 H-03**。接口约定限定了每拍两笔的吞吐和一拍延迟。在此约束内，跟踪两路数据和各自的有效位，再推导写入、保持和释放条件。
- **H-04 与 RTL-13**。物理实现评审关注路径和扇出。讨论复用时，还要区分源码与硬件。两路可以实例化同一模块，但若一个运算单元每拍只能处理一笔，轮流使用它就无法满足吞吐约定。

## 如何判断一条原则值得保留

工程师需要分别判断两件事。工程证据说明这条经验在什么条件下成立。对照任务说明加载这段文字能否改善设计决定。下面是借鉴 pstack 提出的评估问题，供讨论时选用。

| 维度 | 评估问题 | 可以用来判断的证据 |
| --- | --- | --- |
| 持久性 | 工具或项目换代后还成立吗？ | 说明原理和依赖条件，标出版本特有的行为。 |
| 决策价值 | 它改变了哪个决定？ | 举出采用与未采用时的设计差异。 |
| 独立性 | 已有原则能覆盖吗？ | 对照最接近的条目，找出新增判断，考虑合并或只补案例。 |
| 泛化能力 | 会排除正确实现吗？ | 换一种合法实现或不适用的协议，检查是否被错误否决。 |
| 可验证性 | 哪种结果会推翻它？ | 保留原始依据、最小反例与对照。各类证据要求见[复现与审核](README.md#复现与审核)。 |
| 上下文价值 | 去掉这段文字会变差吗？ | 用同一任务对照有无原则的结果。若工具已覆盖，检查设计阶段是否仍需提醒。 |

### 用 RTL-08 区分行为要求和实现选择

[最小复现](principles/RTL-08/cases/ring_bus/grant-switch/README.md)假设发送端须保持已呈现的传输。重选可能替换等待中的 A。若输出缓存已保存 A，内部仲裁仍可变化。该用例只测了重选与锁定，未测试缓存方案。详见 [RTL-08 依据](principles/RTL-08/rationale.md)。

## 依据与后续维护

- 讨论稿可用 `git show 72af753:hardware-knowledge/design-principles.md` 回查。各条目的 `source` 标出讨论稿行号与工单。`rationale.md` 保留判断依据、正反例和相关参考资料。
- pstack 的 [PR #114](https://github.com/cursor/plugins/pull/114) 记录了合并重复原则的理由，[PR #147](https://github.com/cursor/plugins/pull/147) 对比了在编码和评审时提供原则的效果，[PR #633](https://github.com/cursor/plugins/pull/633) 比较了原文、改写和无原则三种条件。按[安装说明](../docs/pstack.md)恢复 pstack 后，在 `.agents/skills/poteto-mode/playbooks/eval.md` 查阅试点评估方法。
- 补充证据或调整条文时，使用[维护指南](README.md#新建候选或补充案例)。同一判断优先补充原条目的案例，避免重复维护。
