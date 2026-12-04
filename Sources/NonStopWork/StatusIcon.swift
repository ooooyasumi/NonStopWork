import AppKit

@MainActor
enum StatusIcon {
    static let on: NSImage = {
        let image = NSImage(systemSymbolName: "infinity", accessibilityDescription: nil)!
        image.isTemplate = true
        return image
    }()

    static let off: NSImage = {
        let infinity = on
        let size = NSSize(width: infinity.size.width, height: max(17, infinity.size.height))
        let image = NSImage(size: size, flipped: false) { rect in
            let origin = NSPoint(x: rect.midX - infinity.size.width / 2, y: rect.midY - infinity.size.height / 2)
            infinity.draw(in: NSRect(origin: origin, size: infinity.size))
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            let ends = [CGPoint(x: rect.midX - 5.7, y: rect.midY + 7),
                        CGPoint(x: rect.midX + 5.7, y: rect.midY - 7)]
            context.setLineCap(.round)
            // A small transparent gap keeps the slash legible in both menu bar appearances.
            context.setBlendMode(.clear)
            context.setLineWidth(3.6)
            context.strokeLineSegments(between: ends)
            context.setBlendMode(.normal)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.65)
            context.strokeLineSegments(between: ends)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
