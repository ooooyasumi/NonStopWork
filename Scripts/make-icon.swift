import AppKit

// Render the same continuous stroke at each Dock and Finder icon scale.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let ctx = graphics.cgContext
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = CGPath(roundedRect: CGRect(x: 94, y: 94, width: 836, height: 836),
                          cornerWidth: 190, cornerHeight: 190, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 20,
                      color: NSColor.black.withAlphaComponent(0.18).cgColor)
        ctx.setFillColor(NSColor(srgbRed: 0.055, green: 0.31, blue: 0.30, alpha: 1).cgColor)
        ctx.addPath(tile)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        let line = CGMutablePath()
        line.move(to: CGPoint(x: 512, y: 512))
        line.addCurve(to: CGPoint(x: 336, y: 625), control1: CGPoint(x: 450, y: 593), control2: CGPoint(x: 411, y: 625))
        line.addCurve(to: CGPoint(x: 336, y: 399), control1: CGPoint(x: 197, y: 625), control2: CGPoint(x: 197, y: 399))
        line.addCurve(to: CGPoint(x: 512, y: 512), control1: CGPoint(x: 411, y: 399), control2: CGPoint(x: 450, y: 431))
        line.addCurve(to: CGPoint(x: 688, y: 625), control1: CGPoint(x: 574, y: 593), control2: CGPoint(x: 613, y: 625))
        line.addCurve(to: CGPoint(x: 688, y: 399), control1: CGPoint(x: 827, y: 625), control2: CGPoint(x: 827, y: 399))
        line.addCurve(to: CGPoint(x: 512, y: 512), control1: CGPoint(x: 613, y: 399), control2: CGPoint(x: 574, y: 431))
        line.closeSubpath()
        ctx.setStrokeColor(NSColor(srgbRed: 0.90, green: 0.99, blue: 0.91, alpha: 1).cgColor)
        ctx.setLineWidth(77)
        ctx.setLineJoin(.round)
        ctx.addPath(line)
        ctx.strokePath()
        graphics.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let url = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}
