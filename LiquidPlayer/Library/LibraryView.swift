import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(VideoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = ""
    @State private var playing: VideoItem?
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var pendingDelete: VideoItem?
    @Namespace private var zoom

    private let columns = [GridItem(.adaptive(minimum: 280, maximum: 400), spacing: 24)]

    private var filtered: [VideoItem] {
        guard !query.isEmpty else { return library.videos }
        return library.videos.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 32) {
                    ForEach(filtered) { video in
                        Button {
                            playing = video
                        } label: {
                            VideoCard(video: video, resumeTime: library.resumeTime(for: video))
                        }
                        .buttonStyle(.plain)
                        .matchedTransitionSource(id: video.id, in: zoom)
                        .contextMenu { contextMenu(for: video) }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
            }
            .overlay { emptyState }
            .overlay(alignment: .bottom) { importingBadge }
            .navigationTitle("Videos")
            .searchable(text: $query, prompt: "Search videos")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        importButtons
                    } label: {
                        Label("Add Videos", systemImage: "plus")
                    }
                }
            }
            .refreshable { library.reload() }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await library.importFromFiles(urls) }
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoSelection,
            maxSelectionCount: nil,
            matching: .videos
        )
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await library.importFromPhotos(items)
                photoSelection = []
            }
        }
        .dropDestination(for: PickedMovie.self) { movies, _ in
            Task { await library.ingest(movies.map(\.url), move: true) }
            return true
        }
        .fullScreenCover(item: $playing) { video in
            PlayerView(video: video, startTime: library.resumeTime(for: video))
                .environment(library)
                .navigationTransition(.zoom(sourceID: video.id, in: zoom))
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.title ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let video = pendingDelete { library.delete(video) }
                pendingDelete = nil
            }
        } message: {
            Text("The file will be removed from this iPad.")
        }
        .alert(
            "Import Problem",
            isPresented: Binding(get: { library.importError != nil }, set: { if !$0 { library.importError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.importError ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            // Pick up files added through the Files app or Finder.
            if phase == .active { library.reload() }
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var importButtons: some View {
        Button("Import from Files", systemImage: "folder") { showFileImporter = true }
        Button("Import from Photos", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
    }

    @ViewBuilder
    private func contextMenu(for video: VideoItem) -> some View {
        Button("Play", systemImage: "play.fill") { playing = video }
        ShareLink(item: video.url) { Label("Share", systemImage: "square.and.arrow.up") }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = video }
    }

    @ViewBuilder
    private var emptyState: some View {
        if library.videos.isEmpty {
            ContentUnavailableView {
                Label("No Videos Yet", systemImage: "film.stack")
            } description: {
                Text("Import videos from Files or Photos, drag them here, or copy them to this app with Finder.")
            } actions: {
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        Button("Import from Files", systemImage: "folder") { showFileImporter = true }
                            .buttonStyle(.glassProminent)
                        Button("Import from Photos", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
                            .buttonStyle(.glass)
                    }
                    .controlSize(.large)
                }
            }
        } else if filtered.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    @ViewBuilder
    private var importingBadge: some View {
        if library.isImporting {
            HStack(spacing: 12) {
                ProgressView()
                Text("Importing…").font(.callout.weight(.medium))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
