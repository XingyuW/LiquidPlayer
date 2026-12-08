import SwiftUI

/// A video's page, opened from its card: the first frame, the file name,
/// length and format, and a Play button. With Resume Where I Left Off the
/// button shows how much has been played.
struct VideoDetailView: View {
    let video: VideoItem
    /// The zoom transition namespace the player opens from.
    let zoom: Namespace.ID
    let play: () -> Void

    @Environment(VideoLibrary.self) private var library
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    @State private var details: VideoDetails?

    /// The player's zoom source on this page.
    static func posterSourceID(for video: VideoItem) -> String { "poster:\(video.url.absoluteString)" }

    private var duration: Double {
        details?.duration ?? ThumbnailStore.entries[video.url]?.duration ?? 0
    }

    private var resumeTime: Double {
        resumeBehavior.showsSavedPosition ? library.resumeTime(for: video) : 0
    }

    private var playedPercent: Int? {
        VideoDetails.playedPercent(resumeTime: resumeTime, duration: duration)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                poster
                Text(video.fileName)
                    .font(.largeTitle.bold())
                    .lineLimit(3)
                    .accessibilityIdentifier("Video File Name")
                playButton
                facts
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: video.url) { details = await VideoDetailsLoader.load(video.url) }
    }

    private var poster: some View {
        Rectangle()
            .fill(.black)
            .aspectRatio(posterAspect, contentMode: .fit)
            .overlay {
                if let frame = details?.firstFrame {
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel("First frame")
                } else if details == nil {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) {
                if resumeTime > 0, duration > 0 {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.tint)
                            .frame(width: proxy.size.width * min(resumeTime / duration, 1))
                    }
                    .frame(height: 5)
                    .background(.black.opacity(0.35))
                }
            }
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            .matchedTransitionSource(id: Self.posterSourceID(for: video), in: zoom)
    }

    /// The frame's own shape once it is known, 16:9 until then.
    private var posterAspect: CGFloat {
        guard let size = details?.firstFrame?.size, size.width > 0, size.height > 0 else { return 16 / 9 }
        return size.width / size.height
    }

    private var playButton: some View {
        Button(action: play) {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                Text("Play")
                if let playedPercent {
                    Text("\(playedPercent)% played")
                        .font(.callout.weight(.medium))
                        .opacity(0.8)
                }
            }
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        // "Play Video" rather than "Play", the name of the player's own button.
        .accessibilityLabel("Play Video")
        .accessibilityValue(playedPercent.map { "\($0)% played" } ?? "")
    }

    private var facts: some View {
        VStack(spacing: 0) {
            fact("Length", duration > 0 ? formatTime(duration) : placeholder)
            Divider()
            fact("Format", VideoFormat.container(of: video.url))
            Divider()
            fact("Video", details?.videoDescription ?? placeholder)
            Divider()
            fact("Size", ByteCountFormatter.string(fromByteCount: video.fileSize, countStyle: .file))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 20, style: .continuous))
    }

    /// "…" while loading, "Unknown" once the file has been read.
    private var placeholder: String { details == nil ? "…" : "Unknown" }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 24)
            Text(value)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
        .font(.body)
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier("Detail \(title)")
    }
}
