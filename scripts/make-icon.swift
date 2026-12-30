// Draws Resources/AppIcon.icns: swift scripts/make-icon.swift
// The icon is the app's own idea: a disk strip with its handle pulled left.
import AppKit

let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func draw(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(pixels) / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale), xRadius: radius * scale, yRadius: radius * scale)
    }
    NSColor(red: 0.07, green: 0.20, blue: 0.24, alpha: 1).setFill()
    box(100, 100, 824, 824, 185).fill()
    NSGraphicsContext.saveGraphicsState()
    box(200, 402, 624, 220, 56).addClip()
    NSColor(white: 1, alpha: 0.14).setFill(); box(200, 402, 624, 220, 0).fill()
    NSColor(white: 1, alpha: 0.55).setFill(); box(200, 402, 240, 220, 0).fill()
    NSColor(red: 0.25, green: 0.80, blue: 0.78, alpha: 1).setFill(); box(440, 402, 190, 220, 0).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setFill(); box(412, 340, 56, 344, 28).fill()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(filePath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
