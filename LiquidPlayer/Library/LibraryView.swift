import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// What the library's navigation stack shows: a folder or a video's page.
enum LibraryRoute: Hashable {
    case folder(URL)
    case video(VideoItem)
}

struct LibraryView: View {
    @Environment(VideoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase

    /// The folders and video pages pushed over the library.
    @State private var path: [LibraryRoute] = []
    @State private var playing: PlayRequest?
    /// A started video waiting for "Resume" or "Start from the Beginning".
    @State private var resumeChoice: ResumeChoice?
    @State private var showSettings = false
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    /// The folder an import goes into: the one on screen when it started.
    @State private var importTarget: URL?
    @State private var importKind = ImportKind.files
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var pendingDelete: VideoItem?
    @State private var pendingFolderDelete: FolderItem?
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""
    @State private var showStreamPrompt = false
    @State private var streamAddress = ""
    @State private var streamError: String?
    @Namespace private var zoom

    /// One Files picker serves both kinds: two `fileImporter`s on one view
    /// don't both work.
    private enum ImportKind {
        case files
        case folders

        var types: [UTType] {
            switch self {
            case .files: VideoFiles.types + SubtitleFiles.types
            case .folders: [.folder]
            }
        }
    }

    /// Naming a new folder, or renaming one.
    private enum FolderPrompt: Identifiable {
        case new(parent: URL)
        case rename(FolderItem)

        var id: String {
            switch self {
            case .new(let parent): "new:\(parent.path())"
            case .rename(let folder): "rename:\(folder.url.path())"
            }
        }
        var title: String {
            switch self {
            case .new: "New Folder"
            case .rename: "Rename Folder"
            }
        }
        var action: String {
            switch self {
            case .new: "Create"
            case .rename: "Rename"
            }
        }
    }

    private var actions: LibraryActions {
        LibraryActions(
            showVideo: { path.append(.video($0)) },
            showFolder: { path.append(.folder($0.url)) },
            play: { video, playlist in open(video, playlist: playlist) },
            importFiles: { folder in startImport(.files, into: folder) },
            importFolder: { folder in startImport(.folders, into: folder) },
            importPhotos: { folder in
                importTarget = folder
                showPhotoPicker = true
            },
            newFolder: { parent in
                folderName = ""
                folderPrompt = .new(parent: parent)
            },
            openStream: {
                streamAddress = ""
                showStreamPrompt = true
            },
            showSettings: { showSettings = true },
            delete: { pendingDelete = $0 },
            renameFolder: { folder in
                folderName = folder.name
                folderPrompt = .rename(folder)
            },
            deleteFolder: { pendingFolderDelete = $0 }
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            FolderScreen(folder: library.folder, isTop: true, actions: actions, zoom: zoom)
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .folder(let url):
                        FolderScreen(folder: url, isTop: false, actions: actions, zoom: zoom)
                    case .video(let video):
                        VideoDetailView(video: video, zoom: zoom) {
                            open(video, playlist: library.videos(in: video.url.deletingLastPathComponent()),
                                 from: VideoDetailView.posterSourceID(for: video))
                        }
                        .navigationTransition(.zoom(sourceID: video.id, in: zoom))
                    }
                }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: importKind.types,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                let target = importTarget
                Task { await library.importFromFiles(urls, into: target) }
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
            let target = importTarget
            Task {
                await library.importFromPhotos(items, into: target)
                photoSelection = []
            }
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
        .alert(folderPrompt?.title ?? "", isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } }),
               presenting: folderPrompt) { prompt in
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button(prompt.action) {
                switch prompt {
                case .new(let parent): library.createFolder(named: folderName, in: parent)
                case .rename(let folder): renameFolder(folder, to: folderName)
                }
            }
        }
        .alert("Folder Problem", isPresented: Binding(get: { library.folderError != nil }, set: { if !$0 { library.folderError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.folderError ?? "")
        }
        .onOpenURL { url in
            // A video opened in Liquid Player from another app or from Files.
            Task {
                guard let video = await library.openExternal(url) else { return }
                playing = nil
                open(video, playlist: [video])
            }
        }
        .confirmationDialog(
            resumeChoice.map { "“\($0.video.title)”" } ?? "",
            isPresented: Binding(get: { resumeChoice != nil }, set: { if !$0 { resumeChoice = nil } }),
            titleVisibility: .visible,
            presenting: resumeChoice
        ) { choice in
            Button("Resume from \(formatTime(choice.time))") { play(choice, from: choice.time) }
            Button("Start from the Beginning") { play(choice, from: 0) }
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
            Text("The file will be removed from this device.")
        }
        .confirmationDialog(
            "Delete “\(pendingFolderDelete?.name ?? "")”?",
            isPresented: Binding(get: { pendingFolderDelete != nil }, set: { if !$0 { pendingFolderDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingFolderDelete
        ) { folder in
            Button("Delete Folder", role: .destructive) {
                deleteFolder(folder)
                pendingFolderDelete = nil
            }
        } message: { folder in
            Text(folder.videoCount == 0
                 ? "The folder will be removed from this device."
                 : "The folder and the \(folder.videoCount == 1 ? "video" : "\(folder.videoCount) videos") in it will be removed from this device.")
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
        let playlist: [VideoItem]
        let time: Double
        let source: AnyHashable
    }

    /// Plays `video` from where the Resume setting says, or asks first, with
    /// `playlist` for Previous and Next. The player zooms from `source`: the
    /// video's card unless given its page.
    private func open(_ video: VideoItem, playlist: [VideoItem], from source: AnyHashable? = nil) {
        let source = source ?? AnyHashable(video.id)
        let choice = ResumeChoice(video: video, playlist: playlist, time: library.resumeTime(for: video), source: source)
        switch StartDecision(behavior: resumeBehavior, savedTime: choice.time) {
        case .start(let time): play(choice, from: time)
        case .ask: resumeChoice = choice
        }
    }

    private func play(_ choice: ResumeChoice, from time: Double) {
        playing = PlayRequest(video: choice.video, startTime: time, playlist: choice.playlist, source: choice.source)
    }

    private func playStream(_ address: String) {
        guard let url = NetworkStream.url(from: address) else {
            streamError = "“\(address)” isn’t a stream address. Use one that starts with http://, https://, rtsp://, rtmp://, udp://, smb:// or ftp://."
            return
        }
        let stream = VideoItem.stream(url)
        playing = PlayRequest(video: stream, startTime: 0, playlist: [stream], source: AnyHashable(stream.id))
    }

    // MARK: Folders

    private func startImport(_ kind: ImportKind, into folder: URL) {
        importTarget = folder
        importKind = kind
        showFileImporter = true
    }

    /// Renames a folder, and the pages open in it, which keep its old place.
    private func renameFolder(_ folder: FolderItem, to name: String) {
        guard library.rename(folder, to: name) else { return }
        path.removeAll { route in
            guard case .folder(let url) = route else { return false }
            return VideoLibrary.components(url).starts(with: VideoLibrary.components(folder.url))
        }
    }

    private func deleteFolder(_ folder: FolderItem) {
        library.delete(folder)
    }
}

/// What a folder's screen asks the library view to do.
struct LibraryActions {
    var showVideo: (VideoItem) -> Void
    var showFolder: (FolderItem) -> Void
    var play: (VideoItem, [VideoItem]) -> Void
    var importFiles: (URL) -> Void
    var importFolder: (URL) -> Void
    var importPhotos: (URL) -> Void
    var newFolder: (URL) -> Void
    var openStream: () -> Void
    var showSettings: () -> Void
    var delete: (VideoItem) -> Void
    var renameFolder: (FolderItem) -> Void
    var deleteFolder: (FolderItem) -> Void
}

/// The grid for one folder: its folders, then its videos. The top level is
/// the library itself ("Videos").
struct FolderScreen: View {
    let folder: URL
    let isTop: Bool
    let actions: LibraryActions
    let zoom: Namespace.ID

    @Environment(VideoLibrary.self) private var library
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    @State private var query = ""

    private let columns = [GridItem(.adaptive(minimum: 280, maximum: 400), spacing: 24)]

    private var title: String { isTop ? "Videos" : folder.lastPathComponent }

    /// Searching looks in the folders inside this one too.
    private var shownFolders: [FolderItem] {
        guard !query.isEmpty else { return library.folders(in: folder) }
        return library.folders(under: folder).filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var shownVideos: [VideoItem] {
        guard !query.isEmpty else { return library.videos(in: folder) }
        return library.videos(under: folder).filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let folders = shownFolders
        let videos = shownVideos
        ScrollView {
            LazyVGrid(columns: columns, spacing: 32) {
                ForEach(folders) { item in
                    Button {
                        actions.showFolder(item)
                    } label: {
                        FolderCard(folder: item)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { folderMenu(for: item) }
                }
                ForEach(videos) { video in
                    Button {
                        actions.showVideo(video)
                    } label: {
                        VideoCard(video: video,
                                  resumeTime: resumeBehavior.showsSavedPosition ? library.resumeTime(for: video) : 0)
                    }
                    .buttonStyle(.plain)
                    .matchedTransitionSource(id: video.id, in: zoom)
                    .contextMenu { videoMenu(for: video, playlist: videos) }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .overlay { emptyState(folders: folders, videos: videos) }
        .overlay(alignment: .bottom) { importingBadge }
        .navigationTitle(title)
        .searchable(text: $query, prompt: isTop ? "Search videos" : "Search in \(title)")
        .toolbar {
            if isTop {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") { actions.showSettings() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    importButtons
                    Button("Import Folder from Files", systemImage: "folder.badge.plus") { actions.importFolder(folder) }
                    Divider()
                    Button("New Folder…", systemImage: "folder.badge.plus") { actions.newFolder(folder) }
                    Button("Open Network Stream…", systemImage: "network") { actions.openStream() }
                } label: {
                    Label("Add Videos", systemImage: "plus")
                }
            }
        }
        .refreshable { library.reload() }
        .dropDestination(for: PickedMovie.self) { movies, _ in
            Task { await library.ingest(movies.map(\.url), move: true, into: folder) }
            return true
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var importButtons: some View {
        Button("Import from Files", systemImage: "folder") { actions.importFiles(folder) }
        Button("Import from Photos", systemImage: "photo.on.rectangle") { actions.importPhotos(folder) }
    }

    @ViewBuilder
    private func videoMenu(for video: VideoItem, playlist: [VideoItem]) -> some View {
        Button("Play", systemImage: "play.fill") { actions.play(video, playlist) }
        ShareLink(item: video.url) { Label("Share", systemImage: "square.and.arrow.up") }
        moveMenu(for: video)
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(video) }
    }

    /// Every other place the video can go: the top level and each folder.
    @ViewBuilder
    private func moveMenu(for video: VideoItem) -> some View {
        let here = VideoLibrary.components(video.url.deletingLastPathComponent())
        let places = [Place(name: "Videos", url: library.folder, isTop: true)]
            + library.folders.map { Place(name: library.relativePath(of: $0.url) ?? $0.name, url: $0.url, isTop: false) }
        let others = places.filter { VideoLibrary.components($0.url) != here }
        if !others.isEmpty {
            Menu("Move to", systemImage: "folder") {
                ForEach(others) { place in
                    Button(place.name, systemImage: place.isTop ? "film.stack" : "folder") {
                        library.move(video, to: place.url)
                    }
                }
            }
        }
    }

    /// A place a video can be moved to.
    private struct Place: Identifiable {
        let name: String
        let url: URL
        let isTop: Bool
        var id: URL { url }
    }

    @ViewBuilder
    private func folderMenu(for item: FolderItem) -> some View {
        Button("Rename…", systemImage: "pencil") { actions.renameFolder(item) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { actions.deleteFolder(item) }
    }

    @ViewBuilder
    private func emptyState(folders: [FolderItem], videos: [VideoItem]) -> some View {
        if !folders.isEmpty || !videos.isEmpty {
            EmptyView()
        } else if !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ContentUnavailableView {
                Label(isTop ? "No Videos Yet" : "Empty Folder", systemImage: isTop ? "film.stack" : "folder")
            } description: {
                Text(isTop
                     ? "Import videos or folders from Files, or videos from Photos, drag them here, or copy them to this app with Finder."
                     : "Import videos into this folder, or move videos here from their cards’ menus.")
            } actions: {
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        Button("Import from Files", systemImage: "folder") { actions.importFiles(folder) }
                            .buttonStyle(.glassProminent)
                        Button("Import from Photos", systemImage: "photo.on.rectangle") { actions.importPhotos(folder) }
                            .buttonStyle(.glass)
                    }
                    .controlSize(.large)
                }
            }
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
