import Foundation
import Testing
@testable import LiquidPlayer

@Suite("Casting: media types and subtitles")
struct CastMediaTests {
    @Test func receiversAreSentTheFormatsTheyPlay() {
        func type(_ text: String) -> String? { CastMedia.contentType(for: URL(string: text)!) }
        #expect(type("file:///v/a.mp4") == "video/mp4")
        #expect(type("file:///v/a.M4V") == "video/mp4")
        #expect(type("file:///v/a.mov") == "video/mp4")
        #expect(type("file:///v/a.webm") == "video/webm")
        #expect(type("file:///v/a.mkv") == nil, "the Default Media Receiver does not list Matroska")
        #expect(type("file:///v/a.avi") == nil)
        #expect(type("https://example.com/live/master.m3u8") == "application/x-mpegURL")
        #expect(type("https://example.com/a.mpd") == "application/dash+xml")
        #expect(type("http://example.com/a.mp4") == "video/mp4")
        #expect(type("https://example.com/stream") == "video/mp4", "no extension: worth a try")
        #expect(type("rtsp://10.0.0.2/cam") == nil)
        #expect(type("smb://nas/a.mp4") == nil)
        #expect(CastMedia.unsupportedMessage(for: URL(filePath: "/v/a.mkv")).contains("MKV"))
        #expect(CastMedia.unsupportedMessage(for: URL(string: "rtsp://x/y")!).contains("RTSP"))
    }

    @Test func subtitlesAreWrittenAsWebVTT() {
        var italic = SubtitleCue.Run(text: "Hello")
        italic.isItalic = true
        let cues = [
            SubtitleCue(start: 3661.5, end: 3663, runs: [SubtitleCue.Run(text: "B & <c>\nline two")]),
            SubtitleCue(start: 1, end: 2.25, runs: [italic, SubtitleCue.Run(text: " world")]),
            SubtitleCue(start: 0.2, end: 0.4, runs: [SubtitleCue.Run(text: "gone")]),
        ]
        #expect(WebVTTWriter.timestamp(3661.5) == "01:01:01.500")
        #expect(WebVTTWriter.document(cues) == """
        WEBVTT

        00:00:00.200 --> 00:00:00.400
        gone

        00:00:01.000 --> 00:00:02.250
        <i>Hello</i> world

        01:01:01.500 --> 01:01:03.000
        B &amp; &lt;c&gt;
        line two

        """)
        // Half a second early: the first cue would end before 0 and is left out.
        let early = WebVTTWriter.document(cues, delay: -0.5)
        #expect(!early.contains("gone"))
        #expect(early.contains("00:00:00.500 --> 00:00:01.750\n<i>Hello</i> world"))
    }
}

@Suite("Casting: serving files to the receiver")
struct CastMediaServerTests {
    @Test func rangeHeadersAreRead() {
        typealias Range = CastMediaServer.ByteRange
        #expect(Range(header: nil, size: 100) == .whole)
        #expect(Range(header: "bytes=10-19", size: 100) == .part(10...19))
        #expect(Range(header: "bytes=90-", size: 100) == .part(90...99))
        #expect(Range(header: "bytes=90-500", size: 100) == .part(90...99))
        #expect(Range(header: "bytes=-30", size: 100) == .part(70...99))
        #expect(Range(header: "bytes=100-", size: 100) == .invalid)
        #expect(Range(header: "bytes=20-10", size: 100) == .invalid)
        let request = CastMediaServer.Request(head: "get /abc/video.mp4?x=1 HTTP/1.1\r\nHost: a\r\nRange: bytes=0-1")
        #expect(request?.method == "GET")
        #expect(request?.path == "abc/video.mp4")
        #expect(request?.range == "bytes=0-1")
        #expect(CastMediaServer.Request(head: "nonsense") == nil)
    }

    /// A file of `count` bytes where byte i is i % 251.
    private func makeFile(_ count: Int) throws -> (URL, Data) {
        let data = Data((0..<count).map { UInt8($0 % 251) })
        let url = FileManager.default.temporaryDirectory.appending(path: "cast-\(UUID().uuidString).mp4")
        try data.write(to: url)
        return (url, data)
    }

    private func get(_ url: URL, range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral)
        let (data, response) = try await session.data(for: request)
        return (data, response as! HTTPURLResponse)
    }

    @Test func publishedFilesAreServedWithRangesAndNothingElse() async throws {
        // Larger than several 256 KB chunks, so it is streamed in parts.
        let (file, bytes) = try makeFile(900_123)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await CastMediaServer.start(host: "127.0.0.1")
        defer { server.stop() }
        let address = server.publish(file: file, contentType: "video/mp4")
        #expect(address.host() == "127.0.0.1")
        #expect(address.lastPathComponent == "video.mp4")

        let (whole, response) = try await get(address)
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "video/mp4")
        #expect(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*")
        #expect(whole == bytes)

        let (part, partial) = try await get(address, range: "bytes=500000-500099")
        #expect(partial.statusCode == 206)
        #expect(partial.value(forHTTPHeaderField: "Content-Range") == "bytes 500000-500099/900123")
        #expect(part == bytes[500_000...500_099])

        let (tail, _) = try await get(address, range: "bytes=-10")
        #expect(tail == bytes.suffix(10))

        let (_, head) = try await get(address, method: "HEAD")
        #expect(head.statusCode == 200)
        #expect(head.value(forHTTPHeaderField: "Content-Length") == "900123")

        let (_, refused) = try await get(address, range: "bytes=900123-")
        #expect(refused.statusCode == 416)

        // Only the published path: not the folder, nor a guessed name.
        var other = URLComponents(url: address, resolvingAgainstBaseURL: false)!
        other.path = "/" + file.lastPathComponent
        #expect(try await get(other.url!).1.statusCode == 404)
        #expect(try await get(address.deletingLastPathComponent()).1.statusCode == 404)

        let vtt = server.publish(Data("WEBVTT\n".utf8), name: "subtitles.vtt", contentType: "text/vtt")
        let (text, textResponse) = try await get(vtt)
        #expect(String(decoding: text, as: UTF8.self) == "WEBVTT\n")
        #expect(textResponse.value(forHTTPHeaderField: "Content-Type") == "text/vtt")
    }

    @Test func nothingIsServedAfterStopping() async throws {
        let (file, _) = try makeFile(1000)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await CastMediaServer.start(host: "127.0.0.1")
        let address = server.publish(file: file, contentType: "video/mp4")
        server.stop()
        await #expect(throws: (any Error).self) { try await get(address) }
    }
}

@MainActor
@Suite("Casting: handing the video over")
struct CastHandoverTests {
    let url = URL(filePath: "/tmp/clip.mp4")

    private func playing(at time: Double) async -> (PlayerController, FakeEngine) {
        let local = FakeEngine()
        let controller = PlayerController(url: url, startAt: 0, engine: local)
        await controller.start(autoplay: true)?.value
        local.send(.tick(time: time, isPlaying: true))
        local.calls = []
        return (controller, local)
    }

    @Test func theReceiverPicksUpWhereThisIPadWas() async {
        let (controller, local) = await playing(at: 42)
        controller.setRate(1.5)
        local.calls = []
        let remote = FakeEngine()
        remote.loadResult = .success(300)
        await controller.beginRemotePlayback(on: remote, deviceName: "Living Room TV")

        #expect(local.calls == [.pause], "this iPad's engine stays open, paused")
        #expect(remote.calls == [.setRate(1.5, applyNow: false), .load(url), .seekPrecisely(42), .play])
        #expect(controller.isCasting)
        #expect(controller.castDeviceName == "Living Room TV")
        #expect(controller.engine === remote)
        #expect(controller.duration == 300)
        #expect(controller.isPlaying)

        // Only the receiver moves the position now.
        local.send(.tick(time: 5, isPlaying: true))
        #expect(controller.currentTime == 42)
        remote.send(.tick(time: 50, isPlaying: true))
        #expect(controller.currentTime == 50)
        controller.pause()
        #expect(remote.calls.last == .pause)
    }

    @Test func endingTheSessionBringsTheVideoBackPaused() async {
        let (controller, local) = await playing(at: 10)
        let remote = FakeEngine()
        await controller.beginRemotePlayback(on: remote, deviceName: "TV")
        remote.send(.tick(time: 80, isPlaying: true))
        local.calls = []

        controller.endRemotePlayback()
        #expect(remote.calls.last == .stop)
        #expect(local.calls == [.seek(80, precise: true)])
        #expect(controller.engine === local)
        #expect(!controller.isCasting)
        #expect(!controller.isPlaying)
        #expect(controller.currentTime == 80)
        local.send(.tick(time: 81, isPlaying: false))
        #expect(controller.currentTime == 81)
    }

    @Test func aVideoTheReceiverCannotPlayStaysHere() async {
        let mkv = URL(filePath: "/tmp/clip.mkv")
        let local = FakeEngine()
        let controller = PlayerController(url: mkv, startAt: 0, engine: local)
        await controller.start(autoplay: false)?.value
        let remote = FakeEngine()
        remote.loadResult = .failure(PlaybackError.unsupportedFormat)
        await controller.beginRemotePlayback(on: remote, deviceName: "TV")

        #expect(controller.engine === local)
        #expect(!controller.isCasting)
        #expect(controller.castError?.contains("MKV") == true)
        #expect(controller.errorMessage == nil, "the video still plays here")
    }

    @Test func sendingOtherSubtitlesReplacesTheReceiversEngine() async {
        let (controller, local) = await playing(at: 20)
        let first = FakeEngine()
        await controller.beginRemotePlayback(on: first, deviceName: "TV")
        first.send(.tick(time: 30, isPlaying: true))
        let second = FakeEngine()
        await controller.beginRemotePlayback(on: second, deviceName: "TV")

        #expect(first.calls.last == .stop)
        #expect(second.calls == [.setRate(1, applyNow: false), .load(url), .seekPrecisely(30), .play])
        #expect(!local.calls.contains(.stop))
        controller.endRemotePlayback()
        #expect(controller.engine === local)

        controller.stop()
        #expect(local.calls.last == .stop)
    }

    @Test func closingThePlayerStopsBothEngines() async {
        let (controller, local) = await playing(at: 5)
        let remote = FakeEngine()
        await controller.beginRemotePlayback(on: remote, deviceName: "TV")
        controller.stop()
        #expect(remote.calls.last == .stop)
        #expect(local.calls.last == .stop)
    }
}
