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

// A small pane sits in the open corner of a larger workspace.
func drawMark(_ context: CGContext, base: CGColor, inset: CGColor) {
    let workspace = CGMutablePath()
    workspace.move(to: CGPoint(x: 14, y: 11))
    workspace.addLine(to: CGPoint(x: 46, y: 11))
    workspace.addQuadCurve(to: CGPoint(x: 50, y: 15), control: CGPoint(x: 50, y: 11))
    workspace.addLine(to: CGPoint(x: 50, y: 29))
    workspace.addQuadCurve(to: CGPoint(x: 47, y: 32), control: CGPoint(x: 50, y: 32))
    workspace.addLine(to: CGPoint(x: 35, y: 32))
    workspace.addQuadCurve(to: CGPoint(x: 32, y: 35), control: CGPoint(x: 32, y: 32))
    workspace.addLine(to: CGPoint(x: 32, y: 48))
    workspace.addQuadCurve(to: CGPoint(x: 29, y: 51), control: CGPoint(x: 32, y: 51))
    workspace.addLine(to: CGPoint(x: 14, y: 51))
    workspace.addQuadCurve(to: CGPoint(x: 10, y: 47), control: CGPoint(x: 10, y: 51))
    workspace.addLine(to: CGPoint(x: 10, y: 15))
    workspace.addQuadCurve(to: CGPoint(x: 14, y: 11), control: CGPoint(x: 10, y: 11))
    workspace.closeSubpath()
    context.setFillColor(base)
    context.addPath(workspace)
    context.fillPath()

    context.setFillColor(inset)
    context.addPath(CGPath(roundedRect: CGRect(x: 38, y: 38, width: 16, height: 16),
                           cornerWidth: 3, cornerHeight: 3, transform: nil))
    context.fillPath()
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
                      cornerWidth: 198, cornerHeight: 198, transform: nil)
    cg.saveGState()
    cg.addPath(tile)
    cg.clip()
    let colors = [color(0x112D25).cgColor, color(0x285447).cgColor]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(gradient, start: CGPoint(x: 845, y: 95), end: CGPoint(x: 180, y: 880),
                          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    cg.restoreGState()
    cg.translateBy(x: 96, y: 96)
    cg.scaleBy(x: 13, y: 13)
    drawMark(cg, base: color(0xFAF7EF).cgColor, inset: color(0xB8E8C4).cgColor)
    return bitmap.representation(using: .png, properties: [:])!
}

func writeMenuIcon(to url: URL) {
    var box = CGRect(x: 0, y: 0, width: 18, height: 18)
    let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    pdf.scaleBy(x: 18 / 64, y: 18 / 64)
    drawMark(pdf, base: NSColor.black.cgColor, inset: NSColor.black.cgColor)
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
