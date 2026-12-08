import Foundation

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

    /// The subtitle files beside `video`, by name. The picture half of a
    /// VobSub pair is left out: its .idx stands for both.
    static func sidecars(of video: URL) -> [URL] {
        let folder = video.deletingLastPathComponent()
        guard video.isFileURL else { return [] }
        let base = video.deletingPathExtension().lastPathComponent.lowercased()
        let names = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return names.filter { url in
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            guard name == base || name.hasPrefix(base + "."), isSubtitle(url) else { return false }
            return !(url.pathExtension.lowercased() == "sub" && isBitmap(url))
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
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
        if rest.lowercased().hasPrefix(base.lowercased()) { rest = String(rest.dropFirst(base.count)) }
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
