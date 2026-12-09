import Foundation
import UniformTypeIdentifiers

/// A subtitle track the player can show: one in the video file, as an
/// engine reports it, or a subtitle file beside the video or added to it.
struct SubtitleTrack: Identifiable, Equatable, Hashable {
    enum Source: Equatable, Hashable {
        /// In the media; `id` is the engine's own identifier.
        case embedded(id: String)
        /// A text subtitle file the app reads and draws.
        case file(URL)
    }

    /// Unique among the video's subtitle tracks.
    let id: String
    let source: Source
    /// The title the file gives the track, or the extra words in a subtitle
    /// file's name ("SDH", "Forced").
    var name: String?
    var language: String?
    /// The format, such as "SRT" or "PGS".
    var format: String?

    init(embedded track: MediaTrack) {
        id = "embedded:\(track.id)"
        source = .embedded(id: track.id)
        name = track.name
        language = track.language
        format = track.codec
    }

    init(file url: URL, name: String?, language: String?, format: String?) {
        id = "file:\(url.lastPathComponent)"
        source = .file(url)
        self.name = name
        self.language = language
        self.format = format
    }

    var languageName: String? {
        guard let code = TrackLanguage.normalized(language) else { return nil }
        return Locale.current.localizedString(forLanguageCode: code)
    }

    /// What the menu shows, as for audio tracks: the language, or the title,
    /// or "Subtitles n", then the title when it adds something.
    func title(number: Int) -> String {
        let main = languageName ?? name ?? "Subtitles \(number)"
        if let name, !name.isEmpty, name != main, name.range(of: #"^Track \d+$"#, options: .regularExpression) == nil {
            return "\(main) – \(name)"
        }
        return main
    }

    /// The format, and "File" for one beside the video.
    var detail: String? {
        switch source {
        case .embedded: format
        case .file: [format, "File"].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

/// Subtitle files beside a video: "Movie.srt", "Movie.en.srt" or
/// "Movie.English.SDH.ass" next to "Movie.mkv".
enum SubtitleFiles {
    /// Text formats the app reads itself.
    static let textExtensions: Set<String> = [
        "srt", "vtt", "webvtt", "ass", "ssa", "sub", "mpl", "mpl2", "smi", "sami", "txt", "tmp", "ttml", "dfxp", "xml",
    ]
    /// Picture-based formats only libVLC can show: Blu-ray PGS (.sup) and
    /// DVD VobSub (an .idx with its .sub).
    static let bitmapExtensions: Set<String> = ["sup", "idx"]

    /// Extensions other files use too (notes, metadata): a file with one is
    /// taken as subtitles only when it is named after a video.
    static let ambiguousExtensions: Set<String> = ["txt", "xml"]

    /// Whether `url` is a subtitle file for one of `videos` (in its folder):
    /// any subtitle file, except that a .txt or .xml has to be named after one.
    static func isSubtitle(_ url: URL, besideVideos videos: [URL]) -> Bool {
        guard isSubtitle(url) else { return false }
        guard ambiguousExtensions.contains(url.pathExtension.lowercased()) else { return true }
        return videos.contains { !named([url], after: $0).isEmpty }
    }

    static func isSubtitle(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return textExtensions.contains(ext) || bitmapExtensions.contains(ext)
    }

    /// Whether `url` holds pictures rather than text. A .sub is a MicroDVD
    /// or SubViewer text file unless it starts like an MPEG stream (the
    /// picture half of a VobSub pair).
    static func isBitmap(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if bitmapExtensions.contains(ext) { return true }
        guard ext == "sub", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4)) ?? Data()
        return head.starts(with: [0x00, 0x00, 0x01, 0xBA])
    }

    /// The subtitle formats the Files pickers offer.
    static let types: [UTType] = textExtensions.union(bitmapExtensions).sorted()
        .compactMap { UTType(filenameExtension: $0) }

    /// The subtitle files that belong to `video`, by name, found in its
    /// folder by the first of these that finds any:
    ///
    /// 1. named after it: "Movie.srt", "Movie.en.srt", "Movie.English.SDH.ass";
    /// 2. with the same episode number in the name ("S01E02" or "1x02"), for a
    ///    season whose subtitles are named differently from its videos;
    /// 3. every subtitle file in the folder, when the video is the only one
    ///    there.
    ///
    /// The picture half of a VobSub pair is left out: its .idx stands for both.
    static func sidecars(of video: URL) -> [URL] {
        guard video.isFileURL else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: video.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let subtitles = files.filter(isSubtitleFile)
        var found = named(subtitles, after: video)
        // The looser rules leave out .txt and .xml files, which are as often
        // notes as subtitles.
        let unambiguous = subtitles.filter { !ambiguousExtensions.contains($0.pathExtension.lowercased()) }
        if found.isEmpty, let episode = episode(in: video.deletingPathExtension().lastPathComponent) {
            found = unambiguous.filter { self.episode(in: $0.deletingPathExtension().lastPathComponent) == episode }
        }
        if found.isEmpty, files.filter(VideoFiles.isVideo).count == 1 {
            found = unambiguous
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Only the subtitle files named after `video` (the first rule above):
    /// the ones that go with it when it moves.
    static func namedSidecars(of video: URL) -> [URL] {
        guard video.isFileURL else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: video.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return named(files.filter(isSubtitleFile), after: video)
    }

    private static func isSubtitleFile(_ url: URL) -> Bool {
        isSubtitle(url) && !(url.pathExtension.lowercased() == "sub" && isBitmap(url))
    }

    static func named(_ subtitles: [URL], after video: URL) -> [URL] {
        let base = video.deletingPathExtension().lastPathComponent.lowercased()
        return subtitles.filter { url in
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            return name == base || name.hasPrefix(base + ".")
        }
    }

    /// The season and episode in a name, as "1-2" for "S01E02", "s1.e2" or
    /// "1x02"; nil when it has none.
    static func episode(in name: String) -> String? {
        let patterns = [#"(?i)(?<![a-z0-9])s(\d{1,2})[ ._-]?e(\d{1,3})(?!\d)"#, #"(?<![0-9])(\d{1,2})x(\d{2,3})(?![0-9])"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
                  let season = Range(match.range(at: 1), in: name).flatMap({ Int(name[$0]) }),
                  let number = Range(match.range(at: 2), in: name).flatMap({ Int(name[$0]) })
            else { continue }
            return "\(season)-\(number)"
        }
        return nil
    }

    /// Words in a subtitle file's name that describe the track rather than
    /// give its language.
    private static let descriptiveWords: Set<String> = ["sdh", "cc", "hi", "forced", "default", "full", "signs", "songs"]

    /// The language and the remaining words of a sidecar's name, from the
    /// part after the video's name: "Movie.en.forced.srt" gives "en" and
    /// "forced".
    static func describe(_ file: URL, video: URL) -> (language: String?, name: String?) {
        let base = video.deletingPathExtension().lastPathComponent
        var rest = file.deletingPathExtension().lastPathComponent
        guard rest.lowercased().hasPrefix(base.lowercased()) else {
            // Found by episode or as the folder's only subtitles: the name is
            // its own. Only a last part after a full stop ("Show S01E02.en"),
            // or a name that is nothing but a language ("English"), gives the
            // language: a title's words can look like one ("Kill It").
            var parts = rest.split(separator: ".").map(String.init)
            guard let last = parts.last, TrackLanguage.normalized(last) != nil else { return (nil, rest) }
            parts.removeLast()
            return (last, parts.isEmpty ? nil : parts.joined(separator: "."))
        }
        rest = String(rest.dropFirst(base.count))
        var language: String?
        var words: [String] = []
        for token in rest.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == " " }).map(String.init) {
            if language == nil, !descriptiveWords.contains(token.lowercased()), TrackLanguage.normalized(token) != nil {
                language = token
            } else {
                words.append(token)
            }
        }
        let name = words.isEmpty ? nil : words.map { $0.count <= 3 ? $0.uppercased() : $0.capitalized }.joined(separator: " ")
        return (language, name)
    }

    /// Where a subtitle file chosen for `video` is kept: beside it, named so
    /// it is found again next time ("Movie.<original name>").
    static func destination(for picked: URL, video: URL) -> URL {
        let base = video.deletingPathExtension().lastPathComponent
        let name = picked.lastPathComponent
        let fileName = name.lowercased().hasPrefix(base.lowercased() + ".") ? name : "\(base).\(name)"
        return VideoLibrary.uniqueDestination(for: fileName, in: video.deletingLastPathComponent())
    }
}
