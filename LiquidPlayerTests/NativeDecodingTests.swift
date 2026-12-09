import AVFoundation
import Foundation
import Testing
@testable import LiquidPlayer

/// MP4 files AVFoundation says it can play but cannot, which go to VLCKit.
@MainActor
@Suite("MP4 files AVFoundation cannot play", .serialized)
struct NativeDecodingTests {
    private func clip(audio: Bool = false) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "NativeDecoding-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 2, type: .mp4, seed: 0,
                                      audio: audio ? [DebugTestHooks.TestAudio(language: "eng")] : [])
        return url
    }

    @Test func aPlayableClipStaysWithAVFoundation() async throws {
        let url = try clip(audio: true)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await NativeDecoding.firstFrameDecodes(url))
        #expect(await NativeDecoding.plays(url))
        let controller = PlayerController(url: url, startAt: 0)
        await controller.start(autoplay: false)?.value
        #expect(controller.engine is AVFoundationEngine)
        #expect(controller.errorMessage == nil)
        controller.stop()
    }

    /// A file of another kind with an MP4 name: AVFoundation's "Cannot
    /// Open" used to end there; now VLCKit gets its turn.
    @Test func aFileAVFoundationCannotOpenGoesToVLCKit() async throws {
        let url = URL.temporaryDirectory.appending(path: "NativeDecoding-\(UUID().uuidString).mp4")
        try Data([0x1A, 0x45, 0xDF, 0xA3] + Array(repeating: 0x42, count: 4096)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: PlaybackError.unsupportedFormat) { _ = try await AVFoundationEngine().load(url) }
        let controller = PlayerController(url: url, startAt: 0)
        await controller.start(autoplay: false)?.value
        #expect(controller.engine is VLCKitEngine, "VLCKit was tried")
        // Not a real Matroska file, so VLCKit cannot play it either.
        #expect(controller.errorMessage == PlayerController.unsupportedFormatMessage)
        controller.stop()
    }

    /// A video track whose frames do not decode (here: its samples wiped)
    /// passes `isPlayable`, so its first frames are decoded to check.
    @Test func videoThatDoesNotDecodeIsTurnedDown() async throws {
        let url = try clip()
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forUpdating: url)
        let end = try handle.seekToEnd()
        let mdat = try #require(MP4Boxes.children(of: 0..<end, in: handle).first { $0.type == "mdat" })
        try handle.seek(toOffset: mdat.content.lowerBound)
        try handle.write(contentsOf: Data(repeating: 0xFF, count: Int(mdat.content.count)))
        try handle.close()

        #expect(try await AVURLAsset(url: url).load(.isPlayable), "AVFoundation still calls it playable")
        #expect(await NativeDecoding.firstFrameDecodes(url) == false)
        await #expect(throws: PlaybackError.unsupportedFormat) { _ = try await AVFoundationEngine().load(url) }
    }

    @Test func soundTracksAreCountedFromTheFileItself() throws {
        let withSound = try clip(audio: true), silent = try clip()
        defer {
            try? FileManager.default.removeItem(at: withSound)
            try? FileManager.default.removeItem(at: silent)
        }
        #expect(MP4Boxes.soundTrackCount(in: withSound) == 1)
        #expect(MP4Boxes.soundTrackCount(in: silent) == 0)

        // A sound track AVFoundation would leave out, in a movie box with a
        // 64-bit size, after a free box.
        func box(_ type: String, _ content: [UInt8], large: Bool = false) -> [UInt8] {
            let type = Array(type.utf8)
            if large { return [0, 0, 0, 1] + type + withUnsafeBytes(of: UInt64(16 + content.count).bigEndian, Array.init) + content }
            return withUnsafeBytes(of: UInt32(8 + content.count).bigEndian, Array.init) + type + content
        }
        let hdlr = box("hdlr", [0, 0, 0, 0] + [0, 0, 0, 0] + Array("soun".utf8) + Array(repeating: 0, count: 13))
        let video = box("hdlr", [0, 0, 0, 0] + [0, 0, 0, 0] + Array("vide".utf8) + Array(repeating: 0, count: 13))
        let moov = box("moov", box("mvhd", Array(repeating: 0, count: 100))
            + box("trak", box("tkhd", [0]) + box("mdia", box("mdhd", [0]) + video))
            + box("trak", box("mdia", hdlr))
            + box("trak", box("mdia", hdlr)), large: true)
        let url = URL.temporaryDirectory.appending(path: "NativeDecoding-\(UUID().uuidString).mp4")
        try Data(box("ftyp", Array("isom".utf8)) + box("free", [1, 2, 3]) + moov).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(MP4Boxes.soundTrackCount(in: url) == 2)

        let junk = URL.temporaryDirectory.appending(path: "NativeDecoding-\(UUID().uuidString).mp4")
        try Data("not a movie".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        #expect(MP4Boxes.soundTrackCount(in: junk) == nil)
    }

    /// Real clips in each codec, made by `scripts/make-codec-clips.sh`
    /// (needs ffmpeg, so it runs only when they are there): run with
    /// `TEST_RUNNER_LIQUID_CODEC_CLIPS=<folder>` in the environment.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIQUID_CODEC_CLIPS"] != nil, "no codec clips"))
    func codecClipsPlayInTheRightEngine() async throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["LIQUID_CODEC_CLIPS"]))
        let native = ["h264_aac", "h264_ac3", "h264_flac", "h264_opus", "hevc_hvc1"]
        let vlc = ["mpeg4asp_aac", "xvid_mp3", "h264_hi10", "h264_444", "h264_dts", "mkv_named", "avi_named",
                   "hevc_hev1", "vp9_opus", "av1_aac"]
        for name in native + vlc {
            let url = folder.appending(path: "\(name).mp4")
            try #require(FileManager.default.fileExists(atPath: url.path), "\(name).mp4 is missing")
            let controller = PlayerController(url: url, startAt: 0)
            await controller.start()?.value
            let deadline = ContinuousClock.now + .seconds(5)
            while controller.currentTime < 1, controller.errorMessage == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            let engine = controller.engine is AVFoundationEngine ? "AVFoundation" : "VLCKit"
            #expect(engine == (native.contains(name) ? "AVFoundation" : "VLCKit"), "\(name)")
            #expect(controller.errorMessage == nil, "\(name): \(controller.errorMessage ?? "")")
            #expect(controller.currentTime >= 1, "\(name) plays")
            controller.stop()
            // libVLC without a view to draw in (as here, with no player
            // screen) has once aborted when let go straight after stopping.
            try await Task.sleep(for: .seconds(1))
        }
    }
}
