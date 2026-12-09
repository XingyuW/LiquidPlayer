import AVFoundation

/// Whether AVFoundation can really play a local file it says is playable.
///
/// `AVAsset.isPlayable` looks at the container and the codec names only, so
/// some MP4s pass it and still fail: MPEG-4 Part 2 video (Xvid, DivX: the
/// "MPEG-4 Visual" codec) whose decoder gives up on the first frame, and
/// H.264 in 10-bit or 4:4:4, which plays its sound over a black picture.
/// Sound in codecs AVFoundation does not know (DTS, MP3 in MP4) is dropped
/// from the track list without a word, so the video plays silent. Each of
/// these plays in VLCKit, so the engine reports them as unsupported.
enum NativeDecoding {
    /// False when the file's first video frames do not decode on this
    /// device, or when it declares sound tracks and AVFoundation lists none.
    nonisolated static func plays(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks) else { return false }
        if tracks.contains(where: { $0.mediaType == .video }), !(await firstFrameDecodes(url)) { return false }
        if !tracks.contains(where: { $0.mediaType == .audio }), (MP4Boxes.soundTrackCount(in: url) ?? 0) > 0 {
            return false
        }
        return true
    }

    /// Decodes the first frames of the first video track, as playback would.
    /// Takes a few milliseconds; the decoder fails at once on a format it
    /// cannot handle.
    nonisolated static func firstFrameDecodes(_ url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else { return false }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return false }
            reader.add(output)
            guard reader.startReading() else { return false }
            defer { reader.cancelReading() }
            // A file may start with samples that hold no picture.
            for _ in 0..<3 {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                if CMSampleBufferGetImageBuffer(sample) != nil { return true }
            }
            return false
        }.value
    }
}

/// Reads the box structure of an MP4 or QuickTime file (ISO/IEC 14496-12).
enum MP4Boxes {
    /// How many sound tracks the file's movie box declares, by the handler
    /// of each track; nil when it is not such a file. This counts the
    /// tracks AVFoundation leaves out of its list, which it does for codecs
    /// it does not know.
    nonisolated static func soundTrackCount(in url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(),
              let moov = children(of: 0..<end, in: handle).first(where: { $0.type == "moov" }) else { return nil }
        var count = 0
        for trak in children(of: moov.content, in: handle) where trak.type == "trak" {
            guard let mdia = children(of: trak.content, in: handle).first(where: { $0.type == "mdia" }),
                  let hdlr = children(of: mdia.content, in: handle).first(where: { $0.type == "hdlr" }) else { continue }
            // Version and flags (4 bytes), pre_defined (4), then the type.
            if read(4, at: hdlr.content.lowerBound + 8, in: handle).flatMap(fourCC) == "soun" { count += 1 }
        }
        return count
    }

    struct Box {
        let type: String
        let content: Range<UInt64>
    }

    /// The boxes one after another in `range`, stopping at one that does
    /// not fit.
    nonisolated static func children(of range: Range<UInt64>, in handle: FileHandle) -> [Box] {
        var boxes: [Box] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound, let header = read(8, at: offset, in: handle),
              let type = fourCC(header.suffix(4)) {
            var size = UInt64(bigEndian: header.prefix(4))
            var headerSize: UInt64 = 8
            if size == 1 {
                guard let large = read(8, at: offset + 8, in: handle) else { break }
                size = UInt64(bigEndian: large)
                headerSize = 16
            } else if size == 0 {
                size = range.upperBound - offset   // to the end
            }
            guard size >= headerSize, offset + size <= range.upperBound else { break }
            boxes.append(Box(type: type, content: (offset + headerSize)..<(offset + size)))
            offset += size
        }
        return boxes
    }

    private nonisolated static func read(_ count: Int, at offset: UInt64, in handle: FileHandle) -> Data? {
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: count), data.count == count else { return nil }
        return data
    }

    private nonisolated static func fourCC(_ data: Data) -> String? {
        data.count == 4 ? String(bytes: data, encoding: .isoLatin1) : nil
    }
}

private extension UInt64 {
    /// A big-endian unsigned integer from up to 8 bytes.
    init(bigEndian bytes: Data) {
        self = bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }
}
