import AppKit

// Use the published icon at larger sizes and the menu silhouette at 16 and 32 px.
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources", isDirectory: true)
guard let mark = NSImage(contentsOf: resources.appendingPathComponent("PimTapMark.svg")), mark.isValid,
      let source = CGImageSourceCreateWithURL(resources.deletingLastPathComponent().appendingPathComponent("docs/PimTap.png") as CFURL, nil),
      let icon = CGImageSourceCreateImageAtIndex(source, 0, nil),
      icon.width == 1024, icon.height == 1024 else { throw CocoaError(.fileReadCorruptFile) }
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func canvas(_ width: Int) -> CGContext {
    CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// Continuous corners with a short, nearly flat shoulder on each side.
func tilePath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 100))
    for quarter in 0..<4 {
        let transform = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(quarter) * .pi / 2).translatedBy(x: -512, y: -512)
        path.addLine(to: CGPoint(x: 644, y: 100), transform: transform)
        path.addCurve(to: CGPoint(x: 863, y: 161), control1: CGPoint(x: 757, y: 100),
                      control2: CGPoint(x: 813, y: 111), transform: transform)
        path.addCurve(to: CGPoint(x: 924, y: 380), control1: CGPoint(x: 913, y: 211),
                      control2: CGPoint(x: 924, y: 267), transform: transform)
    }
    path.closeSubpath()
    return path
}

func render(_ width: Int) -> Data {
    if width > 32 {
        let target = canvas(width)
        target.interpolationQuality = .high
        target.draw(icon, in: CGRect(x: 0, y: 0, width: width, height: width))
        return NSBitmapImageRep(cgImage: target.makeImage()!).representation(using: .png, properties: [:])!
    }
    let pixels = 256
    let context = canvas(pixels)
    let scale = CGFloat(pixels) / 1024
    // At icon-list sizes leave a one- or two-pixel gutter around the blue tile.
    let zoom: CGFloat = 896 / 824
    context.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
    context.scaleBy(x: scale * zoom, y: scale * zoom)
    context.translateBy(x: -512, y: -512)
    let tile = tilePath()
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 27 * scale,
                      color: CGColor(gray: 0, alpha: 0.24))
    context.addPath(tile)
    context.setFillColor(red: 0.12, green: 0.3, blue: 0.9, alpha: 1)
    context.fillPath()
    context.restoreGState()
    context.addPath(tile)
    context.clip()
    let blue = CGGradient(colorSpace: space, colorComponents: [
        0.13, 0.22, 0.83, 1,   0.04, 0.43, 0.99, 1,   0.22, 0.78, 1, 1,
    ], locations: [0, 0.49, 1], count: 3)!
    context.drawLinearGradient(blue, start: CGPoint(x: 370, y: 79), end: CGPoint(x: 645, y: 949),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let light = CGGradient(colorSpace: space, colorComponents: [1, 1, 1, 0.21, 1, 1, 1, 0], locations: nil, count: 2)!
    let highlight = CGPoint(x: 206, y: 935)
    context.drawRadialGradient(light, startCenter: highlight, startRadius: 0, endCenter: highlight,
                               endRadius: 680, options: [])
    context.addPath(tile)
    context.setLineWidth(12)
    context.setStrokeColor(gray: 1, alpha: 0.27)
    context.strokePath()

    context.interpolationQuality = .high
    context.setShadow(offset: CGSize(width: 0, height: -20 * scale), blur: 32 * scale,
                      color: CGColor(red: 0.04, green: 0.09, blue: 0.47, alpha: 0.40))
    let extent: CGFloat = width == 16 ? 752 : 716
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    mark.draw(in: CGRect(x: 512 - extent / 2, y: 512 - extent / 2, width: extent, height: extent))
    NSGraphicsContext.restoreGraphicsState()
    let reduced = canvas(width)
    reduced.interpolationQuality = .high
    reduced.draw(context.makeImage()!, in: CGRect(x: 0, y: 0, width: width, height: width))
    return NSBitmapImageRep(cgImage: reduced.makeImage()!).representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let target = destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try render(size * scale).write(to: target)
    }
}
