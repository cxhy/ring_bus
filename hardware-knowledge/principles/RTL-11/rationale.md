# RTL-11 X 传播

对所有寄存器一律清零会掩盖有效性约定。忽略控制信号的未知值又可能使结果随仿真语义变化。

例如，空队列的数据可以无定义，前提是有效位确定为低且下游按约定屏蔽数据。若有效位本身未知，就不能据此排除一次错误消费。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L886-L901)。
