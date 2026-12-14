---
name: hardware-principles
description: 讨论、设计、实现或评审 ring_bus 可综合 Verilog 或 SystemVerilog 时，按主题查询项目已发布的硬件原则。纯软件、UVM 和资料维护跳过。
---

# 查阅硬件原则

在项目根目录执行 `./hardware-knowledge/knowledge.py read 仲裁 反压`，将主题词换成本次设计的 ID、标题或标签。多个词匹配任一项。没有匹配时用 `./hardware-knowledge/knowledge.py list` 核对标题和标签，再按相关 ID 查询。

只用本次 `read` 和 `list` 的输出。命令成功但无适用项时报告“无适用原则”，命令失败时报告“查询失败”和原因。两者都不能视为通过。不要直接读生成文件、候选、原始案例或审批资料，也不要转入维护流程。

将适用原则单列为“硬件设计质量”，返回 ID、等级、适用条件、精炼要求、例外和本次可观察的验收点。项目规格与验收约定优先，单独核对。冲突影响对外行为时，列出 ID 和场景，交工程师决定。将结果交回调用方。
