import SwiftUI

/// A folder's card in the library grid: its newest video's frame under a
/// folder badge, its name, and how many videos are in it.
struct FolderCard: View {
    let folder: FolderItem

    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(count)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(.rect)
        .hoverEffect(.lift)
        .task(id: folder.coverVideo) { await loadThumbnail() }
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
                        .overlay(.black.opacity(0.25))
                }
            }
            .overlay {
                Image(systemName: "folder.fill")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(thumbnail == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                    .padding(22)
                    .glassEffect(.regular, in: .circle)
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
    }

    private var count: String {
        switch folder.videoCount {
        case 0: "Empty"
        case 1: "1 video"
        default: "\(folder.videoCount) videos"
        }
    }

    private func loadThumbnail() async {
        guard let url = folder.coverVideo else {
            thumbnail = nil
            return
        }
        if let cached = ThumbnailStore.entries[url] {
            thumbnail = cached.image
            return
        }
        let metadata = await VideoMetadataLoader.load(url)
        ThumbnailStore.entries[url] = .init(image: metadata.thumbnail, duration: metadata.duration)
        thumbnail = metadata.thumbnail
    }
}
