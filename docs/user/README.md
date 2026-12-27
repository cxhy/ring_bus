# ring_bus 用户手册

从一次寄存器读写开始，把同一个地址追到环上的设备，再用 DMA 搬运并读回数据。已经拿到故障现场时，先看[恢复步骤](recovery.md)，保留寄存器快照后再决定是否复位。

## 第一次使用

| 阶段 | 阅读顺序 | 完成标志 |
| --- | --- | --- |
| 评估 | [产品概览](overview.md) → [快速开始](start.md) → [核心概念](concepts.md) | 能解释 42 为什么变成 99，以及 OUT 何时也需要读 DDR |
| 接线 | [系统集成](integrate.md) → [容量与分页](capacity.md) → [自定义业务节点](node.md) | 按实例生成地址表，确认访问进入正确的节点和页，反压时没有重复提交 |
| 编程 | [软件编程](software.md) → [描述符与双向 DMA](dma.md) | CPU、设备和 DDR 三处数据一致，知道何时可以重用缓冲区 |
| 查证 | [接口参考](interfaces.md) · [寄存器参考](registers.md) | 能按上升沿数传输，按字节偏移找到当前通道的错误现场 |
| 验收 | [用户验证](verify.md) → [诊断与恢复](recovery.md) | 能检出错值和部分写入，能排除跨复位的旧响应 |
| 移植 | [参考实例](examples.md) · [限制与版本兼容](limits.md) | 已分清示例模型、可综合逻辑和平台责任，能确认交付版本 |

## 按手头的问题查

- **架构评估**　[哪些系统适合用环网](overview.md)？[吞吐和超时有什么限制](limits.md)？
- **SoC 集成**　[从哪个 filelist 开始](integrate.md)？[8 MiB 窗口怎样访问 4 MiB 节点](capacity.md)？
- **设备设计**　[哪一拍能改 RAM？查看时序图与集成示例](node.md#节点读写时序)　[哪些输入在权限检查时就要有效](interfaces.md)？
- **软件开发**　[页号、CPU 偏移和 DMA 字地址如何换算](capacity.md)？[中断由谁清](software.md)？
- **验证接入**　[只有 IP 包能跑什么，何时需要 DV 包](verify.md)？
- **现场调试**　[进度为零却写进两个字](recovery.md#节点-3-的列表补写)？[同址两次 OKAY 却读到不同值](capacity.md#同址读到两个数)？

除特别注明，命令在仓库或解压的 IP 根目录执行。示例各自独立，节点编号和映射见[实例对照](examples.md)。契约原文见 [AXI4 桥](../spec/axi4-bridge.md)、[环网](../spec/ring49.md)和 [DMA](../spec/axi-dma.md)。
