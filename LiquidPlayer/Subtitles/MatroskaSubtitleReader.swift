import Foundation

/// Reads the text subtitle tracks inside Matroska (MKV) and WebM files:
/// SubRip (S_TEXT/UTF8), ASS and SSA (S_TEXT/ASS, S_TEXT/SSA) and WebVTT
/// (S_TEXT/WEBVTT, D_WEBVTT/SUBTITLES), so the player can draw them itself
/// with its own styles, timing and screenshots, as it does for files.
///
/// Matroska is EBML: elements of an ID, a size and a body, nested. The
/// reader walks the file once, memory-mapped, reading the headers of the
/// tracks and the blocks of the subtitle tracks and skipping everything
/// else. Picture-based subtitle tracks (PGS, VobSub, DVB) are left to libVLC.
enum MatroskaSubtitleReader {
    struct Track: Equatable {
        /// The Matroska track number, which libVLC also uses in its track IDs.
        var number: UInt64
        var codecID: String
        var language: String?
        var name: String?
        /// For ASS and SSA, the script header: [Script Info] and the styles.
        var codecPrivate: Data
        var compression: Compression?

        var isText: Bool { MatroskaSubtitleReader.textCodecs.contains(codecID) }
    }

    /// How a track's blocks are stored.
    enum Compression: Equatable {
        case zlib
        /// The same leading bytes were taken off every block.
        case headerStripping(Data)
    }

    static let textCodecs: Set<String> = ["S_TEXT/UTF8", "S_TEXT/ASCII", "S_TEXT/ASS", "S_TEXT/SSA",
                                          "S_TEXT/WEBVTT", "D_WEBVTT/SUBTITLES"]

    /// True for files that start with an EBML header (Matroska and WebM).
    static func isMatroska(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x1A, 0x45, 0xDF, 0xA3])
    }

    /// The file's subtitle tracks, text and picture-based, in file order.
    static func tracks(in url: URL) throws -> [Track] {
        try read(url, wanting: []).tracks
    }

    /// The cues of the text track numbered `number`, or nil when it is not
    /// a text track the player can read.
    static func cues(in url: URL, track number: UInt64) throws -> [SubtitleCue]? {
        let result = try read(url, wanting: [number])
        guard let track = result.tracks.first(where: { $0.number == number }), track.isText else { return nil }
        return cues(of: track, blocks: result.blocks[number] ?? [])
    }

    // MARK: Turning blocks into cues

    struct Block: Equatable {
        var start: Double
        /// Nil when the file gives no duration.
        var duration: Double?
        var payload: Data
    }

    static func cues(of track: Track, blocks: [Block]) -> [SubtitleCue] {
        let sorted = blocks.sorted { $0.start < $1.start }
        // A block without a duration lasts until the next one starts.
        func end(_ index: Int) -> Double {
            if let duration = sorted[index].duration { return sorted[index].start + duration }
            return index + 1 < sorted.count ? sorted[index + 1].start : sorted[index].start + 5
        }
        switch track.codecID {
        case "S_TEXT/ASS", "S_TEXT/SSA":
            return assCues(track: track, blocks: sorted, end: end)
        default:
            return sorted.indices.compactMap { index in
                let text = decodedText(sorted[index].payload)
                let runs = MarkupReader.runs(text)
                guard !runs.isEmpty else { return nil }
                return SubtitleCue(start: sorted[index].start, end: end(index), runs: runs)
            }.normalized()
        }
    }

    /// Matroska keeps the ASS header in the track and each event in a
    /// block, without its times: "ReadOrder, Layer, Style, Name, MarginL,
    /// MarginR, MarginV, Effect, Text" (SSA has "Marked" for "Layer"). The
    /// script is put back together and read by the ASS reader, so styles,
    /// overrides and placement work as they do for .ass files.
    private static func assCues(track: Track, blocks: [Block], end: (Int) -> Double) -> [SubtitleCue] {
        var header = decodedText(track.codecPrivate)
        if let events = header.range(of: "[Events]") { header = String(header[..<events.lowerBound]) }
        var script = header.trimmingCharacters(in: .whitespacesAndNewlines)
        script += "\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        for index in blocks.indices {
            let fields = decodedText(blocks[index].payload).split(separator: ",", maxSplits: 8,
                                                                  omittingEmptySubsequences: false)
            guard fields.count == 9 else { continue }
            // Layer, the times, then Style through Text as they are.
            script += "Dialogue: \(fields[1]),\(assTime(blocks[index].start)),\(assTime(end(index))),"
            script += fields[2...].joined(separator: ",") + "\n"
        }
        return (try? SubtitleParser.parse(Data(script.utf8), fileExtension: "ass").cues) ?? []
    }

    /// "H:MM:SS.cc", as ASS writes times.
    private static func assTime(_ seconds: Double) -> String {
        let centiseconds = Int((max(0, seconds) * 100).rounded())
        return String(format: "%d:%02d:%02d.%02d", centiseconds / 360_000, centiseconds / 6000 % 60,
                      centiseconds / 100 % 60, centiseconds % 100)
    }

    private static func decodedText(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
    }

    // MARK: Reading the file

    struct Result {
        var tracks: [Track] = []
        var blocks: [UInt64: [Block]] = [:]
    }

    private enum ID {
        static let ebml: UInt32 = 0x1A45DFA3
        static let segment: UInt32 = 0x18538067
        static let info: UInt32 = 0x1549A966
        static let timestampScale: UInt32 = 0x2AD7B1
        static let tracks: UInt32 = 0x1654AE6B
        static let trackEntry: UInt32 = 0xAE
        static let trackNumber: UInt32 = 0xD7
        static let trackType: UInt32 = 0x83
        static let codecID: UInt32 = 0x86
        static let codecPrivate: UInt32 = 0x63A2
        static let language: UInt32 = 0x22B59C
        static let languageBCP47: UInt32 = 0x22B59D
        static let name: UInt32 = 0x536E
        static let contentEncodings: UInt32 = 0x6D80
        static let contentEncoding: UInt32 = 0x6240
        static let contentCompression: UInt32 = 0x5034
        static let contentCompAlgo: UInt32 = 0x4254
        static let contentCompSettings: UInt32 = 0x4255
        static let cluster: UInt32 = 0x1F43B675
        static let timestamp: UInt32 = 0xE7
        static let simpleBlock: UInt32 = 0xA3
        static let blockGroup: UInt32 = 0xA0
        static let block: UInt32 = 0xA1
        static let blockDuration: UInt32 = 0x9B
        /// Top-level elements; one of these ends a cluster of unknown size.
        static let topLevel: Set<UInt32> = [cluster, 0x114D9B74, info, tracks, 0x1C53BB6B, 0x1941A469,
                                            0x1043A770, 0x1254C367]
    }

    private static let subtitleTrackType: UInt64 = 0x11

    enum ReadError: Error { case notMatroska }

    /// Reads the tracks, and the blocks of the tracks numbered in `wanting`.
    static func read(_ url: URL, wanting: Set<UInt64>) throws -> Result {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        var reader = Reader(data: data)
        guard reader.peekID() == ID.ebml else { throw ReadError.notMatroska }
        var result = Result()
        var scale = 1_000_000.0   // nanoseconds per timestamp unit
        var subtitleNumbers: Set<UInt64> = []

        while let top = reader.element() {
            guard top.id == ID.segment else { reader.skip(top); continue }
            let segmentEnd = top.end ?? data.count
            while reader.offset < segmentEnd, let element = reader.element() {
                switch element.id {
                case ID.info:
                    reader.children(of: element, until: segmentEnd) { reader, child in
                        if child.id == ID.timestampScale { scale = Double(reader.unsigned(child)) }
                        else { reader.skip(child) }
                    }
                case ID.tracks:
                    reader.children(of: element, until: segmentEnd) { reader, child in
                        guard child.id == ID.trackEntry else { reader.skip(child); return }
                        if let track = trackEntry(&reader, child, until: segmentEnd) {
                            result.tracks.append(track)
                            subtitleNumbers.insert(track.number)
                        }
                    }
                case ID.cluster:
                    if wanting.isDisjoint(with: subtitleNumbers) { reader.skip(element, orTo: segmentEnd); continue }
                    cluster(&reader, element, until: segmentEnd, scale: scale, wanting: wanting, into: &result)
                default:
                    reader.skip(element, orTo: segmentEnd)
                }
            }
        }
        for (number, blocks) in result.blocks {
            guard let track = result.tracks.first(where: { $0.number == number }) else { continue }
            result.blocks[number] = blocks.map { block in
                var block = block
                block.payload = decompressed(block.payload, track.compression)
                return block
            }
        }
        return result
    }

    private static func trackEntry(_ reader: inout Reader, _ entry: Element, until limit: Int) -> Track? {
        var number: UInt64 = 0, type: UInt64 = 0
        var codec = "", privateData = Data()
        var language: String?, bcp47: String?, name: String?
        var compression: Compression?
        reader.children(of: entry, until: limit) { reader, child in
            switch child.id {
            case ID.trackNumber: number = reader.unsigned(child)
            case ID.trackType: type = reader.unsigned(child)
            case ID.codecID: codec = reader.string(child)
            case ID.codecPrivate: privateData = reader.bytes(child)
            case ID.language: language = reader.string(child)
            case ID.languageBCP47: bcp47 = reader.string(child)
            case ID.name: name = reader.string(child)
            case ID.contentEncodings: compression = contentCompression(&reader, child, until: limit)
            default: reader.skip(child)
            }
        }
        guard type == subtitleTrackType, number > 0 else { return nil }
        // "und" is Matroska's default when a track has no language.
        let chosen = bcp47 ?? language
        return Track(number: number, codecID: codec, language: chosen == "und" ? nil : chosen,
                     name: name?.isEmpty == false ? name : nil, codecPrivate: privateData, compression: compression)
    }

    private static func contentCompression(_ reader: inout Reader, _ encodings: Element, until limit: Int) -> Compression? {
        var found: Compression?
        reader.children(of: encodings, until: limit) { reader, encoding in
            guard encoding.id == ID.contentEncoding else { reader.skip(encoding); return }
            reader.children(of: encoding, until: limit) { reader, child in
                guard child.id == ID.contentCompression else { reader.skip(child); return }
                var algorithm: UInt64 = 0, settings = Data()
                reader.children(of: child, until: limit) { reader, field in
                    switch field.id {
                    case ID.contentCompAlgo: algorithm = reader.unsigned(field)
                    case ID.contentCompSettings: settings = reader.bytes(field)
                    default: reader.skip(field)
                    }
                }
                found = algorithm == 3 ? .headerStripping(settings) : algorithm == 0 ? .zlib : nil
            }
        }
        return found
    }

    private static func cluster(_ reader: inout Reader, _ cluster: Element, until limit: Int, scale: Double,
                                wanting: Set<UInt64>, into result: inout Result) {
        var clusterTime: Int64 = 0
        let end = cluster.end ?? limit
        while reader.offset < end {
            // A cluster of unknown size ends where the next top-level element starts.
            if cluster.end == nil, let next = reader.peekID(), ID.topLevel.contains(next) { return }
            guard let child = reader.element() else { reader.offset = end; return }
            switch child.id {
            case ID.timestamp:
                clusterTime = Int64(reader.unsigned(child))
            case ID.simpleBlock:
                if let block = block(&reader, child, clusterTime: clusterTime, scale: scale, wanting: wanting) {
                    result.blocks[block.track, default: []].append(Block(start: block.start, duration: nil,
                                                                         payload: block.payload))
                }
            case ID.blockGroup:
                var found: (track: UInt64, start: Double, payload: Data)?
                var duration: UInt64?
                reader.children(of: child, until: end) { reader, field in
                    switch field.id {
                    case ID.block:
                        found = block(&reader, field, clusterTime: clusterTime, scale: scale, wanting: wanting)
                    case ID.blockDuration:
                        duration = reader.unsigned(field)
                    default:
                        reader.skip(field)
                    }
                }
                if let found {
                    result.blocks[found.track, default: []].append(
                        Block(start: found.start, duration: duration.map { Double($0) * scale / 1e9 }, payload: found.payload))
                }
            default:
                reader.skip(child, orTo: end)
            }
        }
    }

    /// A block of one of the wanted tracks: its track, start and payload.
    /// Only the header of other tracks' blocks is read.
    private static func block(_ reader: inout Reader, _ element: Element, clusterTime: Int64, scale: Double,
                              wanting: Set<UInt64>) -> (track: UInt64, start: Double, payload: Data)? {
        let end = element.end ?? reader.offset
        defer { reader.offset = end }
        guard let track = reader.vint(keepMarker: false), wanting.contains(track.value),
              reader.offset + 3 <= end else { return nil }
        let relative = Int16(bitPattern: UInt16(reader.data[reader.offset]) << 8 | UInt16(reader.data[reader.offset + 1]))
        let flags = reader.data[reader.offset + 2]
        // Subtitles are not laced; laced blocks (several frames in one) are skipped.
        guard flags & 0x06 == 0 else { return nil }
        let start = Double(clusterTime + Int64(relative)) * scale / 1e9
        return (track.value, start, reader.data.subdata(in: (reader.offset + 3)..<end))
    }

    private static func decompressed(_ payload: Data, _ compression: Compression?) -> Data {
        switch compression {
        case nil:
            return payload
        case let .headerStripping(header):
            return header + payload
        case .zlib:
            // A zlib stream: a two-byte header, raw deflate, a checksum.
            // Apple's zlib codec reads the raw deflate part.
            var body = payload
            if body.count > 2, body[body.startIndex] & 0x0F == 8,
               (UInt16(body[body.startIndex]) << 8 | UInt16(body[body.startIndex + 1])) % 31 == 0 {
                body = body.dropFirst(2)
            }
            return (try? (body as NSData).decompressed(using: .zlib) as Data) ?? Data()
        }
    }

    // MARK: EBML

    struct Element {
        var id: UInt32
        /// Where the body starts.
        var start: Int
        /// Where it ends; nil for an element of unknown size.
        var end: Int?
    }

    struct Reader {
        let data: Data
        var offset = 0

        /// A variable-length integer: its length is given by the position
        /// of the first set bit. IDs keep that marker; sizes do not.
        mutating func vint(keepMarker: Bool) -> (value: UInt64, length: Int, allOnes: Bool)? {
            guard offset < data.count else { return nil }
            let first = data[offset]
            guard first != 0 else { return nil }
            let length = first.leadingZeroBitCount + 1
            guard length <= 8, offset + length <= data.count else { return nil }
            var value = UInt64(keepMarker ? first : first & (0xFF >> length))
            var allOnes = first & (0xFF >> length) == 0xFF >> length
            for index in 1..<length {
                let byte = data[offset + index]
                value = value << 8 | UInt64(byte)
                allOnes = allOnes && byte == 0xFF
            }
            offset += length
            return (value, length, allOnes)
        }

        func peekID() -> UInt32? {
            var copy = self
            return copy.vint(keepMarker: true).map { UInt32(truncatingIfNeeded: $0.value) }
        }

        mutating func element() -> Element? {
            guard let id = vint(keepMarker: true), id.length <= 4, let size = vint(keepMarker: false) else { return nil }
            let start = offset
            if size.allOnes { return Element(id: UInt32(id.value), start: start, end: nil) }
            guard size.value <= UInt64(data.count - start) else {
                // A truncated file: the element runs to the end.
                return Element(id: UInt32(id.value), start: start, end: data.count)
            }
            return Element(id: UInt32(id.value), start: start, end: start + Int(size.value))
        }

        mutating func skip(_ element: Element, orTo limit: Int? = nil) {
            offset = element.end ?? limit ?? data.count
        }

        mutating func children(of parent: Element, until limit: Int, _ body: (inout Reader, Element) -> Void) {
            let end = parent.end ?? limit
            while offset < end, let child = element() {
                body(&self, child)
                if offset < child.start { offset = child.end ?? end }
            }
            offset = end
        }

        mutating func bytes(_ element: Element) -> Data {
            let end = element.end ?? element.start
            defer { offset = end }
            return data.subdata(in: element.start..<end)
        }

        mutating func unsigned(_ element: Element) -> UInt64 {
            bytes(element).prefix(8).reduce(0) { $0 << 8 | UInt64($1) }
        }

        mutating func string(_ element: Element) -> String {
            String(decoding: bytes(element), as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
    }
}
