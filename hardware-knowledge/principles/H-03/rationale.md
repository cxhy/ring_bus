# H-03 由数据流推导控制

接收新数据和交付旧数据可能发生在同一上升沿。只看控制分支容易忽略交付之后仍需保存的内容。

单项缓冲在同一上升沿送出 A 并接收 B，沿后仍应保存 B。若只依据“送出”清空有效位，就丢失了 B。可对照 [RTL-07 的同拍收发案例](../RTL-07/cases/ring_bus/pop-push/README.md)。

可对照 [RTL-Design](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/SKILL.md#L43-L56)。
