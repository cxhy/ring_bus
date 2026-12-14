---
extends: [feature, bug-fix, refactoring]
when: 讨论、设计、实现、修复、重构或评审可综合 Verilog 或 SystemVerilog 模块。
---

# RTL 硬件设计质量

只核验任务中的可综合 RTL。纯软件、UVM 和资料维护跳过本流程。项目已确认的接口与验收约定优先。

- **After** "Trace the affected subsystem." 先查本次设计适用的硬件原则，再选择架构。
- **Before** "Plan the fix." 根据已复现的故障和接口条件选择原则。
- **Before** "Name the structure the code is missing" 核对重构涉及的接口与时序边界。
- **Before** "Delegate code-writing" 把硬件验收点写入委派说明。
- **In** "Verify on the matching surface." 独立核验硬件设计质量。
- **In** "Verify on the same surface." 对照原反例复核硬件验收点。
- **In** "Prove behavior is unchanged" 对照重构前后的可观察结果。

## 如何评判

1. 主会话用 [hardware-principles](../skills/hardware-principles/SKILL.md) 查询通用硬件设计哲学和本次任务相关的 RTL 专项原则。只用本地生效条目的精炼内容。分别报告无适用项和查询失败，两者都不能记为原则已通过。
2. 在架构选择和委派前，按适用条件和例外筛选。把 ID、等级、精炼要求、适用边界、例外和可观察的验收点写进实现与独立评审任务。所有候选收到同一组要求。独立工作区无需访问原始资料。
3. Arena 在评分表中单列“硬件设计质量”，与规格符合性、通用工程质量、验证充分性分开判断。评分细则只给评判者。Interrogate 用实际复现支持缺陷结论，待验证项另列。直接调用 Architect、Arena 或 Interrogate 时同样适用。
4. 交付前重新查询，停用的原则退出本次评判，变动的原则重新核对。每条给出 ID、符合／违反／适用例外／证据不足及依据。MUST 违反或证据不足时这一维度不能通过。偏离 SHOULD 说明理由，MAY 不作否决条件。影响外部行为的冲突列出原则 ID 和场景，交工程师决定。
