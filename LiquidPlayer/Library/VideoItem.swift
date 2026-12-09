import Foundation
import UniformTypeIdentifiers

/// A video file stored in the app's Documents folder, or a network stream.
struct VideoItem: Identifiable, Hashable {
    let url: URL
    let addedAt: Date
    let fileSize: Int64

    var id: URL { url }
    var title: String { isStream ? NetworkStream.title(of: url) : url.deletingPathExtension().lastPathComponent }
    var fileName: String { url.lastPathComponent }
    /// A network address rather than a file: not kept in the library, and
    /// no resume position or subtitle files.
    var isStream: Bool { !url.isFileURL }

    static func stream(_ url: URL) -> VideoItem {
        VideoItem(url: url, addedAt: .now, fileSize: 0)
    }
}

/// A folder in the library: one the user made, imported, or copied in with
/// the Files app or Finder.
struct FolderItem: Identifiable, Hashable {
    let url: URL
    /// Videos in it and in the folders inside it.
    let videoCount: Int
    /// Its first video by name, for the card's picture.
    let coverVideo: URL?

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// The files the library lists, imports and opens for other apps.
enum VideoFiles {
    /// Types taken besides movies: the system declares ASF (Windows Media)
    /// as a container for sound or video, not as a movie.
    static let otherTypes: [UTType] = [UTType("com.microsoft.advanced-systems-format")].compactMap { $0 }
    static var types: [UTType] { [.movie] + otherTypes }

    static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return types.contains { type.conforms(to: $0) }
    }
}

/// Formats seconds as m:ss or h:mm:ss.
func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
