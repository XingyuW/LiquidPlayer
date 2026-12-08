import Foundation
import Testing
import UIKit
@testable import LiquidPlayer

@Suite("Video page details")
struct VideoDetailsRulesTests {
    @Test("Played percentage is whole, 1 to 99, and needs a position and a length", arguments: [
        (30.0, 60.0, 50 as Int?),
        (59.9, 60.0, 99),           // never shows 100: it is still part way
        (0.2, 600.0, 1),            // never shows 0 for a started video
        (20.0, 30.0, 66),           // rounded down
        (0.0, 60.0, nil),           // not started
        (30.0, 0.0, nil),           // length unknown
        (.infinity, 60.0, nil),
    ])
    func playedPercent(resume: Double, duration: Double, expected: Int?) {
        #expect(VideoDetails.playedPercent(resumeTime: resume, duration: duration) == expected)
    }

    @Test("Container names come from the file extension", arguments: [
        ("a.mp4", "MPEG-4 (MP4)"), ("a.MOV", "QuickTime (MOV)"), ("a.mkv", "Matroska (MKV)"),
        ("a.webm", "WebM (WEBM)"), ("a.ts", "MPEG Transport Stream (TS)"), ("a.xyz", "XYZ"), ("a", "Unknown"),
    ])
    func container(name: String, expected: String) {
        #expect(VideoFormat.container(of: URL(filePath: "/tmp/\(name)")) == expected)
    }

    @Test func fourCCReadsBothByteOrders() {
        // AVFoundation: first character in the highest byte.
        #expect(VideoFormat.fourCC(0x6176_6331, .bigEndian) == "avc1")
        // libVLC's VLC_FOURCC('h','2','6','4'): first character in the lowest byte.
        #expect(VideoFormat.fourCC(0x3436_3268, .littleEndian) == "h264")
        // Padding is dropped: 'mp4v' and 'VP80' style codes with spaces or nulls.
        #expect(VideoFormat.fourCC(0x7631_2020, .bigEndian) == "v1")
        #expect(VideoFormat.fourCC(0, .bigEndian) == "")
    }

    @Test("Codec names", arguments: [
        ("avc1", "H.264"), ("h264", "H.264"), ("hvc1", "HEVC"), ("hevc", "HEVC"), ("dvh1", "Dolby Vision"),
        ("av01", "AV1"), ("VP90", "VP9"), ("mpgv", "MPEG-2"), ("apcn", "ProRes"), ("WVC1", "VC-1"),
    ])
    func codecName(code: String, expected: String) {
        #expect(VideoFormat.codecName(fourCC: code) == expected)
    }

    @Test func unknownCodecHasNoName() {
        #expect(VideoFormat.codecName(fourCC: "zzzz") == nil)
    }

    @Test func videoLineJoinsWhatIsKnown() {
        var details = VideoDetails()
        #expect(details.videoDescription == nil)
        details.videoCodec = "HEVC"
        #expect(details.videoDescription == "HEVC")
        details.width = 3840
        details.height = 2160
        #expect(details.videoDescription == "HEVC, 3840 × 2160")
    }
}

/// The loaders on a generated clip: 6 s, 320x180, H.264, alternating light
/// and dark every second and starting light, so the first frame is light.
@MainActor
@Suite("Video page loading", .serialized)
struct VideoDetailsLoaderTests {
    private func clip(named name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "VideoDetailsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let mp4 = dir.appending(path: "source.mp4")
        try DebugTestHooks.writeVideo(to: mp4, seconds: 6, type: .mp4, seed: 0)
        let url = dir.appending(path: name)
        if url != mp4 { try FileManager.default.copyItem(at: mp4, to: url) }
        return url
    }

    /// Brightness (0...1) of the pixel in the middle of `image`.
    private func centreBrightness(_ image: UIImage) -> Double {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            image.draw(in: CGRect(x: -image.size.width / 2 + 0.5, y: -image.size.height / 2 + 0.5,
                                  width: image.size.width, height: image.size.height))
        }
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(pixel.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(rgba[0]) + Double(rgba[1]) + Double(rgba[2])) / (3 * 255)
    }

    @Test func avFoundationReadsTheClip() async throws {
        let url = try clip(named: "source.mp4")
        let details = await VideoDetailsLoader.load(url)
        #expect(abs(details.duration - 6) < 0.2)
        #expect(details.videoCodec == "H.264")
        #expect(details.resolution == "320 × 180")
        let frame = try #require(details.firstFrame)
        #expect(centreBrightness(frame) > 0.7, "the first frame should be light")
    }

    @Test func vlcKitReadsTheClip() async throws {
        // Matroska-named: the page goes straight to libVLC, which reads the content.
        let url = try clip(named: "clip.mkv")
        #expect(!PlaybackRouting.prefersNativeEngine(for: url))
        let details = await VideoDetailsLoader.load(url)
        #expect(abs(details.duration - 6) < 0.5, "duration \(details.duration)")
        #expect(details.videoCodec == "H.264")
        #expect(details.resolution == "320 × 180")
        let frame = try #require(details.firstFrame)
        #expect(abs(frame.size.width / frame.size.height - 16.0 / 9.0) < 0.05, "size \(frame.size)")
        #expect(centreBrightness(frame) > 0.7, "the first frame should be light")
    }

    @Test func aFileThatIsNotVideoHasNoDetails() async throws {
        let url = try clip(named: "source.mp4").deletingLastPathComponent().appending(path: "Broken.mkv")
        try Data("This is not a video file.".utf8).write(to: url)
        let details = await VideoDetailsLoader.load(url)
        #expect(details.firstFrame == nil)
        #expect(details.duration == 0)
        #expect(details.videoDescription == nil)
    }
}
