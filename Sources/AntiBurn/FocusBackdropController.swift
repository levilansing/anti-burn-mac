import AppKit
import CoreGraphics
import QuartzCore

final class FocusBackdropController {
    /// Full-screen backdrop panel that ALWAYS stays at steady `maxOpacity` right below the currently focused window
    private var backdropWindows: [CGDirectDisplayID: NSPanel] = [:]
    /// Bounded window-sized overlay panel used strictly during 150ms transitions to fade the outgoing window (`0 -> maxOpacity`)
    private var outgoingFadeWindows: [CGDirectDisplayID: NSPanel] = [:]
    /// Tracks the last anchor WID each display's backdrop was ordered below so we don't spam `order(.below)` at 60Hz (e.g. during Mission Control)
    private var lastOrderedAnchorWID: [CGDirectDisplayID: Int] = [:]
    private var isSuppressedForMissionControl: Bool = false

    private var currentFocusedWID: Int? = nil
    private var currentFocusedPID: pid_t = 0
    private var currentFocusedBounds: CGRect = .zero
    private var outgoingFocusedWID: Int? = nil
    private var outgoingFocusedBounds: CGRect = .zero
    private var outgoingWIDStillOnScreen: Bool = false

    /// Global fade progress (only changes when enabling/disabling Focus Dim as a feature)
    private(set) var globalProgress: Double = 0.0
    private var targetGlobalProgress: Double = 0.0

    /// Transition progress when switching from Window A to Window B (0.0 = starting transition, 1.0 = finished)
    private var windowSwitchProgress: Double = 1.0

    private var animTimer: Timer?
    private var lastFrameTime: TimeInterval = CACurrentMediaTime()

    private var isPreviewForced: Bool = false
    private var previewEndTime: TimeInterval = 0
    private var isScrubbingOpacitySlider: Bool = false

    private var globalMouseDownMonitor: Any?
    private var globalKeyMonitor: Any?

    func start() {
        lastFrameTime = CACurrentMediaTime()
        animTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange),
            name: NSWorkspace.didHideApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange),
            name: NSWorkspace.didUnhideApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )

        reinstallGlobalMonitors()
        updateBackdropOrdering()
    }

    func reinstallGlobalMonitors() {
        if let m = globalMouseDownMonitor { NSEvent.removeMonitor(m); globalMouseDownMonitor = nil }
        if let k = globalKeyMonitor { NSEvent.removeMonitor(k); globalKeyMonitor = nil }

        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.lastOrderedAnchorWID.removeAll()
                self?.updateBackdropOrdering()
            }
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.lastOrderedAnchorWID.removeAll()
                self?.updateBackdropOrdering()
            }
        }
    }

    func stop() {
        animTimer?.invalidate()
        animTimer = nil
        if let m = globalMouseDownMonitor { NSEvent.removeMonitor(m); globalMouseDownMonitor = nil }
        if let k = globalKeyMonitor { NSEvent.removeMonitor(k); globalKeyMonitor = nil }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for (_, win) in backdropWindows { win.orderOut(nil) }
        for (_, win) in outgoingFadeWindows { win.orderOut(nil) }
        backdropWindows.removeAll()
        outgoingFadeWindows.removeAll()
        lastOrderedAnchorWID.removeAll()
        isSuppressedForMissionControl = false
        currentFocusedWID = nil
        currentFocusedPID = 0
        outgoingFocusedWID = nil
        globalProgress = 0.0
        targetGlobalProgress = 0.0
        windowSwitchProgress = 1.0
    }

    func triggerTestPreview(duration: TimeInterval = 5.0) {
        isPreviewForced = true
        previewEndTime = CACurrentMediaTime() + duration
        updateBackdropOrdering()
    }

    func setSliderScrubbing(_ scrubbing: Bool) {
        isScrubbingOpacitySlider = scrubbing
        if scrubbing {
            globalProgress = 1.0
            targetGlobalProgress = 1.0
        }
        updateBackdropOrdering()
        renderBackdrops()
    }

    @objc private func activeAppDidChange(_ note: Notification) {
        lastOrderedAnchorWID.removeAll()
        updateBackdropOrdering()
    }

    func updateBackdropOrdering() {
        let now = CACurrentMediaTime()
        if isPreviewForced && now >= previewEndTime {
            isPreviewForced = false
        }

        let settings = AppSettings.shared
        let active = settings.isEnabled && (settings.focusBackdropDimmingEnabled || isPreviewForced || isScrubbingOpacitySlider)

        guard active else {
            targetGlobalProgress = 0.0
            currentFocusedWID = nil
            currentFocusedPID = 0
            outgoingFocusedWID = nil
            lastOrderedAnchorWID.removeAll()
            return
        }

        // Hide overlays immediately while Mission Control / App Exposé is open!
        if isMissionControlOrExposeActive() {
            if !isSuppressedForMissionControl {
                isSuppressedForMissionControl = true
                lastOrderedAnchorWID.removeAll()
                for (_, win) in backdropWindows where win.isVisible {
                    win.orderOut(nil)
                }
                for (_, win) in outgoingFadeWindows where win.isVisible {
                    win.orderOut(nil)
                }
            }
            return
        } else if isSuppressedForMissionControl {
            isSuppressedForMissionControl = false
            lastOrderedAnchorWID.removeAll()
            renderBackdrops()
        }

        // Check if the current Space has a full-screen window (covers >= 98% of the screen, including y == 0 where the menu bar normally sits):
        // In a full-screen Space, there is no background desktop to dim, and `.fullScreenAuxiliary` windows sit ABOVE full-screen apps!
        if isFullScreenWindowActiveOnAnyTargetScreen() {
            targetGlobalProgress = 0.0
            globalProgress = 0.0
            currentFocusedWID = nil
            currentFocusedPID = 0
            outgoingFocusedWID = nil
            lastOrderedAnchorWID.removeAll()
            renderBackdrops()
            return
        }

        targetGlobalProgress = 1.0
        if isScrubbingOpacitySlider {
            globalProgress = 1.0
        }

        guard let (newWID, newPID, newBounds, oldStillExists) = findFocusedWindowInfo(singleWindowOnly: settings.focusSingleWindowOnly) else {
            // Every single window on screen was hidden or closed!
            // Clear currentFocusedWID and immediately bring `bWin` to the front of the desktop so it dims the whole screen
            // rather than staying buried behind hidden/ordered-out windows!
            if currentFocusedWID != nil {
                currentFocusedWID = nil
                currentFocusedPID = 0
                outgoingFocusedWID = nil
                windowSwitchProgress = 1.0
                renderBackdrops()
            }
            return
        }

        guard let oldWID = currentFocusedWID else {
            currentFocusedWID = newWID
            currentFocusedPID = newPID
            currentFocusedBounds = newBounds
            outgoingWIDStillOnScreen = false
            return
        }

        if oldWID == newWID {
            currentFocusedBounds = newBounds
            return
        }

        // If `oldWID` and `newWID` have the same footprint (e.g. a shared window and its Microsoft Teams red border
        // or WebView overlay swapping z-order), anchor `bWin` below the new bottom-most window of the pair
        // immediately without triggering an `outWin` dimming transition over the active window!
        if isSameWindowFootprint(currentFocusedBounds, newBounds) {
            currentFocusedWID = newWID
            currentFocusedPID = newPID
            currentFocusedBounds = newBounds
            outgoingWIDStillOnScreen = false
            windowSwitchProgress = 1.0
            renderBackdrops()
            return
        }

        // Ignore transient child/autocomplete popups of the SAME application (e.g., Safari URL bar dropdown)
        if newPID == currentFocusedPID && oldStillExists {
            let oldArea = currentFocusedBounds.width * currentFocusedBounds.height
            let newArea = newBounds.width * newBounds.height
            if newArea < oldArea * 0.65 && currentFocusedBounds.insetBy(dx: -40, dy: -40).intersects(newBounds) {
                return
            }
        }

        if globalProgress > 0.5 && (settings.focusSingleWindowOnly || newPID != currentFocusedPID) {
            outgoingFocusedWID = oldWID
            outgoingFocusedBounds = currentFocusedBounds
            outgoingWIDStillOnScreen = oldStillExists
            currentFocusedWID = newWID
            currentFocusedPID = newPID
            currentFocusedBounds = newBounds
            windowSwitchProgress = 0.0
            renderBackdrops()
        } else {
            currentFocusedWID = newWID
            currentFocusedPID = newPID
            currentFocusedBounds = newBounds
            outgoingWIDStillOnScreen = false
            windowSwitchProgress = 1.0
            renderBackdrops()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = max(0.001, min(0.05, now - lastFrameTime))
        lastFrameTime = now

        updateBackdropOrdering()

        let duration = 0.150 // 150ms exact duration
        let step = dt / duration

        var needsRender = false

        if abs(targetGlobalProgress - globalProgress) > 0.001 {
            if targetGlobalProgress > globalProgress {
                globalProgress = min(targetGlobalProgress, globalProgress + step)
            } else {
                globalProgress = max(targetGlobalProgress, globalProgress - step)
            }
            needsRender = true
        }

        if windowSwitchProgress < 1.0 {
            windowSwitchProgress = min(1.0, windowSwitchProgress + step)
            needsRender = true
        }

        if needsRender || globalProgress > 0.001 {
            if !isSuppressedForMissionControl {
                renderBackdrops()
            }
        }
    }

    func renderBackdrops() {
        guard !isSuppressedForMissionControl else { return }

        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
            NSAnimationContext.endGrouping()
        }

        let settings = AppSettings.shared
        let maxOpacity = max(0.01, min(0.85, settings.focusBackdropDimStrength))
        let screens = DisplayBrightnessController.shared.targetScreens()
        let activeIDs = Set(screens.map { $0.displayID })

        for (id, win) in backdropWindows where !activeIDs.contains(id) {
            win.orderOut(nil)
            backdropWindows.removeValue(forKey: id)
            lastOrderedAnchorWID.removeValue(forKey: id)
        }
        for (id, win) in outgoingFadeWindows where !activeIDs.contains(id) {
            win.orderOut(nil)
            outgoingFadeWindows.removeValue(forKey: id)
        }

        for screen in screens {
            let id = screen.displayID
            let menuBarHeight = max(24.0, screen.frame.maxY - screen.visibleFrame.maxY)
            let fullFrame = NSRect(
                x: screen.frame.minX,
                y: screen.frame.minY,
                width: screen.frame.width,
                height: max(100, screen.frame.height - menuBarHeight)
            )

            let bWin = ensureOverlayWindow(in: &backdropWindows, id: id, frame: fullFrame, rounded: false)
            let outWin = ensureOverlayWindow(in: &outgoingFadeWindows, id: id, frame: .zero, rounded: true)

            guard globalProgress > 0.002 else {
                bWin.alphaValue = 0.0
                if bWin.isVisible { bWin.orderOut(nil) }
                outWin.alphaValue = 0.0
                if outWin.isVisible { outWin.orderOut(nil) }
                lastOrderedAnchorWID.removeValue(forKey: id)
                continue
            }

            let targetAlpha = CGFloat(globalProgress * maxOpacity)
            if abs(bWin.alphaValue - targetAlpha) > 0.001 {
                bWin.alphaValue = targetAlpha
            }

            guard let wid = currentFocusedWID else {
                if !bWin.isVisible || lastOrderedAnchorWID[id] != -1 {
                    bWin.orderFrontRegardless()
                    lastOrderedAnchorWID[id] = -1
                }
                outWin.alphaValue = 0.0
                if outWin.isVisible { outWin.orderOut(nil) }
                continue
            }

            if windowSwitchProgress < 0.999, outgoingWIDStillOnScreen, let oldWID = outgoingFocusedWID {
                // Unified transition (used for BOTH overlapping and non-overlapping windows!):
                // 1. `bWin` sits right below `oldWID` so neither `wid` nor `oldWID` is covered by `bWin`,
                //    and the entire rest of the screen stays at constant `maxOpacity`.
                // 2. `outWin` sits over `oldWID` (`order(.below, relativeTo: wid)`) and smoothly fades from `0 -> maxOpacity` over 150ms.
                // 3. We NEVER cover the newly clicked window `wid` with an `inWin` overlay after it has already been promoted to the front
                //    by macOS WindowServer (which was causing the bright -> dim -> bright flash on non-overlapping windows!).
                let p = windowSwitchProgress
                bWin.order(.below, relativeTo: oldWID)
                lastOrderedAnchorWID[id] = oldWID

                let outAppKitRect = cgWindowRectToAppKit(outgoingFocusedBounds, primaryScreen: NSScreen.screens.first)
                if outWin.frame != outAppKitRect {
                    outWin.setFrame(outAppKitRect, display: false)
                }
                outWin.order(.below, relativeTo: wid)
                outWin.alphaValue = CGFloat(p * maxOpacity)
            } else {
                if !bWin.isVisible || lastOrderedAnchorWID[id] != wid {
                    bWin.order(.below, relativeTo: wid)
                    lastOrderedAnchorWID[id] = wid
                }
                outWin.alphaValue = 0.0
                if outWin.isVisible { outWin.orderOut(nil) }
            }
        }
    }

    private func cgWindowRectToAppKit(_ cgRect: CGRect, primaryScreen: NSScreen?) -> NSRect {
        let primaryHeight = primaryScreen?.frame.height ?? NSScreen.main?.frame.height ?? 1418.0
        return NSRect(
            x: cgRect.origin.x,
            y: primaryHeight - (cgRect.origin.y + cgRect.size.height),
            width: cgRect.size.width,
            height: cgRect.size.height
        )
    }

    private func ensureOverlayWindow(in dict: inout [CGDirectDisplayID: NSPanel], id: CGDirectDisplayID, frame: NSRect, rounded: Bool) -> NSPanel {
        if let existing = dict[id] {
            if frame != .zero && existing.frame != frame {
                existing.setFrame(frame, display: true)
            }
            return existing
        }
        let win = NSPanel(
            contentRect: frame == .zero ? NSRect(x: 0, y: 0, width: 100, height: 100) : frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        win.level = .normal
        win.isFloatingPanel = false
        win.hidesOnDeactivate = false
        win.isOpaque = false
        win.backgroundColor = rounded ? .clear : .black
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.animationBehavior = .none
        // `.transient` ensures Mission Control / Exposé automatically hides Focus Dim overlays and NEVER renders them as window tiles!
        // Do NOT include `.fullScreenAuxiliary` on Focus Dim panels (would force them into full-screen Spaces above full-screen apps).
        win.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        win.alphaValue = 0.0

        if rounded {
            let v = NSView(frame: win.contentView?.bounds ?? .zero)
            v.wantsLayer = true
            v.autoresizingMask = [.width, .height]
            v.layer?.backgroundColor = NSColor.black.cgColor
            v.layer?.cornerRadius = 10.0
            v.layer?.masksToBounds = true
            win.contentView = v
        }

        dict[id] = win
        return win
    }

    /// Detects when macOS Mission Control / App Exposé is currently open by inspecting Dock's Exposé overlay windows.
    private func isMissionControlOrExposeActive() -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let screens = NSScreen.screens
        let minScreenW = screens.map(\.frame.width).min() ?? 1000.0
        var largeDockOverlayCount = 0
        for info in windowList {
            guard (info[kCGWindowOwnerName as String] as? String) == "Dock",
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer >= 18 && layer <= 21,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double else {
                continue
            }
            // Layer 18 (`kCGDockExposeWindowLevel`) is specifically created by Dock for Mission Control / Exposé
            if layer == 18 && w >= minScreenW * 0.5 && h >= 80.0 {
                return true
            }
            if w >= minScreenW * 0.5 && h >= 80.0 {
                largeDockOverlayCount += 1
            }
        }
        // Outside Mission Control, Dock has at most 1 large layer-20 window per display (the Dock itself).
        return largeDockOverlayCount > max(1, screens.count)
    }

    private func isFullScreenWindowActiveOnAnyTargetScreen() -> Bool {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let screens = DisplayBrightnessController.shared.targetScreens()
        guard !screens.isEmpty,
              let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        let myBackdropNums = Set(
            backdropWindows.values.map { $0.windowNumber } +
            outgoingFadeWindows.values.map { $0.windowNumber }
        )

        var hiddenPIDs = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications where app.isHidden {
            hiddenPIDs.insert(app.processIdentifier)
        }

        let primaryH = NSScreen.screens.first?.frame.height ?? screens.first?.frame.height ?? 1440.0
        let cgScreenRects: [CGRect] = screens.map { screen in
            CGRect(
                x: screen.frame.minX,
                y: primaryH - screen.frame.maxY,
                width: screen.frame.width,
                height: screen.frame.height
            )
        }

        for info in windowList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  !hiddenPIDs.contains(pid),
                  let wid = info[kCGWindowNumber as String] as? Int,
                  !myBackdropNums.contains(wid),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer >= 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? Double,
                  let y = bounds["Y"] as? Double,
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double else {
                continue
            }
            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            let windowName = info[kCGWindowName as String] as? String ?? ""
            if windowName == "Fullscreen Backdrop" {
                return true
            }
            if ownerName == "Window Server" || ownerName == "Dock" || ownerName == "Wallpaper" || ownerName == "Control Center" || ownerName == "Notification Center" {
                continue
            }
            let winRect = CGRect(x: x, y: y, width: w, height: h)
            for cgScreenRect in cgScreenRects {
                let intersection = winRect.intersection(cgScreenRect)
                guard !intersection.isNull else { continue }
                // Any app window covering >= 98% of width and >= 98% of full screen height (covers menu bar strip too)
                if intersection.width >= cgScreenRect.width * 0.98 &&
                   intersection.height >= cgScreenRect.height * 0.98 {
                    return true
                }
            }
        }
        return false
    }

    private func isSameWindowFootprint(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 24.0) -> Bool {
        guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
        return abs(a.minX - b.minX) <= tolerance &&
               abs(a.minY - b.minY) <= tolerance &&
               abs(a.maxX - b.maxX) <= tolerance &&
               abs(a.maxY - b.maxY) <= tolerance
    }

    private func findFocusedWindowInfo(singleWindowOnly: Bool) -> (Int, pid_t, CGRect, Bool)? {
        let myPID = ProcessInfo.processInfo.processIdentifier

        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let myBackdropNums = Set(
            backdropWindows.values.map { $0.windowNumber } +
            outgoingFadeWindows.values.map { $0.windowNumber }
        )

        // Track hidden applications and `.regular` GUI applications so we ignore hidden apps (Cmd-H)
        // and background `.accessory` helper processes (e.g. Microsoft Teams WebView, Notification Center, SideStage).
        var hiddenPIDs = Set<pid_t>()
        var regularPIDs = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications {
            if app.isHidden {
                hiddenPIDs.insert(app.processIdentifier)
            } else if app.activationPolicy == .regular {
                regularPIDs.insert(app.processIdentifier)
            }
        }

        func windowRect(_ info: [String: Any]) -> CGRect? {
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? Double,
                  let y = bounds["Y"] as? Double,
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double else {
                return nil
            }
            return CGRect(x: x, y: y, width: w, height: h)
        }

        // Matches both standard windows and layer-0 companion overlays (e.g. Microsoft Teams red border or WebView child window)
        func isCandidateLayer0Window(_ info: [String: Any]) -> Bool {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  !hiddenPIDs.contains(pid),
                  let wid = info[kCGWindowNumber as String] as? Int,
                  !myBackdropNums.contains(wid),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let rect = windowRect(info) else {
                return false
            }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            return rect.width >= 220 && rect.height >= 160 && alpha > 0.15
        }

        func isValidStandardWindow(_ info: [String: Any]) -> Bool {
            guard isCandidateLayer0Window(info),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t else {
                return false
            }
            return regularPIDs.contains(pid)
        }

        // Prioritize the actual active/frontmost application so a screen-sharing border overlay from a background app
        // (e.g. Microsoft Teams drawing a red border at layer 0 over a shared Chrome/Safari/VS Code window)
        // is never mistaken for the focused application!
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let topPID: pid_t
        if let fPID = frontmostPID,
           regularPIDs.contains(fPID),
           windowList.contains(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == fPID && isValidStandardWindow($0) }) {
            topPID = fPID
        } else if let firstWin = windowList.first(where: { isValidStandardWindow($0) }),
                  let firstPID = firstWin[kCGWindowOwnerPID as String] as? pid_t {
            topPID = firstPID
        } else {
            return nil
        }

        let rawAppWindows = windowList.filter { info in
            (info[kCGWindowOwnerPID as String] as? pid_t) == topPID && isValidStandardWindow(info)
        }

        // If the focused app itself is a screen-sharing app (e.g. Microsoft Teams) that currently has both its own window
        // AND a red screen-sharing border window sitting over another app's window, exclude the border window!
        let otherAppRects: [CGRect] = windowList.compactMap { info in
            guard isValidStandardWindow(info),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != topPID else {
                return nil
            }
            return windowRect(info)
        }
        let filteredAppWindows = rawAppWindows.filter { info in
            guard let r = windowRect(info) else { return false }
            let matchesOtherAppWindow = otherAppRects.contains { isSameWindowFootprint(r, $0) }
            return !matchesOtherAppWindow
        }
        let appWindows = filteredAppWindows.isEmpty ? rawAppWindows : filteredAppWindows

        guard let targetEntry = (singleWindowOnly ? appWindows.first : appWindows.last),
              let rawWID = targetEntry[kCGWindowNumber as String] as? Int,
              let rect = windowRect(targetEntry) else {
            return nil
        }

        // Co-located composite window anchoring:
        // When sharing a window in Microsoft Teams (or viewing a WebView-backed window), a companion border/WebView window
        // with the exact same footprint sits directly above or below `targetEntry` at layer == 0.
        // If that companion window sits directly below `targetEntry` (e.g. right when the shared window is clicked, before
        // Teams re-orders its red border back to the top), anchor `bWin` below the bottom-most window of the co-located pair
        // so `bWin` NEVER wedges between the shared window and its red border!
        var wid = rawWID
        if let targetIdx = windowList.firstIndex(where: { ($0[kCGWindowNumber as String] as? Int) == rawWID }) {
            for info in windowList[(targetIdx + 1)...] {
                guard isCandidateLayer0Window(info),
                      let otherWID = info[kCGWindowNumber as String] as? Int,
                      let otherRect = windowRect(info) else {
                    continue
                }
                if isSameWindowFootprint(rect, otherRect) {
                    wid = otherWID
                } else if !singleWindowOnly && (info[kCGWindowOwnerPID as String] as? pid_t) == topPID {
                    continue
                } else {
                    break
                }
            }
        }

        let checkID = (currentFocusedWID != wid) ? currentFocusedWID : outgoingFocusedWID
        var oldStillExists = false
        if let checkID = checkID,
           let oldIdx = windowList.firstIndex(where: {
               ($0[kCGWindowNumber as String] as? Int) == checkID &&
               isCandidateLayer0Window($0)
           }),
           let newIdx = windowList.firstIndex(where: { ($0[kCGWindowNumber as String] as? Int) == wid }),
           newIdx < oldIdx {
            // Only order `bWin` below `oldWID` if `oldWID` is still a valid, unhidden window below `wid` (`newIdx < oldIdx`)
            // AND no other application's standard window sits ABOVE `oldWID` (except `wid`, co-located border windows, or same-app windows in multi-window mode)!
            let intermediateStandardWindows = windowList[newIdx..<oldIdx].filter { info in
                guard let wNum = info[kCGWindowNumber as String] as? Int else { return false }
                if !singleWindowOnly && (info[kCGWindowOwnerPID as String] as? pid_t) == topPID {
                    return false
                }
                if let r = windowRect(info), isSameWindowFootprint(rect, r) {
                    return false
                }
                return wNum != wid && wNum != checkID && isValidStandardWindow(info)
            }
            oldStillExists = intermediateStandardWindows.isEmpty
        }

        return (wid, topPID, rect, oldStillExists)
    }
}
