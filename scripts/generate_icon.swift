#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let pad = size * 0.08
    let body = NSRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    let corner = body.width * 0.225

    // macOS squircle background
    let bgPath = NSBezierPath(roundedRect: body, xRadius: corner, yRadius: corner)
    let grad = NSGradient(
        starting: NSColor(calibratedRed: 0.16, green: 0.19, blue: 0.27, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1.0)
    )!
    grad.draw(in: bgPath, angle: -90)

    NSGraphicsContext.current?.cgContext.saveGState()
    bgPath.addClip()

    // Subtle top menu bar strip
    let barH = body.height * 0.22
    let topBar = NSRect(x: body.minX, y: body.maxY - barH, width: body.width, height: barH)
    NSColor.white.withAlphaComponent(0.08).setFill()
    topBar.fill()

    // Hardware notch silhouette at top center
    let notchW = body.width * 0.44
    let notchH = body.height * 0.22
    let notchR = notchH * 0.36
    let notchRect = NSRect(x: body.midX - notchW / 2, y: body.maxY - notchH, width: notchW, height: notchH)
    let notchPath = NSBezierPath()
    notchPath.move(to: NSPoint(x: notchRect.minX, y: notchRect.maxY))
    notchPath.line(to: NSPoint(x: notchRect.maxX, y: notchRect.maxY))
    notchPath.line(to: NSPoint(x: notchRect.maxX, y: notchRect.minY + notchR))
    notchPath.appendArc(withCenter: NSPoint(x: notchRect.maxX - notchR, y: notchRect.minY + notchR), radius: notchR, startAngle: 0, endAngle: 270, clockwise: true)
    notchPath.line(to: NSPoint(x: notchRect.minX + notchR, y: notchRect.minY))
    notchPath.appendArc(withCenter: NSPoint(x: notchRect.minX + notchR, y: notchRect.minY + notchR), radius: notchR, startAngle: 270, endAngle: 180, clockwise: true)
    notchPath.close()
    NSColor.black.setFill()
    notchPath.fill()

    // Subtle chevron tucked under the notch
    let chev = NSBezierPath()
    let cx = body.midX
    let cy = notchRect.minY - body.height * 0.055
    let cdx = body.width * 0.06
    let cdy = body.height * 0.028
    chev.move(to: NSPoint(x: cx - cdx, y: cy + cdy))
    chev.line(to: NSPoint(x: cx, y: cy - cdy))
    chev.line(to: NSPoint(x: cx + cdx, y: cy + cdy))
    chev.lineWidth = max(1.5, size * 0.026)
    chev.lineCapStyle = .round
    chev.lineJoinStyle = .round
    NSColor.white.withAlphaComponent(0.85).setStroke()
    chev.stroke()

    // Floating frosted "notch-bar" pill below the notch
    let pillW = body.width * 0.74
    let pillH = body.height * 0.24
    let pillY = body.minY + body.height * 0.25
    let pillRect = NSRect(x: body.midX - pillW / 2, y: pillY, width: pillW, height: pillH)
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH * 0.42, yRadius: pillH * 0.42)
    NSColor(calibratedRed: 0.28, green: 0.49, blue: 0.98, alpha: 0.24).setFill()
    pillPath.fill()
    NSColor.white.withAlphaComponent(0.32).setStroke()
    pillPath.lineWidth = max(1.0, size * 0.015)
    pillPath.stroke()

    // Three clean status-icon dots inside the floating bar
    let dotD = pillH * 0.42
    let spacing = pillW * 0.24
    let dotColors: [NSColor] = [
        NSColor(calibratedRed: 0.45, green: 0.78, blue: 1.0, alpha: 0.95),
        NSColor(calibratedRed: 0.42, green: 0.92, blue: 0.65, alpha: 0.95),
        NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.38, alpha: 0.95),
    ]
    for (i, color) in dotColors.enumerated() {
        let dx = CGFloat(i - 1) * spacing
        let dotRect = NSRect(
            x: pillRect.midX + dx - dotD / 2,
            y: pillRect.midY - dotD / 2,
            width: dotD,
            height: dotD
        )
        color.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }

    NSGraphicsContext.current?.cgContext.restoreGState()

    // Crisp outer rim
    NSColor.white.withAlphaComponent(0.16).setStroke()
    bgPath.lineWidth = max(1.0, size * 0.014)
    bgPath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    try renderIcon(pixels: px).write(to: iconsetURL.appendingPathComponent(name))
}
