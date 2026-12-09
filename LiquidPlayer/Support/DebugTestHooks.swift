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
///   End Credits. Sample Gamma has two audio tracks: English stereo (the
///   default) and Japanese 5.1, two subtitle tracks (3GPP Timed Text, English
///   and French), and a Spanish subtitle file beside it, `Sample Gamma.es.srt`.
///   The videos are generated once per install and cached in
///   Library/Caches/UITestSeed-4.
/// - `-UITestSeedFolder`: with `-UITestSeedVideos`, also adds a folder,
///   `Season 1`, holding `Episode 1.mp4` (a copy of Sample Alpha) and an ASS
///   subtitle file named after it, `Episode 1.ass` ("Folder subtitle" for the
///   whole minute).
/// - `-UITestServeHLS`: serves `DebugHLSServer`'s two-variant HLS stream at
///   http://127.0.0.1:8765/master.m3u8 while the app runs.
/// - `-UITestNoAutoplay`: the player opens paused (after seeking to the resume
///   position) instead of starting playback, so a test can read the start time
///   without racing playback.
enum DebugTestHooks {
    static let resetArgument = "-UITestResetLibrary"
    static let seedArgument = "-UITestSeedVideos"
    static let noAutoplayArgument = "-UITestNoAutoplay"
    static let serveHLSArgument = "-UITestServeHLS"
    static let seedFolderArgument = "-UITestSeedFolder"
    /// The port of the HLS stream `-UITestServeHLS` serves.
    static let hlsPort: UInt16 = 8765
    /// Kept for the life of the app.
    nonisolated(unsafe) static var hlsServer: DebugHLSServer?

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

    /// Audio tracks written into a seeded video, by file name.
    static let sampleAudio: [String: [TestAudio]] = [
        "Sample Gamma.mp4": [TestAudio(language: "eng"),
                             TestAudio(language: "jpn", channels: 6, frequency: 660)],
    ]

    /// Subtitle tracks written into a seeded video, by file name. The cues
    /// change every 10 s, so a test sees the same one for a while.
    static let sampleSubtitles: [String: [TestSubtitles]] = [
        "Sample Gamma.mp4": [
            TestSubtitles(language: "eng", cues: [("English one", 0, 10), ("English two", 10, 20), ("English three", 20, 30)]),
            TestSubtitles(language: "fra", cues: [("Français un", 0, 10), ("Français deux", 10, 20), ("Français trois", 20, 30)]),
        ],
    ]

    /// Subtitle files written beside a seeded video: names and contents.
    static let sampleSubtitleFiles: [(name: String, text: String)] = [
        ("Sample Gamma.es.srt", """
        1
        00:00:00,000 --> 00:00:15,000
        Español <i>uno</i>

        2
        00:00:15,000 --> 00:00:30,000
        Español dos

        """),
    ]

    static func applyLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        if arguments.contains(serveHLSArgument) {
            Task.detached { hlsServer = try? await DebugHLSServer.start(port: hlsPort) }
        }
        let folder = URL.documentsDirectory
        if arguments.contains(resetArgument) { reset(folder) }
        if arguments.contains(seedArgument) { seed(folder) }
        if arguments.contains(seedArgument), arguments.contains(seedFolderArgument) { seedFolder(folder) }
    }

    /// The folder `-UITestSeedFolder` adds, and what is in it.
    static let seededFolderName = "Season 1"
    static let seededFolderSubtitle = """
    [Script Info]
    ScriptType: v4.00+

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:01:00.00,Default,,0,0,0,,Folder subtitle

    """

    static func seedFolder(_ folder: URL) {
        let fm = FileManager.default
        let season = folder.appending(path: seededFolderName, directoryHint: .isDirectory)
        guard !fm.fileExists(atPath: season.path(percentEncoded: false)) else { return }
        try? fm.createDirectory(at: season, withIntermediateDirectories: true)
        let cached = URL.cachesDirectory.appending(path: "UITestSeed-4/Sample Alpha.mp4")
        try? fm.copyItem(at: cached, to: season.appending(path: "Episode 1.mp4"))
        try? Data(seededFolderSubtitle.utf8).write(to: season.appending(path: "Episode 1.ass"))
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

        let cache = URL.cachesDirectory.appending(path: "UITestSeed-4", directoryHint: .isDirectory)
        try? fm.createDirectory(at: cache, withIntermediateDirectories: true)

        for (index, sample) in samples.enumerated() {
            let cached = cache.appending(path: sample.name)
            if !fm.fileExists(atPath: cached.path(percentEncoded: false)) {
                do {
                    try writeVideo(to: cached, seconds: sample.seconds, type: sample.type, seed: index,
                                   chapters: sampleChapters[sample.name] ?? [],
                                   audio: sampleAudio[sample.name] ?? [],
                                   subtitles: sampleSubtitles[sample.name] ?? [])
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
        for file in sampleSubtitleFiles {
            try? Data(file.text.utf8).write(to: folder.appending(path: file.name))
        }
    }

    /// A text subtitle track for `writeVideo`: cues of text, start and end
    /// in seconds.
    struct TestSubtitles {
        var language: String
        var cues: [(text: String, start: Int, end: Int)]
    }

    /// An audio track for `writeVideo`: a tone on every channel.
    struct TestAudio {
        /// ISO 639-2 code, as files store it ("eng", "jpn").
        var language: String
        var channels: Int = 2
        var format: AudioFormatID = kAudioFormatMPEG4AAC
        var frequency: Double = 440
    }

    /// Writes a small H.264 video whose colour changes every second,
    /// alternating light and dark frames, with `chapters` (titles and start
    /// times in seconds) as a chapter track if any are given, and `audio`
    /// tracks. Two or more audio tracks are written as alternatives to each
    /// other, the first being the default, as multi-language files are;
    /// with `groupAudio` false they are left ungrouped and all enabled, as
    /// some tools write them.
    /// `subtitles` become 3GPP Timed Text tracks, as ffmpeg writes MP4
    /// subtitles.
    static func writeVideo(to url: URL, seconds: Int, type: AVFileType, seed: Int,
                           chapters: [(title: String, start: Int)] = [],
                           audio: [TestAudio] = [],
                           groupAudio: Bool = true,
                           subtitles: [TestSubtitles] = []) throws {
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
        let audioTracks = try audio.map { try AudioTrack(writer: writer, spec: $0) }
        let subtitleTracks = try subtitles.map { try SubtitleTrack(writer: writer, spec: $0) }
        if groupAudio, audioTracks.count > 1 {
            let group = AVAssetWriterInputGroup(inputs: audioTracks.map(\.input), defaultInput: audioTracks[0].input)
            guard writer.canAdd(group) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(group)
        }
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
        for track in audioTracks {
            finished.enter()
            track.write(seconds: seconds) { finished.leave() }
        }
        for track in subtitleTracks {
            finished.enter()
            track.write(length: seconds) { finished.leave() }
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

    static func appendFrame(_ frame: Int, fps: Int32, seed: Int, width: Int, height: Int,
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

    /// An audio track holding a tone, encoded as `spec` says.
    private final class AudioTrack: @unchecked Sendable {
        static let sampleRate = 48_000
        let input: AVAssetWriterInput
        let spec: TestAudio
        let format: CMAudioFormatDescription

        init(writer: AVAssetWriter, spec: TestAudio) throws {
            self.spec = spec
            let layout = Self.layoutData(channels: spec.channels)
            var settings: [String: Any] = [
                AVFormatIDKey: spec.format,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: spec.channels,
            ]
            if let layout { settings[AVChannelLayoutKey] = layout }
            if spec.format == kAudioFormatAppleLossless { settings[AVEncoderBitDepthHintKey] = 16 }
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            input.languageCode = spec.language
            guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(input)

            var description = AudioStreamBasicDescription(
                mSampleRate: Double(Self.sampleRate), mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                mBytesPerPacket: UInt32(2 * spec.channels), mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(2 * spec.channels), mChannelsPerFrame: UInt32(spec.channels),
                mBitsPerChannel: 16, mReserved: 0)
            var format: CMAudioFormatDescription?
            let status: OSStatus
            if let layout {
                status = layout.withUnsafeBytes { raw in
                    CMAudioFormatDescriptionCreate(
                        allocator: nil, asbd: &description, layoutSize: layout.count,
                        layout: raw.baseAddress!.assumingMemoryBound(to: AudioChannelLayout.self),
                        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
                }
            } else {
                status = CMAudioFormatDescriptionCreate(
                    allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                    magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
            }
            guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
            self.format = format
        }

        /// 5.1 and 7.1 need their layout spelled out; mono and stereo do not.
        static func layoutData(channels: Int) -> Data? {
            let tag: AudioChannelLayoutTag
            switch channels {
            case 6: tag = kAudioChannelLayoutTag_MPEG_5_1_D
            case 8: tag = kAudioChannelLayoutTag_AAC_7_1   // one the AAC and ALAC encoders both take
            default: return nil
            }
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = tag
            return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        }

        func write(seconds: Int, done: @escaping @Sendable () -> Void) {
            let chunk = 1024
            let total = seconds * Self.sampleRate
            var written = 0
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "DebugTestHooks.audio")) { [self] in
                while input.isReadyForMoreMediaData {
                    guard written < total else {
                        input.markAsFinished()
                        done()
                        return
                    }
                    let frames = min(chunk, total - written)
                    if let buffer = samples(from: written, count: frames) { input.append(buffer) }
                    written += frames
                }
            }
        }

        /// A quiet tone, the same on every channel.
        private func samples(from start: Int, count: Int) -> CMSampleBuffer? {
            let channels = spec.channels
            var pcm = [Int16](repeating: 0, count: count * channels)
            for frame in 0..<count {
                let t = Double(start + frame) / Double(Self.sampleRate)
                let value = Int16(sin(2 * .pi * spec.frequency * t) * 3000)
                for channel in 0..<channels { pcm[frame * channels + channel] = value }
            }
            let length = pcm.count * 2
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: length,
                flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            guard let block else { return nil }
            pcm.withUnsafeBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                                  offsetIntoDestination: 0, dataLength: length)
            }
            var buffer: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
                presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(Self.sampleRate)),
                packetDescriptions: nil, sampleBufferOut: &buffer)
            return buffer
        }
    }

    /// A 3GPP Timed Text ('tx3g') subtitle track. Gaps between cues are
    /// filled with empty samples, as MP4 tracks have no holes.
    private final class SubtitleTrack: @unchecked Sendable {
        let input: AVAssetWriterInput
        let format: CMFormatDescription
        let spec: TestSubtitles

        init(writer: AVAssetWriter, spec: TestSubtitles) throws {
            self.spec = spec
            var format: CMFormatDescription?
            let description = Self.sampleDescription()
            let status = description.withUnsafeBufferPointer { bytes in
                CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
                    allocator: nil, bigEndianTextDescriptionData: bytes.baseAddress!, size: bytes.count,
                    flavor: nil, mediaType: kCMMediaType_Subtitle, formatDescriptionOut: &format)
            }
            guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
            self.format = format
            input = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil, sourceFormatHint: format)
            input.languageCode = spec.language
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(input)
        }

        func write(length: Int, done: @escaping @Sendable () -> Void) {
            // Cues and the empty samples between them, in order.
            var samples: [(text: String, start: Int, end: Int)] = []
            var position = 0
            for cue in spec.cues.sorted(by: { $0.start < $1.start }) {
                if cue.start > position { samples.append(("", position, cue.start)) }
                samples.append(cue)
                position = cue.end
            }
            if position < length { samples.append(("", position, length)) }
            var next = 0
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "DebugTestHooks.subtitles")) { [self] in
                while input.isReadyForMoreMediaData {
                    guard next < samples.count else {
                        input.markAsFinished()
                        done()
                        return
                    }
                    let sample = samples[next]
                    if let buffer = Self.sample(sample.text, start: sample.start, end: sample.end, format: format) {
                        input.append(buffer)
                    }
                    next += 1
                }
            }
        }

        /// A tx3g sample: the UTF-8 text after its length as a big-endian UInt16.
        static func sample(_ text: String, start: Int, end: Int, format: CMFormatDescription) -> CMSampleBuffer? {
            let utf8 = Array(text.utf8)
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

        /// The 3GPP 'tx3g' sample description, big-endian: the header,
        /// display flags, justification, background colour, default text
        /// box, default style record, and a font table with one font.
        static func sampleDescription() -> [UInt8] {
            var bytes: [UInt8] = []
            func u32(_ value: UInt32) { bytes += withUnsafeBytes(of: value.bigEndian, Array.init) }
            func u16(_ value: UInt16) { bytes += withUnsafeBytes(of: value.bigEndian, Array.init) }
            u32(0)                                   // size, filled in below
            bytes += Array("tx3g".utf8)
            bytes += [UInt8](repeating: 0, count: 6)  // reserved
            u16(1)                                   // data reference index
            u32(0)                                   // display flags
            bytes += [1, 0xFF]                       // centred, at the bottom
            u32(0)                                   // background colour (RGBA)
            u16(0); u16(0); u16(0); u16(0)           // default text box
            u16(0); u16(0); u16(1)                   // style: start, end, font ID
            bytes += [0, 18]                         // face, size
            u32(0xFFFF_FFFF)                         // text colour (RGBA)
            let font = Array("Sans-Serif".utf8)
            u32(UInt32(8 + 2 + 2 + 1 + font.count))  // 'ftab' box
            bytes += Array("ftab".utf8)
            u16(1); u16(1); bytes += [UInt8(font.count)] + font
            let size = withUnsafeBytes(of: UInt32(bytes.count).bigEndian, Array.init)
            bytes.replaceSubrange(0..<4, with: size)
            return bytes
        }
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
