import AppKit
import ImageIO
import UniformTypeIdentifiers

let source = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Brand/AppIcon.svg")

func artwork(compact: Bool) throws -> NSImage {
    let document = try XMLDocument(contentsOf: source, options: .nodeLoadExternalEntitiesNever)
    // The approved small-size drawing widens the indicator so it survives downsampling.
    if compact, let light = document.rootElement()?.elements(forName: "line").first(where: {
        $0.attribute(forName: "id")?.stringValue == "indicator"
    }) {
        light.attribute(forName: "x1")?.stringValue = "79.5"
        light.attribute(forName: "stroke-width")?.stringValue = "4.7"
    }
    guard let image = NSImage(data: document.xmlData) else { throw CocoaError(.fileReadCorruptFile) }
    image.cacheMode = .never
    return image
}

func exportPNG(_ artwork: NSImage, size: Int, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    artwork.draw(in: CGRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2, let size = Int(args[1]), (1...4096).contains(size) {
    try exportPNG(artwork(compact: size <= 32), size: size, to: URL(fileURLWithPath: args[0]))
} else if args.count == 1 {
    let directory = URL(fileURLWithPath: args[0], isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let regular = try artwork(compact: false)
    let compact = try artwork(compact: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in 1...2 {
            let suffix = scale == 2 ? "@2x" : ""
            let filename = "icon_\(points)x\(points)\(suffix).png"
            try exportPNG(points <= 32 ? compact : regular, size: points * scale,
                          to: directory.appendingPathComponent(filename))
        }
    }
} else {
    FileHandle.standardError.write(Data("Usage: make-icon.swift ICONSET | PNG SIZE\n".utf8))
    exit(2)
}
