import AppKit
import CoreImage
@preconcurrency import ScreenCaptureKit

/// Only retain the newest complete frame. Make an independent copy before the
/// stream recycles its IOSurface. SCStream delivers samples on the serial queue.
final class CaptureFeed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let output = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "org.pimtap.capture.frames", qos: .userInitiated)
    var frames: AsyncStream<CGImage> { output.stream }
    @MainActor private var stream: SCStream?

    @MainActor func start(filter: SCContentFilter, area: CGRect, scale: CGFloat, fps: Int) async throws {
        let config = SCStreamConfiguration()
        config.sourceRect = area
        config.width = max(2, Int((area.width * scale).rounded()))
        config.height = max(2, Int((area.height * scale).rounded()))
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
        if Task.isCancelled || self.stream == nil { try? await stream.stopCapture() }
    }
    @MainActor func stop() {
        output.continuation.finish()
        if let stream { stream.stopCapture(completionHandler: nil) }
        stream = nil
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { output.continuation.finish() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let pixel = sample.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let image = CIImage(cvPixelBuffer: pixel)
        if let frame = context.createCGImage(image, from: image.extent, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, deferred: false) {
            output.continuation.yield(frame)
        }
    }
}

actor CaptureStitcher {
    private var strip = CaptureStrip()
    func add(_ frame: CGImage) -> (CaptureStrip.Result, CGImage?) {
        let result = strip.append(frame)
        return (result, strip.image)
    }
}

/// Sample on a fixed timeline even when ScreenCaptureKit sends no updates on
/// static content. Reuse identical frames and bound the worst case bitmap size.
struct CaptureTimeline {
    let fps: Int
    private(set) var frames: [CGImage] = []
    private(set) var elapsed: TimeInterval = 0
    var full: Bool { frames.count >= 15 * fps }
    mutating func advance(by time: TimeInterval, image: CGImage) {
        elapsed = min(15, elapsed + max(0, time))
        let count = min(fps * 15, Int(elapsed * Double(fps)) + 1)
        while frames.count < count { frames.append(image) }
    }
    func scale(for size: CGSize, backing: CGFloat) -> CGFloat {
        min(backing, sqrt(48_000_000 / (15 * Double(fps) * size.width * size.height)))
    }
}
