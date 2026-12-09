import AVFoundation
import Foundation
import Testing
import UIKit
@testable import LiquidPlayer

/// Picture in Picture shows only the video, so while it shows the subtitles
/// are drawn into the frames: a timeline of subtitle pictures made ahead of
/// the playhead, and a compositor that draws them in.
@MainActor
@Suite("Subtitles in Picture in Picture", .serialized)
struct PictureInPictureSubtitleTests {
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(100))
    }

    /// A controller showing Clip.srt: "One" from 1 to 3 s, "Two" from 5 to 8 s.
    private func subtitles() async throws -> (SubtitleController, URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appending(path: "Clip.mp4")
        try Data().write(to: video)
        try Data("1\n00:00:01,000 --> 00:00:03,000\nOne\n\n2\n00:00:05,000 --> 00:00:08,000\nTwo\n".utf8)
            .write(to: folder.appending(path: "Clip.srt"))
        let subtitles = SubtitleController()
        subtitles.showsFilesAutomatically = true
        subtitles.loadSidecars(for: video)
        await settle()
        return (subtitles, folder)
    }

    @Test func segmentsFollowTheCuesAndTheirTiming() async throws {
        let (subtitles, folder) = try await subtitles()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(subtitles.allCues(for: .primary).count == 2)
        let size = CGSize(width: 640, height: 360)
        let pip = PictureInPictureSubtitles()

        let segments = pip.segments(from: 0, subtitles: subtitles, style: SubtitleStyle(), size: size)
        #expect(segments.map { [$0.start, $0.end] } == [[1, 3], [5, 8]])
        for segment in segments {
            // Drawn at the bottom of the frame, cut down to the text.
            #expect(segment.rect.minY > size.height / 2)
            #expect(segment.rect.maxY <= size.height)
            #expect(segment.rect.width < size.width)
            #expect(segment.image.width == Int(segment.rect.width))
        }

        // The timing panel's delay moves them.
        subtitles.setDelay(1, slot: .primary)
        let later = pip.segments(from: 0, subtitles: subtitles, style: SubtitleStyle(), size: size)
        #expect(later.map { [$0.start, $0.end] } == [[2, 4], [6, 9]])

        // Only the next stretch is drawn, from a little before the playhead.
        let fromSix = pip.segments(from: 6.5, subtitles: subtitles, style: SubtitleStyle(), size: size)
        #expect(fromSix.map { [$0.start, $0.end] } == [[6, 9]])
    }

    @Test func theBurnInFindsTheSegmentForATime() throws {
        let burnIn = SubtitleBurnIn()
        let image = try #require(Self.solid(width: 4, height: 4))
        burnIn.set([.init(start: 1, end: 3, image: image, rect: CGRect(x: 0, y: 0, width: 4, height: 4))])
        #expect(burnIn.segment(at: 0.99) == nil)
        #expect(burnIn.segment(at: 1)?.start == 1)
        #expect(burnIn.segment(at: 2.9)?.start == 1)
        #expect(burnIn.segment(at: 3) == nil, "the end is not included")
    }

    /// The compositor, run by an image generator on a generated clip: a red
    /// bar drawn from 1 to 3 s is in the frame at 2 s and not at 0.5 s.
    @Test func theCompositorDrawsTheSubtitlesIntoTheFrames() async throws {
        let url = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 4, type: .mp4, seed: 0)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let burnIn = SubtitleBurnIn()
        let bar = CGRect(x: 110, y: 140, width: 100, height: 20)
        burnIn.set([.init(start: 1, end: 3, image: try #require(Self.solid(width: 100, height: 20)), rect: bar)])

        let (composition, size) = try #require(await AVFoundationEngine.burnInComposition(for: asset, burnIn: burnIn))
        #expect(size == CGSize(width: 320, height: 180))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let during = try await generator.image(at: CMTime(seconds: 2, preferredTimescale: 600)).image
        let before = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        let inside = CGPoint(x: bar.midX, y: bar.midY), outside = CGPoint(x: 20, y: 20)
        #expect(Self.isRed(Self.pixel(of: during, at: inside)), "the bar is drawn while it shows")
        #expect(!Self.isRed(Self.pixel(of: during, at: outside)), "only where it goes")
        #expect(!Self.isRed(Self.pixel(of: before, at: inside)), "and not before it starts")
    }

    /// The engine tries the composition first and puts it on the playing
    /// item only if AVPlayer shows frames through it (the simulator shows
    /// none through any composition, Apple's own included). Either way the
    /// item plays on, and asking for none takes it off.
    @Test func theEngineTurnsTheBurnInOnOnlyWhereItPlays() async throws {
        let url = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 4, type: .mp4, seed: 0)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let (composition, _) = try #require(await AVFoundationEngine.burnInComposition(for: asset, burnIn: SubtitleBurnIn()))
        let plays = await AVFoundationEngine.compositionPlays(composition, asset: asset, at: .zero)

        let engine = AVFoundationEngine()
        _ = try await engine.load(url)
        let item = try #require(engine.player.currentItem)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        engine.play()
        var prepared: CGSize?
        engine.burnSubtitles(SubtitleBurnIn()) { prepared = $0 }
        try await Task.sleep(for: .seconds(2))

        if plays {
            #expect(prepared == CGSize(width: 320, height: 180))
            #expect(item.videoComposition?.customVideoCompositorClass == SubtitleCompositor.self)
        } else {
            #expect(prepared == nil, "nothing to fill when the composition is not used")
            #expect(item.videoComposition == nil)
        }
        #expect(item.status == .readyToPlay, "item failed: \(String(describing: item.error))")
        #expect(engine.player.currentTime().seconds > 1, "playback stopped")

        engine.burnSubtitles(nil) { _ in }
        #expect(item.videoComposition == nil)
        engine.stop()
    }

    /// In the simulator AVPlayer runs no video composition at all, so the
    /// check must say so (on a device it finds that it does).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil, "simulator only"))
    func theCheckFindsTheSimulatorRunsNoComposition() async throws {
        let url = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 4, type: .mp4, seed: 0)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let apple = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)
        #expect(await AVFoundationEngine.compositionPlays(apple, asset: asset, at: .zero) == false)
    }

    // MARK: VLCKit

    /// The player hands the subtitles showing to the engine while Picture
    /// in Picture shows, with the first one's delay, and takes them back.
    @Test func thePlayerHandsTheShowingSubtitlesToTheEngine() async throws {
        let folder = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Clip.mkv"), file = folder.appending(path: "Clip.en.srt")
        try "1\n00:00:01,000 --> 00:00:03,000\nHello\n".write(to: file, atomically: true, encoding: .utf8)
        let engine = FakeEngine()
        let controller = PlayerController(url: video, startAt: 0, engine: engine)
        await controller.start(autoplay: false)?.value
        let track = try #require(controller.subtitles.tracks.first)
        await controller.subtitles.select(track.id, slot: .primary)
        controller.subtitles.setDelay(-0.5, slot: .primary)

        engine.send(.pictureInPicture(possible: true, active: true))
        #expect(engine.calls.contains(.pictureInPictureSubtitles([.file(file)], delay: -0.5)))
        engine.send(.pictureInPicture(possible: true, active: false))
        #expect(engine.calls.last { if case .pictureInPictureSubtitles = $0 { true } else { false } }
            == .pictureInPictureSubtitles(nil, delay: -0.5))
    }

    /// While Picture in Picture shows, libVLC draws the subtitles the player
    /// draws otherwise (and libVLC blends what it draws into the window's
    /// frames): a file is added to it once, its track kept out of the list,
    /// and an embedded track is selected; afterwards its own choice and
    /// delay come back.
    @Test func vlcDrawsTheShowingSubtitlesWhilePictureInPictureShows() async throws {
        let url = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 6, type: .mp4, seed: 0,
                                      subtitles: [DebugTestHooks.TestSubtitles(language: "eng", cues: [("One", 0, 5)])])
        let file = URL.temporaryDirectory.appending(path: "PiPSubtitles-\(UUID().uuidString).srt")
        try "1\n00:00:00,500 --> 00:00:05,000\nUno\n".write(to: file, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: file)
        }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var reported: [MediaTrack] = []
        engine.onEvent = { if case let .tracksChanged(list) = $0 { reported = list } }
        _ = try await engine.load(url)
        engine.play()
        func wait(until done: () -> Bool) async {
            let deadline = ContinuousClock.now + .seconds(5)
            while !done(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        }
        await wait { reported.contains { $0.kind == .subtitle } }
        let embedded = try #require(reported.first { $0.kind == .subtitle })
        engine.showSubtitles([])
        engine.setSubtitleDelay(0.25)

        engine.drawSubtitlesInPictureInPicture([.file(file), .embedded(id: embedded.id)], delay: -1.5)
        await wait { engine.selectedSubtitleIDs.count == 2 }
        let selected = engine.selectedSubtitleIDs
        #expect(Set(selected).count == 2 && selected.contains(embedded.id))
        let fileTrack = try #require(selected.first { $0 != embedded.id })
        #expect(engine.appliedSubtitleDelay == -1.5)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!reported.contains { $0.id == fileTrack }, "the player lists the file itself")
        #expect(reported.filter { $0.kind == .subtitle }.map(\.id) == [embedded.id])

        // libVLC changes its selection a moment later.
        engine.drawSubtitlesInPictureInPicture(nil, delay: 0)
        await wait { engine.selectedSubtitleIDs.isEmpty }
        #expect(engine.selectedSubtitleIDs.isEmpty)
        #expect(engine.appliedSubtitleDelay == 0.25)

        engine.drawSubtitlesInPictureInPicture([.file(file)], delay: 0)
        await wait { engine.selectedSubtitleIDs == [fileTrack] }
        #expect(engine.selectedSubtitleIDs == [fileTrack], "the file is not added again")
        try await Task.sleep(for: .milliseconds(600))
        #expect(reported.filter { $0.kind == .subtitle }.map(\.id) == [embedded.id])
        engine.stop()
    }

    // MARK: Pixels

    private static func solid(width: Int, height: Int) -> CGImage? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }

    /// The RGB of `image` at `point`, from the top left.
    private static func pixel(of image: CGImage, at point: CGPoint) -> (Int, Int, Int) {
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -point.x, y: point.y - CGFloat(image.height) + 1,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    private static func isRed(_ rgb: (Int, Int, Int)) -> Bool {
        rgb.0 > 200 && rgb.1 < 60 && rgb.2 < 60
    }
}
