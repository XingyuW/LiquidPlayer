import Foundation

/// One audio, video or subtitle track of the open media, as an engine
/// reports it.
struct MediaTrack: Identifiable, Equatable, Hashable {
    enum Kind: String {
        case audio
        case video
        case subtitle
    }

    /// The engine's own identifier for the track.
    let id: String
    let kind: Kind
    /// The title the file gives the track, if any.
    var name: String?
    /// The language as the file stores it: an ISO 639 code, a BCP 47 tag,
    /// or occasionally a language name.
    var language: String?
    /// Audio channels, when the engine knows them.
    var channels: Int?
    /// A short codec or format name, such as "AAC", "ALAC" or "PGS".
    var codec: String?
    var isSelected: Bool

    /// The language in the user's own language, or nil when the file gives
    /// none (or "und", undetermined).
    var languageName: String? {
        guard let code = TrackLanguage.normalized(language) else { return nil }
        return Locale.current.localizedString(forLanguageCode: code)
    }

    /// "Mono", "Stereo", "5.1" or "7.1", or "4 channels".
    var channelDescription: String? {
        guard let channels, channels > 0 else { return nil }
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(channels) channels"
        }
    }

    /// What the track menu shows: the language (or the file's title, or
    /// "Track n"), then the title when it adds something.
    func title(number: Int) -> String {
        let main = languageName ?? name ?? "Track \(number)"
        if let name, !name.isEmpty, name != main, !Self.isGenericName(name) {
            return "\(main) – \(name)"
        }
        return main
    }

    /// The channels and codec, such as "5.1 · AAC".
    var detail: String? {
        let parts = [channelDescription, codec].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// libVLC names unnamed tracks "Track 1" and so on.
    private static func isGenericName(_ name: String) -> Bool {
        name.range(of: #"^Track \d+$"#, options: .regularExpression) != nil
    }
}

/// Matching the languages files give their tracks against the languages
/// the user prefers.
enum TrackLanguage {
    /// ISO 639-2 bibliographic codes, which Foundation does not map.
    private static let bibliographic: [String: String] = [
        "alb": "sq", "arm": "hy", "baq": "eu", "bur": "my", "chi": "zh", "cze": "cs",
        "dut": "nl", "fre": "fr", "geo": "ka", "ger": "de", "gre": "el", "ice": "is",
        "mac": "mk", "mao": "mi", "may": "ms", "per": "fa", "rum": "ro", "slo": "sk",
        "tib": "bo", "wel": "cy",
    ]

    /// The two-letter code for a language as a file stores it ("eng",
    /// "en-US", "ger", "English"), or nil when it says nothing.
    static func normalized(_ value: String?) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces).lowercased(), !raw.isEmpty else { return nil }
        if ["und", "mul", "zxx", "mis", "unknown"].contains(raw) { return nil }
        if let code = bibliographic[raw] { return code }
        let base = String(raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        if base.count == 2 || base.count == 3,
           let alpha2 = Locale.LanguageCode(base).identifier(.alpha2) {
            return alpha2
        }
        // A language name, in English or the user's language.
        for code in Locale.LanguageCode.isoLanguageCodes {
            let id = code.identifier
            for locale in [Locale(identifier: "en"), Locale.current]
            where locale.localizedString(forLanguageCode: id)?.lowercased() == raw {
                return code.identifier(.alpha2) ?? id
            }
        }
        return nil
    }

    /// The track in the first of `preferred` (BCP 47 tags or codes, best
    /// first) that any track has, or nil when none matches.
    static func preferredTrack(_ tracks: [MediaTrack], preferred: [String]) -> MediaTrack? {
        for language in preferred {
            guard let wanted = normalized(language) else { continue }
            if let track = tracks.first(where: { normalized($0.language) == wanted }) {
                return track
            }
        }
        return nil
    }
}
