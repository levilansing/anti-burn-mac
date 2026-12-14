import AppKit
import Combine

struct ConnectedDisplayInfo: Identifiable, Equatable {
    let id: String          // persistentDisplayKey
    let displayID: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    let isHDR: Bool

    var subtitleTag: String {
        if isBuiltIn {
            return isHDR ? "Built-in • HDR" : "Built-in"
        }
        return isHDR ? "External • HDR" : "External"
    }
}

final class AntiBurnCoordinator: ObservableObject {
    static let shared = AntiBurnCoordinator()

    let menuBarController = MenuBarOverlayController()
    let idleDimmerController = IdleDimmerController()
    let focusBackdropController = FocusBackdropController()

    @Published var activityStatus = ActivityStatus()
    @Published var menuBarStateText: String = "Dimmed (Protected)"
    @Published var menuBarVisibilityPercent: Int = 0
    @Published var activeDisplayNames: [String] = []
    @Published var connectedDisplays: [ConnectedDisplayInfo] = []
    @Published var isHDRActiveOnPrimaryTarget: Bool = false
    @Published var canAdjustHDRBrightness: Bool = false
    @Published var hdrDisplayBrightness: Double = 0.60
    @Published var activeIdleMethodName: String = "Native HDR / Hardware Brightness"
    @Published var isIdleCurrentlyDimmed: Bool = false
    private var isUpdatingBrightnessFromSystem = false

    private var statusTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    private init() {}

    func start() {
        menuBarController.start()
        idleDimmerController.start()
        focusBackdropController.start()

        refreshDisplayInfo()

        // Subscribe to settings changes (immediate on main thread for real-time slider scrubbing)
        AppSettings.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.onSettingsChanged()
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        statusTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollStatus()
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        pollStatus()
    }

    func stop() {
        statusTimer?.invalidate()
        statusTimer = nil
        menuBarController.stop()
        idleDimmerController.stop()
        focusBackdropController.stop()
    }

    @objc private func screensDidChange(_ note: Notification) {
        refreshDisplayInfo()
        menuBarController.rebuildWindows()
        focusBackdropController.updateBackdropOrdering()
    }

    func handleDisplaySelectionChanged() {
        refreshDisplayInfo()
        menuBarController.rebuildWindows()
        menuBarController.refreshSettings()
        focusBackdropController.updateBackdropOrdering()
        focusBackdropController.renderBackdrops()
        idleDimmerController.refreshLiveIfActive()
    }

    private func onSettingsChanged() {
        refreshDisplayInfo()
        menuBarController.refreshSettings()
        focusBackdropController.updateBackdropOrdering()
        focusBackdropController.renderBackdrops()
        idleDimmerController.refreshLiveIfActive()
        pollStatus()
    }

    func refreshDisplayInfo() {
        connectedDisplays = NSScreen.screens.map { screen in
            ConnectedDisplayInfo(
                id: screen.persistentDisplayKey,
                displayID: screen.displayID,
                name: screen.localizedName,
                isBuiltIn: screen.isBuiltInDisplay,
                isHDR: screen.isHDRActive
            )
        }
        let targets = DisplayBrightnessController.shared.targetScreens()
        activeDisplayNames = targets.map { screen in
            let hdrTag = screen.isHDRActive ? "HDR" : "SDR"
            return "\(screen.localizedName) (\(hdrTag))"
        }
        if let first = targets.first {
            let id = first.displayID
            isHDRActiveOnPrimaryTarget = first.isHDRActive
            canAdjustHDRBrightness = first.isHDRActive && DisplayBrightnessController.shared.canControlHardwareBrightness(for: id)
            if canAdjustHDRBrightness, let b = DisplayBrightnessController.shared.getUserBaselineBrightness(for: id) {
                isUpdatingBrightnessFromSystem = true
                hdrDisplayBrightness = Double(b)
                isUpdatingBrightnessFromSystem = false
            }
            activeIdleMethodName = idleDimmerController.activeDimMethod(for: first).rawValue
        } else {
            isHDRActiveOnPrimaryTarget = false
            canAdjustHDRBrightness = false
            activeIdleMethodName = "No Target External Display"
        }
    }

    func setHDRDisplayBrightnessFromUser(_ newValue: Double) {
        guard !isUpdatingBrightnessFromSystem else { return }
        let clamped = max(0.02, min(1.0, newValue))
        hdrDisplayBrightness = clamped
        for screen in DisplayBrightnessController.shared.targetScreens() where screen.isHDRActive {
            let id = screen.displayID
            if DisplayBrightnessController.shared.canControlHardwareBrightness(for: id) {
                DisplayBrightnessController.shared.setUserBaselineBrightness(Float(clamped), for: id)
            }
        }
    }

    private func pollStatus() {
        let status = ActivityDetector.shared.currentActivityStatus()
        self.activityStatus = status

        idleDimmerController.evaluateIdleState(activity: status)
        isIdleCurrentlyDimmed = idleDimmerController.isIdleDimmed
        menuBarStateText = menuBarController.intentState.rawValue
        menuBarVisibilityPercent = Int((menuBarController.currentVisibility * 100.0).rounded())

        // Sync HDR display brightness slider with System Settings if changed externally
        if let first = DisplayBrightnessController.shared.targetScreens().first {
            let id = first.displayID
            let hdrControllable = first.isHDRActive && DisplayBrightnessController.shared.canControlHardwareBrightness(for: id)
            if canAdjustHDRBrightness != hdrControllable {
                canAdjustHDRBrightness = hdrControllable
            }
            if hdrControllable, !isIdleCurrentlyDimmed,
               let sysB = DisplayBrightnessController.shared.getUserBaselineBrightness(for: id),
               abs(Double(sysB) - hdrDisplayBrightness) > 0.01 {
                isUpdatingBrightnessFromSystem = true
                hdrDisplayBrightness = Double(sysB)
                isUpdatingBrightnessFromSystem = false
            }
        }
    }

    // MARK: - Instant Test Triggers

    func testMenuBarDimming() {
        menuBarController.triggerTestPreview(duration: 5.0)
        pollStatus()
    }

    func testIdleScreenDimming() {
        idleDimmerController.triggerTestPreview(duration: 5.0)
        pollStatus()
    }

    func testFocusBackdropDimming() {
        focusBackdropController.triggerTestPreview(duration: 5.0)
        pollStatus()
    }
}
