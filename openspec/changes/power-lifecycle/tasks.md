## 1. 代码
- [x] 审计 Timer、Task、全局监听、窗口动画、电源断言。
- [x] 增加 Core 电源状态及 AppKit 事件管理。
- [x] 实现 Clipboard 自适应频率、暂停/恢复、队列保护。
- [x] 处理拖拽监听、Shelf 内容和输入法生命周期。
- [x] 编写 Core 与 App 回归测试。

## 2. 验证
- [x] 运行架构静态检查与 release version parser tests。
- [ ] macOS CI 编译及 XCTest 完整通过。
- [ ] 真机验证合盖、唤醒、睡眠事件顺序及外接屏行为，执行同条件 A/B 能耗测试。
