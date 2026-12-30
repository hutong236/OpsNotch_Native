#if os(macOS)
import AppKit
import XCTest
import OpsNotchCore
@testable import OpsNotchApp

final class PowerLifecycleManagerTests: XCTestCase {
    @MainActor
    func testNotificationRegistrationAndOverlappingSleepReasons() {
        let center = NotificationCenter()
        var transitions: [String] = []
        let manager = PowerLifecycleManager(center: center, displayIsAwake: { true }, onPause: {
            transitions.append("pause")
        }, onResume: {
            transitions.append("resume")
        })
        manager.start()
        manager.start()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(transitions, ["pause"])
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(transitions, ["pause", "resume"])
        manager.stop()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(transitions, ["pause", "resume"])
    }

    @MainActor
    func testSystemWakeWithSleepingDisplaysStaysPaused() {
        let center = NotificationCenter()
        var resumes = 0
        let manager = PowerLifecycleManager(center: center, displayIsAwake: { false },
                                            onPause: {}, onResume: { resumes += 1 })
        manager.start()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(resumes, 0)
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(resumes, 1)
    }

    @MainActor
    func testClipboardPauseResumeIsIdempotentAndPreservesBaseline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(store: ShelfStoreService(rootURL: root))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = ClipboardManager(model: model, pasteboard: pasteboard)
        clipboard.startMonitoring()
        clipboard.startMonitoring()
        XCTAssertTrue(clipboard.isMonitoring)
        clipboard.pauseForPower()
        clipboard.pauseForPower()
        clipboard.startMonitoring()
        XCTAssertFalse(clipboard.isMonitoring)
        clipboard.copyFromApp("own copy")
        XCTAssertFalse(clipboard.catchIfChanged())
        clipboard.resumeFromPower()
        clipboard.resumeFromPower()
        XCTAssertTrue(clipboard.isMonitoring)
        XCTAssertFalse(clipboard.catchIfChanged())
        clipboard.stopMonitoring()
        XCTAssertFalse(clipboard.isMonitoring)
    }

    @MainActor
    func testResumeCapturesLatestExternalClipboardOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(store: ShelfStoreService(rootURL: root))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = ClipboardManager(model: model, pasteboard: pasteboard)
        defer { clipboard.stopMonitoring() }
        clipboard.startMonitoring()
        clipboard.pauseForPower()
        pasteboard.clearContents()
        pasteboard.setString("external while paused", forType: .string)
        XCTAssertFalse(clipboard.catchIfChanged())
        clipboard.resumeFromPower()
        clipboard.resumeFromPower()
        XCTAssertFalse(clipboard.catchIfChanged())
        for _ in 0..<100 {
            if model.items.contains(where: { $0.content == "external while paused" }) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.items.filter { $0.content == "external while paused" }.count, 1)
    }
}
#endif
