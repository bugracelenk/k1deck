import AppKit
import ApplicationServices
import IOKit.hid
import ServiceManagement

enum LoginStatus: Equatable {
    case off, enabled, requiresApproval
}

enum FileChoice: Equatable {
    case image, app
}

/// What the panel asks of the system, so that tests can answer instead.
struct PanelSystem {
    var inputMonitoringGranted: @MainActor () -> Bool
    var accessibilityTrusted: @MainActor () -> Bool
    /// Also lists K1Deck under Accessibility in System Settings.
    var promptAccessibility: @MainActor () -> Void
    var openURL: @MainActor (URL) -> Void
    var streamDockIsRunning: @MainActor () -> Bool
    var terminateStreamDock: @MainActor () -> Void
    var loginStatus: @MainActor () -> LoginStatus
    var registerLogin: @MainActor () throws -> Void
    var unregisterLogin: @MainActor () throws -> Void
    var openLoginItems: @MainActor () -> Void
    /// Calls the completion with nil if the user cancels.
    var chooseFile: @MainActor (FileChoice, @escaping @MainActor (URL?) -> Void) -> Void

    static func live(
        chooseFile: @escaping @MainActor (FileChoice, @escaping @MainActor (URL?) -> Void) -> Void
    ) -> PanelSystem {
        PanelSystem(
            inputMonitoringGranted: { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted },
            accessibilityTrusted: { AXIsProcessTrusted() },
            promptAccessibility: {
                // The value of `kAXTrustedCheckOptionPrompt`, which is a mutable global to Swift.
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            },
            openURL: { NSWorkspace.shared.open($0) },
            streamDockIsRunning: { StreamDock.isRunning },
            terminateStreamDock: { StreamDock.terminate() },
            loginStatus: {
                switch SMAppService.mainApp.status {
                case .enabled: .enabled
                case .requiresApproval: .requiresApproval
                default: .off
                }
            },
            registerLogin: { try SMAppService.mainApp.register() },
            unregisterLogin: { try SMAppService.mainApp.unregister() },
            openLoginItems: { SMAppService.openSystemSettingsLoginItems() },
            chooseFile: chooseFile)
    }
}
