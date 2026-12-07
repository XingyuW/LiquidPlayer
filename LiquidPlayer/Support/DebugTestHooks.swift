#if DEBUG
import AVFoundation
import CoreVideo
import Foundation

/// Launch arguments used by the UI tests. This file compiles only in DEBUG
/// builds, so Release builds contain none of it.
///
/// - `-UITestResetLibrary`: deletes every file in Documents and clears the
///   saved resume positions and settings before the library loads.
/// - `-UITestSeedVideos`: if Documents is empty, fills it with three small
///   generated H.264 videos plus two files that are not real videos:
///   `Unsupported Clip.avi` and `Broken Clip.mkv` (both listed, neither can
///   play). The videos are generated once per install and cached in
///   Library/Caches/UITestSeed.
/// - `-UITestNoAutoplay`: the player opens paused (after seeking to the resume
///   position) instead of starting playback, so a test can read the start time
///   without racing playback.
enum DebugTestHooks {
    static let resetArgument = "-UITestResetLibrary"
    static let seedArgument = "-UITestSeedVideos"
    static let noAutoplayArgument = "-UITestNoAutoplay"

    /// False when the UI tests ask the player not to start playing on open.
    static var autoplay: Bool {
        !ProcessInfo.processInfo.arguments.contains(noAutoplayArgument)
    }

    /// Must match `VideoLibrary.progressKey`.
    static let progressKey = "playbackProgress"

    /// Names, lengths in seconds and container types of the seeded videos,
    /// written oldest first so the library shows them newest first.
    static let samples: [(name: String, seconds: Int, type: AVFileType)] = [
        ("Sample Alpha.mp4", 60, .mp4),
        ("Sample Beta.mov", 40, .mov),
        ("Sample Gamma.mp4", 30, .mp4),
    ]
    static let unsupportedNames = ["Unsupported Clip.avi", "Broken Clip.mkv"]

    static func applyLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        let folder = URL.documentsDirectory
        if arguments.contains(resetArgument) { reset(folder) }
        if arguments.contains(seedArgument) { seed(folder) }
    }

    static func reset(_ folder: URL) {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: url)
        }
        UserDefaults.standard.removeObject(forKey: progressKey)
        for key in PlayerSettings.allKeys { UserDefaults.standard.removeObject(forKey: key) }
    }

    static func seed(_ folder: URL) {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        guard existing.filter({ !$0.hasPrefix(".") }).isEmpty else { return }

        let cache = URL.cachesDirectory.appending(path: "UITestSeed", directoryHint: .isDirectory)
        try? fm.createDirectory(at: cache, withIntermediateDirectories: true)

        for (index, sample) in samples.enumerated() {
            let cached = cache.appending(path: sample.name)
            if !fm.fileExists(atPath: cached.path(percentEncoded: false)) {
                do {
                    try writeVideo(to: cached, seconds: sample.seconds, type: sample.type, seed: index)
                } catch {
                    NSLog("DebugTestHooks: could not write %@: %@", sample.name, String(describing: error))
                    continue
                }
            }
            try? fm.copyItem(at: cached, to: folder.appending(path: sample.name))
        }
        for name in unsupportedNames {
            try? Data("This is not a video file.".utf8).write(to: folder.appending(path: name))
        }
    }

    /// Writes a small H.264 video whose colour changes every second,
    /// alternating light and dark frames.
    static func writeVideo(to url: URL, seconds: Int, type: AVFileType, seed: Int) throws {
        try? FileManager.default.removeItem(at: url)
        let width = 320, height = 180
        let fps: Int32 = 10

        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<(seconds * Int(fps)) {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }

            let second = frame / Int(fps) + seed
            let light = second % 2 == 0
            let channel: UInt32 = light ? 0xE0 : 0x20
            let tint = UInt32((second * 37) % 0x60)
            // BGRA, little endian: 0xAARRGGBB
            var pixel: UInt32 = 0xFF00_0000 | ((channel) << 16) | ((channel ^ tint) << 8) | (channel - min(channel, tint))
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
                for row in 0..<height {
                    memset_pattern4(base + row * rowBytes, &pixel, width * 4)
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
    }
}
#endif
