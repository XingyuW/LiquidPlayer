import AVFoundation
import CoreGraphics

/// Subtitle pictures to draw into the video's own frames, by time. Picture
/// in Picture shows only the video layer, not the subtitles the player draws
/// over it, so while it shows, `SubtitleCompositor` draws these into each
/// frame instead. The main actor fills it a little ahead of the playhead;
/// the compositor reads it on AVFoundation's own queue.
final class SubtitleBurnIn: @unchecked Sendable {
    struct Segment {
        /// Video time in seconds, `start` included and `end` not.
        let start: Double
        let end: Double
        /// The subtitles, and where they go in the frame, in pixels from
        /// the top left.
        let image: CGImage
        let rect: CGRect
    }

    private let lock = NSLock()
    private var segments: [Segment] = []

    func set(_ segments: [Segment]) {
        lock.withLock { self.segments = segments }
    }

    func segment(at time: Double) -> Segment? {
        lock.withLock { segments.first { $0.start <= time && time < $0.end } }
    }
}

/// The one instruction of a burn-in video composition: the whole video,
/// from one track, with the subtitles in `burnIn`.
final class SubtitleCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let trackID: CMPersistentTrackID
    let burnIn: SubtitleBurnIn

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, burnIn: SubtitleBurnIn) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.burnIn = burnIn
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
    }
}

/// Draws subtitles into video frames on the CPU. An app in Picture in
/// Picture is usually in the background, where it may not use the GPU, so
/// this copies the frame and draws the subtitle picture over it with Core
/// Graphics; a frame with no subtitles goes through untouched.
final class SubtitleCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private static let bgra: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
    ]
    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.bgra }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.bgra }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) { print("PROBECOMP context \(newRenderContext.size)") }
    func cancelAllPendingVideoCompositionRequests() { print("PROBECOMP cancel") }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        print("PROBECOMP instruction \(type(of: request.videoCompositionInstruction)) ids \(request.sourceTrackIDs) time \(request.compositionTime.seconds) frame \(String(describing: (request.videoCompositionInstruction as? SubtitleCompositionInstruction).flatMap { request.sourceFrame(byTrackID: $0.trackID) }))")
        guard let instruction = request.videoCompositionInstruction as? SubtitleCompositionInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID) else {
            request.finish(with: CocoaError(.featureUnsupported))
            return
        }
        guard let segment = instruction.burnIn.segment(at: request.compositionTime.seconds),
              let output = request.renderContext.newPixelBuffer(),
              Self.draw(segment, over: source, into: output) else {
            request.finish(withComposedVideoFrame: source)
            return
        }
        request.finish(withComposedVideoFrame: output)
    }

    /// Copies `source` into `output` and draws the segment's picture on it.
    static func draw(_ segment: SubtitleBurnIn.Segment, over source: CVPixelBuffer, into output: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(output) else { return false }
        let width = CVPixelBufferGetWidth(output), height = CVPixelBufferGetHeight(output)
        let fromRow = CVPixelBufferGetBytesPerRow(source), toRow = CVPixelBufferGetBytesPerRow(output)
        let rows = min(height, CVPixelBufferGetHeight(source))
        let rowBytes = min(fromRow, toRow, min(width, CVPixelBufferGetWidth(source)) * 4)
        if fromRow == toRow {
            memcpy(to, from, toRow * rows)
        } else {
            for row in 0..<rows {
                memcpy(to + row * toRow, from + row * fromRow, rowBytes)
            }
        }
        guard let context = CGContext(
            data: to, width: width, height: height, bitsPerComponent: 8, bytesPerRow: toRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return false }
        // Core Graphics counts from the bottom.
        let rect = segment.rect
        context.draw(segment.image, in: CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY,
                                               width: rect.width, height: rect.height))
        return true
    }
}
