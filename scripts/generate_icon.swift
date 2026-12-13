import AppKit
import CoreGraphics
import Foundation

func drawFourPointStar(ctx: CGContext, center: CGPoint, outerRadius: CGFloat, innerRadius: CGFloat) {
    let path = CGMutablePath()
    for i in 0..<8 {
        let angle = CGFloat(i) * (.pi / 4.0) - (.pi / 2.0)
        let r = (i % 2 == 0) ? outerRadius : innerRadius
        let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    path.closeSubpath()
    ctx.addPath(path)
}

func makeShieldPath(center: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
    let halfW = width * 0.5
    let topY = center.y + height * 0.50
    let shoulderY = center.y + height * 0.34
    let midY = center.y - height * 0.02
    let bottomY = center.y - height * 0.50

    let p = CGMutablePath()
    p.move(to: CGPoint(x: center.x, y: topY))
    p.addQuadCurve(
        to: CGPoint(x: center.x + halfW, y: shoulderY),
        control: CGPoint(x: center.x + halfW * 0.58, y: topY - height * 0.02)
    )
    p.addCurve(
        to: CGPoint(x: center.x, y: bottomY),
        control1: CGPoint(x: center.x + halfW, y: midY),
        control2: CGPoint(x: center.x + halfW * 0.52, y: bottomY + height * 0.14)
    )
    p.addCurve(
        to: CGPoint(x: center.x - halfW, y: shoulderY),
        control1: CGPoint(x: center.x - halfW * 0.52, y: bottomY + height * 0.14),
        control2: CGPoint(x: center.x - halfW, y: midY)
    )
    p.addQuadCurve(
        to: CGPoint(x: center.x, y: topY),
        control: CGPoint(x: center.x - halfW * 0.58, y: topY - height * 0.02)
    )
    p.closeSubpath()
    return p
}

func drawAppIcon(size: Int) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)

    let s = CGFloat(size)
    let pad = s * 0.085
    let bodyRect = CGRect(x: pad, y: pad, width: s - pad * 2.0, height: s - pad * 2.0)
    let cornerRadius = bodyRect.width * 0.225
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // 1. Deep True-OLED Obsidian-Indigo Squircle Base
    let basePath = CGPath(roundedRect: bodyRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.03, green: 0.05, blue: 0.10, alpha: 1.0),
        CGColor(red: 0.05, green: 0.10, blue: 0.20, alpha: 1.0),
        CGColor(red: 0.07, green: 0.16, blue: 0.30, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: bodyRect.minX, y: bodyRect.minY),
            end: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY),
            options: []
        )
    }

    // Subtle cool cyan top-left OLED ambient glow
    let cyanGlow = [
        CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.34),
        CGColor(red: 0.10, green: 0.45, blue: 0.85, alpha: 0.10),
        CGColor(red: 0.10, green: 0.45, blue: 0.85, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: cyanGlow, locations: [0.0, 0.45, 1.0]) {
        let center = CGPoint(x: bodyRect.minX + bodyRect.width * 0.32, y: bodyRect.maxY - bodyRect.height * 0.22)
        ctx.drawRadialGradient(
            radial,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: bodyRect.width * 0.74,
            options: []
        )
    }

    // Whisper of warm indigo-violet glow at bottom-right to evoke OLED depth
    let bottomGlow = [
        CGColor(red: 0.36, green: 0.24, blue: 0.78, alpha: 0.26),
        CGColor(red: 0.36, green: 0.24, blue: 0.78, alpha: 0.0)
    ] as CFArray
    if let radial2 = CGGradient(colorsSpace: colorSpace, colors: bottomGlow, locations: [0.0, 1.0]) {
        let center = CGPoint(x: bodyRect.maxX - bodyRect.width * 0.20, y: bodyRect.minY + bodyRect.height * 0.18)
        ctx.drawRadialGradient(
            radial2,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: bodyRect.width * 0.55,
            options: []
        )
    }

    // 2. Widescreen OLED Monitor Silhouette + Minimal Stand
    let monW = bodyRect.width * 0.74
    let monH = bodyRect.height * 0.50
    let monX = bodyRect.midX - monW * 0.5
    let monY = bodyRect.midY - monH * 0.36
    let monRect = CGRect(x: monX, y: monY, width: monW, height: monH)
    let monCR = bodyRect.width * 0.082

    // Minimal stand neck & foot (clean non-overlapping geometry with metallic gradient)
    let footW = bodyRect.width * 0.32
    let footH = max(1.5, bodyRect.height * 0.036)
    let neckW = bodyRect.width * 0.115
    let neckH = bodyRect.height * 0.082
    let footY = monRect.minY - neckH - footH * 0.85
    let neckRect = CGRect(x: bodyRect.midX - neckW * 0.5, y: footY + footH, width: neckW, height: monRect.minY - (footY + footH) + bodyRect.height * 0.01)
    ctx.saveGState()
    ctx.clip(to: neckRect)
    let neckColors = [
        CGColor(red: 0.62, green: 0.76, blue: 0.92, alpha: 0.72),
        CGColor(red: 0.42, green: 0.56, blue: 0.74, alpha: 0.58)
    ] as CFArray
    if let nGrad = CGGradient(colorsSpace: colorSpace, colors: neckColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            nGrad,
            start: CGPoint(x: neckRect.midX, y: neckRect.minY),
            end: CGPoint(x: neckRect.midX, y: neckRect.maxY),
            options: []
        )
    }
    ctx.restoreGState()

    let footRect = CGRect(x: bodyRect.midX - footW * 0.5, y: footY, width: footW, height: footH)
    let footPath = CGPath(roundedRect: footRect, cornerWidth: footH * 0.5, cornerHeight: footH * 0.5, transform: nil)
    ctx.addPath(footPath)
    ctx.setFillColor(CGColor(red: 0.82, green: 0.92, blue: 1.0, alpha: 0.86))
    ctx.fillPath()

    // Outer display bezel shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.045, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
    let bezelPath = CGPath(roundedRect: monRect, cornerWidth: monCR, cornerHeight: monCR, transform: nil)
    ctx.addPath(bezelPath)
    ctx.setFillColor(CGColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Inner OLED screen canvas
    let bezelStroke = max(1.2, bodyRect.width * 0.020)
    let screenRect = monRect.insetBy(dx: bezelStroke, dy: bezelStroke)
    let screenCR = max(2.0, monCR - bezelStroke * 0.85)
    let screenPath = CGPath(roundedRect: screenRect, cornerWidth: screenCR, cornerHeight: screenCR, transform: nil)

    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()

    // Deep pitch-black OLED panel with subtle center halo
    let panelColors = [
        CGColor(red: 0.01, green: 0.02, blue: 0.04, alpha: 1.0),
        CGColor(red: 0.03, green: 0.07, blue: 0.14, alpha: 1.0)
    ] as CFArray
    if let pGrad = CGGradient(colorsSpace: colorSpace, colors: panelColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            pGrad,
            start: CGPoint(x: screenRect.midX, y: screenRect.minY),
            end: CGPoint(x: screenRect.midX, y: screenRect.maxY),
            options: []
        )
    }

    // Subtle cyan halo behind shield inside OLED panel
    let innerHalo = [
        CGColor(red: 0.18, green: 0.82, blue: 1.0, alpha: 0.30),
        CGColor(red: 0.18, green: 0.82, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let haloGrad = CGGradient(colorsSpace: colorSpace, colors: innerHalo, locations: [0.0, 1.0]) {
        let haloCenter = CGPoint(x: screenRect.midX, y: screenRect.midY - screenRect.height * 0.03)
        ctx.drawRadialGradient(
            haloGrad,
            startCenter: haloCenter,
            startRadius: 0,
            endCenter: haloCenter,
            endRadius: screenRect.width * 0.44,
            options: []
        )
    }

    // Signature dimmed macOS menu bar strip at top of OLED screen + brighter clock pill on right
    let mbH = max(2.0, screenRect.height * 0.145)
    let mbRect = CGRect(x: screenRect.minX, y: screenRect.maxY - mbH, width: screenRect.width, height: mbH)
    ctx.setFillColor(CGColor(red: 0.25, green: 0.55, blue: 0.78, alpha: 0.24))
    ctx.fill(mbRect)

    // Tiny dimmed left menu dots & slightly brighter right clock pill
    if size >= 32 {
        let dotH = mbH * 0.38
        let dotY = mbRect.midY - dotH * 0.5
        ctx.setFillColor(CGColor(red: 0.65, green: 0.85, blue: 1.0, alpha: 0.32))
        let leftBar = CGRect(x: screenRect.minX + screenRect.width * 0.06, y: dotY, width: screenRect.width * 0.18, height: dotH)
        ctx.addPath(CGPath(roundedRect: leftBar, cornerWidth: dotH * 0.5, cornerHeight: dotH * 0.5, transform: nil))
        ctx.fillPath()

        ctx.setFillColor(CGColor(red: 0.75, green: 0.94, blue: 1.0, alpha: 0.72))
        let clockBar = CGRect(x: screenRect.maxX - screenRect.width * 0.20, y: dotY, width: screenRect.width * 0.14, height: dotH)
        ctx.addPath(CGPath(roundedRect: clockBar, cornerWidth: dotH * 0.5, cornerHeight: dotH * 0.5, transform: nil))
        ctx.fillPath()
    }

    // 3. Protective OLED Guard Shield Emblem centered inside screen
    let shieldW = screenRect.width * 0.30
    let shieldH = screenRect.height * 0.56
    let shieldCenter = CGPoint(x: screenRect.midX, y: screenRect.midY - mbH * 0.38)
    let shieldPath = makeShieldPath(center: shieldCenter, width: shieldW, height: shieldH)

    ctx.saveGState()
    ctx.addPath(shieldPath)
    ctx.clip()
    let shieldColors = [
        CGColor(red: 0.10, green: 0.52, blue: 0.94, alpha: 1.0),
        CGColor(red: 0.24, green: 0.84, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.74, green: 0.96, blue: 1.0, alpha: 1.0)
    ] as CFArray
    if let sGrad = CGGradient(colorsSpace: colorSpace, colors: shieldColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            sGrad,
            start: CGPoint(x: shieldCenter.x, y: shieldCenter.y - shieldH * 0.5),
            end: CGPoint(x: shieldCenter.x, y: shieldCenter.y + shieldH * 0.5),
            options: []
        )
    }

    // Subtle right-half dark shading on shield for crisp 3D facet depth
    ctx.setFillColor(CGColor(red: 0.02, green: 0.12, blue: 0.28, alpha: 0.22))
    ctx.fill(CGRect(x: shieldCenter.x, y: shieldCenter.y - shieldH * 0.55, width: shieldW * 0.6, height: shieldH * 1.1))
    ctx.restoreGState()

    // Crisp specular outline on shield
    ctx.addPath(shieldPath)
    ctx.setStrokeColor(CGColor(red: 0.90, green: 0.98, blue: 1.0, alpha: 0.85))
    ctx.setLineWidth(max(0.8, s * 0.008))
    ctx.strokePath()

    // Inner sparkle star inside shield (nod to `sparkles.tv`)
    let starCenter = CGPoint(x: shieldCenter.x, y: shieldCenter.y + shieldH * 0.03)
    drawFourPointStar(ctx: ctx, center: starCenter, outerRadius: shieldW * 0.25, innerRadius: shieldW * 0.085)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
    ctx.fillPath()

    // Secondary accent sparkle near upper-right of shield
    let smallStarCenter = CGPoint(x: shieldCenter.x + shieldW * 0.74, y: shieldCenter.y + shieldH * 0.26)
    drawFourPointStar(ctx: ctx, center: smallStarCenter, outerRadius: shieldW * 0.16, innerRadius: shieldW * 0.055)
    ctx.setFillColor(CGColor(red: 0.60, green: 0.94, blue: 1.0, alpha: 0.90))
    ctx.fillPath()

    // Tiny third accent sparkle near lower-left of shield
    if size >= 48 {
        let tinyStarCenter = CGPoint(x: shieldCenter.x - shieldW * 0.78, y: shieldCenter.y - shieldH * 0.16)
        drawFourPointStar(ctx: ctx, center: tinyStarCenter, outerRadius: shieldW * 0.10, innerRadius: shieldW * 0.036)
        ctx.setFillColor(CGColor(red: 0.45, green: 0.86, blue: 1.0, alpha: 0.72))
        ctx.fillPath()
    }

    ctx.restoreGState() // end screen clip

    // Sleek metallic-glass bezel stroke around the OLED monitor
    ctx.addPath(bezelPath)
    let rimColors = [
        CGColor(red: 0.56, green: 0.80, blue: 0.98, alpha: 0.52),
        CGColor(red: 0.92, green: 0.98, blue: 1.0, alpha: 0.88)
    ] as CFArray
    ctx.setLineWidth(max(1.0, bodyRect.width * 0.018))
    ctx.replacePathWithStrokedPath()
    ctx.saveGState()
    ctx.clip()
    if let rGrad = CGGradient(colorsSpace: colorSpace, colors: rimColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            rGrad,
            start: CGPoint(x: monRect.midX, y: monRect.minY),
            end: CGPoint(x: monRect.midX, y: monRect.maxY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    // Outer glass squircle rim highlight
    ctx.addPath(basePath)
    ctx.setStrokeColor(CGColor(red: 0.72, green: 0.90, blue: 1.0, alpha: 0.34))
    ctx.setLineWidth(max(1.0, s * 0.011))
    ctx.strokePath()

    return rep
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns> [--preview-png <preview.png>]\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: args[1])
var previewPNGPath: String? = nil
if args.count >= 4 && args[2] == "--preview-png" {
    previewPNGPath = args[3]
}

if let previewPath = previewPNGPath {
    if let rep = drawAppIcon(size: 512),
       let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: previewPath))
    }
}

// If caller only requested preview PNG (e.g. output path ends with .png), exit cleanly
if outputICNS.pathExtension.lowercased() == "png" {
    if let rep = drawAppIcon(size: 512),
       let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: outputICNS)
    }
    exit(0)
}

let iconsetDir = outputICNS.deletingLastPathComponent().appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    if let rep = drawAppIcon(size: spec.pixels),
       let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: iconsetDir.appendingPathComponent(spec.name))
    }
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
try? FileManager.default.removeItem(at: iconsetDir)
exit(proc.terminationStatus)
