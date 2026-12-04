import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The Dock icon and the website mark share this 128-point drawing.
func drawMark(in context: CGContext, size: Int) {
    let scale = CGFloat(size) / 128
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)

    let tile = CGColor(srgbRed: 0.718, green: 0.710, blue: 0.973, alpha: 1)
    let ink = CGColor(srgbRed: 0.110, green: 0.114, blue: 0.196, alpha: 1)
    let bounds = CGRect(x: 9, y: 9, width: 110, height: 110)
    context.setFillColor(tile)
    context.addPath(CGPath(roundedRect: bounds, cornerWidth: 25, cornerHeight: 25, transform: nil))
    context.fillPath()

    context.setFillColor(ink)
    context.setStrokeColor(ink)
    context.setLineWidth(size <= 32 ? 6.5 : 5.8)
    context.setLineCap(.round)
    // Concentric arcs and a solid dot stay readable when scaled to menu-sized artwork.
    for radius: CGFloat in [34, 21] {
        context.addArc(center: CGPoint(x: 64, y: 67), radius: radius,
                       startAngle: .pi * 1.24, endAngle: .pi * 1.76, clockwise: false)
        context.strokePath()
    }
    context.fillEllipse(in: CGRect(x: 60.4, y: 55.8, width: 7.2, height: 7.2))

    // The foreshortened lid and the finger recess distinguish a closed notebook.
    let lid = CGMutablePath()
    lid.move(to: CGPoint(x: 40, y: 69))
    lid.addLine(to: CGPoint(x: 88, y: 69))
    lid.addQuadCurve(to: CGPoint(x: 92.5, y: 71), control: CGPoint(x: 91, y: 69))
    lid.addLine(to: CGPoint(x: 103, y: 81.5))
    lid.addQuadCurve(to: CGPoint(x: 101.5, y: 84.5), control: CGPoint(x: 105.5, y: 84.5))
    lid.addLine(to: CGPoint(x: 26.5, y: 84.5))
    lid.addQuadCurve(to: CGPoint(x: 25, y: 81.5), control: CGPoint(x: 22.5, y: 84.5))
    lid.addLine(to: CGPoint(x: 35.5, y: 71))
    lid.addQuadCurve(to: CGPoint(x: 40, y: 69), control: CGPoint(x: 37, y: 69))
    lid.closeSubpath()
    context.addPath(lid)
    context.fillPath()

    let front = CGMutablePath()
    let seam: CGFloat = size <= 32 ? 89.5 : 88
    front.move(to: CGPoint(x: 24, y: seam))
    front.addLine(to: CGPoint(x: 54, y: seam))
    front.addQuadCurve(to: CGPoint(x: 58, y: seam + 2.3), control: CGPoint(x: 55.5, y: seam + 2.3))
    front.addLine(to: CGPoint(x: 70, y: seam + 2.3))
    front.addQuadCurve(to: CGPoint(x: 74, y: seam), control: CGPoint(x: 72.5, y: seam + 2.3))
    front.addLine(to: CGPoint(x: 104, y: seam))
    front.addQuadCurve(to: CGPoint(x: 96.5, y: 96), control: CGPoint(x: 103.5, y: 96))
    front.addLine(to: CGPoint(x: 31.5, y: 96))
    front.addQuadCurve(to: CGPoint(x: 24, y: seam), control: CGPoint(x: 24.5, y: 96))
    front.closeSubpath()
    context.addPath(front)
    context.fillPath()
}

func exportPNG(size: Int, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    drawMark(in: context, size: size)
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2, let size = Int(args[1]), (1...4096).contains(size) {
    try exportPNG(size: size, to: URL(fileURLWithPath: args[0]))
} else if args.count == 1 {
    let directory = URL(fileURLWithPath: args[0], isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in 1...2 {
            let suffix = scale == 2 ? "@2x" : ""
            let filename = "icon_\(points)x\(points)\(suffix).png"
            try exportPNG(size: points * scale, to: directory.appendingPathComponent(filename))
        }
    }
} else {
    FileHandle.standardError.write(Data("Usage: make-icon.swift ICONSET | PNG SIZE\n".utf8))
    exit(2)
}
