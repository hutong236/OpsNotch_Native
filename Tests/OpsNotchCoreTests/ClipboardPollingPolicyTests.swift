import XCTest
@testable import OpsNotchCore

final class ClipboardPollingPolicyTests: XCTestCase {
    func testHiddenShelfKeepsExistingCaptureCadenceButAddsTimerTolerance() {
        let schedule = ClipboardPollingPolicy.schedule(panelVisible: false)

        XCTAssertEqual(schedule.intervalMilliseconds, 400)
        XCTAssertEqual(schedule.toleranceMilliseconds, 100)
    }

    func testLongIdleBacksOffOnlyWhenShelfHidden() {
        let schedule = ClipboardPollingPolicy.schedule(panelVisible: false, userIdle: true)
        XCTAssertEqual(schedule.intervalMilliseconds, 800)
        XCTAssertEqual(schedule.toleranceMilliseconds, 200)
        XCTAssertEqual(ClipboardPollingPolicy.schedule(panelVisible: true, userIdle: true),
                       ClipboardPollingPolicy.schedule(panelVisible: true))
    }

    func testVisibleShelfKeepsFastCaptureCadenceWithSmallTolerance() {
        let schedule = ClipboardPollingPolicy.schedule(panelVisible: true)

        XCTAssertEqual(schedule.intervalMilliseconds, 100)
        XCTAssertEqual(schedule.toleranceMilliseconds, 20)
    }
}
