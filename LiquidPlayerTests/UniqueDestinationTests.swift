import Foundation
import Testing
@testable import LiquidPlayer

/// `uniqueDestination` only reads the folder it is given, so each test uses a
/// fresh temporary folder and never touches the app's Documents.
@Suite("VideoLibrary.uniqueDestination")
struct UniqueDestinationTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "UniqueDestination-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func touch(_ name: String) throws {
        try Data("x".utf8).write(to: folder.appending(path: name))
    }

    private func name(_ fileName: String) -> String {
        VideoLibrary.uniqueDestination(for: fileName, in: folder).lastPathComponent
    }

    @Test func noClashKeepsName() {
        let url = VideoLibrary.uniqueDestination(for: "name.mp4", in: folder)
        #expect(url.lastPathComponent == "name.mp4")
        #expect(url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
    }

    @Test func oneClashAppendsTwo() throws {
        try touch("name.mp4")
        #expect(name("name.mp4") == "name 2.mp4")
    }

    @Test func severalClashesPickNextFreeNumber() throws {
        try touch("name.mp4")
        try touch("name 2.mp4")
        try touch("name 3.mp4")
        #expect(name("name.mp4") == "name 4.mp4")
    }

    @Test func noExtension() throws {
        #expect(name("README") == "README")
        try touch("README")
        #expect(name("README") == "README 2")
        try touch("README 2")
        #expect(name("README") == "README 3")
    }

    @Test func unicodeAndSpaces() throws {
        let original = "Café Ünïcødé 日本 clip.mov"
        #expect(name(original) == original)
        try touch(original)
        let second = VideoLibrary.uniqueDestination(for: original, in: folder)
        #expect(second.lastPathComponent == "Café Ünïcødé 日本 clip 2.mov")
        // The returned URL must point at a usable path, not a percent-encoded one.
        try Data("y".utf8).write(to: second)
        #expect(FileManager.default.fileExists(atPath: second.path(percentEncoded: false)))
    }

    @Test func otherExtensionDoesNotClash() throws {
        try touch("name.mov")
        #expect(name("name.mp4") == "name.mp4")
    }
}
