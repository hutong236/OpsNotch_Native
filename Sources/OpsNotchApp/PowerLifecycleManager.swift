#if os(macOS)
import AppKit
import CoreGraphics
import OpsNotchCore
import os

/// NSWorkspace notifications are delivered on the main queue. Apply synchronously
/// before returning from willSleep; do not queue another asynchronous Task.
@MainActor
final class PowerLifecycleManager {
    private let center: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private(set) var state = PowerLifecycleState()
    private let displayIsAwake: () -> Bool
    private let onPause: () -> Void
    private let onResume: () -> Void
    private let log = Logger(subsystem: "lab.hutong.opsnotch", category: "power")

    init(
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        displayIsAwake: @escaping () -> Bool = {
            NSScreen.screens.contains { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return false }
                return CGDisplayIsAsleep(id) == 0
            }
        },
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void
    ) {
        self.center = center
        self.displayIsAwake = displayIsAwake
        self.onPause = onPause
        self.onResume = onResume
    }

    func start() {
        guard observers.isEmpty else { return }
        let events: [(Notification.Name, PowerLifecycleState.Event)] = [
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive)
        ]
        for (name, event) in events {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handle(event) }
            })
        }
    }

    func stop() {
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
    }

    private func handle(_ event: PowerLifecycleState.Event) {
        let wasRunning = state.allowsInteractiveWork
        // A system wake can occur with all displays still asleep. Retain a
        // separate screen blocker until the display-wake notification arrives.
        if case .systemDidWake = event, !displayIsAwake() {
            state.apply(.screensDidSleep)
        }
        state.apply(event)
        guard wasRunning != state.allowsInteractiveWork else { return }
        if state.allowsInteractiveWork {
            log.info("Interactive work resumed")
            onResume()
        } else {
            log.info("Interactive work paused")
            onPause()
        }
    }
}
#endif
