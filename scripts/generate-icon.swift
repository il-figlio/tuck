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

// The shared duotone mark: a Mac window, cream on the tile, snapped to the left half.
// Drawn in a 128-unit square with y pointing down, matching the approved 128 px tile.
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
    let tile = CGPath(roundedRect: CGRect(x: 64, y: 64, width: 896, height: 896),
                      cornerWidth: 196, cornerHeight: 196, transform: nil)
    cg.setFillColor(color(0x2E4A35).cgColor)
    cg.addPath(tile)
    cg.fillPath()
    cg.translateBy(x: 64, y: 64)
    cg.scaleBy(x: 7, y: 7)
    drawMark(cg, color: color(0xF4EADA).cgColor)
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
