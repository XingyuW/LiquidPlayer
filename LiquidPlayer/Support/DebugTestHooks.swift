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
///   play). Sample Alpha has four chapters: Intro, Part One, Part Two and
///   End Credits. The videos are generated once per install and cached in
///   Library/Caches/UITestSeed-2.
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
    /// Chapters written into a seeded video, by file name.
    static let sampleChapters: [String: [(title: String, start: Int)]] = [
        "Sample Alpha.mp4": [(title: "Intro", start: 0), (title: "Part One", start: 10),
                             (title: "Part Two", start: 30), (title: "End Credits", start: 50)],
    ]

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

        let cache = URL.cachesDirectory.appending(path: "UITestSeed-2", directoryHint: .isDirectory)
        try? fm.createDirectory(at: cache, withIntermediateDirectories: true)

        for (index, sample) in samples.enumerated() {
            let cached = cache.appending(path: sample.name)
            if !fm.fileExists(atPath: cached.path(percentEncoded: false)) {
                do {
                    try writeVideo(to: cached, seconds: sample.seconds, type: sample.type, seed: index,
                                   chapters: sampleChapters[sample.name] ?? [])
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
    /// alternating light and dark frames, with `chapters` (titles and start
    /// times in seconds) as a chapter track if any are given.
    static func writeVideo(to url: URL, seconds: Int, type: AVFileType, seed: Int,
                           chapters: [(title: String, start: Int)] = []) throws {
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
        let chapterTrack = chapters.isEmpty ? nil : try ChapterTrack(writer: writer, video: input)
        guard writer.startWriting() else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        writer.startSession(atSourceTime: .zero)

        // Each track is fed when the writer asks for it. Feeding them in turn
        // from one loop can deadlock: the writer may hold one track back
        // until it has more of the other.
        let finished = DispatchGroup()
        var failure: Error?
        finished.enter()
        var frame = 0
        let frameCount = seconds * Int(fps)
        input.requestMediaDataWhenReady(on: DispatchQueue(label: "DebugTestHooks.video")) {
            while input.isReadyForMoreMediaData {
                guard frame < frameCount, failure == nil else {
                    input.markAsFinished()
                    finished.leave()
                    return
                }
                do {
                    try appendFrame(frame, fps: fps, seed: seed, width: width, height: height, to: adaptor)
                } catch {
                    failure = error
                }
                frame += 1
            }
        }
        if let chapterTrack {
            finished.enter()
            chapterTrack.write(chapters, length: seconds) { finished.leave() }
        }
        finished.wait()

        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if let failure { throw failure }
        guard writer.status == .completed else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
    }

    private static func appendFrame(_ frame: Int, fps: Int32, seed: Int, width: Int, height: Int,
                                    to adaptor: AVAssetWriterInputPixelBufferAdaptor) throws {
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

    /// A QuickTime text track of chapter titles, linked to the video as its
    /// chapter list: the way MP4 and QuickTime files made by other tools
    /// (ffmpeg, for one) store chapters, and what AVFoundation and libVLC read.
    private final class ChapterTrack: @unchecked Sendable {
        let input: AVAssetWriterInput
        let format: CMFormatDescription

        init(writer: AVAssetWriter, video: AVAssetWriterInput) throws {
            var format: CMFormatDescription?
            let description = Self.textSampleDescription()
            let status = description.withUnsafeBufferPointer { bytes in
                CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
                    allocator: nil, bigEndianTextDescriptionData: bytes.baseAddress!, size: bytes.count,
                    flavor: nil, mediaType: kCMMediaType_Text, formatDescriptionOut: &format)
            }
            guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
            self.format = format
            input = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: format)
            input.languageCode = "eng"
            let association = AVAssetTrack.AssociationType.chapterList.rawValue
            guard writer.canAdd(input), video.canAddTrackAssociation(withTrackOf: input, type: association) else {
                throw CocoaError(.fileWriteUnknown)
            }
            writer.add(input)
            video.addTrackAssociation(withTrackOf: input, type: association)
        }

        /// Appends one sample per chapter, each lasting until the next
        /// starts (the last until `length`), then calls `done`.
        func write(_ chapters: [(title: String, start: Int)], length: Int, done: @escaping @Sendable () -> Void) {
            var next = 0
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "DebugTestHooks.chapters")) { [self] in
                while input.isReadyForMoreMediaData {
                    guard next < chapters.count else {
                        input.markAsFinished()
                        done()
                        return
                    }
                    let end = next + 1 < chapters.count ? chapters[next + 1].start : length
                    if let sample = sample(chapters[next].title, start: chapters[next].start, end: end) {
                        input.append(sample)
                    }
                    next += 1
                }
            }
        }

        /// A text sample: the UTF-8 title after its length as a big-endian UInt16.
        private func sample(_ title: String, start: Int, end: Int) -> CMSampleBuffer? {
            let utf8 = Array(title.utf8)
            let bytes = [UInt8(utf8.count >> 8), UInt8(utf8.count & 0xFF)] + utf8
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: bytes.count,
                flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            guard let block else { return nil }
            bytes.withUnsafeBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                                  offsetIntoDestination: 0, dataLength: bytes.count)
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: CMTimeValue(end - start), timescale: 1),
                presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 1),
                decodeTimeStamp: .invalid)
            var size = bytes.count
            var buffer: CMSampleBuffer?
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &buffer)
            return buffer
        }

        /// QuickTime's 'text' sample description, big-endian: the header,
        /// then display flags, justification, background colour, default
        /// text box, reserved bytes, font number and face, reserved bytes,
        /// foreground colour, and an empty font name.
        static func textSampleDescription() -> [UInt8] {
            var bytes: [UInt8] = []
            func u32(_ value: UInt32) { bytes += withUnsafeBytes(of: value.bigEndian, Array.init) }
            func u16(_ value: UInt16) { bytes += withUnsafeBytes(of: value.bigEndian, Array.init) }
            u32(0)                                   // size, filled in below
            bytes += Array("text".utf8)
            bytes += [UInt8](repeating: 0, count: 6)  // reserved
            u16(1)                                   // data reference index
            u32(0); u32(0)                           // display flags, justification
            u16(0); u16(0); u16(0)                   // background colour
            u16(0); u16(0); u16(0); u16(0)           // default text box
            bytes += [UInt8](repeating: 0, count: 8)  // reserved
            u16(0); u16(0)                           // font number, font face
            bytes += [0]; u16(0)                     // reserved
            u16(0); u16(0); u16(0)                   // foreground colour
            bytes += [0]                             // font name (empty)
            let size = withUnsafeBytes(of: UInt32(bytes.count).bigEndian, Array.init)
            bytes.replaceSubrange(0..<4, with: size)
            return bytes
        }
    }
}
#endif
