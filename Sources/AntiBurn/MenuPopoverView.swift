import SwiftUI
import AppKit

// MARK: - Subtle Always-Visible Outer Scrollbar (AppKit NSScrollView + Unmasked Custom Scrollbar)

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

private final class CustomScrollbarView: NSView {
    weak var scrollView: NSScrollView?
    private var isHovered = false
    private var isScrolling = false
    private var isDragging = false
    private var dragStartY: CGFloat = 0
    private var dragStartScrollY: CGFloat = 0
    private var scrollFadeWorkItem: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    func pulseScrolling() {
        isScrolling = true
        needsDisplay = true
        scrollFadeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.isScrolling = false
            self?.needsDisplay = true
        }
        scrollFadeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
    }

    private func thumbGeometry() -> (thumbRect: NSRect, maxScrollY: CGFloat, trackTravel: CGFloat)? {
        guard let sv = scrollView, let doc = sv.documentView else { return nil }
        let viewH = sv.contentView.bounds.height
        let docH = doc.frame.height
        let maxScrollY = docH - viewH
        guard maxScrollY > 1.0, viewH > 10 else { return nil }

        let insetY: CGFloat = 6.0
        let trackH = max(20, bounds.height - insetY * 2)
        let proportion = max(0.08, min(1.0, viewH / docH))
        let thumbH = max(26.0, trackH * proportion)
        let trackTravel = max(1.0, trackH - thumbH)

        let scrollY = max(0, min(maxScrollY, sv.contentView.bounds.origin.y))
        let frac = scrollY / maxScrollY
        let thumbY = insetY + frac * trackTravel

        let active = isHovered || isScrolling || isDragging
        let thumbW: CGFloat = active ? 5.5 : 4.5
        let rightInset: CGFloat = 4.5
        let thumbRect = NSRect(
            x: bounds.width - thumbW - rightInset,
            y: thumbY,
            width: thumbW,
            height: thumbH
        )
        return (thumbRect, maxScrollY, trackTravel)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let geom = thumbGeometry() else { return }
        let active = isHovered || isScrolling || isDragging
        let alpha: CGFloat = active ? 0.56 : 0.22
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        let r = geom.thumbRect.width / 2.0
        NSBezierPath(roundedRect: geom.thumbRect, xRadius: r, yRadius: r).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let sv = scrollView, let geom = thumbGeometry() else { return }
        let pt = convert(event.locationInWindow, from: nil)
        isDragging = true
        dragStartY = pt.y
        dragStartScrollY = sv.contentView.bounds.origin.y
        // If clicked outside the thumb, jump smoothly to that position
        if !geom.thumbRect.insetBy(dx: -4, dy: -2).contains(pt) {
            let insetY: CGFloat = 6.0
            let frac = max(0, min(1, (pt.y - insetY - geom.thumbRect.height / 2) / geom.trackTravel))
            let newY = frac * geom.maxScrollY
            sv.contentView.scroll(to: NSPoint(x: 0, y: newY))
            sv.reflectScrolledClipView(sv.contentView)
            dragStartScrollY = newY
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let sv = scrollView, let geom = thumbGeometry() else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let deltaY = pt.y - dragStartY
        let deltaScroll = (deltaY / geom.trackTravel) * geom.maxScrollY
        let newY = max(0, min(geom.maxScrollY, dragStartScrollY + deltaScroll))
        sv.contentView.scroll(to: NSPoint(x: 0, y: newY))
        sv.reflectScrolledClipView(sv.contentView)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        needsDisplay = true
    }
}

private final class MaskedScrollContainerView: NSView {
    let scrollView = NSScrollView()
    let scrollbar = CustomScrollbarView()
    private let fadeMaskLayer = CAGradientLayer()
    private var boundsObs: NSObjectProtocol?
    private var frameObs: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        let clip = FlippedClipView()
        clip.drawsBackground = false
        clip.postsBoundsChangedNotifications = true
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.wantsLayer = true

        // Apply top (when scrolled) + 16px bottom fade mask ONLY to the scrollView (content), never to the scrollbar!
        fadeMaskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        scrollView.layer?.mask = fadeMaskLayer

        scrollbar.scrollView = scrollView

        addSubview(scrollView)
        addSubview(scrollbar)

        boundsObs = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clip,
            queue: .main
        ) { [weak self] _ in
            self?.scrollbar.pulseScrolling()
            self?.updateFadeMask()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let obs = boundsObs { NotificationCenter.default.removeObserver(obs) }
        if let obs = frameObs { NotificationCenter.default.removeObserver(obs) }
    }

    func observeDocument(_ doc: NSView) {
        if let obs = frameObs { NotificationCenter.default.removeObserver(obs) }
        doc.postsFrameChangedNotifications = true
        frameObs = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: doc,
            queue: .main
        ) { [weak self] _ in
            self?.scrollbar.needsDisplay = true
            self?.updateFadeMask()
        }
    }

    func updateFadeMask() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMaskLayer.frame = scrollView.bounds
        let isFlipped = scrollView.layer?.isGeometryFlipped ?? false
        if isFlipped {
            fadeMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
            fadeMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        } else {
            fadeMaskLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
            fadeMaskLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        }

        let h = max(1.0, scrollView.bounds.height)
        let scrollY = max(0.0, scrollView.contentView.bounds.origin.y)
        let docH = scrollView.documentView?.frame.height ?? 0
        let canScrollDown = (docH - h - scrollY) > 2.0

        // Smoothly ramp in a 12px top fade only once scrolled past the top
        let topFadePx = min(12.0, scrollY)
        let topStop = Double(topFadePx / h)

        // Keep a clean 16px bottom fade whenever content overflows below
        let bottomFadePx: CGFloat = canScrollDown ? 16.0 : 0.0
        let bottomStop = Double(max(topStop, (h - bottomFadePx) / h))

        let topColor = topFadePx > 0.5 ? NSColor.clear.cgColor : NSColor.black.cgColor
        let bottomColor = bottomFadePx > 0.5 ? NSColor.clear.cgColor : NSColor.black.cgColor
        fadeMaskLayer.colors = [topColor, NSColor.black.cgColor, NSColor.black.cgColor, bottomColor]
        fadeMaskLayer.locations = [
            0.0,
            NSNumber(value: topStop),
            NSNumber(value: bottomStop),
            1.0
        ]
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        scrollbar.frame = NSRect(x: bounds.width - 14, y: 0, width: 14, height: bounds.height)
        updateFadeMask()
        scrollbar.needsDisplay = true
    }
}

private struct SubtleScrollView<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> MaskedScrollContainerView {
        let container = MaskedScrollContainerView()
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        container.scrollView.documentView = host
        container.observeDocument(host)
        context.coordinator.hostingView = host

        if let clip = container.scrollView.contentView as? FlippedClipView {
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
                host.topAnchor.constraint(equalTo: clip.topAnchor)
            ])
        }
        return container
    }

    func updateNSView(_ container: MaskedScrollContainerView, context: Context) {
        if let host = context.coordinator.hostingView {
            host.rootView = content
            host.layoutSubtreeIfNeeded()
        }
        container.scrollView.reflectScrolledClipView(container.scrollView.contentView)
        container.updateFadeMask()
        container.scrollbar.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var hostingView: NSHostingView<Content>?
    }
}

// MARK: - Main Control Panel View

struct MenuPopoverView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var coordinator = AntiBurnCoordinator.shared
    @ObservedObject var permissions = PermissionsManager.shared

    private struct TabItem: Identifiable, Equatable {
        let id: Int
        let title: String
    }

    private var visibleTabs: [TabItem] {
        var tabs = [TabItem(id: 0, title: "Menu Bar")]
        if settings.menuBarBlendStyle != .skyLightNativeAlpha {
            tabs.append(TabItem(id: 1, title: "Clock"))
        }
        tabs.append(TabItem(id: 2, title: "Idle Dim"))
        tabs.append(TabItem(id: 3, title: "Focus"))
        return tabs
    }

    private var activeTabIndex: Int {
        visibleTabs.firstIndex(where: { $0.id == settings.selectedPopoverTab }) ?? 0
    }

    private var tabAnimation: Animation {
        // Critically damped (dampingFraction: 1.0) for zero overshoot/bounce, ~20% faster than before
        .spring(response: 0.22, dampingFraction: 1.0)
    }

    private let panelWidth: CGFloat = 380
    private let horizontalPadding: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Controls Section
            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack(spacing: 10) {
                    Image(systemName: settings.isEnabled ? "sparkles.tv.fill" : "tv.slash")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(settings.isEnabled ? .cyan : .secondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("AntiBurn OLED Guard")
                            .font(.system(size: 14, weight: .bold))
                        Text(coordinator.activeDisplayNames.isEmpty ? "No Displays Selected" : coordinator.activeDisplayNames.joined(separator: ", "))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer()

                    Toggle("", isOn: $settings.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if !permissions.hasAccessibility {
                    accessibilityPermissionBanner
                }

                // Live Idle Timer Row (no box)
                statusSummaryRow

                // Top-Level HDR Display Brightness Slider
                if coordinator.canAdjustHDRBrightness {
                    hdrBrightnessTopSection
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()
                .padding(.horizontal, horizontalPadding)

            // Full-Width Animated Segmented Tab Bar
            animatedTabBar
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 6)
                .onChange(of: settings.menuBarBlendStyle) { _, newStyle in
                    if newStyle == .skyLightNativeAlpha && settings.selectedPopoverTab == 1 {
                        withAnimation(tabAnimation) {
                            settings.selectedPopoverTab = 0
                        }
                    }
                }

            // Edge-to-Edge Sliding Page Carousel extending all the way down to the bottom Divider
            GeometryReader { geo in
                let pageWidth = geo.size.width
                HStack(spacing: 0) {
                    ForEach(visibleTabs) { tab in
                        SubtleScrollView {
                            tabContent(for: tab.id)
                                .padding(.horizontal, horizontalPadding)
                                .padding(.top, 8)
                                .padding(.bottom, 26)
                                .frame(width: pageWidth, alignment: .leading)
                        }
                        .frame(width: pageWidth, height: geo.size.height)
                    }
                }
                .offset(x: -CGFloat(activeTabIndex) * pageWidth)
                .animation(tabAnimation, value: activeTabIndex)
            }
            .frame(height: 280)
            .clipped()

            Divider()
                .padding(.horizontal, horizontalPadding)

            // Footer
            HStack(spacing: 12) {
                displaySelectorMenu

                Toggle("Launch at Login", isOn: $settings.launchAtLogin)
                    .font(.system(size: 11))
                    .controlSize(.small)

                Spacer()

                Button(action: {
                    AntiBurnCoordinator.shared.stop()
                    NSApplication.shared.terminate(nil)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 11, weight: .medium))
                        Text("Quit")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .frame(width: panelWidth)
    }

    // MARK: - Full-Width Animated Segmented Tab Bar
    private var animatedTabBar: some View {
        let tabs = visibleTabs
        let count = max(1, tabs.count)
        let currentIndex = activeTabIndex

        return GeometryReader { geo in
            let inset: CGFloat = 2
            let tabWidth = (geo.size.width - inset * 2) / CGFloat(count)

            ZStack(alignment: .leading) {
                // Track background
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.08))

                // Sliding blue active indicator
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(Color.accentColor)
                    .shadow(color: Color.accentColor.opacity(0.28), radius: 2, x: 0, y: 1)
                    .frame(width: tabWidth, height: geo.size.height - inset * 2)
                    .offset(x: inset + CGFloat(currentIndex) * tabWidth)
                    .animation(tabAnimation, value: currentIndex)

                // Centered equal-width tab buttons
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let isSelected = (tab.id == settings.selectedPopoverTab)
                        Button(action: {
                            withAnimation(tabAnimation) {
                                settings.selectedPopoverTab = tab.id
                            }
                        }) {
                            Text(tab.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundColor(isSelected ? .white : .primary.opacity(0.78))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .animation(tabAnimation, value: settings.selectedPopoverTab)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, inset)
            }
        }
        .frame(height: 28)
    }

    // MARK: - Per-Monitor Persistent Display Selector Menu
    private var displaySelectorMenu: some View {
        let displays = coordinator.connectedDisplays
        let enabledCount = displays.filter {
            settings.isDisplayEnabled(key: $0.id, isBuiltIn: $0.isBuiltIn)
        }.count

        return Menu {
            if displays.isEmpty {
                Text("No Displays Detected")
            } else {
                Text("Active Displays (Remembered)")
                Divider()
                ForEach(displays) { display in
                    Toggle(isOn: Binding(
                        get: { settings.isDisplayEnabled(key: display.id, isBuiltIn: display.isBuiltIn) },
                        set: { newValue in
                            settings.setDisplayEnabled(newValue, forKey: display.id)
                            coordinator.handleDisplaySelectionChanged()
                        }
                    )) {
                        Text("\(display.name) (\(display.subtitleTag))")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "display")
                    .font(.system(size: 11, weight: .medium))
                Text(displays.count <= 1 ? "Displays" : "Displays (\(enabledCount)/\(displays.count))")
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    @ViewBuilder
    private func tabContent(for tabID: Int) -> some View {
        switch tabID {
        case 0:
            menuBarSettingsSection
        case 1:
            clockSettingsSection
        case 2:
            idleDimSettingsSection
        case 3:
            focusSettingsSection
        default:
            EmptyView()
        }
    }

    private var innerDivider: some View {
        Divider()
            .padding(.vertical, 2)
    }

    // MARK: - Accessibility Permission Warning Banner
    private var accessibilityPermissionBanner: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
                Text("Accessibility Permission Needed")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
            }

            Text("Grant Accessibility access so Focus Dim tracks keyboard window switches (Cmd+Tab, Cmd+~) and global clicks reliably.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Open Accessibility Settings") {
                    permissions.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)

                Button("Reveal App") {
                    permissions.revealAppBundleInFinder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.55), lineWidth: 1)
        }
    }

    // MARK: - Live Idle Timer Status Row (No Rounded Box)
    private var statusSummaryRow: some View {
        HStack {
            Label("Idle Timer:", systemImage: "timer")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.secondary)
            Spacer()
            if let blockReason = coordinator.activityStatus.activeBlockReason {
                Text("Paused: \(blockReason)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.orange)
            } else if coordinator.isIdleCurrentlyDimmed {
                Text("Screen Dimmed")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.cyan)
            } else {
                Text("\(Int(coordinator.activityStatus.idleSeconds))s / \(Int(settings.idleTimeoutSeconds))s")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
            }
        }
    }

    // MARK: - Top-Level HDR Display Brightness Slider
    private var hdrBrightnessTopSection: some View {
        sliderRow(
            title: "HDR Display Brightness",
            systemImage: "sun.max.fill",
            value: Binding(
                get: { coordinator.hdrDisplayBrightness },
                set: { coordinator.setHDRDisplayBrightnessFromUser($0) }
            ),
            range: 0.02...1.0,
            format: { "\(Int(($0 * 100).rounded()))%" }
        )
    }

    // MARK: - Tab 0: Menu Bar Protection & Intent
    private var menuBarSettingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Dim Menu Bar When Inactive", isOn: $settings.menuBarDimmingEnabled)
                .font(.system(size: 12, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Blend Mode")
                    .font(.system(size: 11, weight: .medium))
                Picker("", selection: $settings.menuBarBlendStyle) {
                    ForEach(MenuBarBlendStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                Text(settings.menuBarBlendStyle.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 8) {
                sliderRow(
                    title: "Inactive Icon Dimming",
                    value: $settings.menuBarDimStrength,
                    range: 0.01...0.90,
                    format: { "\(Int(($0 * 100).rounded()))% Dimmed (\(Int(((1.0 - $0) * 100).rounded()))% Bright)" }
                )

                HStack(spacing: 6) {
                    Text("Match Dim %:")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    Button("Match Focus Dim (\(Int((settings.focusBackdropDimStrength * 100).rounded()))%)") {
                        settings.menuBarDimStrength = settings.focusBackdropDimStrength
                    }
                    .controlSize(.mini)
                    Button("Match Idle Dim (\(Int((settings.idleDimAmount * 100).rounded()))%)") {
                        settings.menuBarDimStrength = settings.idleDimAmount
                    }
                    .controlSize(.mini)
                }
            }

            innerDivider

            Text("Mouse Proximity & Velocity Intent")
                .font(.system(size: 11.5, weight: .semibold))

            sliderRow(
                title: "Proximity Zone Distance",
                value: $settings.menuBarProximityZone,
                range: 40...250,
                format: { "\(Int($0)) px" }
            )

            sliderRow(
                title: "Intent Pre-Fade Visibility",
                value: $settings.menuBarIntentVisibility,
                range: 0.20...0.85,
                format: { "\(Int(($0 * 100).rounded()))%" }
            )

            sliderRow(
                title: "Stationary Fade-Out Delay",
                value: $settings.menuBarStationaryTimeout,
                range: 0.4...4.0,
                format: { String(format: "%.1f s", $0) }
            )
        }
    }

    // MARK: - Tab 1: Clock Region Override
    private var clockSettingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Custom Brightness for Clock Region", isOn: $settings.clockCustomDimEnabled)
                .font(.system(size: 12, weight: .semibold))

            Text("Keep the clock on the right side of the menu bar more readable than the static Apple icon and left-side menus.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Highlight Clock Box on Screen (Alignment Guide)", isOn: $settings.showClockRegionGuide)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.cyan)

            innerDivider

            sliderRow(
                title: "Clock Dimming Strength",
                value: $settings.clockDimStrength,
                range: 0.0...0.85,
                format: { "\(Int(($0 * 100).rounded()))% Dimmed (\(Int(((1.0 - $0) * 100).rounded()))% Bright)" }
            )

            sliderRow(
                title: "Clock Region Width",
                value: $settings.clockWidthPoints,
                range: 60...360,
                format: { "\(Int($0)) pt" }
            )

            sliderRow(
                title: "Right Edge Offset",
                value: $settings.clockRightOffsetPoints,
                range: 0...150,
                format: { "\(Int($0)) pt" }
            )
        }
        .onDisappear {
            settings.showClockRegionGuide = false
        }
    }

    // MARK: - Tab 2: Idle Screen Dimming & Call/Media Detection
    private var idleDimSettingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Fade Full Screen When Idle", isOn: $settings.idleDimmingEnabled)
                .font(.system(size: 12, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                // Smooth slider (no tick marks) that snaps to 15-second increments
                sliderRow(
                    title: "Idle Timeout",
                    value: Binding(
                        get: { settings.idleTimeoutSeconds },
                        set: { newValue in
                            let snapped = max(15.0, min(900.0, (newValue / 15.0).rounded() * 15.0))
                            if snapped != settings.idleTimeoutSeconds {
                                settings.idleTimeoutSeconds = snapped
                            }
                        }
                    ),
                    range: 15...900,
                    format: { formatDuration($0) }
                )

                HStack(spacing: 6) {
                    ForEach([30.0, 60.0, 180.0, 300.0, 600.0], id: \.self) { preset in
                        Button(formatDuration(preset)) {
                            settings.idleTimeoutSeconds = preset
                        }
                        .controlSize(.mini)
                    }
                }
            }

            sliderRow(
                title: "Screen Dimming Amount",
                value: $settings.idleDimAmount,
                range: 0.01...0.85,
                format: { "\(Int(($0 * 100).rounded()))%" },
                onEditingChanged: { editing in
                    coordinator.idleDimmerController.setSliderScrubbing(editing)
                }
            )

            Toggle("Use Native HDR Brightness Control When in HDR", isOn: $settings.preferHardwareBrightnessInHDR)
                .font(.system(size: 11))

            innerDivider

            Toggle("Smart Pause During Calls & Video", isOn: $settings.pauseIdleOnCallsAndMedia)
                .font(.system(size: 11.5, weight: .semibold))

            if settings.pauseIdleOnCallsAndMedia {
                VStack(alignment: .leading, spacing: 7) {
                    Toggle("Pause when Mic or Camera is active (Teams, Zoom, etc.)", isOn: $settings.pauseOnActiveMicOrCamera)
                        .font(.system(size: 10.5))
                    Toggle("Pause when Video prevents display sleep (Windowed or Fullscreen)", isOn: $settings.pauseOnVideoSleepAssertion)
                        .font(.system(size: 10.5))
                    Toggle("Pause during any active audio output (Music/Podcasts)", isOn: $settings.pauseOnAudioPlayback)
                        .font(.system(size: 10.5))
                }
                .padding(.leading, 8)
            }
        }
    }

    // MARK: - Tab 3: Active Window Focus Backdrop
    private var focusSettingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Dim Background Behind Focused Window", isOn: $settings.focusBackdropDimmingEnabled)
                .font(.system(size: 12, weight: .semibold))

            Text("Places a soft dimming layer right behind your active window so static background windows and desktop wallpaper wear slower while you work.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                sliderRow(
                    title: "Backdrop Dimming Opacity",
                    value: $settings.focusBackdropDimStrength,
                    range: 0.01...0.75,
                    format: { "\(Int(($0 * 100).rounded()))%" },
                    onEditingChanged: { editing in
                        coordinator.focusBackdropController.setSliderScrubbing(editing)
                    }
                )

                HStack(spacing: 6) {
                    Text("Match Dim %:")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    Button("Match Menu Bar (\(Int((settings.menuBarDimStrength * 100).rounded()))%)") {
                        settings.focusBackdropDimStrength = min(0.75, max(0.01, settings.menuBarDimStrength))
                    }
                    .controlSize(.mini)
                    Button("Match Idle Dim (\(Int((settings.idleDimAmount * 100).rounded()))%)") {
                        settings.focusBackdropDimStrength = min(0.75, max(0.01, settings.idleDimAmount))
                    }
                    .controlSize(.mini)
                }
            }

            Picker("Scope", selection: $settings.focusSingleWindowOnly) {
                Text("Keep Only Frontmost Window Bright").tag(true)
                Text("Keep All Windows of Active App Bright").tag(false)
            }
            .pickerStyle(.radioGroup)
            .font(.system(size: 11))

            innerDivider

            Toggle("Also Cover Menu Bar With Focus Dim", isOn: $settings.focusDimCoversMenuBar)
                .font(.system(size: 11.5, weight: .semibold))

            Text("Extends Focus Dim over the menu bar so the wallpaper behind the menu bar matches the dimmed desktop below, while still un-dimming to 100% when your mouse approaches the menu bar.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Unified Slider Row
    private func sliderRow(
        title: String,
        systemImage: String? = nil,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: (Double) -> String,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let icon = systemImage {
                    Label(title, systemImage: icon)
                        .font(.system(size: 11, weight: .medium))
                } else {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                }
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range, onEditingChanged: onEditingChanged)
                .controlSize(.small)
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 60 {
            return "\(s)s"
        } else if s % 60 == 0 {
            return "\(s / 60)m"
        } else {
            return "\(s / 60)m \(s % 60)s"
        }
    }
}
