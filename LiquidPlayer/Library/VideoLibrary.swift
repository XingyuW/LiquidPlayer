import Foundation
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Owns the list of videos. Videos live directly in the app's Documents folder,
/// so they also appear in the Files app ("On My iPad > Liquid Player") and in
/// Finder when the iPad is connected to a Mac.
@MainActor
@Observable
final class VideoLibrary {
    private(set) var videos: [VideoItem] = []
    private(set) var isImporting = false
    var importError: String?

    /// Resume positions in seconds, keyed by file name.
    private(set) var progress: [String: Double] {
        didSet { UserDefaults.standard.set(progress, forKey: Self.progressKey) }
    }

    let folder: URL = URL.documentsDirectory
    private static let progressKey = "playbackProgress"

    init() {
        progress = UserDefaults.standard.dictionary(forKey: Self.progressKey) as? [String: Double] ?? [:]
        reload()
    }

    // MARK: Listing

    func reload() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )) ?? []

        videos = urls.compactMap { url -> VideoItem? in
            guard VideoFiles.isVideo(url) else { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            guard values?.isRegularFile ?? true else { return nil }
            return VideoItem(
                url: url,
                addedAt: values?.creationDate ?? .distantPast,
                fileSize: Int64(values?.fileSize ?? 0)
            )
        }
        .sorted { $0.addedAt > $1.addedAt }
    }

    // MARK: Importing

    /// Files chosen in the Files picker (security-scoped, copied in).
    func importFromFiles(_ urls: [URL]) async {
        await ingest(urls, move: false)
    }

    /// Videos chosen in the Photos picker.
    func importFromPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        var temporary: [URL] = []
        for item in items {
            if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                temporary.append(movie.url)
            }
        }
        if temporary.count < items.count {
            importError = "\(items.count - temporary.count) video(s) could not be loaded from Photos."
        }
        guard !temporary.isEmpty else {
            isImporting = false
            return
        }
        await ingest(temporary, move: true)
    }

    /// Copies or moves files into the library on a background thread, and
    /// returns the names they were given.
    @discardableResult
    func ingest(_ urls: [URL], move: Bool) async -> [String] {
        guard !urls.isEmpty else { return [] }
        isImporting = true
        let folder = self.folder

        let (added, failed) = await Task.detached(priority: .userInitiated) { () -> ([String], [String]) in
            var added: [String] = []
            var failed: [String] = []
            let fm = FileManager.default
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let destination = VideoLibrary.uniqueDestination(for: url.lastPathComponent, in: folder)
                do {
                    if move {
                        try fm.moveItem(at: url, to: destination)
                    } else {
                        try fm.copyItem(at: url, to: destination)
                    }
                    added.append(destination.lastPathComponent)
                } catch {
                    failed.append(url.lastPathComponent)
                }
            }
            return (added, failed)
        }.value

        if !failed.isEmpty {
            importError = "Could not import: " + failed.joined(separator: ", ")
        }
        isImporting = false
        reload()
        return added
    }

    /// A video another app asked Liquid Player to open (Open in, Share, or a
    /// tap in Files). One already in the library plays where it is; any
    /// other is copied in first. Nil when it isn't a video or can't be copied.
    func openExternal(_ url: URL) async -> VideoItem? {
        guard url.isFileURL, VideoFiles.isVideo(url) else {
            importError = "“\(url.lastPathComponent)” isn’t a video Liquid Player can open."
            return nil
        }
        let inLibrary = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            == folder.resolvingSymlinksInPath().standardizedFileURL
        let name = inLibrary ? url.lastPathComponent : await ingest([url], move: false).first
        reload()
        return videos.first { $0.fileName == name }
    }

    /// Returns "name.mp4", or "name 2.mp4" etc. if that name is taken.
    nonisolated static func uniqueDestination(for fileName: String, in folder: URL) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = folder.appending(path: fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = folder.appending(path: name)
            index += 1
        }
        return candidate
    }

    // MARK: Editing

    func delete(_ video: VideoItem) {
        try? FileManager.default.removeItem(at: video.url)
        progress[video.fileName] = nil
        reload()
    }

    // MARK: Resume positions

    func resumeTime(for video: VideoItem) -> Double {
        progress[video.fileName] ?? 0
    }

    func saveProgress(for video: VideoItem, time: Double, duration: Double) {
        let finished = duration > 0 && time > duration - 5
        if finished || time < 5 || !time.isFinite {
            progress[video.fileName] = nil
        } else {
            progress[video.fileName] = time
        }
    }
}

/// Receives a video file from the Photos picker or a drag and drop, copying it
/// into a unique temporary folder so the original file name is kept.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appending(path: received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedMovie(url: destination)
        }
    }
}
