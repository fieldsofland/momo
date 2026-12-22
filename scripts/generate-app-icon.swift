#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import SwiftUI

// Deterministic CoreGraphics generator for Momo's macOS App Icon (Assets/AppIcon.icns + Assets/AppIcon-1024.png).
// Matches momo-logo-settings/v1:
//   variant: kinetic-cut | finish: starlight
//   tiltDeg: 328 (-32 deg) | rxPct: 37.5 | ryPct: 27 | strokePct: 9 | nodeRadiusPct: 11.75
//   knockoutGapPct: 8 | opticalSmallBoost: true (+32% stroke / +32% node at <= 16pt)
//   iconMarkScale: 68 | iconRecessedWell: true | iconInnerRim: true | glowStrength: 0

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

/// Exact native Apple continuous-corner squircle path matching macOS HIG icon geometry.
func continuousRoundedRectPath(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
    let cr = min(r, min(rect.width, rect.height) * 0.5)
    return RoundedRectangle(cornerRadius: cr, style: .continuous).path(in: rect).cgPath
}

/// Deterministic anodized micro-bead noise tile matching Momo's aluminum chassis finish.
func makeMicroBeadNoiseImage(size: Int = 256) -> CGImage {
    var pixels = [UInt8](repeating: 0, count: size * size * 4)
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for i in 0..<(size * size) {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let v = UInt8((seed >> 56) & 0xFF)
        let base = i * 4
        pixels[base] = v
        pixels[base + 1] = v
        pixels[base + 2] = v
        pixels[base + 3] = 255
    }
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: size,
        height: size,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: size * 4,
        space: cs,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    )!
}

let noiseTile = makeMicroBeadNoiseImage(size: 256)

func renderIcon(pixelSize: Int, pointSize: CGFloat) -> CGImage {
    let dim = CGFloat(pixelSize)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: pixelSize * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext for \(pixelSize)px")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to top-left origin (y-down) so coordinates & rotations match SwiftUI/SVG identically.
    ctx.translateBy(x: 0, y: dim)
    ctx.scaleBy(x: 1, y: -1)

    // Apple macOS HIG icon grid: 824x824 squircle centered inside 1024x1024 transparent canvas
    // (100/1024 = 9.765625% margin per side).
    let squircleScale: CGFloat = 824.0 / 1024.0
    let sqSize = dim * squircleScale
    let sqOrigin = (dim - sqSize) * 0.5
    let sqRect = CGRect(x: sqOrigin, y: sqOrigin, width: sqSize, height: sqSize)
    let sqCorner = sqSize * 0.225
    let sqPath = continuousRoundedRectPath(in: sqRect, cornerRadius: sqCorner)

    // 1. Subtle macOS Dock drop shadow underneath the squircle (keeps transparent outer margin clean).
    // CoreGraphics shadow offsets are specified in default user space (negative height = downward).
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -dim * 0.011),
        blur: dim * 0.026,
        color: rgba(0, 0, 0, 0.30)
    )
    ctx.addPath(sqPath)
    ctx.setFillColor(color(0xBFB8AD))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip everything else inside the Starlight squircle
    ctx.saveGState()
    ctx.addPath(sqPath)
    ctx.clip()

    // Starlight anodized aluminum chassis gradient (#D6D0C6 top -> #BFB8AD bottom)
    if let chassisGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(0xD6D0C6), color(0xBFB8AD)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            chassisGrad,
            start: CGPoint(x: sqRect.midX, y: sqRect.minY),
            end: CGPoint(x: sqRect.midX, y: sqRect.maxY),
            options: []
        )
    }

    // Fine anodized micro-bead grain (soft overlay scaled proportionally so it stays refined at all sizes)
    ctx.saveGState()
    ctx.setBlendMode(.overlay)
    ctx.setAlpha(0.065)
    let tileDim = max(16.0, sqSize * 0.28)
    var ty = sqRect.minY
    while ty < sqRect.maxY {
        var tx = sqRect.minX
        while tx < sqRect.maxX {
            ctx.draw(noiseTile, in: CGRect(x: tx, y: ty, width: tileDim, height: tileDim))
            tx += tileDim
        }
        ty += tileDim
    }
    ctx.restoreGState()

    // 3. Recessed trackpad glass well (7.5% inset, rx = 16.5%)
    let wellInset = sqSize * 0.075
    let wellRect = sqRect.insetBy(dx: wellInset, dy: wellInset)
    let wellPath = continuousRoundedRectPath(in: wellRect, cornerRadius: sqSize * 0.165)

    ctx.saveGState()
    ctx.addPath(wellPath)
    ctx.clip()
    if let wellGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(0xC7C0B6), color(0xB9B3A8)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            wellGrad,
            start: CGPoint(x: wellRect.midX, y: wellRect.minY),
            end: CGPoint(x: wellRect.midX, y: wellRect.maxY),
            options: []
        )
    }
    // Subtle micro-bead on recessed glass too
    ctx.setBlendMode(.overlay)
    ctx.setAlpha(0.04)
    var wty = wellRect.minY
    while wty < wellRect.maxY {
        var wtx = wellRect.minX
        while wtx < wellRect.maxX {
            ctx.draw(noiseTile, in: CGRect(x: wtx, y: wty, width: tileDim, height: tileDim))
            wtx += tileDim
        }
        wty += tileDim
    }
    ctx.restoreGState()

    // Outer recessed bezel border (rgba(0,0,0,0.12), strokeWidth 0.9%)
    ctx.saveGState()
    ctx.addPath(wellPath)
    ctx.setStrokeColor(rgba(0, 0, 0, 0.12))
    ctx.setLineWidth(max(0.5, sqSize * 0.009))
    ctx.strokePath()
    ctx.restoreGState()

    // Inner lower/specular well highlight (8.4% inset, rx = 15.8%, rgba(255,255,255,0.45), strokeWidth 0.6%)
    let wellInnerRect = sqRect.insetBy(dx: sqSize * 0.084, dy: sqSize * 0.084)
    let wellInnerPath = continuousRoundedRectPath(in: wellInnerRect, cornerRadius: sqSize * 0.158)
    ctx.saveGState()
    ctx.addPath(wellInnerPath)
    ctx.setStrokeColor(rgba(1, 1, 1, 0.45))
    ctx.setLineWidth(max(0.4, sqSize * 0.006))
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Outer machined chamfer rim (0.75% inset, rx = 21.75%, strokeWidth = 1.5%)
    // Gradient stroke: top rgba(255,255,255,0.72) -> mid rgba(255,255,255,0.03) -> bottom rgba(0,0,0,0.18)
    let rimInset = sqSize * 0.0075
    let rimRect = sqRect.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = continuousRoundedRectPath(in: rimRect, cornerRadius: sqSize * 0.2175)
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(0.75, sqSize * 0.015))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let rimGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            rgba(1, 1, 1, 0.72),
            rgba(1, 1, 1, 0.03),
            rgba(0, 0, 0, 0.18)
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    ) {
        ctx.drawLinearGradient(
            rimGrad,
            start: CGPoint(x: sqRect.midX, y: sqRect.minY),
            end: CGPoint(x: sqRect.midX, y: sqRect.maxY),
            options: []
        )
    }
    ctx.restoreGState()

    // 5. Centered Kinetic Cut Orbit Mark (iconMarkScale = 68%)
    let markPx = sqSize * 0.68
    let markPt = pointSize * squircleScale * 0.68
    let smallT = max(0.0, min(1.0, (36.0 - markPt) / 20.0))
    let strokeBoost = 1.0 + 0.32 * smallT
    let nodeBoost = 1.0 + 0.32 * smallT

    let rx = markPx * 0.375
    let ry = markPx * 0.270
    let ringStroke = markPx * 0.090 * strokeBoost
    let orbR = markPx * 0.1175 * nodeBoost
    let gapR = markPx * 0.080 * (1.0 - 0.15 * smallT)
    let cutR = orbR + gapR

    ctx.saveGState()
    ctx.translateBy(x: sqRect.midX, y: sqRect.midY)
    ctx.rotate(by: -32.0 * .pi / 180.0)

    // Isolated transparency layer so .clear knockout only carves the orbit ring, not the Starlight well behind it.
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setStrokeColor(color(0x262529, alpha: 0.72))
    ctx.setLineWidth(ringStroke)
    ctx.setLineCap(.round)
    ctx.strokeEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))

    ctx.setBlendMode(.clear)
    ctx.fillEllipse(in: CGRect(x: rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
    ctx.fillEllipse(in: CGRect(x: -rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
    ctx.endTransparencyLayer()

    // Warm bronze leading node (upper-right) & cool slate trailing node (lower-left), glowStrength = 0
    ctx.setBlendMode(.normal)
    ctx.setFillColor(color(0x946333, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))

    ctx.setFillColor(color(0x4A5969, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AppIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

// MARK: - Main

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let assetsDir = repoRoot.appendingPathComponent("Assets", isDirectory: true)
try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

let tmpIconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("Momo-\(UUID().uuidString).iconset", isDirectory: true)
try FileManager.default.createDirectory(at: tmpIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpIconset) }

let iconSlots: [(name: String, px: Int, pt: CGFloat)] = [
    ("icon_16x16.png", 16, 16),
    ("icon_16x16@2x.png", 32, 16),
    ("icon_32x32.png", 32, 32),
    ("icon_32x32@2x.png", 64, 32),
    ("icon_128x128.png", 128, 128),
    ("icon_128x128@2x.png", 256, 128),
    ("icon_256x256.png", 256, 256),
    ("icon_256x256@2x.png", 512, 256),
    ("icon_512x512.png", 512, 512),
    ("icon_512x512@2x.png", 1024, 512),
]

for slot in iconSlots {
    let img = renderIcon(pixelSize: slot.px, pointSize: slot.pt)
    let dest = tmpIconset.appendingPathComponent(slot.name)
    try savePNG(img, to: dest)
    if slot.name == "icon_512x512@2x.png" {
        try savePNG(img, to: assetsDir.appendingPathComponent("AppIcon-1024.png"))
    }
}

let icnsURL = assetsDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with exit status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

print("Generated \(assetsDir.appendingPathComponent("AppIcon-1024.png").path)")
print("Generated \(icnsURL.path)")
