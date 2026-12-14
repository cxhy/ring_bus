# H-05 显式表达时序

H-01 在设计前约定行为。本条检查实现是否便于逐拍核对。

流水级受阻时，并排检查数据和有效位各自的使能条件，就能发现数据保持而有效位前移的问题。仅凭信号同名或同一后缀无法判断。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L1346-L1365)。
