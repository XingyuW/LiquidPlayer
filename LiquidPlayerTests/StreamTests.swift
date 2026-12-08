import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import LiquidPlayer

@Suite("Network stream addresses and HLS qualities")
struct StreamTests {
    @Test func addressesAreCheckedAndCompleted() {
        #expect(NetworkStream.url(from: " https://example.com/live.m3u8 ")?.absoluteString == "https://example.com/live.m3u8")
        #expect(NetworkStream.url(from: "example.com/a.mp4")?.absoluteString == "https://example.com/a.mp4")
        #expect(NetworkStream.url(from: "rtsp://10.0.0.2:554/cam")?.scheme == "rtsp")
        #expect(NetworkStream.url(from: "smb://nas.local/Movies/a.mkv") != nil)
        #expect(NetworkStream.url(from: "") == nil)
        #expect(NetworkStream.url(from: "not a url") == nil)
        #expect(NetworkStream.url(from: "file:///etc/hosts") == nil, "only network schemes")
        #expect(NetworkStream.url(from: "javascript://x") == nil)
    }

    @Test func streamsAreNamedByFileOrHost() {
        #expect(NetworkStream.title(of: URL(string: "https://cdn.example.com/show/master.m3u8")!) == "cdn.example.com")
        #expect(NetworkStream.title(of: URL(string: "https://example.com/My%20Film.mp4")!) == "My Film")
        #expect(VideoItem.stream(URL(string: "https://example.com/a/index.m3u8")!).title == "example.com")
        #expect(VideoItem.stream(URL(string: "https://example.com/a.m3u8")!).isStream)
    }

    @Test func routingSendsWebVideoToAVFoundationAndOtherSchemesToVLC() {
        func native(_ text: String) -> Bool { PlaybackRouting.prefersNativeEngine(for: URL(string: text)!) }
        #expect(native("https://example.com/live.m3u8"))
        #expect(native("http://example.com/a.mp4"))
        #expect(native("https://example.com/stream"), "no file name: AVFoundation first, VLC as the fallback")
        #expect(!native("https://example.com/a.mkv"))
        #expect(!native("rtsp://example.com/a.mp4"))
        #expect(!native("smb://nas/a.mov"))
    }

    @Test func multivariantPlaylistsAreRead() {
        let text = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-STREAM-INF:BANDWIDTH=5200000,AVERAGE-BANDWIDTH=4000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=29.970
        1080/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2500000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720
        720/index.m3u8

        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
        720hi/index.m3u8
        #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=200000,RESOLUTION=1920x1080,URI="iframe.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=64000,CODECS="mp4a.40.5"
        audio/index.m3u8
        """
        let variants = HLSPlaylist.variants(in: text)
        #expect(variants.map(\.uri) == ["1080/index.m3u8", "720/index.m3u8", "720hi/index.m3u8", "audio/index.m3u8"])
        #expect(variants[0].resolution == CGSize(width: 1920, height: 1080))
        #expect(variants[0].frameRate == 29.97)
        #expect(variants[3].resolution == nil)
        #expect(HLSPlaylist.attributes(#"A=1,CODECS="x,y",B=two"#) == ["A": "1", "CODECS": "x,y", "B": "two"])

        // One choice per height, the best bit rate at each, highest first.
        let choices = StreamQuality.choices(from: variants)
        #expect(choices.map(\.title) == ["1080p", "720p"])
        #expect(choices.map(\.bitRate) == [5_200_000, 3_000_000])
        #expect(choices[0].detail == "5.2 Mbps")
        #expect(StreamQuality(height: 180, bitRate: 250_000).detail == "250 kbps")
        #expect(choices[1].maximumResolution.height == 720)
        #expect(choices[1].maximumResolution.width >= 1280)

        // A media playlist (one quality) offers no choice.
        #expect(HLSPlaylist.variants(in: "#EXTM3U\n#EXTINF:2,\na.ts\n").isEmpty)
        #expect(StreamQuality.choices(from: Array(variants.prefix(1))).isEmpty)
        #expect(HLSPlaylist.variants(in: "<html>").isEmpty)
    }
}

@Suite("File types")
struct FileTypeTests {
    /// Every extension the app plays, as the library lists them.
    static let videoExtensions = ["mp4", "m4v", "mov", "3gp", "3g2", "mkv", "webm", "avi", "divx", "flv", "f4v", "wmv",
                                  "asf", "ts", "m2ts", "mts", "ogv", "rm", "rmvb", "vob", "mpg", "mpeg", "m2v", "mxf",
                                  "dv", "wtv", "nsv", "amv", "evo"]

    @Test(arguments: videoExtensions)
    func videoExtensionsAreMovies(_ ext: String) throws {
        let type = try #require(UTType(filenameExtension: ext))
        #expect(!type.isDynamic, "\(ext) has no declared type")
        #expect(VideoFiles.isVideo(URL(filePath: "/x/clip.\(ext)")), "\(ext) is \(type.identifier)")
    }

    @Test func subtitleFilesHaveDeclaredTypesForThePicker() {
        let extensions = SubtitleFiles.textExtensions.union(SubtitleFiles.bitmapExtensions)
        for ext in extensions {
            let type = UTType(filenameExtension: ext)
            #expect(type != nil && type?.isDynamic == false, "\(ext) has no declared type")
        }
        #expect(PlayerView.subtitleTypes.count >= extensions.count - 2, "a type per extension, some shared")
        #expect(PlayerView.subtitleTypes.allSatisfy { !$0.isDynamic })
    }

    @Test func theAppOpensMovies() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let contentTypes = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        #expect(contentTypes.contains("public.movie"))
        #expect(Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool == true)
    }
}
