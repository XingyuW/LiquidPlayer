import Photos
import SwiftUI

/// Video screenshots: the frame showing, at the video's own size, with or
/// without the subtitles showing, saved to Photos.
enum Screenshot {
    enum Failure: Error, Equatable {
        case noFrame
        case notAllowed
        case saveFailed(String)

        var message: String {
            switch self {
            case .noFrame: "There’s no picture to capture yet."
            case .notAllowed: "Liquid Player isn’t allowed to add to Photos. You can allow it in Settings › Privacy & Security › Photos."
            case let .saveFailed(reason): "The screenshot couldn’t be saved: \(reason)"
            }
        }
    }

    /// `frame` with the subtitles drawn over it as the player draws them,
    /// scaled to the frame's size. With no cues, the frame itself.
    @MainActor
    static func compose(frame: CGImage, primary: [SubtitleCue], secondary: [SubtitleCue], style: SubtitleStyle) -> CGImage {
        guard !primary.isEmpty || !secondary.isEmpty else { return frame }
        let size = CGSize(width: frame.width, height: frame.height)
        let renderer = ImageRenderer(content: ZStack {
            Image(decorative: frame, scale: 1)
            SubtitleLayer(primary: primary, secondary: secondary, style: style, size: size)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(size)
        return renderer.cgImage ?? frame
    }

    /// Adds `image` to the photo library as a PNG, asking for permission to
    /// add (not to read) the first time.
    static func saveToPhotos(_ image: CGImage) async throws(Failure) {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw .notAllowed }
        guard let data = UIImage(cgImage: image).pngData() else { throw .saveFailed("the image couldn’t be encoded.") }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
        } catch {
            throw .saveFailed(error.localizedDescription)
        }
    }
}
