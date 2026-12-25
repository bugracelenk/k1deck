import AppKit

/// The vendor's app, which cannot share the keyboard with K1Deck.
@MainActor enum StreamDock {
    static let bundleID = "com.mirabox.streamdock"

    private static var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
    }

    static var isRunning: Bool { !running.isEmpty }

    /// Asks it to quit, as the user would. It is never forced.
    static func terminate() {
        for app in running {
            app.terminate()
        }
    }
}
