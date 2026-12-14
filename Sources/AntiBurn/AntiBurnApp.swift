import AppKit
import SwiftUI
import Combine

final class ControlPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusWarningBadge: NSView?
    private var panelWindow: ControlPanelWindow!
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure only a single instance of AntiBurn runs at any time
        let myPID = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != myPID {
            if app.bundleIdentifier == "com.levi.antiburn" || (app.executableURL?.lastPathComponent == "AntiBurn") {
                app.terminate()
            }
        }

        // Run as a menu bar accessory app (no Dock icon)
        NSApp.setActivationPolicy(.accessory)

        setupStatusBarItem()
        setupControlPanel()

        // Ensure Launch at Login reflects current setting on startup
        LaunchAtLoginManager.shared.setEnabled(AppSettings.shared.launchAtLogin)

        // Start OLED protection engines
        AntiBurnCoordinator.shared.start()

        // Monitor Accessibility permission (needed for global keyboard/click detection in Focus Dim)
        PermissionsManager.shared.onAccessibilityChanged = { [weak self] granted in
            self?.updateStatusItemPermissionBadge()
            if granted {
                self?.reinstallGlobalClickMonitor()
                AntiBurnCoordinator.shared.focusBackdropController.reinstallGlobalMonitors()
            }
        }
        PermissionsManager.shared.startMonitoring()
        updateStatusItemPermissionBadge()

        // Prompt for Accessibility on startup if not yet granted
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            PermissionsManager.shared.promptAccessibilityOnStartupIfNeeded()
        }

        // Ensure we always restore hardware brightness if terminated via SIGINT/SIGTERM
        signal(SIGINT) { _ in
            DisplayBrightnessController.shared.restoreAllBaselines()
            exit(0)
        }
        signal(SIGTERM) { _ in
            DisplayBrightnessController.shared.restoreAllBaselines()
            exit(0)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        PermissionsManager.shared.stopMonitoring()
        AppSettings.shared.showClockRegionGuide = false
        AntiBurnCoordinator.shared.stop()
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: "AntiBurn OLED Guard") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "OLED"
            }
            button.action = #selector(handleStatusItemClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])

            let badge = NSView(frame: NSRect(x: 0, y: 0, width: 7, height: 7))
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor.systemOrange.cgColor
            badge.layer?.cornerRadius = 3.5
            badge.layer?.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
            badge.layer?.borderWidth = 0.75
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.isHidden = PermissionsManager.shared.hasAccessibility
            button.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.widthAnchor.constraint(equalToConstant: 7),
                badge.heightAnchor.constraint(equalToConstant: 7),
                badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3),
                badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 3)
            ])
            self.statusWarningBadge = badge
        }
        updateStatusItemPermissionBadge()
    }

    private func updateStatusItemPermissionBadge() {
        let granted = PermissionsManager.shared.hasAccessibility
        statusWarningBadge?.isHidden = granted
        statusItem?.button?.toolTip = granted
            ? "AntiBurn OLED Guard"
            : "AntiBurn OLED Guard — Accessibility Permission Needed"
    }

    private static func makeRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edgeLength = cornerRadius * 2.0 + 1.0
        let image = NSImage(size: NSSize(width: edgeLength, height: edgeLength), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }

    private func setupControlPanel() {
        let hostingController = NSHostingController(rootView: MenuPopoverView())
        let size = hostingController.view.fittingSize
        let panelWidth: CGFloat = max(380, size.width)
        let panelHeight: CGFloat = max(445, size.height)

        let visualEffect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.maskImage = Self.makeRoundedMaskImage(cornerRadius: 12)
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 12
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor

        hostingController.view.frame = visualEffect.bounds
        hostingController.view.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingController.view)

        let panel = ControlPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // PopUpMenu level sits above the menu bar & our overlay, never clipped by the top edge
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = visualEffect
        self.panelWindow = panel

        // Dynamically resize the panel (keeping its top edge pinned) when top-level sections appear/disappear
        AntiBurnCoordinator.shared.$canAdjustHDRBrightness
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.resizePanelToFit(animated: true)
                }
            }
            .store(in: &cancellables)

        PermissionsManager.shared.$hasAccessibility
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.resizePanelToFit(animated: true)
                }
            }
            .store(in: &cancellables)

        reinstallGlobalClickMonitor()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape key
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func reinstallGlobalClickMonitor() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.panelWindow.isVisible else { return }
            // Ignore clicks directly on the status item button so handleStatusItemClick toggles it cleanly without double-firing
            if let button = self.statusItem.button,
               let buttonWin = button.window {
                let mouseScreen = NSEvent.mouseLocation
                let btnRectScreen = buttonWin.convertToScreen(button.convert(button.bounds, to: nil))
                if btnRectScreen.insetBy(dx: -4, dy: -4).contains(mouseScreen) {
                    return
                }
            }
            self.closePanel()
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel(sender)
            return
        }

        if event.type == .rightMouseUp {
            showQuickContextMenu(sender)
        } else {
            togglePanel(sender)
        }
    }

    private func resizePanelToFit(animated: Bool) {
        guard let panel = panelWindow,
              let hostingView = panel.contentView?.subviews.first else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fit = hostingView.fittingSize
        guard fit.height > 100 else { return }
        let oldFrame = panel.frame
        let newHeight = fit.height
        guard abs(oldFrame.height - newHeight) > 0.5 else { return }
        // Keep the top edge of the panel pinned below the menu bar
        let newFrame = NSRect(
            x: oldFrame.origin.x,
            y: oldFrame.maxY - newHeight,
            width: 380,
            height: newHeight
        )
        panel.setFrame(newFrame, display: true, animate: animated)
        panel.invalidateShadow()
    }

    private func togglePanel(_ sender: NSView) {
        if panelWindow.isVisible {
            closePanel()
        } else {
            openPanel(below: sender)
        }
    }

    private func openPanel(below sender: NSView) {
        guard let buttonWindow = sender.window else { return }
        let buttonFrameInWindow = sender.convert(sender.bounds, to: nil)
        let buttonScreenRect = buttonWindow.convertToScreen(buttonFrameInWindow)
        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first!

        // Recompute exact fitting height so nothing is clipped
        if let hostingView = panelWindow.contentView?.subviews.first {
            let fit = hostingView.fittingSize
            if fit.height > 100 {
                panelWindow.setContentSize(NSSize(width: 380, height: fit.height))
                panelWindow.invalidateShadow()
            }
        }

        let panelSize = panelWindow.frame.size
        let menuBarHeight = max(28.0, screen.frame.maxY - screen.visibleFrame.maxY)
        let topSafeY = min(buttonScreenRect.minY - 6.0, screen.frame.maxY - menuBarHeight - 6.0)

        var originX = round(buttonScreenRect.midX - (panelSize.width / 2.0))
        // Keep within horizontal screen bounds with an 8pt margin
        originX = max(screen.frame.minX + 8.0, min(originX, screen.frame.maxX - panelSize.width - 8.0))
        let originY = round(topSafeY - panelSize.height)

        panelWindow.setFrameOrigin(NSPoint(x: originX, y: originY))
        panelWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closePanel() {
        AppSettings.shared.showClockRegionGuide = false
        panelWindow.orderOut(nil)
    }

    private var menuBrightnessPercentLabel: NSTextField?

    private func showQuickContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        let coordinator = AntiBurnCoordinator.shared
        coordinator.refreshDisplayInfo()

        if coordinator.canAdjustHDRBrightness {
            let sliderItem = NSMenuItem()
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 230, height: 48))

            let iconView = NSImageView(frame: NSRect(x: 14, y: 26, width: 14, height: 14))
            iconView.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "HDR Brightness")
            iconView.contentTintColor = .secondaryLabelColor
            container.addSubview(iconView)

            let titleLabel = NSTextField(labelWithString: "HDR Brightness")
            titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
            titleLabel.textColor = .labelColor
            titleLabel.frame = NSRect(x: 32, y: 25, width: 130, height: 16)
            container.addSubview(titleLabel)

            let pct = Int((coordinator.hdrDisplayBrightness * 100.0).rounded())
            let pctLabel = NSTextField(labelWithString: "\(pct)%")
            pctLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            pctLabel.textColor = .secondaryLabelColor
            pctLabel.alignment = .right
            pctLabel.frame = NSRect(x: 165, y: 25, width: 51, height: 16)
            container.addSubview(pctLabel)
            self.menuBrightnessPercentLabel = pctLabel

            let slider = NSSlider(
                value: coordinator.hdrDisplayBrightness,
                minValue: 0.02,
                maxValue: 1.0,
                target: self,
                action: #selector(menuBrightnessSliderChanged(_:))
            )
            slider.isContinuous = true
            slider.controlSize = .small
            slider.frame = NSRect(x: 14, y: 5, width: 202, height: 18)
            container.addSubview(slider)

            sliderItem.view = container
            menu.addItem(sliderItem)
            menu.addItem(.separator())
        }

        if !PermissionsManager.shared.hasAccessibility {
            let permItem = NSMenuItem(
                title: "⚠️ Grant Accessibility Permission…",
                action: #selector(quickOpenAccessibilitySettings),
                keyEquivalent: ""
            )
            permItem.target = self
            menu.addItem(permItem)
            menu.addItem(.separator())
        }

        let toggleEnabledItem = NSMenuItem(
            title: AppSettings.shared.isEnabled ? "Disable AntiBurn" : "Enable AntiBurn",
            action: #selector(quickToggleEnabled),
            keyEquivalent: ""
        )
        toggleEnabledItem.target = self
        menu.addItem(toggleEnabledItem)

        let openSettingsItem = NSMenuItem(title: "Open Preferences...", action: #selector(quickOpenPopover), keyEquivalent: ",")
        openSettingsItem.target = self
        menu.addItem(openSettingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quickQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuBrightnessSliderChanged(_ sender: NSSlider) {
        let val = sender.doubleValue
        AntiBurnCoordinator.shared.setHDRDisplayBrightnessFromUser(val)
        let pct = Int((val * 100.0).rounded())
        menuBrightnessPercentLabel?.stringValue = "\(pct)%"
    }

    @objc private func quickToggleEnabled() {
        AppSettings.shared.isEnabled.toggle()
    }

    @objc private func quickOpenAccessibilitySettings() {
        PermissionsManager.shared.openAccessibilitySettings()
    }

    @objc private func quickTestMenuBar() {
        AntiBurnCoordinator.shared.testMenuBarDimming()
    }

    @objc private func quickTestIdleDim() {
        AntiBurnCoordinator.shared.testIdleScreenDimming()
    }

    @objc private func quickTestFocusDim() {
        AntiBurnCoordinator.shared.testFocusBackdropDimming()
    }

    @objc private func quickToggleFocus() {
        AppSettings.shared.focusBackdropDimmingEnabled.toggle()
    }

    @objc private func quickOpenPopover() {
        if let button = statusItem.button {
            openPanel(below: button)
        }
    }

    @objc private func quickQuit() {
        AntiBurnCoordinator.shared.stop()
        NSApplication.shared.terminate(nil)
    }
}

@main
struct AntiBurnApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
