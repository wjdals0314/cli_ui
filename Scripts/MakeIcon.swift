import AppKit
import ImageIO

// Draw at each target pixel density so the small Finder sizes stay legible.
func drawIcon(pixels: Int) throws -> Data {
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let graphics = NSGraphicsContext(bitmapImageRep: image) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    let scale = CGFloat(pixels) / 1024
    graphics.cgContext.scaleBy(x: scale, y: scale)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 184, yRadius: 184)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.33)
    shadow.shadowBlurRadius = 28 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -18 * scale)
    shadow.set()
    NSColor.black.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    let top = NSColor(srgbRed: 0.245, green: 0.252, blue: 0.285, alpha: 1)
    let base = NSColor(srgbRed: 0.067, green: 0.074, blue: 0.088, alpha: 1)
    NSGradient(starting: top, ending: base)?.draw(in: tile, angle: -75)
    NSColor.white.withAlphaComponent(0.12).setStroke()
    tile.lineWidth = 4
    tile.stroke()

    let prompt = NSBezierPath()
    prompt.move(to: NSPoint(x: 289, y: 665))
    prompt.line(to: NSPoint(x: 466, y: 512))
    prompt.line(to: NSPoint(x: 289, y: 359))
    prompt.lineCapStyle = .round
    prompt.lineJoinStyle = .round
    prompt.lineWidth = pixels <= 32 ? 104 : 88
    NSColor(srgbRed: 1, green: 0.64, blue: 0.405, alpha: 1).setStroke()
    prompt.stroke()
    let cursor = NSBezierPath()
    cursor.move(to: NSPoint(x: 558, y: 359))
    cursor.line(to: NSPoint(x: 738, y: 359))
    cursor.lineCapStyle = .round
    cursor.lineWidth = prompt.lineWidth
    NSColor(srgbRed: 1, green: 0.795, blue: 0.59, alpha: 1).setStroke()
    cursor.stroke()
    guard let png = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return png
}


// ICNS stores PNGs with four-byte representation codes and big-endian chunk lengths.
func chunk(_ type: String, payload: Data) -> Data {
    var chunk = Data(type.utf8)
    var size = UInt32(payload.count + 8).bigEndian
    withUnsafeBytes(of: &size) { chunk.append(contentsOf: $0) }
    chunk.append(payload)
    return chunk
}

guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileWriteInvalidFileName) }
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let variants = [(16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"),
                (256, "ic08", "ic14"), (512, "ic09", "ic10")]
var images = Data()
for (size, standard, retina) in variants {
    images.append(chunk(standard, payload: try drawIcon(pixels: size)))
    images.append(chunk(retina, payload: try drawIcon(pixels: size * 2)))
}
let icon = chunk("icns", payload: images)
guard let source = CGImageSourceCreateWithData(icon as CFData, nil),
      CGImageSourceGetCount(source) >= variants.count,
      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw CocoaError(.fileReadCorruptFile) }
try icon.write(to: destination)
