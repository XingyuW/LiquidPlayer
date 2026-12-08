import Foundation

/// What a Google Cast receiver can be sent, and how it is described to it.
///
/// The app uses Google's Default Media Receiver, which plays MP4 (H.264,
/// HEVC on newer devices, AAC), WebM, HLS and DASH. A receiver fetches the
/// media itself: a web address is passed on as it is, and a file on the
/// iPad is served to it by `CastMediaServer`.
enum CastMedia {
    /// The content type a receiver is told, or nil when it can't play `url`
    /// (RTSP, SMB and the other schemes only libVLC opens, and containers
    /// such as MKV and AVI).
    static func contentType(for url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if url.isFileURL {
            return fileTypes[ext]
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        if ext.isEmpty { return "video/mp4" }   // a guess the receiver can still refuse
        return streamTypes[ext] ?? fileTypes[ext]
    }

    /// Files the receiver plays. MOV holding H.264 and AAC plays as MP4.
    private static let fileTypes = ["mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/mp4", "webm": "video/webm"]
    private static let streamTypes = ["m3u8": "application/x-mpegURL", "m3u": "application/x-mpegURL",
                                      "mpd": "application/dash+xml"]

    /// Why a video can't be cast, for the player to show.
    static func unsupportedMessage(for url: URL) -> String {
        if !url.isFileURL {
            return "Chromecast plays web addresses (http and https) only, not \(url.scheme?.uppercased() ?? "this") streams."
        }
        let ext = url.pathExtension.uppercased()
        return "Chromecast can’t play \(ext.isEmpty ? "this kind of" : ext) files. It plays MP4, M4V, MOV and WebM videos."
    }
}

/// Writes subtitle cues as a WebVTT file, the text track format Cast
/// receivers read.
enum WebVTTWriter {
    /// `cues` shown `delay` seconds late (negative: early). Cues that would
    /// start before 0 are moved to 0, and ones that end there are left out.
    static func document(_ cues: [SubtitleCue], delay: Double = 0) -> String {
        var text = "WEBVTT\n"
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            let start = max(cue.start + delay, 0)
            let end = cue.end + delay
            guard end > start else { continue }
            let body = cue.runs.map(markup).joined()
                .split(separator: "\n", omittingEmptySubsequences: true).joined(separator: "\n")
            guard !body.isEmpty else { continue }
            text += "\n\(timestamp(start)) --> \(timestamp(end))\n\(body)\n"
        }
        return text
    }

    /// "01:02:03.456".
    static func timestamp(_ seconds: Double) -> String {
        let millis = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", millis / 3_600_000, millis / 60_000 % 60, millis / 1000 % 60, millis % 1000)
    }

    private static func markup(_ run: SubtitleCue.Run) -> String {
        var text = run.text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if run.isUnderlined { text = "<u>\(text)</u>" }
        if run.isItalic { text = "<i>\(text)</i>" }
        if run.isBold { text = "<b>\(text)</b>" }
        return text
    }
}
