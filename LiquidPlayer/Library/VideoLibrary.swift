import Foundation
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Owns the list of videos and folders. They live in the app's Documents
/// folder, so they also appear in the Files app ("On My iPhone/iPad >
/// Liquid Player") and in Finder when the device is connected to a Mac.
/// Folders made there, or copied in, are folders in the library too.
@MainActor
@Observable
final class VideoLibrary {
    /// Every video, in every folder, by name as Finder sorts them.
    private(set) var videos: [VideoItem] = []
    /// Every folder, at every depth.
    private(set) var folders: [FolderItem] = []
    private(set) var isImporting = false
    var importError: String?
    /// Set when a folder could not be made, renamed, deleted or moved into.
    var folderError: String?

    /// Resume positions in seconds, keyed by the video's path in the
    /// library ("Movie.mkv", or "Season 1/Episode 1.mkv" in a folder).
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
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey, .isDirectoryKey]
        var found: [VideoItem] = []
        var directories: [URL] = []
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = walker?.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                directories.append(url)
            } else if VideoFiles.isVideo(url), values?.isRegularFile ?? true {
                found.append(VideoItem(url: url, addedAt: values?.creationDate ?? .distantPast,
                                       fileSize: Int64(values?.fileSize ?? 0)))
            }
        }
        videos = found.sorted(by: Self.byName)

        let videoParts = videos.map { Self.components($0.url) }
        folders = directories.map { directory in
            let parts = Self.components(directory)
            let inside = videos.indices.filter { videoParts[$0].starts(with: parts) }
            return FolderItem(url: directory, videoCount: inside.count, coverVideo: inside.first.map { videos[$0].url })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Finder's order: case and accents aside, and numbers by their value,
    /// so "Episode 2" comes before "Episode 10". The title decides first,
    /// so "Episode 1" comes before "Episode 1 Part 2" whatever their
    /// extensions; then the file name, then the folder, so the order is the
    /// same every time.
    nonisolated static func byName(_ a: VideoItem, _ b: VideoItem) -> Bool {
        for (x, y) in [(a.title, b.title), (a.url.lastPathComponent, b.url.lastPathComponent), (a.url.path, b.url.path)] {
            let order = x.localizedStandardCompare(y)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return false
    }

    /// The videos directly in `folder`, by name.
    func videos(in folder: URL) -> [VideoItem] {
        let parts = Self.components(folder)
        return videos.filter { Self.components($0.url).dropLast() == parts[...] }
    }

    /// The folders directly in `folder`, by name.
    func folders(in folder: URL) -> [FolderItem] {
        let parts = Self.components(folder)
        return folders.filter { Self.components($0.url).dropLast() == parts[...] }
    }

    /// The videos in `folder` and in every folder inside it.
    func videos(under folder: URL) -> [VideoItem] {
        let parts = Self.components(folder)
        return videos.filter { Self.components($0.url).starts(with: parts) }
    }

    /// The folders inside `folder`, at every depth.
    func folders(under folder: URL) -> [FolderItem] {
        let parts = Self.components(folder)
        return folders.filter { item in
            let own = Self.components(item.url)
            return own.count > parts.count && own.starts(with: parts)
        }
    }

    /// Where `url` is in the library, as "Season 1/Episode 1.mkv"; empty for
    /// the library itself, nil for a place outside it.
    func relativePath(of url: URL) -> String? {
        let root = Self.components(folder)
        let parts = Self.components(url)
        guard parts.starts(with: root) else { return nil }
        return parts.dropFirst(root.count).joined(separator: "/")
    }

    /// Path components with symbolic links resolved, so "/var" and
    /// "/private/var" compare equal (the Documents folder is under both).
    nonisolated static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    }

    // MARK: Importing

    /// Files and folders chosen in the Files picker (security-scoped, copied
    /// in). A folder brings its videos and subtitle files, in their folders.
    func importFromFiles(_ urls: [URL], into destination: URL? = nil) async {
        await ingest(urls, move: false, into: destination)
    }

    /// Videos chosen in the Photos picker.
    func importFromPhotos(_ items: [PhotosPickerItem], into destination: URL? = nil) async {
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
        await ingest(temporary, move: true, into: destination)
    }

    /// Copies or moves files into the library (into `destination`, or the
    /// top level) on a background thread, and returns the names they were
    /// given. A folder is copied with the videos and subtitle files in it,
    /// and nothing else.
    @discardableResult
    func ingest(_ urls: [URL], move: Bool, into destination: URL? = nil) async -> [String] {
        guard !urls.isEmpty else { return [] }
        isImporting = true
        let folder = destination ?? self.folder

        let (added, failed) = await Task.detached(priority: .userInitiated) { () -> ([String], [String]) in
            var added: [String] = []
            var failed: [String] = []
            let fm = FileManager.default
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                let destination = VideoLibrary.uniqueDestination(for: url.lastPathComponent, in: folder)
                do {
                    if isFolder {
                        guard try VideoLibrary.copyMedia(from: url, to: destination) > 0 else {
                            try? fm.removeItem(at: destination)
                            failed.append("\(url.lastPathComponent) (no videos in it)")
                            continue
                        }
                    } else if move {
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

    /// Copies the videos and subtitle files in `source`, and in the folders
    /// inside it, to `destination`, keeping the folders they are in. Returns
    /// how many videos were copied.
    nonisolated static func copyMedia(from source: URL, to destination: URL) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        var copied = 0
        let walker = fm.enumerator(atPath: source.path(percentEncoded: false))
        while let relative = walker?.nextObject() as? String {
            let parts = relative.split(separator: "/").map(String.init)
            guard !parts.contains(where: { $0.hasPrefix(".") }) else { continue }
            let file = source.appending(path: relative)
            let isVideo = VideoFiles.isVideo(file)
            guard (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true else { continue }
            if !isVideo {
                let siblings = (try? fm.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
                guard SubtitleFiles.isSubtitle(file, besideVideos: siblings.filter(VideoFiles.isVideo)) else { continue }
            }
            var target = destination
            for part in parts.dropLast() { target.append(path: part, directoryHint: .isDirectory) }
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: target.appending(path: file.lastPathComponent))
            if isVideo { copied += 1 }
        }
        return copied
    }

    /// A video another app asked Liquid Player to open (Open in, Share, or a
    /// tap in Files). One already in the library, in any folder, plays where
    /// it is; any other is copied in first. Nil when it isn't a video or
    /// can't be copied.
    func openExternal(_ url: URL) async -> VideoItem? {
        guard url.isFileURL, VideoFiles.isVideo(url) else {
            importError = "“\(url.lastPathComponent)” isn’t a video Liquid Player can open."
            return nil
        }
        let target: URL
        if relativePath(of: url) != nil {
            target = url
        } else if let name = await ingest([url], move: false).first {
            target = folder.appending(path: name)
        } else {
            return nil
        }
        reload()
        let parts = Self.components(target)
        return videos.first { Self.components($0.url) == parts }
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
        let key = progressKey(for: video)
        try? FileManager.default.removeItem(at: video.url)
        progress[key] = nil
        reload()
    }

    // MARK: Folders

    /// A folder name the user typed, trimmed; nil (with `folderError` set)
    /// when it can't be one.
    private func folderName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            folderError = "Enter a name for the folder."
        } else if name.contains("/") || name.contains(":") {
            folderError = "A folder name can’t contain “/” or “:”."
        } else if name.hasPrefix(".") {
            folderError = "A folder name can’t start with a full stop."
        } else {
            return name
        }
        return nil
    }

    /// Makes a folder named `typed` in `parent`. Returns it, or nil with
    /// `folderError` set.
    @discardableResult
    func createFolder(named typed: String, in parent: URL) -> URL? {
        guard let name = folderName(typed) else { return nil }
        let url = parent.appending(path: name, directoryHint: .isDirectory)
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            folderError = "There is already something named “\(name)” here."
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } catch {
            folderError = "Couldn’t make “\(name)”: \(error.localizedDescription)"
            return nil
        }
        reload()
        return url
    }

    /// Renames a folder, keeping the saved positions of the videos in it.
    @discardableResult
    func rename(_ item: FolderItem, to typed: String) -> Bool {
        guard let name = folderName(typed) else { return false }
        guard name != item.name else { return true }
        let target = item.url.deletingLastPathComponent().appending(path: name, directoryHint: .isDirectory)
        guard !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) else {
            folderError = "There is already something named “\(name)” here."
            return false
        }
        let oldPrefix = (relativePath(of: item.url) ?? item.name) + "/"
        do {
            try FileManager.default.moveItem(at: item.url, to: target)
        } catch {
            folderError = "Couldn’t rename “\(item.name)”: \(error.localizedDescription)"
            return false
        }
        let newPrefix = (relativePath(of: target) ?? name) + "/"
        var moved = progress
        for (key, time) in progress where key.hasPrefix(oldPrefix) {
            moved[key] = nil
            moved[newPrefix + key.dropFirst(oldPrefix.count)] = time
        }
        progress = moved
        reload()
        return true
    }

    /// Deletes a folder and everything in it.
    func delete(_ item: FolderItem) {
        let prefix = (relativePath(of: item.url) ?? item.name) + "/"
        do {
            try FileManager.default.removeItem(at: item.url)
        } catch {
            folderError = "Couldn’t delete “\(item.name)”: \(error.localizedDescription)"
            return
        }
        progress = progress.filter { !$0.key.hasPrefix(prefix) }
        reload()
    }

    /// Moves a video into `destination`, with the subtitle files named after
    /// it and its saved position.
    func move(_ video: VideoItem, to destination: URL) {
        guard Self.components(video.url.deletingLastPathComponent()) != Self.components(destination) else { return }
        let fm = FileManager.default
        let subtitles = SubtitleFiles.namedSidecars(of: video.url)
        let key = progressKey(for: video)
        let target = Self.uniqueDestination(for: video.fileName, in: destination)
        do {
            try fm.moveItem(at: video.url, to: target)
        } catch {
            folderError = "Couldn’t move “\(video.title)”: \(error.localizedDescription)"
            return
        }
        // "Movie.en.srt" goes with "Movie.mkv", renamed if the video was.
        let oldBase = video.url.deletingPathExtension().lastPathComponent
        let newBase = target.deletingPathExtension().lastPathComponent
        for file in subtitles {
            let rest = file.lastPathComponent.dropFirst(oldBase.count)
            try? fm.moveItem(at: file, to: Self.uniqueDestination(for: newBase + rest, in: destination))
        }
        if let saved = progress[key] {
            progress[key] = nil
            progress[relativePath(of: target) ?? target.lastPathComponent] = saved
        }
        reload()
    }

    // MARK: Resume positions

    private func progressKey(for video: VideoItem) -> String {
        relativePath(of: video.url) ?? video.fileName
    }

    func resumeTime(for video: VideoItem) -> Double {
        progress[progressKey(for: video)] ?? 0
    }

    func saveProgress(for video: VideoItem, time: Double, duration: Double) {
        let key = progressKey(for: video)
        let finished = duration > 0 && time > duration - 5
        if finished || time < 5 || !time.isFinite {
            progress[key] = nil
        } else {
            progress[key] = time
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
