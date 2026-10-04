import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// The four system permissions SayingType needs, what each one is for, and how to ask.
///
/// Every one of these can be missing, and when one is missing the symptom is silence rather
/// than an error: no audio arrives, or text simply does not appear. So the app checks them
/// up front and explains which is missing and why it matters, instead of looking broken.
public enum Permission: String, Sendable, CaseIterable {
    /// Recording what the user says.
    case microphone
    /// Reading the focused text field and writing into it.
    case accessibility
    /// Seeing the push-to-talk key while another application is in front.
    case inputMonitoring
    /// Posting the synthetic paste keystroke used by the insertion fallback.
    case postEvents

    public var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        case .postEvents: "Accessibility, for sending keystrokes"
        }
    }

    /// Said in the user's terms: what stops working without it.
    public var consequence: String {
        switch self {
        case .microphone:
            "SayingType cannot hear you."
        case .accessibility:
            "SayingType cannot put text where your cursor is."
        case .inputMonitoring:
            "The push-to-talk key only works when SayingType is already in front."
        case .postEvents:
            "Pasting into applications that do not support direct insertion will fail."
        }
    }

    /// The System Settings pane that grants it.
    public var settingsURL: URL? {
        let anchor =
            switch self {
            case .microphone: "Privacy_Microphone"
            case .accessibility, .postEvents: "Privacy_Accessibility"
            case .inputMonitoring: "Privacy_ListenEvent"
            }
        // The pane identifier, not the anchor, is the part that rots. `com.apple.preference
        // .security` is the System Preferences era name; this macOS serves the pane from
        // `com.apple.settings.PrivacySecurity.extension`, and given the old one it opens the
        // privacy list at the top and ignores the anchor, which looks like the setting is
        // missing rather than like a bad link. The anchors themselves are unchanged:
        // Privacy_Accessibility is still live in this build's search terms.
        return URL(
            string:
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)"
        )
    }
}

public enum PermissionState: Sendable, Equatable {
    case granted
    case denied
    /// Never asked. Asking is allowed and will show the system prompt.
    case notDetermined
}

public enum Permissions {

    public static func state(of permission: Permission) -> PermissionState {
        switch permission {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .notDetermined
            default: .denied
            }
        case .accessibility:
            AXIsProcessTrusted() ? .granted : .denied
        case .inputMonitoring:
            CGPreflightListenEventAccess() ? .granted : .denied
        case .postEvents:
            CGPreflightPostEventAccess() ? .granted : .denied
        }
    }

    public static var missing: [Permission] {
        Permission.allCases.filter { state(of: $0) != .granted }
    }

    /// Asks for microphone access, showing the system prompt if it has not been asked yet.
    public static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Asks for Accessibility. This cannot be granted in place: macOS shows a prompt that
    /// sends the user to System Settings, and the answer only arrives on a later launch.
    @discardableResult
    public static func requestAccessibility(prompt: Bool = true) -> Bool {
        // The literal rather than kAXTrustedCheckOptionPrompt: that constant is a global
        // var, which Swift 6 refuses to read across isolation. The string is part of the
        // stable API and will not change.
        let options = ["AXTrustedCheckOptionPrompt": prompt]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Opens the System Settings pane for a permission.
    public static func openSettings(for permission: Permission) {
        guard let url = permission.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// A short report, for the command line and for a first-run screen.
    public static func report() -> String {
        Permission.allCases
            .map { permission in
                let mark =
                    switch state(of: permission) {
                    case .granted: "granted"
                    case .denied: "DENIED"
                    case .notDetermined: "not asked"
                    }
                let width = Permission.allCases.map(\.title.count).max() ?? 0
                let padded = permission.title.padding(
                    toLength: width, withPad: " ", startingAt: 0)
                return "  \(padded)  \(mark)"
            }
            .joined(separator: "\n")
    }
}
