// Draws the EReader app icon (1024×1024 PNG) with Core Graphics.
//
//   swift Tools/make-icon.swift EReader/Assets.xcassets/AppIcon.appiconset/AppIcon.png
//
// iOS rounds the corners itself, so the image is a full-bleed square.

import AppKit
import CoreGraphics

let size: CGFloat = 1024
let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!
// Work in top-left-origin coordinates like a design tool.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func linearGradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

// MARK: Background: warm terracotta with a soft glow from above

ctx.drawLinearGradient(
    linearGradient([rgb(0xD4874A), rgb(0xB0662E), rgb(0x7E3F18)], [0, 0.5, 1]),
    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size), options: []
)
ctx.drawRadialGradient(
    linearGradient([rgb(0xFFE2B8, 0.45), rgb(0xFFE2B8, 0)]),
    startCenter: CGPoint(x: 512, y: 230), startRadius: 0,
    endCenter: CGPoint(x: 512, y: 230), endRadius: 620, options: []
)

// MARK: Book geometry

let spineX: CGFloat = 512
let outerInset: CGFloat = 170      // outer page edge, from the canvas side
let topOuter: CGFloat = 318        // outer top corners sit higher...
let topSpine: CGFloat = 372        // ...than the spine, so the pages bow
let bottomOuter: CGFloat = 712
let bottomSpine: CGFloat = 752

/// One page: a quad with curved top and bottom edges. `side` is -1 (left) or 1 (right).
func pagePath(side: CGFloat, grow: CGFloat = 0, drop: CGFloat = 0) -> CGPath {
    let outerX = spineX + side * (spineX - outerInset + grow)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: spineX, y: topSpine + drop))
    p.addCurve(
        to: CGPoint(x: outerX, y: topOuter + drop),
        control1: CGPoint(x: spineX + side * 120, y: topSpine - 46 + drop),
        control2: CGPoint(x: outerX - side * 110, y: topOuter - 8 + drop)
    )
    p.addLine(to: CGPoint(x: outerX, y: bottomOuter + drop))
    p.addCurve(
        to: CGPoint(x: spineX, y: bottomSpine + drop),
        control1: CGPoint(x: outerX - side * 110, y: bottomOuter - 10 + drop),
        control2: CGPoint(x: spineX + side * 120, y: bottomSpine - 44 + drop)
    )
    p.closeSubpath()
    return p
}

// Soft shadow under the whole book.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 28), blur: 60, color: rgb(0x3A1606, 0.55))
ctx.addPath(pagePath(side: -1, grow: 22, drop: 30))
ctx.addPath(pagePath(side: 1, grow: 22, drop: 30))
ctx.setFillColor(rgb(0x4A1F0A))
ctx.fillPath()
ctx.restoreGState()

// Cover peeking out below the pages.
ctx.addPath(pagePath(side: -1, grow: 22, drop: 30))
ctx.addPath(pagePath(side: 1, grow: 22, drop: 30))
ctx.setFillColor(rgb(0x4A1F0A))
ctx.fillPath()

// Page edges (the block of pages seen from below).
for (i, color) in [rgb(0xE2D2B4), rgb(0xEFE3CB)].enumerated() {
    let drop = CGFloat(18 - i * 9)
    ctx.addPath(pagePath(side: -1, grow: 8 - CGFloat(i) * 4, drop: drop))
    ctx.addPath(pagePath(side: 1, grow: 8 - CGFloat(i) * 4, drop: drop))
    ctx.setFillColor(color)
    ctx.fillPath()
}

// The two open pages, each with a gentle gradient toward the spine.
for side: CGFloat in [-1, 1] {
    ctx.saveGState()
    ctx.addPath(pagePath(side: side))
    ctx.clip()
    let outerX = spineX + side * (spineX - outerInset)
    let base = side < 0 ? 0xFBF3E2 as UInt32 : 0xFFF9EE
    ctx.drawLinearGradient(
        linearGradient([rgb(base), rgb(base), rgb(0xD9C4A0)], [0, 0.72, 1]),
        start: CGPoint(x: outerX, y: 0), end: CGPoint(x: spineX, y: 0), options: []
    )

    // Lines of "text", following the bow of the page.
    ctx.setStrokeColor(rgb(0xC9AE86, 0.85))
    ctx.setLineWidth(13)
    ctx.setLineCap(.round)
    let lineCount = 6
    for i in 0..<lineCount {
        let y = 440 + CGFloat(i) * 46
        let inner = spineX + side * 62
        var outer = spineX + side * (spineX - outerInset - 58)
        if i == lineCount - 1 { outer = spineX + side * 200 } // short last line
        let sag: CGFloat = 22 * (1 - CGFloat(i) / CGFloat(lineCount + 2))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: inner, y: y + 10))
        path.addQuadCurve(
            to: CGPoint(x: outer, y: y - 8),
            control: CGPoint(x: (inner + outer) / 2, y: y - sag)
        )
        ctx.addPath(path)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

// Crease down the spine.
ctx.setStrokeColor(rgb(0x9C7A52, 0.55))
ctx.setLineWidth(3)
ctx.move(to: CGPoint(x: spineX, y: topSpine))
ctx.addLine(to: CGPoint(x: spineX, y: bottomSpine))
ctx.strokePath()

// MARK: Bookmark ribbon (teal) hanging from the top of the right page

let ribbonLeft: CGFloat = 640
let ribbonWidth: CGFloat = 64
let ribbonTop: CGFloat = 300
let ribbonBottom: CGFloat = 858
let notch: CGFloat = 40

let ribbon = CGMutablePath()
ribbon.move(to: CGPoint(x: ribbonLeft, y: ribbonTop))
ribbon.addLine(to: CGPoint(x: ribbonLeft + ribbonWidth, y: ribbonTop))
ribbon.addLine(to: CGPoint(x: ribbonLeft + ribbonWidth, y: ribbonBottom))
ribbon.addLine(to: CGPoint(x: ribbonLeft + ribbonWidth / 2, y: ribbonBottom - notch))
ribbon.addLine(to: CGPoint(x: ribbonLeft, y: ribbonBottom))
ribbon.closeSubpath()

// The ribbon lies on the right page (its top follows the page's top edge)
// and its tail hangs out below the book.
ctx.saveGState()
ctx.addPath(pagePath(side: 1))
ctx.addRect(CGRect(x: 0, y: 700, width: size, height: size - 700))
ctx.clip()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 16, color: rgb(0x2A1004, 0.4))
ctx.addPath(ribbon)
ctx.setFillColor(rgb(0x1F6E6B))
ctx.fillPath()
ctx.restoreGState()

ctx.addPath(ribbon)
ctx.clip()
ctx.drawLinearGradient(
    linearGradient([rgb(0x2E8A85), rgb(0x1F6E6B), rgb(0x175754)], [0, 0.55, 1]),
    start: CGPoint(x: ribbonLeft, y: 0), end: CGPoint(x: ribbonLeft + ribbonWidth, y: 0), options: []
)
ctx.restoreGState()

// MARK: Save

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
