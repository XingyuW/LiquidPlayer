import AVFoundation
import UIKit
import VLCKit

/// What a library card shows besides the file name: a frame and the length.
struct VideoMetadata {
    var thumbnail: UIImage?
    var duration: Double

    static let empty = VideoMetadata(thumbnail: nil, duration: 0)
}

/// Reads card metadata the same way the player chooses its engine:
/// AVFoundation for the containers it handles natively (falling back to
/// VLCKit when it returns nothing), VLCKit for everything else.
enum VideoMetadataLoader {
    /// Longest side of a thumbnail, in pixels.
    static let thumbnailSize: CGFloat = 800

    @MainActor
    static func load(_ url: URL) async -> VideoMetadata {
        if PlaybackRouting.prefersNativeEngine(for: url) {
            let native = await avFoundation(url)
            if native.thumbnail != nil || native.duration > 0 { return native }
        }
        return await vlc(url)
    }

    /// The frame shown on the card: 3 s in, or 10% in for shorter videos.
    static func thumbnailTime(forDuration duration: Double) -> Double {
        min(3, max(duration, 0) * 0.1)
    }

    static func avFoundation(_ url: URL) async -> VideoMetadata {
        let asset = AVURLAsset(url: url)
        var seconds: Double = 0
        if let time = try? await asset.load(.duration), time.seconds.isFinite {
            seconds = time.seconds
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailSize, height: thumbnailSize)
        let frameTime = CMTime(seconds: thumbnailTime(forDuration: seconds), preferredTimescale: 600)
        var image: UIImage?
        if let result = try? await generator.image(at: frameTime) {
            image = UIImage(cgImage: result.image)
        }
        return VideoMetadata(thumbnail: image, duration: seconds)
    }

    /// At most two files are thumbnailed by libVLC at a time; each one opens
    /// the file and runs a decoder. Cards and a video's page share it.
    static let vlcLimiter = AsyncLimiter(limit: 2)

    @MainActor
    static func vlc(_ url: URL, parseTimeout: Duration = .seconds(3), thumbnailTimeout: Duration = .seconds(10)) async -> VideoMetadata {
        await vlcLimiter.acquire()
        defer { Task { await vlcLimiter.release() } }

        guard let media = VLCMedia(url: url) else { return .empty }
        let status = await VLCParseRequest.parse(media, timeout: parseTimeout)
        let video = media.tracksInformation.first { $0.type == .video }?.video
        // A timed-out parse can still have found the tracks (see VLCKitEngine).
        guard status == .done || status == .timeout, let video else {
            return VideoMetadata(thumbnail: nil, duration: seconds(media.length))
        }

        let duration = seconds(media.length)
        let image = await VLCThumbnailRequest.thumbnail(
            of: media,
            at: thumbnailTime(forDuration: duration),
            width: thumbnailSize,
            height: thumbnailHeight(
                width: thumbnailSize,
                pixelWidth: Double(video.width),
                pixelHeight: Double(video.height),
                sampleAspect: video.sourceAspectRatioDenominator > 0
                    ? Double(video.sourceAspectRatio) / Double(video.sourceAspectRatioDenominator)
                    : 1
            ),
            timeout: thumbnailTimeout
        )
        return VideoMetadata(thumbnail: image.map { UIImage(cgImage: $0) }, duration: duration)
    }

    /// Height that keeps the video's displayed shape at `width`: its pixel
    /// size corrected by the sample (pixel) aspect ratio, as DVDs and some
    /// MPEG-2 and MPEG-4 files use non-square pixels. 16:9 when unknown.
    static func thumbnailHeight(width: CGFloat, pixelWidth: Double, pixelHeight: Double, sampleAspect: Double) -> CGFloat {
        let sar = sampleAspect > 0 && sampleAspect.isFinite ? sampleAspect : 1
        guard pixelWidth > 0, pixelHeight > 0 else { return (width * 9 / 16).rounded() }
        let displayAspect = pixelWidth * sar / pixelHeight
        return (width / displayAspect).rounded()
    }

    private static func seconds(_ time: VLCTime) -> Double {
        guard let ms = time.value?.doubleValue, ms > 0 else { return 0 }
        return ms / 1000
    }
}

/// Lets at most `limit` tasks past `acquire()` at once; the rest wait in order.
actor AsyncLimiter {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()   // hand the slot straight on
        }
    }
}
