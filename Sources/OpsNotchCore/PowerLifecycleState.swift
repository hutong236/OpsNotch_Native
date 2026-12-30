/// Independent sleep reasons prevent an early wake notification from restarting work
/// while the display or user session is still inactive.
public struct PowerLifecycleState: Equatable, Sendable {
    public enum Event: Sendable {
        case systemWillSleep, systemDidWake
        case screensDidSleep, screensDidWake
        case sessionDidResignActive, sessionDidBecomeActive
    }

    public private(set) var systemSleeping = false
    public private(set) var screensSleeping = false
    public private(set) var sessionInactive = false

    public var allowsInteractiveWork: Bool {
        !systemSleeping && !screensSleeping && !sessionInactive
    }

    public init() {}

    /// Returns true only when the effective running/paused state changes.
    @discardableResult
    public mutating func apply(_ event: Event) -> Bool {
        let previous = allowsInteractiveWork
        switch event {
        case .systemWillSleep: systemSleeping = true
        case .systemDidWake: systemSleeping = false
        case .screensDidSleep: screensSleeping = true
        case .screensDidWake: screensSleeping = false
        case .sessionDidResignActive: sessionInactive = true
        case .sessionDidBecomeActive: sessionInactive = false
        }
        return previous != allowsInteractiveWork
    }
}
