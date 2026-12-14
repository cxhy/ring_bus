# RTL-16 安全性与活性

没有重复交付的设计仍可能让某个请求永久等待。检查互斥性无法证明所有请求都有机会完成。

例如，旁路持续占用出口时，固定优先级可始终只授权一路，本地请求却可能一直等待。检查进展还需说明下游是否会恢复接收、流量有何约束以及仲裁提供什么保证。

可对照 [LaForest 握手规则](https://fpgacpu.ca/fpga/handshake.html)的 Avoiding Deadlocks and Livelocks 一节。
