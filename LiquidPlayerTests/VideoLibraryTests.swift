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

    @Test func reloadListsMoviesByNameAndSkipsOthers() throws {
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
        // By name, whenever they were added.
        #expect(library.videos.map(\.fileName) == ["middle.mov", "new.m4v", "old.mp4"])
        #expect(library.videos.map(\.title) == ["middle", "new", "old"])
        #expect(library.videos.allSatisfy { $0.fileSize == 5 })
    }

    /// Videos in a folder, and folders, are in Finder's order: numbers by
    /// value, case aside, a shorter title first, whatever order they were
    /// added in.
    @Test func videosAndFoldersAreInNameAndNumberOrder() throws {
        let season = documents.appending(path: "Season 1")
        try FileManager.default.createDirectory(at: season, withIntermediateDirectories: true)
        for name in ["Season 10", "Season 2", "season 3"] {
            try FileManager.default.createDirectory(at: documents.appending(path: name), withIntermediateDirectories: true)
        }
        let now = Date()
        let added = ["Show S01E10.mp4", "Show S01E02.mkv", "Show S01E01.mp4", "show s01e03.mov",
                     "Episode 10.mp4", "Episode 9.mp4", "Episode 1 Part 2.mp4", "Episode 1.mkv", "Bonus.mp4"]
        for (index, name) in added.enumerated() {
            // The first written is the newest, so date order would be wrong.
            _ = try write(name, in: season, created: now.addingTimeInterval(Double(-index) * 3_600))
        }

        let library = VideoLibrary()
        #expect(library.videos(in: season).map(\.fileName) == [
            "Bonus.mp4", "Episode 1.mkv", "Episode 1 Part 2.mp4", "Episode 9.mp4", "Episode 10.mp4",
            "Show S01E01.mp4", "Show S01E02.mkv", "show s01e03.mov", "Show S01E10.mp4",
        ])
        #expect(library.folders(in: library.folder).map(\.name) == ["Season 1", "Season 2", "season 3", "Season 10"])
        let cover = try #require(library.folders.first { $0.name == "Season 1" }?.coverVideo)
        #expect(cover.lastPathComponent == "Bonus.mp4", "a folder's card shows its first video")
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

    // MARK: Folders

    private func makeFolder(_ path: String, in base: URL? = nil) throws -> URL {
        let url = (base ?? documents).appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func names(_ videos: [VideoItem]) -> [String] { videos.map(\.fileName).sorted() }

    /// Folders copied in with Finder or the Files app are listed, with the
    /// videos in them, at any depth.
    @Test func foldersAndTheVideosInThemAreListed() throws {
        let season = try makeFolder("Season 1")
        let extras = try makeFolder("Season 1/Extras")
        try makeFolder("Empty")
        try write("Top.mp4")
        try write("Episode 1.mkv", in: season)
        try write("Episode 2.mkv", in: season)
        try write("notes.txt", in: season)
        try write("Bonus.mov", in: extras)
        try makeFolder(".Hidden")
        try write("Secret.mp4", in: documents.appending(path: ".Hidden"))

        let library = VideoLibrary()
        #expect(names(library.videos) == ["Bonus.mov", "Episode 1.mkv", "Episode 2.mkv", "Top.mp4"])
        #expect(names(library.videos(in: library.folder)) == ["Top.mp4"])
        #expect(library.folders(in: library.folder).map(\.name) == ["Empty", "Season 1"])
        #expect(library.folders(in: library.folder).map(\.videoCount) == [0, 3])
        #expect(names(library.videos(in: season)) == ["Episode 1.mkv", "Episode 2.mkv"])
        #expect(library.folders(in: season).map(\.name) == ["Extras"])
        #expect(names(library.videos(under: season)) == ["Bonus.mov", "Episode 1.mkv", "Episode 2.mkv"])
        #expect(library.folders(under: library.folder).map(\.name) == ["Empty", "Extras", "Season 1"])
        #expect(library.relativePath(of: extras.appending(path: "Bonus.mov")) == "Season 1/Extras/Bonus.mov")
    }

    /// Videos with the same name in different folders keep their own place.
    @Test func positionsInFoldersAreKeptByPath() throws {
        let a = try makeFolder("A")
        let b = try makeFolder("B")
        try write("Episode.mp4", in: a)
        try write("Episode.mp4", in: b)
        try write("Episode.mp4")
        let library = VideoLibrary()
        let videos = library.videos
        let inA = try #require(videos.first { library.relativePath(of: $0.url) == "A/Episode.mp4" })
        let inB = try #require(videos.first { library.relativePath(of: $0.url) == "B/Episode.mp4" })
        let top = try #require(videos.first { library.relativePath(of: $0.url) == "Episode.mp4" })

        library.saveProgress(for: inA, time: 30, duration: 100)
        library.saveProgress(for: inB, time: 50, duration: 100)
        library.saveProgress(for: top, time: 70, duration: 100)
        #expect(library.resumeTime(for: inA) == 30)
        #expect(library.resumeTime(for: inB) == 50)
        // A video at the top level keeps the key it had before folders.
        #expect(storedProgress() == ["A/Episode.mp4": 30, "B/Episode.mp4": 50, "Episode.mp4": 70])
    }

    @Test func foldersAreMadeRenamedAndDeleted() throws {
        let library = VideoLibrary()
        let made = try #require(library.createFolder(named: "  Favourites ", in: library.folder))
        #expect(made.lastPathComponent == "Favourites")
        #expect(library.folders.map(\.name) == ["Favourites"])

        #expect(library.createFolder(named: "Favourites", in: library.folder) == nil)
        #expect(library.folderError?.contains("already") == true)
        library.folderError = nil
        #expect(library.createFolder(named: "a/b", in: library.folder) == nil)
        #expect(library.folderError != nil)
        library.folderError = nil
        #expect(library.createFolder(named: "   ", in: library.folder) == nil)
        #expect(library.folderError != nil)
        library.folderError = nil

        let inner = try makeFolder("Favourites/Inner")
        try write("Kept.mp4", in: inner)
        try write("Other.mp4")
        library.reload()
        let kept = try #require(library.videos.first { $0.fileName == "Kept.mp4" })
        let other = try #require(library.videos.first { $0.fileName == "Other.mp4" })
        library.saveProgress(for: kept, time: 40, duration: 100)
        library.saveProgress(for: other, time: 20, duration: 100)

        let folder = try #require(library.folders.first { $0.name == "Favourites" })
        #expect(library.rename(folder, to: "Best"))
        #expect(library.folders.map(\.name).sorted() == ["Best", "Inner"])
        #expect(storedProgress() == ["Best/Inner/Kept.mp4": 40, "Other.mp4": 20], "positions follow the folder")
        let renamed = try #require(library.videos.first { $0.fileName == "Kept.mp4" })
        #expect(library.resumeTime(for: renamed) == 40)

        let best = try #require(library.folders.first { $0.name == "Best" })
        #expect(best.videoCount == 1)
        library.delete(best)
        #expect(!exists(documents.appending(path: "Best")))
        #expect(library.folders.isEmpty)
        #expect(names(library.videos) == ["Other.mp4"])
        #expect(storedProgress() == ["Other.mp4": 20])
    }

    /// A moved video takes the subtitle files named after it and its place,
    /// and is renamed, with them, rather than overwrite one already there.
    @Test func movingAVideoTakesItsSubtitlesAndPosition() throws {
        try write("Movie.mkv")
        try write("Movie.en.srt", contents: "english")
        try write("Movie.ass", contents: "ass")
        try write("Other.srt")
        let shelf = try makeFolder("Shelf")
        try write("Movie.mkv", in: shelf, contents: "already here")
        let library = VideoLibrary()
        let movie = try #require(library.videos.first { library.relativePath(of: $0.url) == "Movie.mkv" })
        library.saveProgress(for: movie, time: 42, duration: 100)

        library.move(movie, to: shelf)

        #expect(!exists(documents.appending(path: "Movie.mkv")))
        #expect(try contents(of: shelf.appending(path: "Movie.mkv")) == "already here")
        #expect(try contents(of: shelf.appending(path: "Movie 2.en.srt")) == "english")
        #expect(try contents(of: shelf.appending(path: "Movie 2.ass")) == "ass")
        #expect(exists(shelf.appending(path: "Movie 2.mkv")))
        #expect(exists(documents.appending(path: "Other.srt")), "a file not named after it stays")
        #expect(storedProgress() == ["Shelf/Movie 2.mkv": 42])
        #expect(names(library.videos(in: shelf)) == ["Movie 2.mkv", "Movie.mkv"])
        #expect(library.videos(in: library.folder).isEmpty)
    }

    /// Importing a folder copies its videos and subtitle files, in their
    /// folders, and nothing else.
    @Test func importingAFolderBringsItsVideosAndSubtitles() async throws {
        let show = try makeFolder("Show", in: scratch)
        let season = try makeFolder("Show/Season 1", in: scratch)
        try write("Episode 1.mkv", in: season, contents: "e1")
        try write("Episode 1.ass", in: season, contents: "subs")
        try write("cover.jpg", in: season)
        try write("Episode 1.txt", in: season, contents: "microdvd")
        try write("notes.txt", in: show)
        try write(".hidden.mp4", in: show)
        let shelf = try makeFolder("Shelf")
        let library = VideoLibrary()

        let added = await library.importFromFilesForTest([show], into: shelf)

        #expect(added == ["Show"])
        let copied = shelf.appending(path: "Show/Season 1")
        #expect(try contents(of: copied.appending(path: "Episode 1.mkv")) == "e1")
        #expect(try contents(of: copied.appending(path: "Episode 1.ass")) == "subs")
        #expect(!exists(copied.appending(path: "cover.jpg")))
        #expect(exists(copied.appending(path: "Episode 1.txt")), "a .txt named after a video is subtitles")
        #expect(!exists(shelf.appending(path: "Show/notes.txt")))
        #expect(!exists(shelf.appending(path: "Show/.hidden.mp4")))
        #expect(exists(season.appending(path: "Episode 1.mkv")), "the original stays")
        #expect(library.folders.map(\.name) == ["Season 1", "Shelf", "Show"])
        #expect(library.importError == nil)

        // A folder with no videos is not made, and says so.
        let pictures = try makeFolder("Pictures", in: scratch)
        try write("cover.jpg", in: pictures)
        await library.ingest([pictures], move: false)
        #expect(!exists(documents.appending(path: "Pictures")))
        #expect(library.importError?.contains("Pictures") == true)
    }

    /// Subtitle files picked with a video are imported beside it.
    @Test func filesAreImportedIntoTheFolderOnScreen() async throws {
        let video = try write("Clip.mp4", in: scratch)
        let subtitles = try write("Clip.srt", in: scratch, contents: "subs")
        let shelf = try makeFolder("Shelf")
        let library = VideoLibrary()
        await library.importFromFiles([video, subtitles], into: shelf)
        #expect(names(library.videos(in: shelf)) == ["Clip.mp4"])
        #expect(try contents(of: shelf.appending(path: "Clip.srt")) == "subs")
    }

    @Test func aVideoInAFolderOpenedFromFilesPlaysWhereItIs() async throws {
        let shelf = try makeFolder("Shelf")
        let inside = try write("Inside.mp4", in: shelf)
        let library = VideoLibrary()
        let opened = try #require(await library.openExternal(inside))
        #expect(library.relativePath(of: opened.url) == "Shelf/Inside.mp4")
        #expect(library.videos.count == 1, "not copied again")
    }
}

extension VideoLibrary {
    /// `ingest` returns what was added; `importFromFiles` does not.
    func importFromFilesForTest(_ urls: [URL], into destination: URL) async -> [String] {
        await ingest(urls, move: false, into: destination)
    }
}
