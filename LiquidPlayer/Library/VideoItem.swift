import Foundation

/// A video file stored in the app's Documents folder.
struct VideoItem: Identifiable, Hashable {
    let url: URL
    let addedAt: Date
    let fileSize: Int64

    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }
    var fileName: String { url.lastPathComponent }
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
