# AntiBurn OLED Guard (`anti-burn-mac`)

A lightweight, native macOS menu bar utility written in Swift & AppKit designed to prevent uneven subpixel degradation (burn-in) on external OLED monitors.

![AntiBurn OLED Guard demo showing focus dimming, menu bar proximity dimming, and idle dimming](assets/demo.gif)

## Features

### 1. Native SkyLight & Overlay Menu Bar Dimming
* **Why it helps:** The macOS menu bar sits in the exact same position all day with bright, high-contrast icons and text—making it one of the first areas on an OLED monitor to develop permanent burn-in. Dimming it when you aren't using it dramatically reduces wear on the top strip of your panel.
* **Native SkyLight Menu Bar Alpha (`SLSSetMenuBarInsetAndAlpha`):** Directly fades the native macOS menu bar against your wallpaper without drawing a dark box over it, with an optional classic translucent overlay mode (and independent clock dimming).
* **Intelligent Proximity & Hover Restore:** Tracks cursor position and movement vector at 60Hz—smoothly pre-fading the menu bar toward **50%** as you approach the configurable proximity zone (default `100px`), restoring **100%** on hover, and fading back down once you move away or stay still.

### 2. HDR-Aware Full-Screen Idle Dimming
* **Why it helps:** When you pause to read, think, or step away briefly—before you're ready for macOS to put the monitor to sleep—your entire screen sits frozen at full brightness. Gently dimming the display during short idle stretches protects every pixel on the panel without interrupting your workflow.
* **Native HDR Brightness Scaling:** Detects **HDR / EDR** displays and adjusts hardware-linked brightness via `DisplayServices.framework` (with an overlay fallback in SDR mode and a built-in top-level HDR brightness slider), restoring your exact baseline brightness the instant you move the mouse or type.
* **Smart Call & Media Detection:** Automatically pauses idle dimming whenever your **microphone or camera** is active (Teams, Zoom, FaceTime, Discord, etc.), while any app holds a display-sleep assertion for video playback (Safari, Chrome, VLC, IINA, QuickTime), or optionally during active audio output.

### 3. Active Window Focus Backdrop Dimming
* **Why it helps:** While you work in one app, background windows and your desktop wallpaper sit completely static for hours—making inactive windows much more likely to cause uneven OLED wear. Dimming everything behind your active window lowers pixel stress across the rest of the screen while keeping what you're focused on crisp and bright.
* **Smooth 150ms Focus Transitions:** Places a soft dimming backdrop directly behind your focused window (or all windows of the active app) with smooth **150ms** transitions, real-time opacity preview, and smart handling for full-screen apps, `Cmd-H` app hiding, and screen-sharing overlays.
* **Seamless Menu Bar Integration:** Optional **"Also Cover Menu Bar With Focus Dim"** toggle keeps the wallpaper behind the menu bar matched to the dimmed desktop while still restoring to 100% when your cursor approaches.

---

## Requirements
* macOS 14.0 (Sonoma) or later
* Xcode Command Line Tools (`swiftc`)

## Building & Running

Build the standalone `.app` bundle using the included script:

```zsh
./build_app.sh
```

Then launch the app:

```zsh
open build/AntiBurn.app
```

 Look for the TV sparkles icon (`sparkles.tv`) in the macOS menu bar. Left-click to open the control panel, or right-click for quick actions.

## License

This project is licensed under the **GNU General Public License v3.0 (GPLv3)** — see the [LICENSE](LICENSE) file for details.
