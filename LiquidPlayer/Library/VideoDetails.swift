import AVFoundation
import UIKit
import VLCKit

/// What a video's page shows about it.
struct VideoDetails {
    /// The video's very first frame.
    var firstFrame: UIImage?
    var duration: Double = 0
    /// The video codec's name ("H.264", "HEVC"), nil when unknown.
    var videoCodec: String?
    /// Stored size in pixels, 0 when unknown.
    var width = 0
    var height = 0

    /// "1920 × 1080", nil when unknown.
    var resolution: String? {
        width > 0 && height > 0 ? "\(width) × \(height)" : nil
    }

    /// The Video line: codec and resolution, as far as they are known.
    var videoDescription: String? {
        let parts = [videoCodec, resolution].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The share of the video already played, as a whole percentage from 1
    /// to 99, for a saved position; nil when there is none or the length is
    /// unknown. (A video watched to its last seconds has no saved position.)
    static func playedPercent(resumeTime: Double, duration: Double) -> Int? {
        guard resumeTime > 0, duration > 0, resumeTime.isFinite, duration.isFinite else { return nil }
        let percent = Int((resumeTime / duration * 100).rounded(.down))
        return min(max(percent, 1), 99)
    }
}

/// Names for a video's container and codec.
enum VideoFormat {
    /// The container, from the file extension: "MPEG-4 (MP4)", "Matroska (MKV)".
    static func container(of url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return "Unknown" }
        let names = [
            "mp4": "MPEG-4", "m4v": "MPEG-4", "mov": "QuickTime", "qt": "QuickTime",
            "mkv": "Matroska", "webm": "WebM", "avi": "AVI", "wmv": "Windows Media", "asf": "Windows Media",
            "ts": "MPEG Transport Stream", "m2ts": "MPEG Transport Stream", "mts": "MPEG Transport Stream",
            "mpg": "MPEG Program Stream", "mpeg": "MPEG Program Stream", "vob": "DVD Video",
            "flv": "Flash Video", "3gp": "3GPP", "3g2": "3GPP2", "ogv": "Ogg", "ogg": "Ogg",
        ]
        let short = ext.uppercased()
        return names[ext].map { "\($0) (\(short))" } ?? short
    }

    /// How a codec's four characters are packed into 32 bits. AVFoundation
    /// stores the first character in the highest byte; libVLC in the lowest.
    enum ByteOrder { case bigEndian, littleEndian }

    /// The four characters of `code`, without padding spaces or nulls.
    static func fourCC(_ code: UInt32, _ order: ByteOrder) -> String {
        let shifts: [UInt32] = order == .bigEndian ? [24, 16, 8, 0] : [0, 8, 16, 24]
        let bytes = shifts.map { UInt8((code >> $0) & 0xFF) }
        let text = String(decoding: bytes.filter { $0 >= 0x20 && $0 < 0x7F }, as: UTF8.self)
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// The common name for a video codec's four characters, or nil when it
    /// is not one of the known ones. Lookup ignores case.
    static func codecName(fourCC: String) -> String? {
        switch fourCC.lowercased() {
        case "avc1", "avc3", "h264", "x264": "H.264"
        case "hvc1", "hev1", "hevc", "h265", "x265": "HEVC"
        case "dvh1", "dvhe", "dva1", "dvav": "Dolby Vision"
        case "av01": "AV1"
        case "vp09", "vp90": "VP9"
        case "vp08", "vp80": "VP8"
        case "mp4v", "xvid", "divx", "dx50", "fmp4": "MPEG-4 Part 2"
        case "mpgv", "mp2v", "mpg2": "MPEG-2"
        case "mpg1", "mp1v": "MPEG-1"
        case "h263", "s263": "H.263"
        case "mjpg", "jpeg", "mjpa", "avdj": "Motion JPEG"
        case "apcn", "apch", "apcs", "apco", "ap4h", "ap4x": "ProRes"
        case "wvc1", "vc-1": "VC-1"
        case "wmv3": "Windows Media Video 9"
        case "wmv2": "Windows Media Video 8"
        case "wmv1": "Windows Media Video 7"
        case "theo": "Theora"
        default: nil
        }
    }
}

/// Reads a video's details the way its card and the player choose an
/// engine: AVFoundation for the containers it handles (falling back to
/// VLCKit when it finds nothing), VLCKit for everything else.
enum VideoDetailsLoader {
    /// Longest side of the first frame, in pixels: sharp across the page.
    static let frameSize: CGFloat = 1600

    @MainActor
    static func load(_ url: URL) async -> VideoDetails {
        if PlaybackRouting.prefersNativeEngine(for: url) {
            let native = await avFoundation(url)
            if native.firstFrame != nil || native.duration > 0 { return native }
        }
        return await vlc(url)
    }

    static func avFoundation(_ url: URL) async -> VideoDetails {
        let asset = AVURLAsset(url: url)
        var details = VideoDetails()
        if let time = try? await asset.load(.duration), time.seconds.isFinite {
            details.duration = time.seconds
        }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, transform, formats) = try? await track.load(.naturalSize, .preferredTransform, .formatDescriptions) {
            // As displayed: a portrait phone video is stored on its side.
            let shown = CGRect(origin: .zero, size: size).applying(transform)
            details.width = Int(abs(shown.width).rounded())
            details.height = Int(abs(shown.height).rounded())
            if let format = formats.first {
                let code = VideoFormat.fourCC(CMFormatDescriptionGetMediaSubType(format), .bigEndian)
                details.videoCodec = VideoFormat.codecName(fourCC: code) ?? code.nilIfEmpty
            }
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: frameSize, height: frameSize)
        // Exactly the first frame, not the nearest key frame.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let result = try? await generator.image(at: .zero) {
            details.firstFrame = UIImage(cgImage: result.image)
        }
        return details
    }

    @MainActor
    static func vlc(_ url: URL, parseTimeout: Duration = .seconds(3), frameTimeout: Duration = .seconds(10)) async -> VideoDetails {
        await VideoMetadataLoader.vlcLimiter.acquire()
        defer { Task { await VideoMetadataLoader.vlcLimiter.release() } }

        guard let media = VLCMedia(url: url) else { return VideoDetails() }
        let status = await VLCParseRequest.parse(media, timeout: parseTimeout)
        var details = VideoDetails()
        if let ms = media.length.value?.doubleValue, ms > 0 { details.duration = ms / 1000 }
        // A timed-out parse can still have found the tracks (see VLCKitEngine).
        guard status == .done || status == .timeout,
              let track = media.tracksInformation.first(where: { $0.type == .video }),
              let video = track.video else { return details }

        details.width = Int(video.width)
        details.height = Int(video.height)
        let code = VideoFormat.fourCC(track.codec, .littleEndian)
        details.videoCodec = VideoFormat.codecName(fourCC: code) ?? track.codecName().nilIfEmpty ?? code.nilIfEmpty

        let image = await VLCThumbnailRequest.thumbnail(
            of: media,
            at: 0,
            width: frameSize,
            height: VideoMetadataLoader.thumbnailHeight(
                width: frameSize,
                pixelWidth: Double(video.width),
                pixelHeight: Double(video.height),
                sampleAspect: video.sourceAspectRatioDenominator > 0
                    ? Double(video.sourceAspectRatio) / Double(video.sourceAspectRatioDenominator)
                    : 1
            ),
            timeout: frameTimeout
        )
        details.firstFrame = image.map { UIImage(cgImage: $0) }
        return details
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
