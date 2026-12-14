# RTL-01 先设计电路

模块边界影响状态由谁保存，以及反压路径经过哪些逻辑。

对两级处理通路，先标出中间结果放在哪里，再决定暂停哪一级。只按计算步骤划分函数，容易遗漏中间值的保存位置。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L33-L50)。
