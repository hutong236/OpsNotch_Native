public enum ClipboardPollingPolicy {
    public struct Schedule: Equatable, Sendable {
        public let intervalMilliseconds: Int
        public let toleranceMilliseconds: Int

        public init(intervalMilliseconds: Int, toleranceMilliseconds: Int) {
            self.intervalMilliseconds = intervalMilliseconds
            self.toleranceMilliseconds = toleranceMilliseconds
        }
    }

    /// Preserve the normal capture cadence during interaction. Only back off
    /// when both clipboard activity and keyboard/mouse input have been idle.
    public static let idleThresholdSeconds: Double = 60
    public static func schedule(panelVisible: Bool, userIdle: Bool = false) -> Schedule {
        if panelVisible {
            return Schedule(intervalMilliseconds: 100, toleranceMilliseconds: 20)
        }
        if userIdle {
            return Schedule(intervalMilliseconds: 800, toleranceMilliseconds: 200)
        }
        return Schedule(intervalMilliseconds: 400, toleranceMilliseconds: 100)
    }
}
