import CoreGraphics
import Foundation

/// Find a downward shift from sampled scanlines. Repeated patterns and weak matches
/// are ambiguous, so keep the last good frame and ask for a smaller scroll.
struct CaptureStrip {
    enum Result { case appended, stationary, uncertain, limit }
    private(set) var image: CGImage?
    private var previous: [UInt8] = []
    private let columns = 48
    private var frameHeight = 0

    mutating func append(_ frame: CGImage) -> Result {
        let w = frame.width, h = frame.height
        guard h >= 48, w >= 48, h * w <= 16_000_000 else { return .limit }
        guard let context = CGContext(data: nil, width: columns, height: h, bitsPerComponent: 8, bytesPerRow: columns,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let buffer = context.data else { return .limit }
        context.interpolationQuality = .medium
        context.draw(frame, in: CGRect(x: 0, y: 0, width: columns, height: h))
        let next = Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: UInt8.self), count: h * columns))
        guard let image else {
            previous = next; self.image = frame; frameHeight = h
            return .appended
        }
        guard frameHeight == h, w == image.width else { return .uncertain }
        let margin = h / 12
        func difference(_ shift: Int) -> Int {
            let span = h - shift - 2 * margin
            var sum = 0
            for row in 0..<32 {
                let offset = (margin + row * span / 32) * columns
                for col in 2..<(columns-2) {
                    let i = offset + col
                    sum += abs(Int(previous[i + shift * columns]) - Int(next[i]))
                }
            }
            return sum
        }
        if difference(0) < 400 { return .stationary }
        let scores = (0...h*2/3).map(difference)
        guard let best = scores.min(), best < 4200, let shift = scores.firstIndex(of: best), shift > 1,
              !scores.indices.contains(where: { abs($0-shift) > 2 && scores[$0] <= best + 200 }) else { return .uncertain }
        let height = image.height + shift
        guard height <= 32_000, height * w <= 32_000_000,
              let output = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .limit }
        output.draw(image, in: CGRect(x: 0, y: shift, width: w, height: image.height))
        // Repaint the lower half of the overlap to remove a sticky footer.
        output.clip(to: CGRect(x: 0, y: 0, width: w, height: (h + shift) / 2))
        output.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let result = output.makeImage() else { return .limit }
        self.image = result; previous = next
        return .appended
    }
}
