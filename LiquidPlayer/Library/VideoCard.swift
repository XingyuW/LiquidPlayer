import SwiftUI
import AVFoundation

/// Thumbnail card shown in the library grid.
struct VideoCard: View {
    let video: VideoItem
    let resumeTime: Double

    @State private var thumbnail: UIImage?
    @State private var duration: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(.rect)
        .hoverEffect(.lift)
        .task(id: video.url) { await loadMetadata() }
    }

    private var artwork: some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "film")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if duration > 0 {
                    Text(formatTime(duration))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: .capsule)
                        .padding(10)
                }
            }
            .overlay(alignment: .bottom) {
                if resumeTime > 0, duration > 0 {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.tint)
                            .frame(width: proxy.size.width * min(resumeTime / duration, 1))
                    }
                    .frame(height: 4)
                    .background(.black.opacity(0.35))
                }
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
    }

    private var subtitle: String {
        if resumeTime > 0 {
            return "Resume at \(formatTime(resumeTime))"
        }
        let size = ByteCountFormatter.string(fromByteCount: video.fileSize, countStyle: .file)
        return "\(size) · \(video.addedAt.formatted(date: .abbreviated, time: .omitted))"
    }

    private func loadMetadata() async {
        if let cached = ThumbnailStore.entries[video.url] {
            thumbnail = cached.image
            duration = cached.duration
            return
        }

        let asset = AVURLAsset(url: video.url)
        var seconds: Double = 0
        if let time = try? await asset.load(.duration), time.seconds.isFinite {
            seconds = time.seconds
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        let frameTime = CMTime(seconds: min(3, seconds * 0.1), preferredTimescale: 600)
        var image: UIImage?
        if let result = try? await generator.image(at: frameTime) {
            image = UIImage(cgImage: result.image)
        }

        ThumbnailStore.entries[video.url] = .init(image: image, duration: seconds)
        thumbnail = image
        duration = seconds
    }
}

/// In-memory cache so scrolling does not regenerate thumbnails.
@MainActor
enum ThumbnailStore {
    struct Entry {
        let image: UIImage?
        let duration: Double
    }
    static var entries: [URL: Entry] = [:]
}
