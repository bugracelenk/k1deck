/// Why nothing is drawn. Sleep and lock overlap, so one of them ending must not resume by itself.
struct PauseReasons {
    enum Reason: Hashable {
        case screensAsleep, sessionInactive, screenLocked
    }

    private var reasons: Set<Reason> = []

    var isPaused: Bool { !reasons.isEmpty }

    mutating func set(_ reason: Reason, _ holds: Bool) {
        if holds {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
    }
}
