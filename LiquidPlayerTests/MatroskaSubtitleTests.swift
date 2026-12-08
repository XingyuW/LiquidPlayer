import Foundation
import Testing
@testable import LiquidPlayer

/// Matroska files written byte by byte, with the subtitle tracks the reader
/// has to handle: SubRip, ASS, compressed blocks, clusters of unknown size.
@Suite("Subtitles inside MKV files")
struct MatroskaSubtitleTests {
    // MARK: Writing EBML

    private func size(_ count: Int) -> [UInt8] {
        // Always eight bytes: 0x01 then the size, which every reader accepts.
        [0x01] + (0..<7).reversed().map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) }
    }

    private func element(_ id: UInt32, _ body: [UInt8]) -> [UInt8] {
        let idBytes = withUnsafeBytes(of: id.bigEndian, Array.init).drop { $0 == 0 }
        return Array(idBytes) + size(body.count) + body
    }

    private func element(_ id: UInt32, _ text: String) -> [UInt8] { element(id, Array(text.utf8)) }

    private func element(_ id: UInt32, unsigned value: UInt64) -> [UInt8] {
        element(id, withUnsafeBytes(of: value.bigEndian, Array.init))
    }

    /// An element whose size is "unknown" (all ones), as live recordings write clusters.
    private func unknownSize(_ id: UInt32, _ body: [UInt8]) -> [UInt8] {
        Array(withUnsafeBytes(of: id.bigEndian, Array.init).drop { $0 == 0 }) + [0xFF] + body
    }

    private func block(track: UInt8, at relative: Int16, _ payload: [UInt8]) -> [UInt8] {
        [0x80 | track] + withUnsafeBytes(of: relative.bigEndian, Array.init) + [0x00] + payload
    }

    private func blockGroup(track: UInt8, at relative: Int16, duration: UInt64, _ payload: [UInt8]) -> [UInt8] {
        element(0xA0, element(0xA1, block(track: track, at: relative, payload)) + element(0x9B, unsigned: duration))
    }

    private func trackEntry(_ number: UInt64, type: UInt64 = 0x11, codec: String, language: String? = nil,
                            codecPrivate: String? = nil, encoding: [UInt8] = []) -> [UInt8] {
        var body = element(0xD7, unsigned: number) + element(0x83, unsigned: type) + element(0x86, codec)
        if let language { body += element(0x22B59C, language) }
        if let codecPrivate { body += element(0x63A2, codecPrivate) }
        body += encoding
        return element(0xAE, body)
    }

    private func file(tracks: [[UInt8]], clusters: [[UInt8]]) throws -> URL {
        let header = element(0x1A45DFA3, element(0x4282, "matroska"))
        // Timestamps in milliseconds, the usual scale.
        let info = element(0x1549A966, element(0x2AD7B1, unsigned: 1_000_000))
        let segment = element(0x18538067, info + element(0x1654AE6B, tracks.flatMap { $0 }) + clusters.flatMap { $0 })
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        try Data(header + segment).write(to: url)
        return url
    }

    private func cluster(at time: UInt64, _ children: [UInt8]...) -> [UInt8] {
        element(0x1F43B675, element(0xE7, unsigned: time) + children.flatMap { $0 })
    }

    // MARK: Tests

    @Test func subRipTracksBecomeCuesWithTheirMarkup() throws {
        let url = try file(
            tracks: [trackEntry(1, type: 1, codec: "V_MPEG4/ISO/AVC"), trackEntry(2, codec: "S_TEXT/UTF8", language: "eng")],
            clusters: [cluster(at: 1000,
                               block(track: 1, at: 0, Array(repeating: 0xAB, count: 64)).withSimpleBlockID(),
                               blockGroup(track: 2, at: 500, duration: 2000, Array("Hello <i>there</i>".utf8))),
                       cluster(at: 5000, blockGroup(track: 2, at: 0, duration: 1000, Array("Second".utf8)))])
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(MatroskaSubtitleReader.isMatroska(url))
        let tracks = try MatroskaSubtitleReader.tracks(in: url)
        #expect(tracks.map(\.number) == [2], "only subtitle tracks are listed")
        #expect(tracks.first?.language == "eng")
        let cues = try #require(try MatroskaSubtitleReader.cues(in: url, track: 2))
        #expect(cues == [
            SubtitleCue(start: 1.5, end: 3.5, runs: [.init(text: "Hello "), .init(text: "there", isItalic: true)]),
            SubtitleCue(start: 5, end: 6, text: "Second"),
        ])
    }

    @Test func assTracksKeepTheirStylesAndOverrides() throws {
        let header = """
        [Script Info]
        ScriptType: v4.00+

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H0000FFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,2,2,10,10,10,1
        Style: Sign,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,2,2,8,10,10,10,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        """
        let url = try file(
            tracks: [trackEntry(3, codec: "S_TEXT/ASS", language: "jpn", codecPrivate: header)],
            clusters: [cluster(at: 0,
                               blockGroup(track: 3, at: 1000, duration: 2000, Array("0,0,Default,,0,0,0,,日本語, {\\i1}字幕".utf8)),
                               blockGroup(track: 3, at: 1500, duration: 500, Array("1,0,Sign,,0,0,0,,Top sign".utf8)))])
        defer { try? FileManager.default.removeItem(at: url) }

        let cues = try #require(try MatroskaSubtitleReader.cues(in: url, track: 3))
        #expect(cues.count == 2)
        // Commas in the text stay; the style's yellow (&H0000FFFF is BGR) and
        // the italic override are kept.
        #expect(cues[0].text == "日本語, 字幕")
        #expect(cues[0].start == 1 && cues[0].end == 3)
        #expect(cues[0].runs.first?.color == 0xFFFF00)
        #expect(cues[0].runs.last?.isItalic == true)
        // The "Sign" style is bold and aligned to the top (8).
        #expect(cues[1].text == "Top sign")
        #expect(cues[1].placement == .top)
        #expect(cues[1].runs.first?.isBold == true)
    }

    @Test func compressedBlocksAreExpanded() throws {
        // zlib (algorithm 0): a zlib stream made from Apple's raw deflate.
        let text = Array("Compressed line".utf8)
        let deflated = try (Data(text) as NSData).compressed(using: .zlib) as Data
        let adler = adler32(text)
        let zlibStream = [0x78, 0x9C] + Array(deflated) + withUnsafeBytes(of: adler.bigEndian, Array.init)
        let zlibEncoding = element(0x6D80, element(0x6240, element(0x5034, element(0x4254, unsigned: 0))))
        // Header stripping (algorithm 3): every block lost the same first bytes.
        let strippedEncoding = element(0x6D80, element(0x6240, element(0x5034,
            element(0x4254, unsigned: 3) + element(0x4255, "Strip"))))
        let url = try file(
            tracks: [trackEntry(1, codec: "S_TEXT/UTF8", encoding: zlibEncoding),
                     trackEntry(2, codec: "S_TEXT/UTF8", encoding: strippedEncoding)],
            clusters: [cluster(at: 0, blockGroup(track: 1, at: 0, duration: 1000, zlibStream),
                               blockGroup(track: 2, at: 0, duration: 1000, Array("ped header".utf8)))])
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try MatroskaSubtitleReader.cues(in: url, track: 1)?.map(\.text) == ["Compressed line"])
        #expect(try MatroskaSubtitleReader.cues(in: url, track: 2)?.map(\.text) == ["Stripped header"])
    }

    @Test func clustersOfUnknownSizeAndBlocksWithoutDuration() throws {
        // SimpleBlocks carry no duration: each lasts until the next.
        let url = try file(
            tracks: [trackEntry(1, codec: "S_TEXT/UTF8", language: "und")],
            clusters: [unknownSize(0x1F43B675, element(0xE7, unsigned: 0)
                           + block(track: 1, at: 0, Array("One".utf8)).withSimpleBlockID()
                           + block(track: 1, at: 2000, Array("Two".utf8)).withSimpleBlockID()),
                       cluster(at: 10000, block(track: 1, at: 0, Array("Three".utf8)).withSimpleBlockID())])
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try MatroskaSubtitleReader.tracks(in: url).first?.language == nil, "\"und\" means no language")
        let cues = try #require(try MatroskaSubtitleReader.cues(in: url, track: 1))
        #expect(cues.map(\.text) == ["One", "Two", "Three"])
        #expect(cues.map(\.start) == [0, 2, 10])
        #expect(cues.map(\.end) == [2, 10, 15])
    }

    @Test func pictureTracksAreListedButNotRead() throws {
        let url = try file(tracks: [trackEntry(1, codec: "S_HDMV/PGS", language: "eng")], clusters: [])
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try MatroskaSubtitleReader.tracks(in: url).map(\.isText) == [false])
        #expect(try MatroskaSubtitleReader.cues(in: url, track: 1) == nil)

        let notMatroska = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        try Data("not a matroska file".utf8).write(to: notMatroska)
        defer { try? FileManager.default.removeItem(at: notMatroska) }
        #expect(!MatroskaSubtitleReader.isMatroska(notMatroska))
        #expect(throws: MatroskaSubtitleReader.ReadError.self) { try MatroskaSubtitleReader.tracks(in: notMatroska) }
    }

    private func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        return b << 16 | a
    }
}

private extension Array where Element == UInt8 {
    /// Wraps block bytes as a SimpleBlock element (ID 0xA3).
    func withSimpleBlockID() -> [UInt8] {
        [0xA3, 0x01] + (0..<7).reversed().map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) } + self
    }
}
