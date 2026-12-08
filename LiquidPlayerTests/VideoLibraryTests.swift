import Foundation
import UniformTypeIdentifiers
import Testing
@testable import LiquidPlayer

/// `VideoLibrary` always works on the app's Documents folder and
/// `UserDefaults.standard`. These tests run inside the test host app, so they
/// empty both before each test and run one at a time.
@MainActor
@Suite("VideoLibrary", .serialized)
struct VideoLibraryTests {
    let documents = URL.documentsDirectory
    let scratch: URL
    static let progressKey = "playbackProgress"

    init() throws {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? [] {
            try fm.removeItem(at: url)
        }
        UserDefaults.standard.removeObject(forKey: Self.progressKey)
        scratch = fm.temporaryDirectory.appending(path: "LibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    @discardableResult
    private func write(_ name: String, in folder: URL? = nil, contents: String = "video", created: Date? = nil) throws -> URL {
        let url = (folder ?? documents).appending(path: name)
        try Data(contents.utf8).write(to: url)
        if let created {
            try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path(percentEncoded: false))
        }
        return url
    }

    private func contents(of url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func storedProgress() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: Self.progressKey) as? [String: Double] ?? [:]
    }

    // MARK: saveProgress / resumeTime

    @Test func progressBelowFiveSecondsIsNotStored() {
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: 4.99, duration: 120)
        #expect(library.resumeTime(for: video) == 0)
        #expect(library.progress["clip.mp4"] == nil)
        #expect(storedProgress()["clip.mp4"] == nil)
    }

    @Test func progressInRangeIsStoredAndPersisted() {
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: 5, duration: 120)       // lower bound is inclusive
        #expect(library.resumeTime(for: video) == 5)
        library.saveProgress(for: video, time: 61.5, duration: 120)
        #expect(library.resumeTime(for: video) == 61.5)
        library.saveProgress(for: video, time: 115, duration: 120)     // exactly duration - 5 is not finished
        #expect(library.resumeTime(for: video) == 115)
        #expect(storedProgress()["clip.mp4"] == 115)
        // A new library instance (as after a relaunch) reads the same value.
        #expect(VideoLibrary().resumeTime(for: video) == 115)
    }

    @Test func nearTheEndCountsAsFinishedAndClears() {
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: 60, duration: 120)
        #expect(library.resumeTime(for: video) == 60)
        library.saveProgress(for: video, time: 115.01, duration: 120)
        #expect(library.resumeTime(for: video) == 0)
        #expect(library.progress["clip.mp4"] == nil)
        #expect(storedProgress()["clip.mp4"] == nil)
    }

    @Test func earlyTimeClearsAnEarlierEntry() {
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: 60, duration: 120)
        library.saveProgress(for: video, time: 2, duration: 120)
        #expect(library.progress["clip.mp4"] == nil)
    }

    @Test(arguments: [Double.nan, Double.infinity, -Double.infinity])
    func nonFiniteTimeIsNeverStored(_ time: Double) {
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: time, duration: 120)
        #expect(library.progress["clip.mp4"] == nil)
        library.saveProgress(for: video, time: 30, duration: 120)
        library.saveProgress(for: video, time: time, duration: 120)
        #expect(library.progress["clip.mp4"] == nil)
        #expect(!library.progress.values.contains { !$0.isFinite })
        #expect(!storedProgress().values.contains { !$0.isFinite })
    }

    @Test func unknownDurationStillStoresMidTimes() {
        // AVFoundation reports an unknown duration as 0 here (PlayerController maps NaN to 0).
        let library = VideoLibrary()
        let video = VideoItem(url: documents.appending(path: "clip.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: video, time: 42, duration: 0)
        #expect(library.resumeTime(for: video) == 42)
    }

    @Test func progressIsKeyedPerFile() {
        let library = VideoLibrary()
        let a = VideoItem(url: documents.appending(path: "a.mp4"), addedAt: .now, fileSize: 0)
        let b = VideoItem(url: documents.appending(path: "b.mp4"), addedAt: .now, fileSize: 0)
        library.saveProgress(for: a, time: 30, duration: 120)
        #expect(library.resumeTime(for: a) == 30)
        #expect(library.resumeTime(for: b) == 0)
    }

    @Test func deletingAVideoRemovesFileAndProgress() throws {
        try write("keep.mp4")
        try write("gone.mp4")
        let library = VideoLibrary()
        let gone = try #require(library.videos.first { $0.fileName == "gone.mp4" })
        let keep = try #require(library.videos.first { $0.fileName == "keep.mp4" })
        library.saveProgress(for: gone, time: 30, duration: 120)
        library.saveProgress(for: keep, time: 40, duration: 120)

        library.delete(gone)

        #expect(!exists(gone.url))
        #expect(library.progress["gone.mp4"] == nil)
        #expect(storedProgress()["gone.mp4"] == nil)
        #expect(library.resumeTime(for: keep) == 40)
        #expect(library.videos.map(\.fileName) == ["keep.mp4"])
    }

    // MARK: reload

    @Test func reloadListsMoviesNewestFirstAndSkipsOthers() throws {
        let now = Date()
        try write("old.mp4", created: now.addingTimeInterval(-3 * 86_400))
        try write("middle.mov", created: now.addingTimeInterval(-2 * 86_400))
        try write("new.m4v", created: now.addingTimeInterval(-1 * 86_400))
        try write("notes.txt")
        try write("cover.jpg")
        try write("audio.m4a")
        try write(".hidden.mp4")
        try write("no extension")
        try FileManager.default.createDirectory(at: documents.appending(path: "Folder.mp4"), withIntermediateDirectories: true)

        let library = VideoLibrary()
        #expect(library.videos.map(\.fileName) == ["new.m4v", "middle.mov", "old.mp4"])
        #expect(library.videos.map(\.title) == ["new", "middle", "old"])
        #expect(library.videos.allSatisfy { $0.fileSize == 5 })
    }

    /// iPadOS has no built-in Matroska type, so the app declares one in
    /// Info.plist (UTImportedTypeDeclarations). Without it `.mkv` resolves to
    /// a dynamic type that is not a movie and the file is never listed.
    @Test func matroskaFilesAreListed() throws {
        let type = try #require(UTType(filenameExtension: "mkv"))
        #expect(type.identifier == "org.matroska.mkv")
        #expect(type.conforms(to: .movie))

        let now = Date()
        try write("older.mp4", created: now.addingTimeInterval(-86_400))
        try write("Matroska Clip.mkv", created: now)
        let library = VideoLibrary()
        #expect(library.videos.map(\.fileName) == ["Matroska Clip.mkv", "older.mp4"])
        #expect(library.videos.first?.title == "Matroska Clip")
    }

    @Test func reloadPicksUpFilesAddedLater() throws {
        let library = VideoLibrary()
        #expect(library.videos.isEmpty)
        try write("later.mp4")
        library.reload()
        #expect(library.videos.map(\.fileName) == ["later.mp4"])
    }

    // MARK: ingest

    @Test func copyModeKeepsSource() async throws {
        let source = try write("copied.mp4", in: scratch, contents: "copy me")
        let library = VideoLibrary()
        await library.ingest([source], move: false)
        #expect(exists(source))
        #expect(try contents(of: documents.appending(path: "copied.mp4")) == "copy me")
        #expect(library.videos.map(\.fileName) == ["copied.mp4"])
        #expect(library.importError == nil)
        #expect(library.isImporting == false)
    }

    @Test func moveModeRemovesSource() async throws {
        let source = try write("moved.mp4", in: scratch, contents: "move me")
        let library = VideoLibrary()
        await library.ingest([source], move: true)
        #expect(!exists(source))
        #expect(try contents(of: documents.appending(path: "moved.mp4")) == "move me")
        #expect(library.importError == nil)
    }

    @Test(arguments: [false, true])
    func nameClashNeverOverwrites(move: Bool) async throws {
        try write("clip.mp4", contents: "ORIGINAL")
        let first = try write("clip.mp4", in: scratch, contents: "FIRST")
        let library = VideoLibrary()

        await library.ingest([first], move: move)
        #expect(try contents(of: documents.appending(path: "clip.mp4")) == "ORIGINAL")
        #expect(try contents(of: documents.appending(path: "clip 2.mp4")) == "FIRST")

        let secondFolder = scratch.appending(path: "second", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        let second = try write("clip.mp4", in: secondFolder, contents: "SECOND")
        await library.ingest([second], move: move)
        #expect(try contents(of: documents.appending(path: "clip.mp4")) == "ORIGINAL")
        #expect(try contents(of: documents.appending(path: "clip 2.mp4")) == "FIRST")
        #expect(try contents(of: documents.appending(path: "clip 3.mp4")) == "SECOND")
        #expect(Set(library.videos.map(\.fileName)) == ["clip.mp4", "clip 2.mp4", "clip 3.mp4"])
    }

    @Test func failedItemIsReportedWithoutStoppingOthers() async throws {
        let good1 = try write("good one.mp4", in: scratch)
        let missing = scratch.appending(path: "missing.mp4")
        let good2 = try write("good two.mov", in: scratch)
        let library = VideoLibrary()

        await library.ingest([good1, missing, good2], move: false)

        #expect(Set(library.videos.map(\.fileName)) == ["good one.mp4", "good two.mov"])
        let message = try #require(library.importError)
        #expect(message.contains("missing.mp4"))
        #expect(!message.contains("good"))
        #expect(library.isImporting == false)
    }

    @Test func emptyIngestDoesNothing() async {
        let library = VideoLibrary()
        await library.ingest([], move: true)
        #expect(library.videos.isEmpty)
        #expect(library.importError == nil)
        #expect(library.isImporting == false)
    }

    /// A video another app opens in Liquid Player.
    @Test func videosOpenedFromOtherAppsAreCopiedInOrPlayedWhereTheyAre() async throws {
        let library = VideoLibrary()
        let outside = URL.temporaryDirectory.appending(path: "OpenExternal-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }

        let source = outside.appending(path: "From Files.mp4")
        try DebugTestHooks.writeVideo(to: source, seconds: 1, type: .mp4, seed: 3)
        let copied = try #require(await library.openExternal(source))
        defer { library.delete(copied) }
        #expect(copied.url.deletingLastPathComponent().standardizedFileURL.path
            == library.folder.standardizedFileURL.path, "copied into the library")
        #expect(copied.title.hasPrefix("From Files"))
        #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)), "the original stays")

        // One already in the library is not copied again.
        let count = library.videos.count
        let again = try #require(await library.openExternal(copied.url))
        #expect(again.url.lastPathComponent == copied.url.lastPathComponent)
        #expect(library.videos.count == count)

        let text = outside.appending(path: "notes.txt")
        try Data("hi".utf8).write(to: text)
        #expect(await library.openExternal(text) == nil)
        #expect(library.importError != nil)
    }
}
