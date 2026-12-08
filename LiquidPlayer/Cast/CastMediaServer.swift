import Darwin
import Foundation
import Network
import os

/// Serves the video being cast, and its subtitles, to the Cast receiver
/// over the local network: a receiver fetches media itself and cannot read
/// the iPad's files.
///
/// Only what was published is served, each under a random path, and only
/// while casting: the player stops the server when the Cast session ends.
/// Files are read in chunks, with byte ranges, so seeking in a large video
/// does not load it into memory.
final class CastMediaServer: @unchecked Sendable {
    enum ServerError: LocalizedError, Equatable {
        case noNetwork

        var errorDescription: String? {
            "Connect this iPad to the same Wi-Fi network as the Chromecast to cast videos stored on it."
        }
    }

    let port: UInt16
    /// The address the receiver reaches this iPad at.
    let host: String
    /// Every path requested, in order (for tests).
    var requests: [String] { lock.withLock { requestLog } }

    private enum Content {
        case file(URL)
        case data(Data)
    }

    private struct Item {
        let content: Content
        let contentType: String
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "CastMediaServer")
    private let lock = NSLock()
    private var items: [String: Item] = [:]
    private var requestLog: [String] = []
    /// Bytes sent per write while streaming a file.
    private static let chunkSize = 256 * 1024

    private init(listener: NWListener, host: String, port: UInt16) {
        self.listener = listener
        self.host = host
        self.port = port
    }

    /// Starts listening on every interface. `host` is the address put in
    /// the published URLs; by default this iPad's Wi-Fi (or Ethernet) address.
    static func start(host: String? = nil) async throws -> CastMediaServer {
        guard let host = host ?? lanAddress() else { throw ServerError.noNetwork }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: .any)
        let port = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            // The listener reports ready, or failed, once; later states are ignored.
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard resumed.withLock({ let first = !$0; $0 = true; return first }) else { return }
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(error):
                    guard resumed.withLock({ let first = !$0; $0 = true; return first }) else { return }
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { $0.cancel() }
            listener.start(queue: DispatchQueue(label: "CastMediaServer.listener"))
        }
        let server = CastMediaServer(listener: listener, host: host, port: port)
        listener.newConnectionHandler = { [weak server] connection in
            guard let server else { return connection.cancel() }
            server.serve(connection)
        }
        return server
    }

    func stop() {
        listener.cancel()
        lock.withLock { items = [:] }
    }

    /// Makes `file` available, and returns the address the receiver loads.
    func publish(file: URL, contentType: String) -> URL {
        add(.file(file), name: "video" + (file.pathExtension.isEmpty ? "" : ".\(file.pathExtension.lowercased())"),
            contentType: contentType)
    }

    /// Makes `data` available as `name`.
    func publish(_ data: Data, name: String, contentType: String) -> URL {
        add(.data(data), name: name, contentType: contentType)
    }

    private func add(_ content: Content, name: String, contentType: String) -> URL {
        let path = "\(UUID().uuidString)/\(name)"
        lock.withLock { items[path] = Item(content: content, contentType: contentType) }
        return URL(string: "http://\(host.contains(":") ? "[\(host)]" : host):\(port)/\(path)")!
    }

    // MARK: HTTP

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads one request's head, answers it, then waits for the next one on
    /// the same connection.
    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let rest = Data(buffer[end.upperBound...])
                self.respond(to: head, on: connection) { self.receive(on: connection, buffer: rest) }
            } else if complete || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    /// A parsed request: method, path without its query, and the Range header.
    struct Request: Equatable {
        var method: String
        var path: String
        var range: String?

        init?(head: String) {
            let lines = head.components(separatedBy: "\r\n")
            let parts = lines.first?.split(separator: " ") ?? []
            guard parts.count >= 2 else { return nil }
            method = String(parts[0]).uppercased()
            let target = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            path = target.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
                .map { String($0.dropFirst("range:".count)).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// The bytes a Range header asks for in a body of `size` bytes: all of
    /// them with no header, `.invalid` when it can't be met.
    enum ByteRange: Equatable {
        case whole
        case part(ClosedRange<Int>)
        case invalid

        init(header: String?, size: Int) {
            guard let header, header.lowercased().hasPrefix("bytes=") else { self = .whole; return }
            let spec = header.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard bounds.count == 2, size > 0 else { self = .invalid; return }
            if bounds[0].isEmpty {
                // The last n bytes.
                guard let count = Int(bounds[1]), count > 0 else { self = .invalid; return }
                self = .part(max(size - count, 0)...(size - 1))
            } else if let start = Int(bounds[0]), start < size {
                let end = Int(bounds[1]).map { min($0, size - 1) } ?? size - 1
                self = start <= end ? .part(start...end) : .invalid
            } else {
                self = .invalid
            }
        }
    }

    private func respond(to head: String, on connection: NWConnection, then next: @escaping () -> Void) {
        guard let request = Request(head: head) else {
            return send(status: "400 Bad Request", on: connection, then: next)
        }
        lock.withLock { requestLog.append(request.path) }
        if request.method == "OPTIONS" {
            // A receiver's script asks before reading a text track from another origin.
            return send(status: "204 No Content", on: connection, then: next)
        }
        guard request.method == "GET" || request.method == "HEAD",
              let item = lock.withLock({ items[request.path] }) else {
            return send(status: "404 Not Found", on: connection, then: next)
        }
        let size: Int
        switch item.content {
        case let .data(data): size = data.count
        case let .file(url):
            size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        let range = ByteRange(header: request.range, size: size)
        let bytes: ClosedRange<Int>?
        var headers = ["Content-Type: \(item.contentType)", "Accept-Ranges: bytes"]
        let status: String
        switch range {
        case .invalid:
            return send(status: "416 Range Not Satisfiable", extra: ["Content-Range: bytes */\(size)"], on: connection, then: next)
        case .whole:
            status = "200 OK"
            bytes = size > 0 ? 0...(size - 1) : nil
        case let .part(part):
            status = "206 Partial Content"
            bytes = part
            headers.append("Content-Range: bytes \(part.lowerBound)-\(part.upperBound)/\(size)")
        }
        headers.append("Content-Length: \(bytes?.count ?? 0)")
        let header = Self.head(status: status, headers: headers)
        connection.send(content: header, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else { return connection.cancel() }
            guard request.method == "GET", let bytes else { return next() }
            switch item.content {
            case let .data(data):
                connection.send(content: data.subdata(in: bytes.lowerBound..<(bytes.upperBound + 1)),
                                completion: .contentProcessed { error in error == nil ? next() : connection.cancel() })
            case let .file(url):
                guard let handle = try? FileHandle(forReadingFrom: url) else { return connection.cancel() }
                self.stream(handle, from: bytes.lowerBound, count: bytes.count, on: connection) {
                    try? handle.close()
                    next()
                }
            }
        })
    }

    /// Sends `count` bytes of the file from `offset`, a chunk at a time,
    /// each after the last has gone out.
    private func stream(_ handle: FileHandle, from offset: Int, count: Int, on connection: NWConnection,
                        then done: @escaping () -> Void) {
        guard count > 0 else { return done() }
        let length = min(count, Self.chunkSize)
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let chunk = try? handle.read(upToCount: length), !chunk.isEmpty else {
            try? handle.close()
            return connection.cancel()
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else {
                try? handle.close()
                return connection.cancel()
            }
            self.stream(handle, from: offset + chunk.count, count: count - chunk.count, on: connection, then: done)
        })
    }

    private func send(status: String, extra: [String] = [], on connection: NWConnection, then next: @escaping () -> Void) {
        let headers = extra + ["Content-Length: 0"]
        connection.send(content: Self.head(status: status, headers: headers),
                        completion: .contentProcessed { error in error == nil ? next() : connection.cancel() })
    }

    private static func head(status: String, headers: [String]) -> Data {
        let all = headers + [
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Headers: Range, Content-Type",
            "Access-Control-Expose-Headers: Content-Length, Content-Range, Accept-Ranges",
            "Connection: keep-alive",
        ]
        return Data(("HTTP/1.1 \(status)\r\n" + all.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    // MARK: The local address

    /// This iPad's IPv4 address on Wi-Fi (en0), or on another wired or
    /// wireless interface; nil with neither (cellular only, or offline).
    static func lanAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            let ip = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
            found.append((name, ip))
        }
        let local = found.filter { $0.name.hasPrefix("en") || $0.name.hasPrefix("bridge") }
        return (local.first { $0.name == "en0" } ?? local.first)?.address
    }
}
