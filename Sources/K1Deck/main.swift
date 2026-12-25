import AppKit

// Two copies would fight over the keyboard and the settings, so the second one leaves before it does anything.
let isAlreadyRunning = NSRunningApplication.runningApplications(withBundleIdentifier: AppDelegate.bundleID)
    .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
if isAlreadyRunning {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
