import CoreGraphics
import Foundation
import VLCKit

/// Bridges `VLCMediaParser`'s delegate callback to async/await. The callback
/// may arrive on any thread; the continuation is resumed exactly once.
final class VLCParseRequest: NSObject, VLCMediaParserDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<VLCMediaParsedStatus, Never>?
    private var retainUntilFinished: VLCParseRequest?
    private let parser: VLCMediaParser

    private init(timeout: Duration) {
        parser = VLCMediaParser(library: VLCLibrary.shared(), timeout: Self.libVLCTimeout(timeout))
    }

    /// Reads the media's tracks and length, giving up after `timeout`.
    static func parse(_ media: VLCMedia, timeout: Duration) async -> VLCMediaParsedStatus {
        let request = VLCParseRequest(timeout: timeout)
        return await withCheckedContinuation { continuation in
            request.lock.withLock {
                request.continuation = continuation
                // The parser holds its delegate weakly, so the request keeps
                // itself alive until `finish` runs.
                request.retainUntilFinished = request
            }
            request.parser.delegate = request
            if request.parser.queue(media, options: [.parse]) != 0 {
                request.finish(.failed)
            }
        }
    }

    /// The parser's time-out argument for `timeout`. VLCKit 4.0.0-a27
    /// documents it in milliseconds, but libVLC applies it in microseconds:
    /// 81 parses with "time-outs" of 500 to 50,000 took 0.23 s in all, and
    /// those of 500 to 3,000 still timed out. Check this again when VLCKit
    /// is upgraded. (0 would mean no time-out, so the result is at least 1.)
    static func libVLCTimeout(_ timeout: Duration) -> Int32 {
        let (seconds, attoseconds) = timeout.components
        let microseconds = Double(seconds) * 1_000_000 + Double(attoseconds) / 1_000_000_000_000
        return Int32(min(max(microseconds.rounded(), 1), Double(Int32.max)))
    }

    func mediaFinishedParsing(_ media: VLCMedia, with status: VLCMediaParsedStatus) {
        finish(status)
    }

    private func finish(_ status: VLCMediaParsedStatus) {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(returning: status)
        lock.withLock { retainUntilFinished = nil }
    }
}

/// Bridges `VLCMediaThumbnailer` to async/await. Finishes with the image, or
/// with nil when libVLC times out or `timeout` passes first (libVLC's own
/// time-out depends on the file and may be long).
final class VLCThumbnailRequest: NSObject, VLCMediaThumbnailerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CGImage?, Never>?
    private var retainUntilFinished: VLCThumbnailRequest?
    private var thumbnailer: VLCMediaThumbnailer?

    /// A frame from `media` at `seconds`, `width` x `height` pixels. (libVLC
    /// does not keep the aspect ratio by itself: a zero height means its
    /// default of 240.)
    @MainActor
    static func thumbnail(of media: VLCMedia, at seconds: Double, width: CGFloat, height: CGFloat,
                          timeout: Duration) async -> CGImage? {
        let request = VLCThumbnailRequest()
        return await withCheckedContinuation { continuation in
            let thumbnailer = VLCMediaThumbnailer(media: media, andDelegate: request)
            thumbnailer.thumbnailWidth = width
            thumbnailer.thumbnailHeight = height
            thumbnailer.snapshotTime = VLCTime(int: Int32(max(seconds, 0) * 1000))
            request.lock.withLock {
                request.continuation = continuation
                request.thumbnailer = thumbnailer
                request.retainUntilFinished = request
            }
            thumbnailer.fetchThumbnail()
            Task {
                try? await Task.sleep(for: timeout)
                request.finish(nil, cancel: true)
            }
        }
    }

    func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
        finish(nil, cancel: false)
    }

    func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        finish(thumbnail, cancel: false)
    }

    private func finish(_ image: CGImage?, cancel: Bool) {
        let (continuation, thumbnailer) = lock.withLock {
            defer {
                self.continuation = nil
                self.thumbnailer = nil
            }
            return (self.continuation, self.thumbnailer)
        }
        guard let continuation else { return }       // already finished
        if cancel { thumbnailer?.cancel() }
        continuation.resume(returning: image)
        lock.withLock { retainUntilFinished = nil }
    }
}
