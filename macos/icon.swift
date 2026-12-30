// Draws assets/autocat.png as a Mac icon: icon <png> <folder.iconset>. The art fills the standard rounded
// tile to its edge; anything else is shrunk by macOS onto a pale tile of its own.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count > 2, let art = NSImage(contentsOfFile: arguments[1]) else { exit(1) }
try FileManager.default.createDirectory(atPath: arguments[2], withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale, unit = CGFloat(pixels) / 1024
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        NSBezierPath(roundedRect: tile, xRadius: 185.4 * unit, yRadius: 185.4 * unit).addClip()
        // The art's own corner pixels are partly transparent; drawing it again makes them solid.
        for _ in 0..<12 { art.draw(in: tile) }
        context.flushGraphics()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: arguments[2] + "/" + name))
    }
}
