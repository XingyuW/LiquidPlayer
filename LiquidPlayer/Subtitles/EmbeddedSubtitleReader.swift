import AVFoundation

/// Reads the text subtitle tracks inside MP4 and QuickTime files, so the
/// player draws them with the user's style and timing rather than leaving
/// them to AVPlayer: 3GPP Timed Text ("tx3g", as most tools write MP4
/// subtitles) and WebVTT in MP4 ("wvtt").
enum EmbeddedSubtitleReader {
    static let timedText: FourCharCode = 0x7478_3367   // 'tx3g'
    static let webVTT: FourCharCode = 0x7776_7474      // 'wvtt'

    /// A name for a subtitle track's format, or nil if it is not one the
    /// reader can read.
    static func formatName(_ code: FourCharCode) -> String? {
        switch code {
        case timedText: "Timed Text"
        case webVTT: "WebVTT"
        default: nil
        }
    }

    /// Every cue of the track, read in one pass through the file.
    nonisolated static func cues(in asset: AVAsset, trackID: CMPersistentTrackID) async throws -> [SubtitleCue] {
        guard let track = try await asset.loadTrack(withTrackID: trackID),
              let format = try await track.load(.formatDescriptions).first else { return [] }
        let code = CMFormatDescriptionGetMediaSubType(format)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        var cues: [SubtitleCue] = []
        while let buffer = output.copyNextSampleBuffer() {
            let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            let duration = CMSampleBufferGetDuration(buffer).seconds
            guard start.isFinite, duration.isFinite, duration > 0,
                  let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            let status = data.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            switch code {
            case timedText:
                let runs = timedTextRuns(data)
                if !runs.isEmpty { cues.append(SubtitleCue(start: start, end: start + duration, runs: runs)) }
            case webVTT:
                cues += webVTTCues(data).map { SubtitleCue(start: start, end: start + duration, runs: $0.runs, placement: $0.placement) }
            default:
                break
            }
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        return cues.normalized()
    }

    // MARK: 3GPP Timed Text

    /// One tx3g sample: a 16-bit big-endian length, the text (UTF-8, or
    /// UTF-16 with a byte-order mark), then optional boxes. A 'styl' box
    /// gives bold, italic, underline and colour for ranges of characters.
    static func timedTextRuns(_ data: Data) -> [SubtitleCue.Run] {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return [] }
        let length = Int(bytes[0]) << 8 | Int(bytes[1])
        guard length > 0, bytes.count >= 2 + length else { return [] }
        let textBytes = Array(bytes[2..<(2 + length)])
        let text: String
        if textBytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: Data(textBytes.dropFirst(2)), encoding: .utf16BigEndian) ?? ""
        } else {
            text = String(decoding: textBytes, as: UTF8.self)
        }
        let characters = Array(text)

        // Style records: start and end character, font, flags, size, RGBA.
        var styles: [(start: Int, end: Int, flags: UInt8, color: UInt32)] = []
        var offset = 2 + length
        while offset + 8 <= bytes.count {
            let size = Int(readUInt32(bytes, offset))
            let type = readUInt32(bytes, offset + 4)
            guard size >= 8, offset + size <= bytes.count else { break }
            if type == 0x7374_796C, size >= 10 {   // 'styl'
                let count = Int(readUInt16(bytes, offset + 8))
                var record = offset + 10
                for _ in 0..<count where record + 12 <= offset + size {
                    let rgba = readUInt32(bytes, record + 8)
                    styles.append((Int(readUInt16(bytes, record)), Int(readUInt16(bytes, record + 2)), bytes[record + 6], rgba >> 8))
                    record += 12
                }
            }
            offset += size
        }

        guard !styles.isEmpty else { return [SubtitleCue.Run(text: text)] }
        var runs: [SubtitleCue.Run] = []
        var position = 0
        for style in styles.sorted(by: { $0.start < $1.start }) {
            let start = min(max(style.start, position), characters.count)
            let end = min(max(style.end, start), characters.count)
            if start > position { runs.append(SubtitleCue.Run(text: String(characters[position..<start]))) }
            if end > start {
                // White is the usual default and says nothing about the run.
                let color = style.color & 0xFFFFFF == 0xFFFFFF ? nil : style.color & 0xFFFFFF
                runs.append(SubtitleCue.Run(text: String(characters[start..<end]), isItalic: style.flags & 2 != 0,
                                            isBold: style.flags & 1 != 0, isUnderlined: style.flags & 4 != 0, color: color))
            }
            position = end
        }
        if position < characters.count { runs.append(SubtitleCue.Run(text: String(characters[position...]))) }
        return runs
    }

    // MARK: WebVTT in MP4

    /// One wvtt sample: 'vttc' boxes, each with the cue text in a 'payl'
    /// box and its settings in 'sttg'; a 'vtte' box means no cue.
    static func webVTTCues(_ data: Data) -> [(runs: [SubtitleCue.Run], placement: SubtitleCue.Placement)] {
        let bytes = [UInt8](data)
        var result: [(runs: [SubtitleCue.Run], placement: SubtitleCue.Placement)] = []
        var offset = 0
        while offset + 8 <= bytes.count {
            let size = Int(readUInt32(bytes, offset))
            guard size >= 8, offset + size <= bytes.count else { break }
            if readUInt32(bytes, offset + 4) == 0x7674_7463 {   // 'vttc'
                var payload = "", settings = ""
                var inner = offset + 8
                while inner + 8 <= offset + size {
                    let innerSize = Int(readUInt32(bytes, inner))
                    guard innerSize >= 8, inner + innerSize <= offset + size else { break }
                    let body = String(decoding: bytes[(inner + 8)..<(inner + innerSize)], as: UTF8.self)
                    switch readUInt32(bytes, inner + 4) {
                    case 0x7061_796C: payload = body    // 'payl'
                    case 0x7374_7467: settings = body   // 'sttg'
                    default: break
                    }
                    inner += innerSize
                }
                let runs = MarkupReader.runs(payload)
                if !runs.isEmpty { result.append((runs, SubtitleParser.vttPlacement(settings))) }
            }
            offset += size
        }
        return result
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }
}
