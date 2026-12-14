import AppKit
import ApplicationServices
import Foundation

final class PermissionsManager: ObservableObject {
    static let shared = PermissionsManager()

    @Published private(set) var hasAccessibility: Bool = false

    /// Fires on main thread whenever `hasAccessibility` transitions (e.g. false -> true after user toggles Accessibility ON)
    var onAccessibilityChanged: ((Bool) -> Void)?

    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 0

    private init() {
        self.hasAccessibility = AXIsProcessTrusted()
    }

    func startMonitoring() {
        refresh()
        scheduleTimer(interval: hasAccessibility ? 5.0 : 1.0)
    }

    func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
        currentPollInterval = 0
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        let changed = (trusted != hasAccessibility)
        if changed {
            hasAccessibility = trusted
            onAccessibilityChanged?(trusted)
        }
        let desiredInterval: TimeInterval = trusted ? 5.0 : 1.0
        if currentPollInterval != desiredInterval {
            scheduleTimer(interval: desiredInterval)
        }
    }

    /// Prompts macOS to display the native Accessibility permission dialog on launch if trust is not yet granted.
    func promptAccessibilityOnStartupIfNeeded() {
        refresh()
        guard !hasAccessibility else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings directly to Privacy & Security -> Accessibility (and registers AntiBurn if needed).
    func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppBundleInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func scheduleTimer(interval: TimeInterval) {
        pollTimer?.invalidate()
        currentPollInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }
}
