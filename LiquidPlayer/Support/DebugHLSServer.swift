#if DEBUG
import AVFoundation
import Network
import UniformTypeIdentifiers

/// An HLS stream served on this device, for the tests (DEBUG builds only):
/// two variants, 640×360 and 320×180, of a generated video in 2 s fragmented
/// MP4 segments, over plain HTTP on 127.0.0.1. Made with AVAssetWriter's
/// HLS segment output and Network.framework, so nothing has to be installed.
final class DebugHLSServer: @unchecked Sendable {
    /// The variants, best first: (folder, width, height, declared bit rate).
    static let variants = [("v360", 640, 360, 900_000), ("v180", 320, 180, 250_000)]

    let port: UInt16
    var masterURL: URL { URL(string: "http://127.0.0.1:\(port)/master.m3u8")! }
    /// Every path requested, in order, so a test can see which variant played.
    var requests: [String] { lock.withLock { requestLog } }

    private let files: [String: Data]
    private let listener: NWListener
    private let queue = DispatchQueue(label: "DebugHLSServer")
    private let lock = NSLock()
    private var requestLog: [String] = []

    private init(files: [String: Data], listener: NWListener, port: UInt16) {
        self.files = files
        self.listener = listener
        self.port = port
    }

    /// Writes the stream and starts serving it, on `port` or any free port (0).
    static func start(seconds: Int = 12, port: UInt16 = 0) async throws -> DebugHLSServer {
        let files = try await Task.detached { try makeStream(seconds: seconds) }.value
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        let ready = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { _ in }
            listener.start(queue: DispatchQueue(label: "DebugHLSServer.listener"))
        }
        let server = DebugHLSServer(files: files, listener: listener, port: ready)
        listener.newConnectionHandler = { [weak server] connection in server?.serve(connection) }
        return server
    }

    func stop() {
        listener.cancel()
    }

    // MARK: HTTP

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads one request (headers only: these are all GETs), answers it, and
    /// waits for the next on the same connection.
    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let rest = Data(buffer[end.upperBound...])
                connection.send(content: self.response(to: head), completion: .contentProcessed { _ in
                    self.receive(on: connection, buffer: rest)
                })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func response(to head: String) -> Data {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        let path = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : ""
        lock.withLock { requestLog.append(path) }
        guard let body = files[path] else {
            return Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: keep-alive\r\n\r\n".utf8)
        }
        let type = path.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp4"
        // Byte ranges, which AVFoundation asks for now and then.
        if let range = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") }),
           let spec = range.split(separator: "=").last {
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            let start = Int(bounds.first ?? "") ?? 0
            let end = min(Int(bounds.count > 1 ? bounds[1] : "") ?? body.count - 1, body.count - 1)
            if start <= end {
                let slice = body[start...end]
                return Data(("HTTP/1.1 206 Partial Content\r\nContent-Type: \(type)\r\nContent-Length: \(slice.count)\r\n"
                             + "Content-Range: bytes \(start)-\(end)/\(body.count)\r\nConnection: keep-alive\r\n\r\n").utf8) + slice
            }
        }
        return Data(("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
                     + "Accept-Ranges: bytes\r\nConnection: keep-alive\r\n\r\n").utf8) + body
    }

    // MARK: The stream

    /// The playlists and segments, by path.
    private static func makeStream(seconds: Int) throws -> [String: Data] {
        var files: [String: Data] = [:]
        var master = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        for (folder, width, height, bitRate) in variants {
            let (initial, segments) = try writeSegments(seconds: seconds, width: width, height: height)
            files["\(folder)/init.mp4"] = initial
            var playlist = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int(segments.map(\.duration).max()?.rounded(.up) ?? 2))\n"
                + "#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"init.mp4\"\n"
            for (index, segment) in segments.enumerated() {
                files["\(folder)/segment\(index).m4s"] = segment.data
                playlist += "#EXTINF:\(String(format: "%.3f", segment.duration)),\nsegment\(index).m4s\n"
            }
            playlist += "#EXT-X-ENDLIST\n"
            files["\(folder)/index.m3u8"] = Data(playlist.utf8)
            master += "#EXT-X-STREAM-INF:BANDWIDTH=\(bitRate),RESOLUTION=\(width)x\(height),FRAME-RATE=10.000\n\(folder)/index.m3u8\n"
        }
        files["master.m3u8"] = Data(master.utf8)
        return files
    }

    private final class Collector: NSObject, AVAssetWriterDelegate {
        var initial = Data()
        var segments: [(data: Data, duration: Double)] = []

        func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                         segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
            switch segmentType {
            case .initialization:
                initial = segmentData
            case .separable:
                let duration = segmentReport?.trackReports.first?.duration.seconds ?? 2
                segments.append((segmentData, duration))
            @unknown default:
                break
            }
        }
    }

    /// One variant: the initialization segment and the media segments.
    private static func writeSegments(seconds: Int, width: Int, height: Int) throws -> (Data, [(data: Data, duration: Double)]) {
        let fps: Int32 = 10
        let collector = Collector()
        let writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(value: 2, timescale: 1)
        writer.initialSegmentStartTime = .zero
        writer.delegate = collector
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            // A key frame at every segment boundary.
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let finished = DispatchSemaphore(value: 0)
        var frame = 0
        var failure: Error?
        input.requestMediaDataWhenReady(on: DispatchQueue(label: "DebugHLSServer.writer")) {
            while input.isReadyForMoreMediaData {
                guard frame < seconds * Int(fps), failure == nil else {
                    input.markAsFinished()
                    finished.signal()
                    return
                }
                do {
                    try DebugTestHooks.appendFrame(frame, fps: fps, seed: height, width: width, height: height, to: adaptor)
                } catch {
                    failure = error
                }
                frame += 1
            }
        }
        finished.wait()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if let failure { throw failure }
        guard writer.status == .completed, !collector.initial.isEmpty, !collector.segments.isEmpty else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        return (collector.initial, collector.segments)
    }
}
#endif
