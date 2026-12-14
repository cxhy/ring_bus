# RTL-07 事务守恒

对一入一出、没有取消的单项缓冲，接收数减交付数应等于在途数的变化。数量相等仍可能交错数据，还需核对事务标识或内容。

[同拍收发案例](cases/ring_bus/pop-push/README.md)先存 A，再同时交付 A 并接收 B。只处理出队事件会使 B 消失，正确路径保留 B。

可对照 [RTL-Design](https://github.com/sujianleo/RTL-Design/blob/ba1daf9a9c719a59b1a65a820e1454d2400394d1/SKILL.md#L50-L59)。
