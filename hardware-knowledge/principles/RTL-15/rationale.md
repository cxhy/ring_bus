# RTL-15 设计不变量

不变量把设计假设和检查对象联系起来。仅写“仲裁正确”无法区分授权冲突、响应顺序和吞吐问题。

单出口每次只能交付一笔时，检查同一接收沿发生的实际交付是否互斥。若把多个候选请求也限制为互斥，反而排除了必须检查的竞争场景。

可对照 [PULP Common Cells](https://github.com/pulp-platform/common_cells/blob/e73baaec2ca665cd80c3c384e9258e35242b829c/README.md#L179-L217)。
