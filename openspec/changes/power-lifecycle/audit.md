# 电源专项审计

基线：main f3cac6cb583385689a64400999c2c7399d79b598 (v3.0.3 release commit)。

## 确认的源码事实（不等于合盖耗电根因）
- ClipboardManager 唯一长期循环：可见 100ms、后台 400ms，已存在容差；之前没有睡眠暂停、输入空闲降频。理论后台检查上限 2.5 次/秒，空闲改为 1.25 次/秒，不代表电池节省 50%。
- DragSessionCoordinator 使用全局 drag 事件监听和按需 mouseUp 监听；不是普通 mouseMoved 全局监听。之前没有电源事件暂停和跨生命周期回调隔离。
- ShelfWindowController 延时隐藏可重新调度、隐藏后 hostingView 持有旧视图树；未发现周期性 SwiftUI TimelineView / repeatForever。动画多数有限时，NearbyDropView 的进度动画由 resetVisualState 停止。
- InputMethodManager 使用事件驱动的激活观察器与 120ms 延时，没有持续 Timer；现加入暂停与恢复。
- 未在已审计的 Sources 与构建脚本找到 IOPMAssertion、IOKit 电源管理断言或 ProcessInfo.beginActivity；无法据此断言第三方进程或系统没有 assertion。
- Desktop Space / window move / focus return 的 Task.sleep 属用户操作触发的有限时流程，不是永久循环。图片解码、复制与文件 promise 使用有限工作；不强制取消已经接受的写入。
- SensorPanel 空闲已 orderOut；不恢复旧版屏幕轮询、普通鼠标跟踪。
- 没有证据证明 Ops Notch 导致 Mac 真正系统睡眠失败或 DarkWake；需真机日志。外接屏闭盖工作模式不等于睡眠，仍应保持正常功能。

## 验证
本地执行环境为 Linux，未安装 Swift/Xcode，不能运行 AppKit 测试或测量电量。已运行架构检查（全部 PASS）及 release version parser tests（5/5）。新增 XCTest 需通过 macOS CI。未创建 tag，未修改 release 请求。

## 真机验证（未执行）
1. 退出其他高耗能应用，记录电源配置、外设、网络、初始电量和时长。
2. 在关闭 Ops Notch、原版、优化版三种条件合盖各 8 小时；每种重复至少 2 次，保持条件相同。
3. 合盖前后分别执行 `pmset -g batt`；检查 `pmset -g assertions` 与 `pmset -g log | grep -E 'Sleep |Wake |DarkWake '`。
4. `log show --last 12h --predicate 'subsystem == "lab.hutong.opsnotch" AND category == "power"'` 检查 pause/resume；日志中不得有剪贴板内容。
5. 反复屏幕睡眠、唤醒、切换用户、合盖/开盖、外接屏闭盖工作模式；检查 Clipboard 快速复制、自己复制不重复、文件/图像/文本、拖入/拖出、文件 promise、快捷键、常驻面板、输入法规则。
6. Activity Monitor 或 Instruments Energy Log 比较 Shelf 隐藏与展开状态下 CPU、energy impact、wakeups；合盖比较电量差和异常唤醒次数。接受标准：无额外阻止睡眠断言，正常剪贴板和拖放功能可用，优化版合盖耗电趋近退出应用的基线。
