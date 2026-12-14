# H-01 周期优先

同一个“完成”可能表示寄存器刚更新，也可能表示对端已采到结果。把两者混为一谈会错开一个采样沿。

例如，约定在 T0 上升沿接收、T1 上升沿交付，能直接检查新增流水级是否允许。只写“请求后返回”就无法判断。具体接口取值见 RTL-02。

可对照 [RTL-Design](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/SKILL.md#L37-L59)。
