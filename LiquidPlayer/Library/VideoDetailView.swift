import SwiftUI

/// A video's page, opened from its card. The first frame fills the page and
/// fades into the background towards the bottom, where the file name, the
/// length, format, video and size, and a Liquid Glass Play button sit. With
/// Resume Where I Left Off the Play button's glass is shaded grey from the
/// left as far as the video has been played.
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
        ZStack(alignment: .bottom) {
            background
            content
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: video.url) {
            let loaded = await VideoDetailsLoader.load(video.url)
            withAnimation(.easeInOut(duration: 0.35)) { details = loaded }
        }
    }

    // MARK: Background

    /// The first frame across the whole page (the card's frame until it has
    /// loaded), fading into the page's background colour towards the bottom.
    private var background: some View {
        Color(.systemBackground)
            .overlay {
                if let frame = details?.firstFrame {
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFill()
                        .accessibilityLabel("First frame")
                        .transition(.opacity)
                } else if let card = ThumbnailStore.entries[video.url]?.image {
                    Image(uiImage: card)
                        .resizable()
                        .scaledToFill()
                        .accessibilityHidden(true)
                } else if details != nil {
                    // Nothing to show: a soft grey wash instead.
                    LinearGradient(colors: [Color(.systemGray3), Color(.systemGray6)], startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Color(.systemBackground).opacity(0), location: 0.35),
                        .init(color: Color(.systemBackground).opacity(0.5), location: 0.58),
                        .init(color: Color(.systemBackground).opacity(0.85), location: 0.78),
                        .init(color: Color(.systemBackground), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .clipped()
            .matchedTransitionSource(id: Self.posterSourceID(for: video), in: zoom)
            .ignoresSafeArea()
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(video.fileName)
                .font(.system(.largeTitle, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("Video File Name")
            facts
            playButton
        }
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.horizontal, 48)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Play

    private var playButton: some View {
        Button(action: play) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                Text("Play")
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(alignment: .leading) { playedShade }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 460)
        .glassEffect(.regular.interactive(), in: .capsule)
        // "Play Video" rather than "Play", the name of the player's own button.
        .accessibilityLabel("Play Video")
        .accessibilityValue(playedPercent.map { "\($0)% played" } ?? "")
    }

    /// Grey shade over the glass from the left, as far as the video has been
    /// played. Its leading edge follows the capsule; its trailing edge is a
    /// short soft fade rather than a hard line.
    private var playedShade: some View {
        GeometryReader { proxy in
            if let playedPercent {
                let width = proxy.size.width * Double(playedPercent) / 100
                Rectangle()
                    .fill(.gray.opacity(0.32))
                    .frame(width: width)
                    .mask {
                        LinearGradient(
                            stops: [.init(color: .black, location: 0),
                                    .init(color: .black, location: max(0, 1 - 14 / max(width, 1))),
                                    .init(color: .clear, location: 1)],
                            startPoint: .leading, endPoint: .trailing)
                    }
            }
        }
        .clipShape(.capsule)
        .allowsHitTesting(false)
    }

    // MARK: Facts

    /// Length, format, video and size: captions and values straight on the
    /// page, in a row where they fit and two by two where they don't.
    private var facts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 40) { factItems }
            Grid(alignment: .leading, horizontalSpacing: 40, verticalSpacing: 18) {
                GridRow { fact("Length", length); fact("Format", format) }
                GridRow { fact("Video", videoText); fact("Size", size) }
            }
        }
    }

    @ViewBuilder
    private var factItems: some View {
        fact("Length", length)
        fact("Format", format)
        fact("Video", videoText)
        fact("Size", size)
    }

    private var length: String { duration > 0 ? formatTime(duration) : placeholder }
    private var format: String { VideoFormat.container(of: video.url) }
    private var videoText: String { details?.videoDescription ?? placeholder }
    private var size: String { ByteCountFormatter.string(fromByteCount: video.fileSize, countStyle: .file) }

    /// "…" while loading, "Unknown" once the file has been read.
    private var placeholder: String { details == nil ? "…" : "Unknown" }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier("Detail \(title)")
    }
}
