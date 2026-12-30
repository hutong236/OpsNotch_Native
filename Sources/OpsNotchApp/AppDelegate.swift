#if os(macOS)
import AppKit
import OpsNotchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var clipboard: ClipboardManager!
    private var shelf: ShelfWindowController!
    private var focusReturn: FocusReturnCoordinator!
    private var sensors: SensorManager!
    private var dragOverlay: DragDropOverlayController!
    private var dragCoordinator: DragSessionCoordinator!
    private var settingsWindow: SettingsWindowController!
    private var statusBar: StatusBarController!
    private var hotkey: HotkeyService!
    private var finderReveal: FinderRevealController!
    private var unifiedFinder: UnifiedFinderCoordinator!
    private var inputMethodManager: InputMethodManager!
    private var desktopCommands: DesktopCommandIntegration!
    private var powerLifecycle: PowerLifecycleManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)

        let store = ShelfStoreService(rootURL: ShelfStoreService.defaultRootURL())
        model = AppModel(store: store)
        DragOutLifecycleCoordinator.shared.bind(model: model)
        model.cleanupStaleDragOutRecallStorage()
        DropPayloadResolver.shared.cleanupStaleStaging(rootURL: store.rootURL)

        desktopCommands = DesktopCommandIntegration(model: model)
        clipboard = ClipboardManager(model: model)
        shelf = ShelfWindowController(model: model, clipboard: clipboard)
        // Quick Shelf 会临时成为 key window；集中管理原应用焦点的记录与归还。
        focusReturn = FocusReturnCoordinator()
        desktopCommands.shelf = shelf
        shelf.onWillBeginKeyboardSession = { [weak desktopCommands] in desktopCommands?.captureSourceWindow() }
        shelf.onEndKeyboardSession = { [weak desktopCommands] in desktopCommands?.endKeyboardSession() }
        desktopCommands.beforeDesktopAction = { [weak focusReturn] in focusReturn?.discardSession() }
        sensors = SensorManager(model: model, shelf: shelf, clipboard: clipboard)
        shelf.dropHandler = { [weak sensors] payload in sensors?.handleDrop(payload: payload) ?? false }

        // Promise 与普通 drop 一样通过 SensorManager 汇聚存储语义；Promise 始终复制入受管目录。
        let promisedFilesHandler: ([URL], @escaping (Bool) -> Void) -> Void = { [weak sensors] urls, completion in
            guard let sensors else { completion(false); return }
            sensors.handlePromisedDrop(urls: urls, completion: completion)
        }
        shelf.promisedFilesHandler = promisedFilesHandler

        // Drag Engine V2：外部有效拖拽时主动在鼠标附近提供零权限 Drop Zone。
        dragOverlay = DragDropOverlayController()
        dragCoordinator = DragSessionCoordinator(model: model, shelf: shelf, overlay: dragOverlay)
        dragCoordinator.dropHandler = { [weak sensors] payload in
            sensors?.handleDrop(payload: payload) ?? false
        }
        dragCoordinator.promisedFilesHandler = promisedFilesHandler
        dragCoordinator.onExternalDragActivityChange = { [weak sensors] active in
            sensors?.setExternalDragSessionActive(active)
        }
        sensors.onNativeDragSessionFinished = { [weak dragCoordinator] in
            dragCoordinator?.sensorDragSessionDidFinish()
        }

        // Shelf 可见性 → 各屏 Sensor 指示点 + Drag Assist 目标协调（事件驱动，无轮询）。
        shelf.onVisibilityChange = { [weak self] visible, displayID in
            guard let self else { return }
            self.sensors.setShelfVisible(visible, onDisplayID: displayID)
            self.dragCoordinator.shelfVisibilityDidChange(visible, onDisplayID: displayID)
        }

        // 可见 100ms、交互后台 400ms、长期空闲 800ms。
        clipboard.panelVisibleProvider = { [weak shelf] in shelf?.isPanelVisible ?? false }

        unifiedFinder = UnifiedFinderCoordinator(model: model, shelf: shelf)
        model.requestOpenFinderPath = { [weak unifiedFinder] path, quickPathID in
            unifiedFinder?.open(path: path, quickPathID: quickPathID)
        }

        hotkey = CarbonHotkeyService(id: 1)
        hotkey.onFire = { [weak self] in self?.shelf.toggleSummon() }
        model.hotkeyApply = { [weak hotkey] shortcut in hotkey?.apply(shortcut) }
        hotkey.apply(model.settings.hotkey)

        finderReveal = FinderRevealController(model: model) { [weak self] in
            guard let self else { return }
            if self.shelf.isPanelVisible {
                self.model.experience.highlightFinderDefault()
            } else {
                self.shelf.toggleSummon()
            }
        }
        inputMethodManager = InputMethodManager()
        settingsWindow = SettingsWindowController(
            model: model,
            finderReveal: finderReveal,
            inputMethodManager: inputMethodManager
        )
        statusBar = StatusBarController(
            model: model,
            shelf: shelf,
            sensors: sensors,
            settings: settingsWindow
        )

        model.settingsDidChange = { [weak self] in
            guard let self else { return }
            self.sensors.rebuild()
            self.statusBar.rebuildMenu()
            self.hotkey.apply(self.model.settings.hotkey)
            self.finderReveal.syncFromSettings()
        }

        powerLifecycle = PowerLifecycleManager(onPause: { [weak self] in
            guard let self else { return }
            self.clipboard.pauseForPower()
            self.dragCoordinator.stop()
            self.focusReturn.discardSession()
            self.shelf.pauseForPower()
            self.inputMethodManager.pauseForPower()
        }, onResume: { [weak self] in
            guard let self else { return }
            self.sensors.rebuild()
            self.shelf.resumeFromPower()
            self.dragCoordinator.start()
            self.clipboard.resumeFromPower()
            self.inputMethodManager.resumeFromPower()
        })
        powerLifecycle.start()
        dragCoordinator.start()
        clipboard.startMonitoring()

        // 常驻展开（图钉）模式：启动后按显示策略直接展开。
        if model.settings.shelfKeepOpen, let screen = sensors.preferredLaunchScreen() {
            shelf.showExpanded(on: screen)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        powerLifecycle?.stop()
        dragCoordinator?.stop()
        clipboard?.stopMonitoring()
    }

}
#endif
