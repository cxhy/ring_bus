# RTL-08 反压正确性

原案例 RTL-STALL-HOLD 假设发送端在上升沿采到有效且未就绪后，保持已呈现的传输直至接收沿。若每拍按优先级重选，新请求可能替换正在等待的数据。

[原始反压案例](cases/ring_bus/grant-switch/README.md)在 T0 上升沿呈现 A，T1 上升沿有更高优先级的 B，T2 上升沿接收。重选路径交付 B，锁定路径交付 A。锁定选择依赖上游保留未服务的请求和数据。缓存 A 也是可选方案，此案例未测缓存路径。

可对照 [RTL-Design 控制和数据通路](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/references/control-correctness.md#L3-L18)。
