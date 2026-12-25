import Testing
@testable import K1Deck

@Test func pausedWhileAnyReasonHolds() {
    var reasons = PauseReasons()
    #expect(!reasons.isPaused)

    reasons.set(.screensAsleep, true)
    reasons.set(.screenLocked, true)
    #expect(reasons.isPaused)
    reasons.set(.screensAsleep, false)
    #expect(reasons.isPaused)
    // A repeated announcement must not need a second release.
    reasons.set(.screenLocked, true)
    reasons.set(.screenLocked, false)
    #expect(!reasons.isPaused)
    reasons.set(.sessionInactive, false)
    #expect(!reasons.isPaused)
}
