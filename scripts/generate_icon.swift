import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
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
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS squircle-like rounded background inset
    let inset = size * 0.08
    let bgRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = bgRect.width * 0.225
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.12, green: 0.16, blue: 0.34, alpha: 1.0),
        CGColor(red: 0.20, green: 0.39, blue: 0.88, alpha: 1.0),
        CGColor(red: 0.34, green: 0.67, blue: 0.98, alpha: 1.0),
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.58, 1.0]
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: bgRect.minX, y: bgRect.minY),
        end: CGPoint(x: bgRect.maxX, y: bgRect.maxY),
        options: []
    )

    // Subtle top highlight
    let glowCenter = CGPoint(x: bgRect.midX, y: bgRect.maxY * 0.92)
    let glowColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.24),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: glowCenter,
        startRadius: 0,
        endCenter: glowCenter,
        endRadius: bgRect.width * 0.65,
        options: []
    )
    ctx.restoreGState()

    // Crisp outer border
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.addPath(bgPath)
    ctx.strokePath()

    // Magnifying glass glyph (search + quick bar motif)
    let strokeWidth = size * 0.078
    let lensRadius = size * 0.195
    let lensCenter = CGPoint(x: size * 0.445, y: size * 0.555)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.04,
        color: CGColor(red: 0.04, green: 0.07, blue: 0.18, alpha: 0.38)
    )
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
    ctx.setLineWidth(strokeWidth)
    ctx.setLineCap(.round)

    // Lens ring
    ctx.addArc(center: lensCenter, radius: lensRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Handle pointing bottom-right
    let angle = -CGFloat.pi / 4
    let handleStart = CGPoint(
        x: lensCenter.x + cos(angle) * (lensRadius + strokeWidth * 0.25),
        y: lensCenter.y + sin(angle) * (lensRadius + strokeWidth * 0.25)
    )
    let handleEnd = CGPoint(
        x: size * 0.74,
        y: size * 0.26
    )
    ctx.move(to: handleStart)
    ctx.addLine(to: handleEnd)
    ctx.strokePath()

    // Inner quick-spark dot
    ctx.setFillColor(CGColor(red: 0.78, green: 0.94, blue: 1.0, alpha: 0.92))
    let sparkR = size * 0.042
    ctx.fillEllipse(in: CGRect(
        x: lensCenter.x - sparkR,
        y: lensCenter.y - sparkR,
        width: sparkR * 2,
        height: sparkR * 2
    ))
    ctx.restoreGState()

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
    let data = renderIcon(px: px)
    try data.write(to: iconsetURL.appendingPathComponent(name))
}
