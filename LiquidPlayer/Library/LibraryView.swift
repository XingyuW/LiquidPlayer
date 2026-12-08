import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(VideoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = ""
    /// The video pages pushed over the grid.
    @State private var path: [VideoItem] = []
    @State private var playing: PlayRequest?
    /// A started video waiting for "Resume" or "Start from the Beginning".
    @State private var resumeChoice: ResumeChoice?
    @State private var showSettings = false
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var pendingDelete: VideoItem?
    @State private var showStreamPrompt = false
    @State private var streamAddress = ""
    @State private var streamError: String?
    @Namespace private var zoom

    private let columns = [GridItem(.adaptive(minimum: 280, maximum: 400), spacing: 24)]

    private var filtered: [VideoItem] {
        guard !query.isEmpty else { return library.videos }
        return library.videos.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 32) {
                    ForEach(filtered) { video in
                        Button {
                            path.append(video)
                        } label: {
                            VideoCard(video: video,
                                      resumeTime: resumeBehavior.showsSavedPosition ? library.resumeTime(for: video) : 0)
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
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        importButtons
                        Divider()
                        Button("Open Network Stream…", systemImage: "network") {
                            streamAddress = ""
                            showStreamPrompt = true
                        }
                    } label: {
                        Label("Add Videos", systemImage: "plus")
                    }
                }
            }
            .refreshable { library.reload() }
            .navigationDestination(for: VideoItem.self) { video in
                VideoDetailView(video: video, zoom: zoom) {
                    open(video, from: VideoDetailView.posterSourceID(for: video))
                }
                .navigationTransition(.zoom(sourceID: video.id, in: zoom))
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: VideoFiles.types,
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
        .fullScreenCover(item: $playing) { request in
            PlayerView(video: request.video, startTime: request.startTime, playlist: request.playlist)
                .environment(library)
                .navigationTransition(.zoom(sourceID: request.source, in: zoom))
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("Open Network Stream", isPresented: $showStreamPrompt) {
            TextField("https://example.com/live.m3u8", text: $streamAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Play") { playStream(streamAddress) }
        } message: {
            Text("An HLS playlist, a video file on the web, or an RTSP, RTMP, UDP, SMB or FTP address.")
        }
        .alert("Can’t Open Stream", isPresented: Binding(get: { streamError != nil }, set: { if !$0 { streamError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(streamError ?? "")
        }
        .onOpenURL { url in
            // A video opened in Liquid Player from another app or from Files.
            Task {
                guard let video = await library.openExternal(url) else { return }
                playing = nil
                open(video)
            }
        }
        .confirmationDialog(
            resumeChoice.map { "“\($0.video.title)”" } ?? "",
            isPresented: Binding(get: { resumeChoice != nil }, set: { if !$0 { resumeChoice = nil } }),
            titleVisibility: .visible,
            presenting: resumeChoice
        ) { choice in
            Button("Resume from \(formatTime(choice.time))") { play(choice.video, from: choice.time, source: choice.source) }
            Button("Start from the Beginning") { play(choice.video, from: 0, source: choice.source) }
        } message: { choice in
            Text("You stopped at \(formatTime(choice.time)).")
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

    // MARK: Opening

    private struct ResumeChoice {
        let video: VideoItem
        let time: Double
        let source: AnyHashable
    }

    /// Plays `video` from where the Resume setting says, or asks first. The
    /// player zooms from `source`: the video's card unless given its page.
    private func open(_ video: VideoItem, from source: AnyHashable? = nil) {
        let source = source ?? AnyHashable(video.id)
        switch StartDecision(behavior: resumeBehavior, savedTime: library.resumeTime(for: video)) {
        case .start(let time): play(video, from: time, source: source)
        case .ask(let time): resumeChoice = ResumeChoice(video: video, time: time, source: source)
        }
    }

    private func play(_ video: VideoItem, from time: Double, source: AnyHashable) {
        playing = PlayRequest(video: video, startTime: time, playlist: filtered, source: source)
    }

    private func playStream(_ address: String) {
        guard let url = NetworkStream.url(from: address) else {
            streamError = "“\(address)” isn’t a stream address. Use one that starts with http://, https://, rtsp://, rtmp://, udp://, smb:// or ftp://."
            return
        }
        let stream = VideoItem.stream(url)
        playing = PlayRequest(video: stream, startTime: 0, playlist: [stream], source: AnyHashable(stream.id))
    }

    // MARK: Pieces

    @ViewBuilder
    private var importButtons: some View {
        Button("Import from Files", systemImage: "folder") { showFileImporter = true }
        Button("Import from Photos", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
    }

    @ViewBuilder
    private func contextMenu(for video: VideoItem) -> some View {
        Button("Play", systemImage: "play.fill") { open(video) }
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

/// What the player opens with. Everything the player needs travels in the
/// presented item: a full-screen cover's content does not see later changes
/// to other state, so a separate start time or playlist could arrive stale.
private struct PlayRequest: Identifiable {
    let video: VideoItem
    let startTime: Double
    /// The cards shown when the video was opened, for Previous and Next.
    let playlist: [VideoItem]
    /// What the player zooms from and back to: a card or a video's page.
    let source: AnyHashable
    var id: URL { video.id }
}
