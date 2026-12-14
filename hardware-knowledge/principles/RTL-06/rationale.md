# RTL-06 完整组合逻辑

缺少赋值的分支可能依赖旧值。逐个模块看似完整的组合路径，连接后也可能形成环。

选择器对每个合法选择码都给出输出，且默认值符合规格。仅在选择码为 1 时赋值就留下了保持旧值的路径。完整赋值仍需另查跨模块反馈。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L122-L153)。
