# RTL-10 跨时钟域与复位域

一个保持足够久的电平与只持续一个源周期的事件，其捕获条件不同。多位数据还需要保证目的端接收同一笔内容。

若短脉冲落在两个目的采样沿之间，单纯采样电平可能漏掉事件。要求逐笔可达时，应核对事件保存、确认和允许的发送间隔。

可对照 [PULP Common Cells](https://github.com/pulp-platform/common_cells/blob/e73baaec2ca665cd80c3c384e9258e35242b829c/README.md#L25-L49)。
