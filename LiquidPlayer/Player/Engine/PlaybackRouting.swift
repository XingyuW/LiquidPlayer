import Foundation

/// Decides which engine opens a file.
///
/// Containers AVFoundation handles natively go to `AVFoundationEngine`
/// (hardware decoding, HDR, Picture in Picture and AirPlay come for free),
/// with VLCKit as the fallback when AVFoundation still turns the file down
/// (for example an MP4 with a codec iPadOS does not decode). Everything else
/// (MKV, AVI, WebM and the rest) goes straight to `VLCKitEngine`.
enum PlaybackRouting {
    /// Lower-case extensions AVFoundation is tried first for.
    static let nativeExtensions: Set<String> = ["mp4", "m4v", "mov", "3gp", "3g2"]

    static func prefersNativeEngine(for url: URL) -> Bool {
        nativeExtensions.contains(url.pathExtension.lowercased())
    }

    @MainActor
    static func engines(for url: URL) -> (primary: any PlaybackEngine, fallback: (() -> any PlaybackEngine)?) {
        if prefersNativeEngine(for: url) {
            return (AVFoundationEngine(), { VLCKitEngine() })
        }
        return (VLCKitEngine(), nil)
    }
}
