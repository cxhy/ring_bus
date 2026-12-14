# RTL-14 参数化契约

编码空间可能大于实际可用范围。计数器按位宽自然溢出只在模数吻合时才能得到期望序列。

深度为 3 的循环地址应在 2 后回到 0。两位指针直接递增还会到 3。若允许深度为 1，需单独核对地址声明与合法取值。

可对照 [RTL-Design 控制和数据通路](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/references/control-correctness.md#L19-L31)。
