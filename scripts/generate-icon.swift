#!/usr/bin/env swift
import AppKit

// Run from the repository root: swift scripts/generate-icon.swift
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = temporary.appendingPathComponent("Tuck.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }

func color(_ rgb: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

// The menu bar mark: a Mac window snapped to the left half.
// Drawn in a 128-unit square with y pointing down.
func drawMark(_ context: CGContext, color fill: CGColor) {
    context.saveGState()
    context.translateBy(x: 0, y: 128)
    context.scaleBy(x: 1, y: -1)
    let window = CGMutablePath()
    window.addRoundedRect(in: CGRect(x: 13, y: 23, width: 102, height: 82), cornerWidth: 10, cornerHeight: 10)
    window.addRoundedRect(in: CGRect(x: 22, y: 40, width: 84, height: 56), cornerWidth: 4, cornerHeight: 4)
    for x in [25.0, 34.0, 43.0] {
        window.addEllipse(in: CGRect(x: x - 3, y: 27.5, width: 6, height: 6))
    }
    window.addRoundedRect(in: CGRect(x: 27, y: 45, width: 34, height: 46), cornerWidth: 3, cornerHeight: 3)
    context.setFillColor(fill)
    context.addPath(window)
    context.fillPath(using: .evenOdd)
    context.restoreGState()
}

func render(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    let cg = context.cgContext
    cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    // The shared monochrome set: ink on a paper tile. Drawn in the design source's
    // 100-unit square with y pointing down, placed on the 896 px macOS icon tile.
    cg.translateBy(x: 64, y: 960)
    cg.scaleBy(x: 8.96, y: -8.96)
    let tile = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                      cornerWidth: 22, cornerHeight: 22, transform: nil)
    cg.saveGState()
    cg.translateBy(x: 0, y: 1.5)
    cg.setFillColor(NSColor(white: 0, alpha: 0.18).cgColor)
    cg.addPath(tile)
    cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(tile)
    cg.clip()
    let paper = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [color(0xF6F3EE).cgColor, color(0xE6E0D6).cgColor] as CFArray,
                           locations: [0, 1])!
    cg.drawLinearGradient(paper, start: .zero, end: CGPoint(x: 0, y: 100), options: [])
    cg.restoreGState()
    cg.setStrokeColor(color(0x9C9488).cgColor)
    cg.setLineWidth(2.2)
    cg.addPath(tile)
    cg.strokePath()
    // The Tuck sidebar: a window outline with a filled panel docked on its left.
    let ink = color(0x1D1B19).cgColor
    cg.setStrokeColor(ink)
    cg.setLineWidth(7)
    cg.addPath(CGPath(roundedRect: CGRect(x: 18, y: 24, width: 64, height: 52),
                      cornerWidth: 8, cornerHeight: 8, transform: nil))
    cg.strokePath()
    cg.setFillColor(ink)
    cg.addPath(CGPath(roundedRect: CGRect(x: 25, y: 38, width: 20, height: 31),
                      cornerWidth: 3, cornerHeight: 3, transform: nil))
    cg.addEllipse(in: CGRect(x: 25.5, y: 28.5, width: 5, height: 5))
    cg.addEllipse(in: CGRect(x: 32.5, y: 28.5, width: 5, height: 5))
    cg.fillPath()
    return bitmap.representation(using: .png, properties: [:])!
}

func writeMenuIcon(to url: URL) {
    var box = CGRect(x: 0, y: 0, width: 18, height: 18)
    let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    pdf.translateBy(x: -1, y: -1)
    pdf.scaleBy(x: 20 / 128, y: 20 / 128)
    drawMark(pdf, color: NSColor.black.cgColor)
    pdf.endPDFPage()
    pdf.closePDF()
}

for size in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 2 ? "@2x" : ""
        try render(size * multiplier).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
let output = root.appendingPathComponent("Support/TuckIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { exit(process.terminationStatus) }
try render(512).write(to: root.appendingPathComponent("Support/TuckIcon.png"))
writeMenuIcon(to: root.appendingPathComponent("Support/TuckMenu.pdf"))
print("Generated the Tuck app icon and menu bar mark.")
