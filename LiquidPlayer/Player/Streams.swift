import CoreGraphics
import Foundation

/// Network streams: which addresses the player opens, and the qualities an
/// HLS stream offers.
enum NetworkStream {
    /// Schemes the player opens. http and https go to AVFoundation first
    /// (HLS, MP4, MOV), with libVLC as the fallback; the rest only libVLC
    /// plays.
    static let schemes: Set<String> = ["http", "https", "rtsp", "rtsps", "rtmp", "rtmps", "rtp", "udp", "mms", "mmsh",
                                       "srt", "ftp", "sftp", "smb"]

    /// The stream address typed or pasted, or nil when it isn't one. A bare
    /// host ("example.com/live.m3u8") is taken as https.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(), schemes.contains(scheme),
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// Whether `url` is an HLS playlist, by its name.
    static func isHLS(_ url: URL) -> Bool {
        ["m3u8", "m3u"].contains(url.pathExtension.lowercased())
    }

    /// A name for the stream: its file name, or the host for names that say
    /// nothing ("index.m3u8", "master.m3u8", "playlist.m3u8").
    static func title(of url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let generic: Set<String> = ["", "/", "index", "master", "playlist", "main", "stream", "live", "prog_index"]
        if generic.contains(name.lowercased()) { return url.host() ?? url.absoluteString }
        return name.removingPercentEncoding ?? name
    }
}

/// One variant of an HLS stream: an `EXT-X-STREAM-INF` entry of the
/// multivariant ("master") playlist.
struct StreamVariant: Equatable {
    var bandwidth: Int
    var resolution: CGSize?
    var frameRate: Double?
    var uri: String
}

enum HLSPlaylist {
    /// The variants of a multivariant playlist; empty for a media playlist
    /// (one quality only) or text that isn't a playlist.
    static func variants(in text: String) -> [StreamVariant] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { return [] }
        var result: [StreamVariant] = []
        var pending: [String: String]?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if let info = pending, !line.isEmpty, !line.hasPrefix("#") {
                pending = nil
                guard let bandwidth = info["BANDWIDTH"].flatMap(Int.init) else { continue }
                var resolution: CGSize?
                if let parts = info["RESOLUTION"]?.lowercased().split(separator: "x"), parts.count == 2,
                   let width = Double(parts[0]), let height = Double(parts[1]) {
                    resolution = CGSize(width: width, height: height)
                }
                result.append(StreamVariant(bandwidth: bandwidth, resolution: resolution,
                                            frameRate: info["FRAME-RATE"].flatMap(Double.init), uri: line))
            }
        }
        return result
    }

    /// `KEY=value,KEY="quoted, value"` pairs.
    static func attributes(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = "", value = "", readingKey = true, quoted = false
        func finish() {
            if !key.isEmpty { result[key.trimmingCharacters(in: .whitespaces)] = value }
            key = ""; value = ""; readingKey = true
        }
        for character in text {
            if readingKey {
                if character == "=" { readingKey = false } else if character != "," { key.append(character) }
            } else if character == "\"" {
                quoted.toggle()
            } else if character == ",", !quoted {
                finish()
            } else {
                value.append(character)
            }
        }
        finish()
        return result
    }

    /// Downloads the playlist at `url` and reads its variants. Empty when it
    /// can't be read or offers one quality.
    static func load(_ url: URL, session: URLSession = .shared) async -> [StreamVariant] {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let text = String(data: data, encoding: .utf8) else { return [] }
        return variants(in: text)
    }
}

/// A choice in the player's Quality menu: the highest picture height to
/// play, and the bit rate of the best variant at that height.
struct StreamQuality: Hashable, Identifiable {
    let height: Int
    let bitRate: Int

    var id: Int { height }
    /// "1080p".
    var title: String { "\(height)p" }
    /// "5.2 Mbps".
    var detail: String {
        let megabits = Double(bitRate) / 1_000_000
        return megabits >= 1 ? "\(megabits.formatted(.number.precision(.fractionLength(1)))) Mbps"
                             : "\(Int((Double(bitRate) / 1000).rounded())) kbps"
    }

    /// One choice per picture height, highest first, each with the best bit
    /// rate offered at that height. Fewer than two heights give no choices.
    static func choices(from variants: [StreamVariant]) -> [StreamQuality] {
        var best: [Int: Int] = [:]
        for variant in variants {
            guard let height = variant.resolution.map({ Int($0.height.rounded()) }), height > 0 else { continue }
            best[height] = max(best[height] ?? 0, variant.bandwidth)
        }
        guard best.count > 1 else { return [] }
        return best.map { StreamQuality(height: $0.key, bitRate: $0.value) }.sorted { $0.height > $1.height }
    }

    /// The largest picture to allow, for a video of this height: wide enough
    /// for any shape up to 21:9.
    var maximumResolution: CGSize { CGSize(width: Double(height) * 21 / 9, height: Double(height)) }
}
