# RTL-02 周期契约

同样的结果晚一拍出现也可能违背接口约定。RTL-02 定义外部可观察的时间关系，H-03 在这些约束内推导控制。

[连续两笔输入](cases/ring_bus/one-cycle/README.md)能区分单周期交付和多一级寄存器的情况。只核对最终值和顺序会漏掉该差异。

可对照 [RTL-Design](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/SKILL.md#L37-L59)。
