import Foundation
import Testing
import UIKit
@testable import LiquidPlayer

/// Card metadata on clips generated during the test. The generated clips
/// alternate light and dark frames every second, starting light, so the
/// frame at 0.6 s of a 6 s clip (the card frame) must be light.
@MainActor
@Suite("Video metadata", .serialized)
struct VideoMetadataTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "VideoMetadataTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A 6 s, 320x180 H.264 MP4, copied to `name` (the extension decides
    /// which loader the library uses; libVLC reads the content regardless).
    private func clip(named name: String) throws -> URL {
        let dir = try folder()
        let mp4 = dir.appending(path: "source.mp4")
        try DebugTestHooks.writeVideo(to: mp4, seconds: 6, type: .mp4, seed: 0)
        let url = dir.appending(path: name)
        if url != mp4 { try FileManager.default.copyItem(at: mp4, to: url) }
        return url
    }

    /// Brightness (0...1) of the pixel in the middle of `image`.
    private func centreBrightness(_ image: UIImage) -> Double {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1),
                                               format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let pixel = renderer.image { _ in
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

    @Test("Card frame is 3 s in, or 10% in for short videos", arguments: [
        (0.0, 0.0), (6.0, 0.6), (30.0, 3.0), (3600.0, 3.0), (-1.0, 0.0),
    ])
    func thumbnailTime(duration: Double, expected: Double) {
        #expect(abs(VideoMetadataLoader.thumbnailTime(forDuration: duration) - expected) < 0.0001)
    }

    @Test("Thumbnail height keeps the displayed shape", arguments: [
        (320.0, 180.0, 1.0, 450.0),        // 16:9, square pixels
        (1080.0, 1920.0, 1.0, 1422.0),     // portrait
        (720.0, 576.0, 64.0 / 45.0, 450.0),// PAL DVD 16:9 (non-square pixels)
        (720.0, 480.0, 8.0 / 9.0, 600.0),  // NTSC DVD 4:3
        (0.0, 0.0, 1.0, 450.0),            // unknown: 16:9
        (640.0, 480.0, 0.0, 600.0),        // unknown pixel shape: square
    ])
    func thumbnailHeight(width: Double, height: Double, sar: Double, expected: Double) {
        #expect(VideoMetadataLoader.thumbnailHeight(width: 800, pixelWidth: width, pixelHeight: height,
                                                    sampleAspect: sar) == CGFloat(expected))
    }

    @Test func avFoundationReadsANativeClip() async throws {
        let url = try clip(named: "source.mp4")
        let metadata = await VideoMetadataLoader.load(url)
        #expect(abs(metadata.duration - 6) < 0.2)
        let image = try #require(metadata.thumbnail)
        #expect(centreBrightness(image) > 0.7, "card frame should be the light first second")
    }

    @Test func vlcKitReadsDurationAndALightFrame() async throws {
        let url = try clip(named: "source.mp4")
        let metadata = await VideoMetadataLoader.vlc(url)
        #expect(abs(metadata.duration - 6) < 0.5, "duration \(metadata.duration)")
        let image = try #require(metadata.thumbnail)
        // 800 px wide with the clip's 16:9 shape kept.
        #expect(abs(image.size.width * image.scale - 800) <= 2, "size \(image.size) @\(image.scale)x")
        #expect(abs(image.size.width / image.size.height - 16.0 / 9.0) < 0.05, "size \(image.size)")
        #expect(centreBrightness(image) > 0.7, "card frame should be the light first second")
    }

    @Test func nonNativeExtensionsUseVLCKit() async throws {
        // Matroska-named file: the library goes straight to libVLC.
        let url = try clip(named: "clip.mkv")
        #expect(!PlaybackRouting.prefersNativeEngine(for: url))
        let metadata = await VideoMetadataLoader.load(url)
        #expect(abs(metadata.duration - 6) < 0.5)
        #expect(metadata.thumbnail != nil)
    }

    @Test func aFileThatIsNotVideoGivesNoThumbnailOrDuration() async throws {
        let url = try folder().appending(path: "Broken Clip.mkv")
        try Data("This is not a video file.".utf8).write(to: url)
        let start = ContinuousClock.now
        let metadata = await VideoMetadataLoader.load(url)
        #expect(metadata.thumbnail == nil)
        #expect(metadata.duration == 0)
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

@Suite("AsyncLimiter")
struct AsyncLimiterTests {
    actor Counter {
        var now = 0, peak = 0
        func enter() { now += 1; peak = max(peak, now) }
        func leave() { now -= 1 }
    }

    @Test func neverRunsMoreThanTheLimit() async {
        let limiter = AsyncLimiter(limit: 2)
        let counter = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await limiter.acquire()
                    await counter.enter()
                    try? await Task.sleep(for: .milliseconds(30))
                    await counter.leave()
                    await limiter.release()
                }
            }
        }
        #expect(await counter.peak == 2)
        #expect(await counter.now == 0)
    }
}
