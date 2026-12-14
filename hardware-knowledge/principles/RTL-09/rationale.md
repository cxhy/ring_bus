# RTL-09 复位属于架构设计

只列复位值无法回答接收了一半的事务在恢复后是否还能完成。

例如，协议允许清空队列时，可用有效位屏蔽无效存储内容。若另一端仍等待响应，仅清空有效位会使尚未履行的义务消失。

可对照 [Synthesizable RTL Style](https://github.com/zhangyi-zen/synthesizable-rtl-style/blob/c70272047daf0ef1775acdec68a3ad2b8c70195a/skills/synthesizable-rtl-style/SKILL.md#L333-L376)。
