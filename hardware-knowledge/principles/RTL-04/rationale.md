# RTL-04 并行性与优先级

代码分支顺序会影响同拍事件的处理。独立状态无需人为排他。

两路独立计数都应在同一上升沿递增时，串成互斥分支会漏掉一路。共用一个写端口时，则要明确谁写入、谁等待。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L214-L256)。
