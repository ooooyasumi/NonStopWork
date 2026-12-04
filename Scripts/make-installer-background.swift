import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Coordinates are Finder points, measured from the top left of the content area.
let width = 680, height = 440
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func color(_ rgb: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func headline(_ string: String, in ctx: CGContext, baseline: CGFloat) {
    let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, 31, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(0xf7f5f1)
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    ctx.saveGState()
    ctx.translateBy(x: 38, y: baseline)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textMatrix = .identity
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
for scale in 1...2 {
    guard let ctx = CGContext(data: nil, width: width * scale, height: height * scale,
                              bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    ctx.translateBy(x: 0, y: CGFloat(height * scale))
    ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    ctx.setFillColor(color(0xf4f1eb))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // Finder supplies the two live icons and their localized labels.
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 304, y: 110))
    arrow.addLine(to: CGPoint(x: 375, y: 110))
    arrow.move(to: CGPoint(x: 363, y: 99))
    arrow.addLine(to: CGPoint(x: 375, y: 110))
    arrow.addLine(to: CGPoint(x: 363, y: 121))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(2.7)
    ctx.setStrokeColor(color(0x79748c))
    ctx.addPath(arrow)
    ctx.strokePath()

    ctx.setFillColor(color(0x29282d))
    ctx.fill(CGRect(x: 0, y: 232, width: width, height: height - 232))
    headline("合上 Mac，", in: ctx, baseline: 308)
    headline("后台任务照常运行。", in: ctx, baseline: 351)

    let name = scale == 1 ? "Installer.png" : "Installer@2x.png"
    guard let image = ctx.makeImage(),
          let file = CGImageDestinationCreateWithURL(output.appendingPathComponent(name) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let properties = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary
    CGImageDestinationAddImage(file, image, properties)
    guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
}
