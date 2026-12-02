#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    static let canvas: CGFloat = 1024
    static let tileSize: CGFloat = 824
    static let tileOrigin: CGFloat = (canvas - tileSize) / 2
    static let cornerRadius: CGFloat = 185.4
}

func squirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let minX = rect.minX
    let maxX = rect.maxX
    let minY = rect.minY
    let maxY = rect.maxY
    let r = radius
    let k: CGFloat = 1.28

    path.move(to: CGPoint(x: minX + r, y: maxY))
    path.addLine(to: CGPoint(x: maxX - r, y: maxY))
    path.addCurve(
        to: CGPoint(x: maxX, y: maxY - r),
        control1: CGPoint(x: maxX - r + r / k, y: maxY),
        control2: CGPoint(x: maxX, y: maxY - r + r / k)
    )
    path.addLine(to: CGPoint(x: maxX, y: minY + r))
    path.addCurve(
        to: CGPoint(x: maxX - r, y: minY),
        control1: CGPoint(x: maxX, y: minY + r - r / k),
        control2: CGPoint(x: maxX - r + r / k, y: minY)
    )
    path.addLine(to: CGPoint(x: minX + r, y: minY))
    path.addCurve(
        to: CGPoint(x: minX, y: minY + r),
        control1: CGPoint(x: minX + r - r / k, y: minY),
        control2: CGPoint(x: minX, y: minY + r - r / k)
    )
    path.addLine(to: CGPoint(x: minX, y: maxY - r))
    path.addCurve(
        to: CGPoint(x: minX + r, y: maxY),
        control1: CGPoint(x: minX, y: maxY - r + r / k),
        control2: CGPoint(x: minX + r - r / k, y: maxY)
    )
    path.closeSubpath()
    return path
}

func organicRadius(base: CGFloat, angle: CGFloat, seed: CGFloat, wobble: CGFloat) -> CGFloat {
    let wave1 = sin(angle * 2 + seed) * 0.42
    let wave2 = sin(angle * 3 - seed * 1.6) * 0.30
    let wave3 = cos(angle * 5 + seed * 0.8) * 0.18
    let wave4 = sin(angle * 8 + seed * 2.1) * 0.10
    return base * (1.0 + wobble * (wave1 + wave2 + wave3 + wave4))
}

func organicArcPath(
    center: CGPoint,
    radius: CGFloat,
    seed: CGFloat,
    wobble: CGFloat,
    startAngle: CGFloat,
    endAngle: CGFloat,
    steps: Int = 220
) -> CGPath {
    let path = CGMutablePath()
    let span = endAngle - startAngle
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let angle = startAngle + t * span
        let r = organicRadius(base: radius, angle: angle, seed: seed, wobble: wobble)
        let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    return path
}

func renderIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let scale = s / IconSpec.canvas
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: scale, y: scale)

    let tileRect = CGRect(
        x: IconSpec.tileOrigin,
        y: IconSpec.tileOrigin,
        width: IconSpec.tileSize,
        height: IconSpec.tileSize
    )
    let tile = squirclePath(in: tileRect, radius: IconSpec.cornerRadius)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 28,
        color: CGColor(srgbRed: 0.08, green: 0.07, blue: 0.05, alpha: 0.24)
    )
    ctx.addPath(tile)
    ctx.setFillColor(CGColor(srgbRed: 0.980, green: 0.976, blue: 0.957, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()

    let bgColors = [
        CGColor(srgbRed: 0.990, green: 0.986, blue: 0.968, alpha: 1.0),
        CGColor(srgbRed: 0.956, green: 0.948, blue: 0.916, alpha: 1.0),
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 512, y: tileRect.maxY),
        end: CGPoint(x: 512, y: tileRect.minY),
        options: []
    )

    let center = CGPoint(x: 512, y: 514)
    let forest = CGColor(srgbRed: 0.118, green: 0.271, blue: 0.106, alpha: 1.0)
    let forestDeep = CGColor(srgbRed: 0.098, green: 0.235, blue: 0.090, alpha: 1.0)

    let crackBottom: CGFloat = -.pi / 2 - 0.10
    let crackTopRight: CGFloat = .pi / 3 + 0.06

    struct Ring {
        let radius: CGFloat
        let width: CGFloat
        let wobble: CGFloat
        let seed: CGFloat
        let bottomGap: CGFloat
        let topGap: CGFloat
    }

    let rings: [Ring] = [
        Ring(radius: 326, width: 32, wobble: 0.022, seed: 0.4, bottomGap: 0.068, topGap: 0.036),
        Ring(radius: 262, width: 19, wobble: 0.017, seed: 1.2, bottomGap: 0.064, topGap: 0.030),
        Ring(radius: 204, width: 17, wobble: 0.015, seed: 2.0, bottomGap: 0.058, topGap: 0.024),
        Ring(radius: 148, width: 15, wobble: 0.013, seed: 2.9, bottomGap: 0.052, topGap: 0.0),
        Ring(radius: 96, width: 13.5, wobble: 0.011, seed: 3.8, bottomGap: 0.048, topGap: 0.0),
        Ring(radius: 48, width: 11.5, wobble: 0.008, seed: 4.7, bottomGap: 0.0, topGap: 0.0),
    ]

    ctx.setLineCap(.butt)
    ctx.setLineJoin(.round)

    for (idx, ring) in rings.enumerated() {
        ctx.setStrokeColor(idx == 0 ? forestDeep : forest)
        ctx.setLineWidth(ring.width)

        if ring.bottomGap == 0 {
            let full = organicArcPath(
                center: center,
                radius: ring.radius,
                seed: ring.seed,
                wobble: ring.wobble,
                startAngle: 0,
                endAngle: 2 * .pi
            )
            ctx.addPath(full)
            ctx.closePath()
            ctx.strokePath()
        } else if ring.topGap > 0 {
            let seg1 = organicArcPath(
                center: center,
                radius: ring.radius,
                seed: ring.seed,
                wobble: ring.wobble,
                startAngle: crackBottom + ring.bottomGap,
                endAngle: crackTopRight - ring.topGap
            )
            ctx.addPath(seg1)
            ctx.strokePath()

            let seg2 = organicArcPath(
                center: center,
                radius: ring.radius,
                seed: ring.seed,
                wobble: ring.wobble,
                startAngle: crackTopRight + ring.topGap,
                endAngle: crackBottom + 2 * .pi - ring.bottomGap
            )
            ctx.addPath(seg2)
            ctx.strokePath()
        } else {
            let seg = organicArcPath(
                center: center,
                radius: ring.radius,
                seed: ring.seed,
                wobble: ring.wobble,
                startAngle: crackBottom + ring.bottomGap,
                endAngle: crackBottom + 2 * .pi - ring.bottomGap
            )
            ctx.addPath(seg)
            ctx.strokePath()
        }
    }

    let wedge = CGMutablePath()
    let outerR: CGFloat = 340
    let innerR: CGFloat = 72
    let outerHalfAngle: CGFloat = 0.030
    let innerHalfAngle: CGFloat = 0.006

    wedge.move(to: CGPoint(
        x: center.x + cos(crackBottom - outerHalfAngle) * outerR,
        y: center.y + sin(crackBottom - outerHalfAngle) * outerR
    ))
    wedge.addLine(to: CGPoint(
        x: center.x + cos(crackBottom + outerHalfAngle) * outerR,
        y: center.y + sin(crackBottom + outerHalfAngle) * outerR
    ))
    wedge.addLine(to: CGPoint(
        x: center.x + cos(crackBottom + innerHalfAngle) * innerR,
        y: center.y + sin(crackBottom + innerHalfAngle) * innerR
    ))
    wedge.addLine(to: CGPoint(
        x: center.x + cos(crackBottom - innerHalfAngle) * innerR,
        y: center.y + sin(crackBottom - innerHalfAngle) * innerR
    ))
    wedge.closeSubpath()

    ctx.setFillColor(forestDeep)
    ctx.addPath(wedge)
    ctx.fillPath()

    ctx.addPath(tile)
    ctx.setStrokeColor(CGColor(srgbRed: 0.118, green: 0.271, blue: 0.106, alpha: 0.09))
    ctx.setLineWidth(2.0)
    ctx.strokePath()

    ctx.restoreGState()

    return ctx.makeImage()!
}

func pngData(for image: CGImage) throws -> Data {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "generate-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

func buildICNS(entries: [(osType: String, pixels: Int)]) throws -> Data {
    var chunks = Data()
    for entry in entries {
        let png = try pngData(for: renderIcon(size: entry.pixels))
        let typeBytes = Array(entry.osType.utf8)
        precondition(typeBytes.count == 4)
        chunks.append(contentsOf: typeBytes)
        appendUInt32BE(UInt32(8 + png.count), to: &chunks)
        chunks.append(png)
    }

    var icns = Data()
    icns.append(contentsOf: Array("icns".utf8))
    appendUInt32BE(UInt32(8 + chunks.count), to: &icns)
    icns.append(chunks)
    return icns
}

func renderPreviewSheet(to url: URL) throws {
    let width = 1200
    let height = 640
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setFillColor(CGColor(srgbRed: 0.92, green: 0.92, blue: 0.91, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))

    ctx.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.10, alpha: 1.0))
    ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))

    let icon512 = renderIcon(size: 512)
    let icon128 = renderIcon(size: 128)
    let icon64 = renderIcon(size: 64)
    let icon32 = renderIcon(size: 32)

    for panel in 0..<2 {
        let baseX = CGFloat(panel * (width / 2))
        ctx.draw(icon512, in: CGRect(x: baseX + 44, y: 120, width: 360, height: 360))
        ctx.draw(icon128, in: CGRect(x: baseX + 432, y: 340, width: 128, height: 128))
        ctx.draw(icon64, in: CGRect(x: baseX + 464, y: 240, width: 64, height: 64))
        ctx.draw(icon32, in: CGRect(x: baseX + 480, y: 170, width: 32, height: 32))
    }

    try pngData(for: ctx.makeImage()!).write(to: url)
}

let args = CommandLine.arguments
let outDir = args.count > 1 ? URL(fileURLWithPath: args[1]) : URL(fileURLWithPath: "apps/macos/Resources")
let fm = FileManager.default
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
try? fm.removeItem(at: outDir.appendingPathComponent("AppIcon.iconset"))

let icnsEntries: [(osType: String, pixels: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512),
]

let icnsData = try buildICNS(entries: icnsEntries)
let icnsURL = outDir.appendingPathComponent("AppIcon.icns")
try icnsData.write(to: icnsURL)

let masterPng = outDir.appendingPathComponent("AppIcon.png")
try pngData(for: renderIcon(size: 1024)).write(to: masterPng)

if let previewPath = ProcessInfo.processInfo.environment["PITH_ICON_PREVIEW"] {
    try renderPreviewSheet(to: URL(fileURLWithPath: previewPath))
}

print("Generated \(icnsURL.path) (\(icnsData.count) bytes) and \(masterPng.path)")
