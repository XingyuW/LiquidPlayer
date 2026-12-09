import Foundation
import Testing
@testable import LiquidPlayer

@Suite("Subtitle files")
struct SubtitleParserTests {
    private func parse(_ text: String, ext: String = "", frameRate: Double? = nil) throws -> SubtitleParser.Document {
        try SubtitleParser.parse(Data(text.utf8), fileExtension: ext, frameRate: frameRate)
    }

    private func approx(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0005 }

    // MARK: SubRip

    @Test func subRipCuesWithStylingAndMissingBlankLines() throws {
        let document = try parse("""
        1
        00:00:01,000 --> 00:00:02,500
        Hello <i>there</i>
        second line
        2
        00:00:03,000 --> 00:00:04,000
        <font color="#ffff00">Yellow</font> and {\\b1}bold{\\b0}

        3
        01:00:00,5 --> 01:00:01,000
        Late &amp; short
        """, ext: "srt")
        #expect(document.format == .srt)
        #expect(document.cues.count == 3)
        let first = document.cues[0]
        #expect(first.start == 1 && first.end == 2.5)
        #expect(first.text == "Hello there\nsecond line")
        #expect(first.runs.map(\.isItalic) == [false, true, false])
        #expect(document.cues[1].runs.first == SubtitleCue.Run(text: "Yellow", color: 0xFFFF00))
        #expect(document.cues[1].runs.contains { $0.text == "bold" && $0.isBold })
        #expect(approx(document.cues[2].start, 3600.5))
        #expect(document.cues[2].text == "Late & short")
    }

    @Test func subRipWithWindowsLineEndingsAndAByteOrderMark() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("1\r\n00:00:00,100 --> 00:00:00,900\r\nCafé\r\n\r\n".utf8))
        let document = try SubtitleParser.parse(data, fileExtension: "srt")
        #expect(document.cues == [SubtitleCue(start: 0.1, end: 0.9, text: "Café")])
    }

    @Test func legacyEncodingsAreDecoded() throws {
        // "Ça va?" in Windows-1252, which is not valid UTF-8.
        var data = Data("1\n00:00:01,000 --> 00:00:02,000\n".utf8)
        data.append(contentsOf: [0xC7, 0x61, 0x20, 0x76, 0x61, 0x3F, 0x0A])
        #expect(try SubtitleParser.parse(data, fileExtension: "srt").cues.first?.text == "Ça va?")
        // UTF-16 with a byte-order mark.
        var utf16 = Data([0xFF, 0xFE])
        utf16.append("1\n00:00:01,000 --> 00:00:02,000\nこんにちは\n".data(using: .utf16LittleEndian)!)
        #expect(try SubtitleParser.parse(utf16, fileExtension: "srt").cues.first?.text == "こんにちは")
    }

    // MARK: WebVTT

    @Test func webVTTSkipsNotesAndReadsPlacementAndVoices() throws {
        let document = try parse("""
        WEBVTT - with a title

        NOTE a comment
        that spans lines

        STYLE
        ::cue { color: yellow }

        intro
        00:01.000 --> 00:02.000 line:0 align:center
        <v Roger>At the top</v>

        00:00:03.000 --> 00:00:04.250
        <c.loud>Bottom</c> <00:00:03.500>timed <b>bold</b>
        <ruby>漢<rt>かん</rt></ruby>
        """, ext: "vtt")
        #expect(document.format == .webVTT)
        #expect(document.cues.count == 2)
        #expect(document.cues[0].text == "At the top")
        #expect(document.cues[0].placement == .top)
        #expect(document.cues[1].placement == .bottom)
        #expect(document.cues[1].text == "Bottom timed bold\n漢")
        #expect(approx(document.cues[1].end, 4.25))
    }

    // MARK: ASS and SSA

    private let ass = """
    [Script Info]
    ScriptType: v4.00+

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,2,2,10,10,10,1
    Style: Sign,Arial,20,&H0000FFFF,&H000000FF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,2,2,8,10,10,10,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Comment: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,Not shown
    Dialogue: 0,0:00:01.00,0:00:03.50,Default,,0,0,0,,Hello, world\\Nsecond {\\i1}italic{\\i0} line
    Dialogue: 0,0:00:02.00,0:00:04.00,Sign,,0,0,0,,A sign
    Dialogue: 0,0:00:05.00,0:00:06.00,Default,,0,0,0,,{\\an8\\c&H0000FF&}Red at the top
    Dialogue: 0,0:00:07.00,0:00:08.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100{\\p0}
    """

    @Test func assStylesOverridesAndPlacement() throws {
        let document = try parse(ass, ext: "ass")
        #expect(document.format == .ass)
        #expect(document.cues.count == 3)   // the comment and the drawing are left out
        let first = document.cues[0]
        #expect(first.text == "Hello, world\nsecond italic line")
        #expect(first.runs.contains { $0.text == "italic" && $0.isItalic })
        #expect(first.placement == .bottom)
        #expect(approx(first.end, 3.5))
        let sign = document.cues[1]
        #expect(sign.placement == .top)                       // alignment 8
        #expect(sign.runs.first?.color == 0xFFFF00)           // &H0000FFFF is yellow
        #expect(sign.runs.first?.isBold == true)
        let red = document.cues[2]
        #expect(red.placement == .top)
        #expect(red.runs.first?.color == 0xFF0000)
    }

    @Test func ssaUsesItsOwnAlignmentNumbers() throws {
        let document = try parse("""
        [Script Info]
        ScriptType: v4.00

        [V4 Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
        Style: Top,Arial,20,16777215,65535,65535,0,0,-1,1,2,2,6,30,30,10,0,0

        [Events]
        Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: Marked=0,0:00:01.00,0:00:02.00,Top,,0000,0000,0000,,Up here
        """, ext: "ssa")
        #expect(document.format == .ssa)
        #expect(document.cues.first?.placement == .top)       // SSA 6 is top centre
        #expect(document.cues.first?.runs.first?.isItalic == true)
        #expect(document.cues.first?.runs.first?.color == 0xFFFFFF)
    }

    // MARK: Frame and line based formats

    @Test func microDVDUsesTheFileFrameRateAndCodes() throws {
        let document = try parse("""
        {1}{1}25
        {25}{50}{y:i}Italic line|plain line
        {75}{100}{c:$0000FF}Red
        """, ext: "sub")
        #expect(document.format == .microDVD)
        #expect(document.cues.count == 2)
        #expect(document.cues[0].start == 1 && document.cues[0].end == 2)
        #expect(document.cues[0].text == "Italic line\nplain line")
        #expect(document.cues[0].runs.map(\.isItalic) == [true, false])
        #expect(document.cues[1].runs.first?.color == 0xFF0000)
    }

    @Test func microDVDFallsBackToTheVideoRate() throws {
        let document = try parse("{240}{480}Ten seconds", ext: "sub", frameRate: 24)
        #expect(document.cues.first?.start == 10 && document.cues.first?.end == 20)
    }

    @Test func subViewer() throws {
        let document = try parse("""
        [INFORMATION]
        [TITLE]Test
        [END INFORMATION]

        00:00:01.50,00:00:03.00
        First[br]Second
        """, ext: "sub")
        #expect(document.format == .subViewer)
        #expect(document.cues == [SubtitleCue(start: 1.5, end: 3, text: "First\nSecond")])
    }

    @Test func mpl2() throws {
        let document = try parse("[10][25]/Italic|Plain\n[30][]No end", ext: "txt")
        #expect(document.format == .mpl2)
        #expect(document.cues[0].start == 1 && document.cues[0].end == 2.5)
        #expect(document.cues[0].runs.map(\.isItalic) == [true, false])
        #expect(document.cues[0].text == "Italic\nPlain")
        #expect(document.cues[1].start == 3 && document.cues[1].end == 7)
    }

    @Test func tmPlayer() throws {
        let document = try parse("00:00:01:First|line\n00:00:03=Second\n00:01:00:Last", ext: "txt")
        #expect(document.format == .tmPlayer)
        #expect(document.cues.map(\.start) == [1, 3, 60])
        #expect(document.cues.map(\.end) == [3, 8, 65])
        #expect(document.cues[0].text == "First\nline")
    }

    // MARK: Markup formats

    @Test func samiTakesTheFirstLanguageAndBlankSyncsEndCues() throws {
        let document = try parse("""
        <SAMI><HEAD><STYLE>.ENCC {Name: English; lang: en-US;}</STYLE></HEAD><BODY>
        <SYNC Start=1000><P Class=ENCC>Hello<br>there
        <P Class=FRCC>Bonjour
        <SYNC Start=2500><P Class=ENCC>&nbsp;
        <SYNC Start=3000><P Class=ENCC><i>Again</i>
        </BODY></SAMI>
        """, ext: "smi")
        #expect(document.format == .sami)
        #expect(document.cues.count == 2)
        #expect(document.cues[0].start == 1 && document.cues[0].end == 2.5)
        #expect(document.cues[0].text == "Hello\nthere")
        #expect(document.cues[1].runs.first?.isItalic == true)
    }

    @Test func timedTextWithClockFramesOffsetsAndSpans() throws {
        let document = try parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:tts="http://www.w3.org/ns/ttml#styling"
            xmlns:ttp="http://www.w3.org/ns/ttml#parameter" ttp:frameRate="25" ttp:tickRate="10000000">
          <body><div>
            <p begin="00:00:01.000" end="00:00:02.000">Line one<br/>line <span tts:fontStyle="italic">two</span></p>
            <p begin="00:00:03:05" dur="1s">Frames</p>
            <p begin="50000000t" end="5.5s"><span tts:color="#00ff00">Green</span></p>
          </div></body>
        </tt>
        """, ext: "ttml")
        #expect(document.format == .ttml)
        #expect(document.cues.count == 3)
        #expect(document.cues[0].text == "Line one\nline two")
        #expect(document.cues[0].runs.last == SubtitleCue.Run(text: "two", isItalic: true))
        #expect(approx(document.cues[1].start, 3.2) && approx(document.cues[1].end, 4.2))
        #expect(document.cues[2].start == 5 && document.cues[2].end == 5.5)
        #expect(document.cues[2].runs.first?.color == 0x00FF00)
    }

    // MARK: Errors and cues

    @Test func unknownAndEmptyFilesThrow() {
        #expect(throws: SubtitleParser.ParseError.unknownFormat) { try parse("just some words", ext: "srt") }
        #expect(throws: SubtitleParser.ParseError.noCues) { try parse("WEBVTT\n\nNOTE nothing\n", ext: "vtt") }
    }

    @Test func showingCuesAndNextChange() {
        let cues = [SubtitleCue(start: 1, end: 3, text: "a"), SubtitleCue(start: 2, end: 4, text: "b")]
        #expect(cues.showing(at: 0.5).isEmpty)
        #expect(cues.showing(at: 2.5).map(\.text) == ["a", "b"])
        #expect(cues.showing(at: 3).map(\.text) == ["b"])     // the end is exclusive
        #expect(cues.nextChange(after: 0) == 1)
        #expect(cues.nextChange(after: 2) == 3)
        #expect(cues.nextChange(after: 4) == nil)
    }
}

@Suite("Subtitle files beside videos")
struct SubtitleFilesTests {
    @Test("Language and words from the name", arguments: [
        ("Movie.srt", nil, nil), ("Movie.en.srt", "en", nil), ("Movie.eng.forced.srt", "eng", "Forced"),
        ("Movie.English.SDH.ass", "English", "SDH"), ("Movie.pt-BR.vtt", "pt-BR", nil),
        ("Movie.Director Commentary.srt", nil, "Director Commentary"),
    ] as [(String, String?, String?)])
    func describes(file: String, language: String?, name: String?) {
        let video = URL(filePath: "/tmp/Movie.mkv")
        let result = SubtitleFiles.describe(URL(filePath: "/tmp/\(file)"), video: video)
        #expect(result.language == language)
        #expect(result.name == name)
    }

    @Test func findsSidecarsButNotOtherVideosOrVobSubPictures() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Movie.mkv", "Movie.srt", "Movie.fr.ass", "Movie 2.srt", "Movies.srt", "Other.srt",
                     "Movie.idx", "Movie.notes.pdf"] {
            try Data("x".utf8).write(to: folder.appending(path: name))
        }
        try Data([0x00, 0x00, 0x01, 0xBA, 0x44]).write(to: folder.appending(path: "Movie.sub"))
        let names = SubtitleFiles.sidecars(of: folder.appending(path: "Movie.mkv")).map(\.lastPathComponent)
        #expect(names == ["Movie.fr.ass", "Movie.idx", "Movie.srt"])
    }

    private func folder(with names: [String]) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names { try Data("x".utf8).write(to: folder.appending(path: name)) }
        return folder
    }

    @Test("Season and episode in a name", arguments: [
        ("Show.S01E02.1080p", "1-2"), ("show s1.e2", "1-2"), ("Show - S02E10 - Title", "2-10"), ("Show 1x02", "1-2"),
        ("Movie 1920x1080", nil), ("Movie (2019)", nil), ("Classes.e01", nil),
    ] as [(String, String?)])
    func episodes(name: String, episode: String?) {
        #expect(SubtitleFiles.episode(in: name) == episode)
    }

    /// Subtitles named differently from the videos are matched by episode.
    @Test func findsSubtitlesWithTheSameEpisode() throws {
        let folder = try folder(with: ["Show.S01E01.1080p.mkv", "Show.S01E02.1080p.mkv",
                                       "Subs S01E01.en.srt", "Subs S01E01.ja.ass", "Subs S01E02.srt", "Notes.srt"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Show.S01E01.1080p.mkv")
        #expect(SubtitleFiles.sidecars(of: video).map(\.lastPathComponent) == ["Subs S01E01.en.srt", "Subs S01E01.ja.ass"])
        #expect(SubtitleFiles.namedSidecars(of: video).isEmpty, "only files named after it move with it")
    }

    /// A video alone in its folder takes any subtitle file there; one among
    /// others takes only those that match it.
    @Test func aVideoAloneInItsFolderTakesItsSubtitles() throws {
        let alone = try folder(with: ["Film.mkv", "english.srt", "Kill It.ass", "cover.jpg", "readme.txt"])
        defer { try? FileManager.default.removeItem(at: alone) }
        let film = alone.appending(path: "Film.mkv")
        #expect(SubtitleFiles.sidecars(of: film).map(\.lastPathComponent) == ["english.srt", "Kill It.ass"])

        let shared = try folder(with: ["Film.mkv", "Other.mp4", "english.srt"])
        defer { try? FileManager.default.removeItem(at: shared) }
        #expect(SubtitleFiles.sidecars(of: shared.appending(path: "Film.mkv")).isEmpty)
    }

    @Test("Language of a file not named after the video", arguments: [
        ("Subs S01E01.en.srt", "en", "Subs S01E01"), ("english.srt", "english", nil),
        ("Kill It.ass", nil, "Kill It"), ("Show.S01E01.final.ass", nil, "Show.S01E01.final"),
    ] as [(String, String?, String?)])
    func describesLooseFiles(file: String, language: String?, name: String?) {
        let result = SubtitleFiles.describe(URL(filePath: "/tmp/\(file)"), video: URL(filePath: "/tmp/Film.mkv"))
        #expect(result.language == language)
        #expect(result.name == name)
    }

    @Test func pickedFilesAreKeptUnderTheVideoName() {
        let video = URL(filePath: "/nonexistent/Show S01E01.mp4")
        #expect(SubtitleFiles.destination(for: URL(filePath: "/x/english.srt"), video: video).lastPathComponent
                == "Show S01E01.english.srt")
        #expect(SubtitleFiles.destination(for: URL(filePath: "/x/Show S01E01.de.srt"), video: video).lastPathComponent
                == "Show S01E01.de.srt")
    }
}
