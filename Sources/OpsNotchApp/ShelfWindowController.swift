#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import OpsNotchCore

@MainActor
final class ShelfWindowController: NSObject {
    private let model: AppModel
    private let clipboard: ClipboardManager
    private let panel: ShelfPanel
    private let dropContainer: ShelfDropContainerView
    private let presentationCoordinator: ShelfPresentationCoordinator
    private let keyboardController: ShelfKeyboardController
    private var hostingView: NSHostingView<AnyView>!
    private var currentScreen: NSScreen?
    private var hideWorkItem: DispatchWorkItem?
    private var hoverExpandWorkItem: DispatchWorkItem?
    private var resignObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var powerPaused = false
    private var restoreExpandedAfterWake = false
    private var presentationGeneration: UInt64 = 0
    var presentation: ShelfPresentationState {
        presentationCoordinator.state
    }
    /// 抽屉窗口拖放入柜处理器,由 AppDelegate 注入(复用 SensorManager 的入柜逻辑)。
    var dropHandler: ((NativeDropPayload) -> Bool)?
    /// File Promise 完成后的入柜处理器。Promise 文件必须复制进 Shelf 管理目录，不能长期引用 staging。
    var promisedFilesHandler: (([URL], @escaping (Bool) -> Void) -> Void)?
    /// Shelf 可见性变化回调(可见?, 所在屏 displayID):供 Sensor 驱动入口指示点,事件驱动、无轮询。
    var onVisibilityChange: ((Bool, CGDirectDisplayID?) -> Void)?
    /// Capture the external window synchronously, before the panel takes keyboard focus.
    var onWillBeginKeyboardSession: (() -> Void)?
    var onEndKeyboardSession: (() -> Void)?
    /// Shelf 当前展示所在屏的 displayID;隐藏时为 nil。
    private(set) var visibleDisplayID: CGDirectDisplayID?

    init(model: AppModel, clipboard: ClipboardManager) {
        self.model = model
        self.clipboard = clipboard
        panel = ShelfPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        dropContainer = ShelfDropContainerView(frame: .zero)
        presentationCoordinator = ShelfPresentationCoordinator()
        keyboardController = ShelfKeyboardController(model: model, clipboard: clipboard)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true

        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        // contentView 用拖放容器包住 SwiftUI 内容:拖到已展开面板/Drop 提示条上松手也入柜,
        // 落点不再只限刘海 Sensor(NSHostingView 自身不处理拖放,事件上溯到容器)。
        dropContainer.onDropPayload = { [weak self] payload in self?.acceptDrop(payload) ?? false }
        dropContainer.onPromiseStarted = { [weak self] in self?.promiseReceiveStarted() }
        dropContainer.onPromisedFiles = { [weak self] urls, acknowledge in
            guard let self else { acknowledge(false); return }
            self.acceptPromisedFiles(urls, acknowledge: acknowledge)
        }
        dropContainer.addSubview(hostingView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: dropContainer.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: dropContainer.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: dropContainer.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: dropContainer.trailingAnchor),
        ])
        panel.contentView = dropContainer
        panel.orderOut(nil)

        model.shelfHoverChanged = { [weak self] hovered in
            if hovered { self?.cancelHide() } else { self?.scheduleHide(delay: 0.35) }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.powerPaused, self.panel.isVisible else { return }
                let menuTracking = NSApp.keyWindow?.level == .popUpMenu
                // 常驻展开模式下失 key 不收起,保留可见。
                // 编辑器 sheet 在展示期间会夺走 key,不能因此把面板连同 sheet 收起。
                if !menuTracking, !self.model.settings.shelfKeepOpen, self.model.editorDraft == nil {
                    self.hide()
                }
            }
        }

        model.requestHide = { [weak self] in self?.hide() }
        model.requestDelayedHide = { [weak self] in self?.scheduleHide(delay: 0.6) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  self.panel.isKeyWindow,
                  self.presentation == .expanded,
                  self.model.editorDraft == nil else { return event }
            let handled = MainActor.assumeIsolated {
                self.keyboardController.handle(event, firstResponder: self.panel.firstResponder)
            }
            return handled ? nil : event
        }
    }

    deinit {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    /// 普通鼠标进入 Sensor 时略微延迟完整展开，让 draggingEntered 有机会优先接管。
    func scheduleExpanded(on screen: NSScreen, delay: TimeInterval = 0.10) {
        cancelScheduledExpand()
        guard !powerPaused else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.showExpanded(on: screen)
        }
        hoverExpandWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancelScheduledExpand() {
        hoverExpandWorkItem?.cancel()
        hoverExpandWorkItem = nil
    }

    func showExpanded(on screen: NSScreen) {
        show(.expanded, on: screen)
    }

    func showDrop(on screen: NSScreen) {
        show(.dropTarget, on: screen)
    }

    func showPeek(on screen: NSScreen) {
        show(.peek, on: screen)
    }

    func showConfirmation(on screen: NSScreen) {
        show(.confirmation, on: screen)
    }

    func hide() {
        guard !powerPaused else { return }
        presentationGeneration &+= 1
        let generation = presentationGeneration
        cancelHide()
        cancelScheduledExpand()
        model.focusRequestToken = nil
        onEndKeyboardSession?()
        guard panel.isVisible else {
            presentationCoordinator.hide()
            hostingView.rootView = rootView(for: .hidden)
            return
        }

        let previousState = presentation
        presentationCoordinator.hide()

        // Expanded closes immediately for keyboard/focus responsiveness. Compact
        // notch states may visually retract, unless Reduce Motion is enabled.
        guard previousState != .expanded, let screen = currentScreen else {
            panel.orderOut(nil)
            hostingView.rootView = rootView(for: .hidden)
            notifyVisibility(false)
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let collapsed = collapsedFrame(for: screen, width: panel.frame.width)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion
                ? OpsMotion.duration(for: .instant, reduceMotion: true)
                : OpsMotion.spatialDuration(for: .expressive, reduceMotion: false)
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if !reduceMotion {
                panel.animator().setFrame(collapsed, display: true)
            }
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.powerPaused,
                      self.presentationGeneration == generation else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.hostingView.rootView = self.rootView(for: .hidden)
                self.notifyVisibility(false)
            }
        }
    }

    /// Never start a new hover/hide animation while asleep. Retain the expanded
    /// hierarchy (including editor drafts) but order it out; transient drop UI
    /// belongs to a gesture that ended at the power boundary.
    func pauseForPower() {
        guard !powerPaused else { return }
        powerPaused = true
        presentationGeneration &+= 1
        restoreExpandedAfterWake = panel.isVisible && presentation == .expanded
        cancelHide()
        cancelScheduledExpand()
        model.focusRequestToken = nil
        onEndKeyboardSession?()
        panel.orderOut(nil)
        panel.alphaValue = 1
        if !restoreExpandedAfterWake {
            presentationCoordinator.hide()
            hostingView.rootView = rootView(for: .hidden)
        }
        notifyVisibility(false)
    }

    func resumeFromPower() {
        guard powerPaused else { return }
        powerPaused = false
        let restore = restoreExpandedAfterWake
        restoreExpandedAfterWake = false
        guard restore, let screen = NSScreen.screens.first(where: { displayID(of: $0) == displayID(of: currentScreen) })
                ?? NSScreen.main ?? NSScreen.screens.first else {
            if restore {
                presentationCoordinator.hide()
                hostingView.rootView = rootView(for: .hidden)
            }
            return
        }
        currentScreen = screen
        panel.alphaValue = 1
        panel.setFrame(frame(for: .expanded, on: screen), display: true)
        // Restore existing content without making the utility the key window.
        panel.orderFrontRegardless()
        notifyVisibility(true)
    }

    private func notifyVisibility(_ visible: Bool) {
        let nextID = visible ? displayID(of: currentScreen) : nil
        guard nextID != visibleDisplayID else { return }
        visibleDisplayID = nextID
        onVisibilityChange?(visible, nextID)
    }

    private func displayID(of screen: NSScreen?) -> CGDirectDisplayID? {
        guard let screen else { return nil }
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// 全局热键呼出的切换语义:拖放会话(drop 态)忽略;面板可见即收起;
    /// 否则在鼠标所在屏展开并进入键盘流。
    func toggleSummon() {
        guard !powerPaused, presentation != .dropTarget else { return }
        if panel.isVisible {
            hide()
        } else {
            showExpanded(on: screenUnderMouse())
        }
    }

    var isPanelVisible: Bool { panel.isVisible }

    /// 抽屉窗口上的落放入柜:成功后显示同款 ✓ 反馈并延时收起。
    private func acceptDrop(_ payload: NativeDropPayload) -> Bool {
        let accepted = dropHandler?(payload) ?? false
        if accepted { showAcceptedDropFeedback() }
        return accepted
    }

    private func promiseReceiveStarted() {
        cancelHide()
        model.showToast(L10n.text("receivingFile", model.language))
    }

    private func acceptPromisedFiles(_ urls: [URL], acknowledge: @escaping (Bool) -> Void) {
        guard !urls.isEmpty, let promisedFilesHandler else {
            acknowledge(false)
            model.showToast(L10n.text("promisedFileReceiveFailed", model.language))
            if !model.settings.shelfKeepOpen { scheduleHide(delay: 0.5) }
            return
        }
        promisedFilesHandler(urls) { [weak self] accepted in
            acknowledge(accepted)
            guard let self else { return }
            if accepted {
                self.showAcceptedDropFeedback()
            } else {
                self.model.showToast(L10n.text("promisedFileReceiveFailed", self.model.language))
                if !self.model.settings.shelfKeepOpen { self.scheduleHide(delay: 0.5) }
            }
        }
    }

    private func showAcceptedDropFeedback() {
        let screen = currentScreen ?? screenUnderMouse()
        show(.confirmation, on: screen)
        if model.settings.shelfKeepOpen {
            // 常驻模式：成功反馈展示后重新展开并保持,不调度隐藏。
            scheduleExpanded(on: screen, delay: 0.85)
        } else {
            scheduleHide(delay: 0.85)
        }
    }

    private func screenUnderMouse() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? currentScreen
            ?? NSScreen.main
            ?? NSScreen.screens.first
            ?? NSScreen()
    }

    func scheduleHide(delay: TimeInterval = 0.5) {
        cancelHide()
        // 常驻展开（图钉）模式：所有自动隐藏路径在汇聚点失效；显式隐藏(Esc/取消图钉)走 hide() 直达路径。
        guard !powerPaused, panel.isVisible, !model.settings.shelfKeepOpen else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.model.shelfHovered, self.model.editorDraft == nil else { return }
            let mouseInsidePanel = self.panel.frame.contains(NSEvent.mouseLocation)
            let menuTracking = NSApp.keyWindow?.level == .popUpMenu
            if mouseInsidePanel || menuTracking {
                self.scheduleHide(delay: 0.35)
                return
            }
            self.hide()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancelHide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
    }

    private func show(_ state: ShelfPresentationState, on screen: NSScreen) {
        guard !powerPaused else { return }
        presentationGeneration &+= 1
        cancelHide()
        cancelScheduledExpand()
        let wasVisible = panel.isVisible
        let previousState = presentation

        if state == .expanded && (!wasVisible || previousState != .expanded) {
            onWillBeginKeyboardSession?()
        }

        transitionPresentation(to: state)
        currentScreen = screen
        model.focusRequestToken = (state == .expanded) ? UUID() : nil
        hostingView.rootView = rootView(for: state)

        let targetFrame = frame(for: state, on: screen)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if state == .dropTarget && !wasVisible {
            panel.alphaValue = 0
            if reduceMotion {
                panel.setFrame(targetFrame, display: false)
            } else {
                panel.setFrame(collapsedFrame(for: screen, width: targetFrame.width), display: false)
            }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion
                    ? OpsMotion.duration(for: .instant, reduceMotion: true)
                    : OpsMotion.spatialDuration(for: .expressive, reduceMotion: false)
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                if !reduceMotion {
                    panel.animator().setFrame(targetFrame, display: true)
                }
                panel.animator().alphaValue = 1
            }
        } else if wasVisible && previousState != state && state != .expanded {
            if reduceMotion {
                panel.setFrame(targetFrame, display: true)
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion
                    ? OpsMotion.duration(for: .instant, reduceMotion: true)
                    : OpsMotion.spatialDuration(for: .standard, reduceMotion: false)
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                if !reduceMotion {
                    panel.animator().setFrame(targetFrame, display: true)
                }
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.setFrame(targetFrame, display: true)
            panel.orderFrontRegardless()
        }

        if state == .expanded {
            panel.makeKey()
        }
        notifyVisibility(true)
    }

    private func rootView(for state: ShelfPresentationState) -> AnyView {
        switch state {
        case .expanded, .dropTarget, .peek:
            return AnyView(ShelfRootView(model: model, clipboard: clipboard, presentation: state))
        case .confirmation:
            return AnyView(DropSuccessFeedbackView(language: model.language))
        case .hidden:
            return AnyView(EmptyView())
        }
    }

    private func transitionPresentation(to state: ShelfPresentationState) {
        switch state {
        case .hidden: presentationCoordinator.hide()
        case .peek: presentationCoordinator.showPeek()
        case .expanded: presentationCoordinator.showExpanded()
        case .dropTarget: presentationCoordinator.showDropTarget()
        case .confirmation: presentationCoordinator.showConfirmation()
        }
    }

    private func frame(for state: ShelfPresentationState, on screen: NSScreen) -> NSRect {
        let size = size(for: state)
        let sensorHeight = SensorGeometry.height(for: screen)
        return NSRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - sensorHeight - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func collapsedFrame(for screen: NSScreen, width: CGFloat) -> NSRect {
        let sensorHeight = SensorGeometry.height(for: screen)
        let height: CGFloat = 8
        return NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - sensorHeight - height,
            width: width,
            height: height
        )
    }

    private func size(for state: ShelfPresentationState) -> NSSize {
        switch state {
        case .hidden: return .zero
        case .expanded: return NSSize(width: 720, height: 560)
        case .dropTarget: return NSSize(width: 350, height: 112)
        case .peek, .confirmation: return NSSize(width: 320, height: 68)
        }
    }
}

/// 放入完成后的唯一反馈：不展示 Pinned/Recent，也不暴露完整清单。
private struct DropSuccessFeedbackView: View {
    let language: AppLanguage
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var title: String { L10n.text("dropSuccessTitle", language) }
    private var hint: String { L10n.text("dropSuccessHint", language) }
    private var increasedContrast: Bool { colorSchemeContrast == .increased }

    var body: some View {
        HStack(spacing: OpsSpacing.medium) {
            Image(systemName: "checkmark.circle.fill")
                .font(OpsTypography.prominentIcon)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: OpsSpacing.micro) {
                Text(title)
                    .font(OpsTypography.bodyStrong)
                Text(hint)
                    .font(OpsTypography.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, OpsSpacing.large)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: OpsRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpsRadius.card, style: .continuous)
                .strokeBorder(
                    OpsSurface.panelStroke(increasedContrast: increasedContrast),
                    lineWidth: increasedContrast ? 1 : 0.5
                )
        )
        .padding(OpsSpacing.small)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title). \(hint)"))
    }
}

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 抽屉窗口的拖放接收容器:SwiftUI 内容(NSHostingView)不处理拖放,
/// 拖放事件上溯到本容器统一入柜,与 SensorView 共用 DropPayloadResolver 管线。
final class ShelfDropContainerView: NSView {
    var onDropPayload: ((NativeDropPayload) -> Bool)?
    var onPromiseStarted: (() -> Void)?
    var onPromisedFiles: (([URL], @escaping (Bool) -> Void) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerDropTypes()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerDropTypes()
    }

    private func registerDropTypes() {
        // 保留静态检查要求的基础类型，同时接受 Safari/Photos 等 File Promise。
        registerForDraggedTypes([.fileURL, .URL, .string])
        registerForDraggedTypes([.fileURL, .URL, .string] + DropPayloadResolver.promisePasteboardTypes)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        DropPayloadResolver.canRead(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        DropPayloadResolver.canRead(sender.draggingPasteboard) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        DropPayloadResolver.shared.performDrop(
            from: sender.draggingPasteboard,
            onPromiseStarted: { [weak self] in self?.onPromiseStarted?() },
            handleImmediate: { [weak self] payload in
                guard let self else { return false }
                dropLog.info("shelf drop \(payload.logSummary, privacy: .public)")
                return self.onDropPayload?(payload) ?? false
            },
            handlePromised: { [weak self] urls, acknowledge in
                guard let handler = self?.onPromisedFiles else { acknowledge(false); return }
                handler(urls, acknowledge)
            }
        )
    }
}
#endif
