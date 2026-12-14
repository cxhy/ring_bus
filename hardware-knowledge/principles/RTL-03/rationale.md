# RTL-03 状态归属

即使只有一个寄存器写入点，多个来源也可能对其更新条件有不同理解。

若队列统一计算占用量，就能同时考虑入队与出队。若生产者和消费者分别决定下一值，同拍操作时会出现覆盖。

可对照 [RTL-Design](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/SKILL.md#L43-L56)。
