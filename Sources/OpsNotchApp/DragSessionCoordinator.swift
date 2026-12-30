#if os(macOS)
import AppKit
import OpsNotchCore

@MainActor
final class DragSessionCoordinator {
    enum State: Equatable {
        case idle
        case trackingExternalDrag(changeCount: Int, displayID: CGDirectDisplayID)
        case targetVisible(displayID: CGDirectDisplayID)
        case receiving(displayID: CGDirectDisplayID)
        case resolvingPromise(displayID: CGDirectDisplayID)
        case succeeded(displayID: CGDirectDisplayID)
        case cancelling
    }

    private let model: AppModel
    private let shelf: ShelfWindowController
    private let overlay: DragDropOverlayController
    private let dragPasteboard = NSPasteboard(name: .drag)

    private var dragMonitor: Any?
    private var monitorGeneration: UInt64 = 0
    private var running = false
    private var mouseUpMonitor: Any?
    private var baselineChangeCount: Int
    private var currentScreen: NSScreen?
    private var sessionRecognized = false
    private var externalDragActivityNotified = false
    private var successResetWorkItem: DispatchWorkItem?

    private(set) var state: State = .idle
    var dropHandler: ((NativeDropPayload) -> Bool)?
    var promisedFilesHandler: (([URL], @escaping (Bool) -> Void) -> Void)?
    /// Sensor 用它在真实外部拖拽期间临时关闭鼠标穿透，拖拽结束后立即恢复。
    var onExternalDragActivityChange: ((Bool) -> Void)?

    init(model: AppModel, shelf: ShelfWindowController, overlay: DragDropOverlayController) {
        self.model = model
        self.shelf = shelf
        self.overlay = overlay
        baselineChangeCount = dragPasteboard.changeCount

        overlay.onDragEntered = { [weak self] in
            self?.overlayDidEnter()
        }
        overlay.onDragExited = { [weak self] in
            self?.overlayDidExit()
        }
        overlay.onDrop = { [weak self] payload in
            self?.performOverlayDrop(payload) ?? false
        }
        overlay.onPromiseStarted = { [weak self] in
            self?.overlayPromiseDidStart()
        }
        overlay.onPromisedFiles = { [weak self] urls, acknowledge in
            guard let self else { acknowledge(false); return }
            self.performPromisedOverlayDrop(urls, acknowledge: acknowledge)
        }
    }

    deinit {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        if let mouseUpMonitor { NSEvent.removeMonitor(mouseUpMonitor) }
        successResetWorkItem?.cancel()
    }

    func start() {
        guard !running else { return }
        running = true
        monitorGeneration &+= 1
        let generation = monitorGeneration
        baselineChangeCount = dragPasteboard.changeCount
        stopMouseUpMonitoring()

        let dragMask: NSEvent.EventTypeMask = [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: dragMask) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, self.monitorGeneration == generation else { return }
                self.handleExternalDragEvent()
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        monitorGeneration &+= 1
        if let dragMonitor {
            NSEvent.removeMonitor(dragMonitor)
            self.dragMonitor = nil
        }
        stopMouseUpMonitoring()
        successResetWorkItem?.cancel()
        successResetWorkItem = nil
        overlay.hide()
        sessionRecognized = false
        currentScreen = nil
        state = .idle
        setExternalDragActivity(false)
    }

    /// SensorPanel 自身完成 drop 时不能只依赖 global mouseUp：
    /// AppKit 可能把结束事件留在本进程，因此显式收束本次外部拖拽状态。
    func sensorDragSessionDidFinish() {
        guard running else { return }
        cancelSession()
    }

    /// Shelf/Sensor 的可见性是现有系统拖放链路的事实来源。
    /// 一旦顶部 Sensor 展开 Drop 面板，附近目标立即让位；Sensor 收起而拖拽仍继续时再恢复附近目标。
    func shelfVisibilityDidChange(_ visible: Bool, onDisplayID visibleDisplayID: CGDirectDisplayID?) {
        guard sessionRecognized else { return }

        if visible {
            overlay.hide()
            if let id = visibleDisplayID ?? displayID(of: currentScreen) {
                state = .trackingExternalDrag(changeCount: dragPasteboard.changeCount, displayID: id)
            }
            return
        }

        guard let screen = screenUnderMouse(), let id = displayID(of: screen) else { return }
        currentScreen = screen
        guard nearbyAssistEnabled else {
            overlay.hide()
            state = .trackingExternalDrag(changeCount: dragPasteboard.changeCount, displayID: id)
            return
        }
        overlay.show(near: NSEvent.mouseLocation, on: screen, language: model.language)
        state = .targetVisible(displayID: id)
    }

    private func handleExternalDragEvent() {
        let changeCount = dragPasteboard.changeCount

        if !sessionRecognized {
            guard changeCount != baselineChangeCount else { return }
            baselineChangeCount = changeCount
            guard DropPayloadResolver.canRead(dragPasteboard),
                  let screen = screenUnderMouse(),
                  let id = displayID(of: screen) else { return }

            successResetWorkItem?.cancel()
            successResetWorkItem = nil
            sessionRecognized = true
            currentScreen = screen
            setExternalDragActivity(true)

            if shelf.isPanelVisible || !nearbyAssistEnabled {
                state = .trackingExternalDrag(changeCount: changeCount, displayID: id)
                if shelf.isPanelVisible {
                    dropLog.info("drag assist recognized; shelf already visible")
                } else {
                    dropLog.info("drag assist recognized; sensor-only mode")
                }
            } else {
                overlay.show(near: NSEvent.mouseLocation, on: screen, language: model.language)
                state = .targetVisible(displayID: id)
                dropLog.info("drag assist target visible on display \(id, privacy: .public)")
            }
            return
        }

        guard let screen = screenUnderMouse(), let id = displayID(of: screen) else { return }
        let changedDisplay = displayID(of: currentScreen) != id
        currentScreen = screen

        if shelf.isPanelVisible || !nearbyAssistEnabled {
            if overlay.isVisible { overlay.hide() }
            state = .trackingExternalDrag(changeCount: changeCount, displayID: id)
            return
        }

        // 同屏时目标保持固定，用户才能真正把拖拽物“追上”并放进去；只有跨屏或目标被隐藏时才重新定位。
        if changedDisplay || !overlay.isVisible {
            overlay.show(near: NSEvent.mouseLocation, on: screen, language: model.language)
        }
        state = .targetVisible(displayID: id)
    }

    private func handleExternalMouseUp() {
        switch state {
        case .succeeded:
            sessionRecognized = false
            currentScreen = nil
            baselineChangeCount = dragPasteboard.changeCount
            overlay.hide()
            setExternalDragActivity(false)
        case .resolvingPromise:
            // File Promise 已在 performDragOperation 内启动。鼠标松开是正常 drop 结束，
            // 不能把仍在后台写入的 promise 当作取消；Sensor 继续保持拖拽命中直到 promise 完成。
            sessionRecognized = false
            baselineChangeCount = dragPasteboard.changeCount
            // The drop gesture is over. File reception can continue without
            // keeping either a global mouse-up monitor or idle SensorPanels active.
            setExternalDragActivity(false)
        default:
            cancelSession()
        }
    }

    private func overlayDidEnter() {
        overlay.setReady(true)
        guard let screen = currentScreen ?? screenUnderMouse(), let id = displayID(of: screen) else { return }
        currentScreen = screen
        state = .receiving(displayID: id)
    }

    private func overlayDidExit() {
        overlay.setReady(false)
        guard sessionRecognized,
              let screen = currentScreen ?? screenUnderMouse(),
              let id = displayID(of: screen) else { return }
        state = .targetVisible(displayID: id)
    }

    private func overlayPromiseDidStart() {
        guard let screen = currentScreen ?? screenUnderMouse(), let id = displayID(of: screen) else { return }
        currentScreen = screen
        sessionRecognized = false
        baselineChangeCount = dragPasteboard.changeCount
        state = .resolvingPromise(displayID: id)
        // NSFilePromiseReceiver writes asynchronously after performDragOperation.
        // This callback is the reliable drop boundary: a global mouse-up event
        // may never arrive because AppKit handled it in our own process.
        // Keep the nearby progress UI, but stop intercepting ordinary clicks.
        setExternalDragActivity(false)
    }

    private func performPromisedOverlayDrop(
        _ urls: [URL], acknowledge: @escaping (Bool) -> Void
    ) {
        guard !urls.isEmpty, let promisedFilesHandler else {
            acknowledge(false)
            finishPromisedOverlayDrop(accepted: false)
            return
        }
        let generation = monitorGeneration
        promisedFilesHandler(urls) { [weak self] accepted in
            // Only the finished background copy authorizes staging cleanup.
            acknowledge(accepted)
            guard let self, self.running, self.monitorGeneration == generation else { return }
            self.finishPromisedOverlayDrop(accepted: accepted)
        }
    }

    private func finishPromisedOverlayDrop(accepted: Bool) {
        guard accepted else {
            overlay.hide()
            model.showToast(model.language == .zhCN ? "文件接收失败" : "Could not receive promised file")
            currentScreen = nil
            state = .idle
            setExternalDragActivity(false)
            return
        }

        let screen = currentScreen ?? screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            finishAcceptedDrop(on: screen)
        } else {
            overlay.hide()
            currentScreen = nil
            state = .idle
            setExternalDragActivity(false)
        }
    }

    private func performOverlayDrop(_ payload: NativeDropPayload) -> Bool {
        let accepted = dropHandler?(payload) ?? false
        guard accepted else {
            cancelSession()
            return false
        }
        let screen = currentScreen ?? screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            finishAcceptedDrop(on: screen)
        } else {
            overlay.hide()
            sessionRecognized = false
            state = .idle
            setExternalDragActivity(false)
        }
        return true
    }

    private func finishAcceptedDrop(on screen: NSScreen) {
        overlay.hide()
        overlay.setReady(false)
        currentScreen = screen
        sessionRecognized = false
        baselineChangeCount = dragPasteboard.changeCount
        setExternalDragActivity(false)

        shelf.showPeek(on: screen)
        if model.settings.shelfKeepOpen {
            shelf.scheduleExpanded(on: screen, delay: 0.85)
        } else {
            shelf.scheduleHide(delay: 0.85)
        }

        if let id = displayID(of: screen) {
            state = .succeeded(displayID: id)
        } else {
            state = .idle
            currentScreen = nil
            return
        }

        successResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .succeeded = self.state {
                self.state = .idle
                self.currentScreen = nil
            }
            self.successResetWorkItem = nil
        }
        successResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95, execute: work)
    }

    private func cancelSession() {
        successResetWorkItem?.cancel()
        successResetWorkItem = nil
        state = .cancelling
        overlay.hide()
        overlay.setReady(false)
        sessionRecognized = false
        baselineChangeCount = dragPasteboard.changeCount
        currentScreen = nil
        state = .idle
        setExternalDragActivity(false)
    }

    private func setExternalDragActivity(_ active: Bool) {
        if SensorMouseEventPolicy.shouldMonitorGlobalMouseUp(externalDragSessionActive: active) {
            startMouseUpMonitoring()
        } else {
            stopMouseUpMonitoring()
        }

        guard externalDragActivityNotified != active else { return }
        externalDragActivityNotified = active
        onExternalDragActivityChange?(active)
    }

    private func startMouseUpMonitoring() {
        guard running, mouseUpMonitor == nil else { return }
        let generation = monitorGeneration
        let upMask: NSEvent.EventTypeMask = [.leftMouseUp, .rightMouseUp, .otherMouseUp]
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: upMask) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, self.monitorGeneration == generation, self.mouseUpMonitor != nil else { return }
                self.handleExternalMouseUp()
            }
        }
    }

    private func stopMouseUpMonitoring() {
        guard let mouseUpMonitor else { return }
        NSEvent.removeMonitor(mouseUpMonitor)
        self.mouseUpMonitor = nil
    }

    private var nearbyAssistEnabled: Bool {
        model.settings.dragAssistMode == .nearby
    }

    private func screenUnderMouse() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    private func displayID(of screen: NSScreen?) -> CGDirectDisplayID? {
        guard let screen else { return nil }
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
#endif
