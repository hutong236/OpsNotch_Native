import XCTest
@testable import OpsNotchCore

final class PowerLifecycleStateTests: XCTestCase {
    func testDuplicateEventsOnlyPauseAndResumeOnce() {
        var state = PowerLifecycleState()
        XCTAssertTrue(state.allowsInteractiveWork)
        XCTAssertTrue(state.apply(.systemWillSleep))
        XCTAssertFalse(state.apply(.systemWillSleep))
        XCTAssertFalse(state.allowsInteractiveWork)
        XCTAssertTrue(state.apply(.systemDidWake))
        XCTAssertFalse(state.apply(.systemDidWake))
        XCTAssertTrue(state.allowsInteractiveWork)
    }

    func testWakeWhileScreenOrSessionInactiveDoesNotResume() {
        var state = PowerLifecycleState()
        XCTAssertTrue(state.apply(.screensDidSleep))
        XCTAssertFalse(state.apply(.systemWillSleep))
        XCTAssertFalse(state.apply(.sessionDidResignActive))
        XCTAssertFalse(state.apply(.systemDidWake))
        XCTAssertFalse(state.apply(.screensDidWake))
        XCTAssertFalse(state.allowsInteractiveWork)
        XCTAssertTrue(state.apply(.sessionDidBecomeActive))
        XCTAssertTrue(state.allowsInteractiveWork)
    }

    func testScreenWakeBeforeSystemWakeDoesNotResume() {
        var state = PowerLifecycleState()
        XCTAssertTrue(state.apply(.systemWillSleep))
        XCTAssertFalse(state.apply(.screensDidSleep))
        XCTAssertFalse(state.apply(.screensDidWake))
        XCTAssertFalse(state.allowsInteractiveWork)
        XCTAssertTrue(state.apply(.systemDidWake))
    }

    func testRepeatedCycles() {
        var state = PowerLifecycleState()
        for _ in 0..<20 {
            XCTAssertTrue(state.apply(.screensDidSleep))
            XCTAssertTrue(state.apply(.screensDidWake))
        }
    }
}
