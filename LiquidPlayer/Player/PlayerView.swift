import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// Full screen player with floating Liquid Glass controls.
struct PlayerView: View {
    /// The videos Previous and Next move through, at the one playing.
    @State private var queue: PlaybackQueue<VideoItem>
    private var video: VideoItem { queue.current }

    @Environment(VideoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var controller: PlayerController
    @State private var showControls = true
    @State private var framing = VideoFraming()
    @State private var zoom = VideoZoom()
    /// The zoom when the current pinch or pan began.
    @State private var zoomAtGestureStart: VideoZoom?
    @State private var isPinching = false
    @State private var screenSize: CGSize = .zero
    /// The screen's safe area insets, for laying out the controls in the
    /// space they have (an iPhone in portrait has far less than an iPad).
    @State private var safeInsets = EdgeInsets()
    @State private var hideTask: Task<Void, Never>?
    /// While a menu is open, and for a moment after: the tap that dismisses
    /// a menu also reaches the video, and must not hide the controls.
    @State private var isMenuOpen = false
    @State private var menuClosedAt: Date = .distantPast
    @State private var nowPlaying: NowPlayingSession?
    @AppStorage(PlayerSettings.skipBackwardKey) private var storedSkipBackward = PlayerSettings.defaultSkip
    @AppStorage(PlayerSettings.skipForwardKey) private var storedSkipForward = PlayerSettings.defaultSkip
    private var skipBackward: Int { PlayerSettings.skipSeconds(storedSkipBackward) }
    private var skipForward: Int { PlayerSettings.skipSeconds(storedSkipForward) }
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    @AppStorage(PlayerSettings.playNextKey) private var playNext = false
    @AppStorage(PlayerSettings.repeatKey) private var storedRepeat = PlaybackQueue<VideoItem>.Repeat.off.rawValue
    @AppStorage(PlayerSettings.shuffleKey) private var storedShuffle = false
    @AppStorage(PlayerSettings.autoSkipIntroKey) private var autoSkipIntro = false
    @AppStorage(PlayerSettings.autoSkipCreditsKey) private var autoSkipCredits = false
    @AppStorage(PlayerSettings.swipeSeekKey) private var swipeSeek = true
    @AppStorage(PlayerSettings.swipeBrightnessKey) private var swipeBrightness = true
    @AppStorage(PlayerSettings.swipeVolumeKey) private var swipeVolume = true
    @AppStorage(PlayerSettings.doubleTapSkipKey) private var doubleTapSkip = true
    @AppStorage(PlayerSettings.preferredAudioLanguageKey) private var preferredAudioLanguage = PlayerSettings.fileDefaultLanguage
    @AppStorage(PlayerSettings.preferredSubtitleLanguageKey) private var preferredSubtitleLanguage = PlayerSettings.subtitlesOff
    @AppStorage(PlayerSettings.secondSubtitleLanguageKey) private var secondSubtitleLanguage = ""
    @AppStorage(PlayerSettings.showSubtitleFilesKey) private var showSubtitleFiles = true
    @AppStorage(PlayerSettings.subtitleTypefaceKey) private var subtitleTypeface = SubtitleStyle.Typeface.system
    @AppStorage(PlayerSettings.subtitleSizeKey) private var subtitleSize = SubtitleStyle.Size.medium
    @AppStorage(PlayerSettings.subtitleColorKey) private var subtitleColor = SubtitleStyle.TextColor.white
    @AppStorage(PlayerSettings.subtitleBackgroundKey) private var subtitleBackground = SubtitleStyle.Background.none
    @AppStorage(PlayerSettings.subtitleShadowKey) private var subtitleShadow = SubtitleStyle.Shadow.outline
    @AppStorage(PlayerSettings.subtitleBottomMarginKey) private var subtitleBottomMargin = SubtitleStyle().bottomMargin
    @AppStorage(PlayerSettings.subtitleSecondPlacementKey) private var subtitleSecondPlacement = SubtitleStyle.SecondPlacement.top
    @AppStorage(PlayerSettings.subtitleOverrideKey) private var subtitleOverride = false

    /// The subtitle timing panel.
    @State private var isAdjustingTiming = false
    @State private var isPickingSubtitles = false
    /// The Cast session the video is handed to while it lasts.
    private var cast: CastSessions { CastSessions.shared }
    /// The subtitles last sent to the Cast receiver (track, delay), to send
    /// them again when they change.
    @State private var castSubtitles: String?
    /// Whether Google's Cast button is showing (it hides while it can't cast).
    @State private var isCastButtonShown = false
    /// A short message shown at the top, such as a saved screenshot.
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var isCapturing = false

    /// The control the current one-finger swipe drives, and its value when
    /// the swipe began.
    private struct ActiveSwipe {
        let control: SwipeControl
        let startValue: Double
    }
    @State private var activeSwipe: ActiveSwipe?
    @State private var hud: GestureHUD?
    @State private var hudHideTask: Task<Void, Never>?
    @State private var systemVolume = SystemVolume()
    /// Where the slider sits inside the scrubber, for the seek preview.
    @State private var sliderFrame: CGRect = .zero
    /// The time a drag on the seek bar started from, while one goes on.
    @State private var seekBarDragStart: Double?
    @GestureState private var isDraggingSeekBar = false
    @State private var previewSize: CGSize = .zero

    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    /// Plays `video` from `startTime`; Previous and Next move through `playlist`.
    init(video: VideoItem, startTime: Double, playlist: [VideoItem] = []) {
        _queue = State(initialValue: PlaybackQueue(items: playlist, current: video))
        _controller = State(initialValue: PlayerController(url: video.url, startAt: startTime))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeInsets = $0 }

            videoLayer
                .ignoresSafeArea()
                // libVLC adds its own touch-handling views inside the surface,
                // so taps are caught by a layer above it instead.
                .allowsHitTesting(false)

            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                // The double tap is attached first so that it wins; while it
                // is turned off the single tap no longer waits for a second.
                .gesture(SpatialTapGesture(count: 2).onEnded { doubleTapped(at: $0.location) },
                         including: doubleTapSkip ? .all : .subviews)
                .onTapGesture { toggleControls() }
                .gesture(MagnifyGesture().onChanged(pinchChanged).onEnded { _ in gestureEnded() })
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged(panChanged).onEnded { _ in gestureEnded() })

            if swipeVolume {
                // Volume swipes set the system volume through this.
                SystemVolumeHost(volume: systemVolume)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
            }

            if let hud {
                GestureHUDView(hud: hud)
                    .allowsHitTesting(false)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 120 + topBarExtraHeight)
                    .transition(.opacity)
            }

            if isPinching {
                Text("\(zoom.scale, format: .number.precision(.fractionLength(1)))×")
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .glassEffect(.regular, in: .capsule)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let message = controller.errorMessage {
                ContentUnavailableView(
                    "Can’t Play This Video",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            }

            // Each part turns off its own touches while hidden: an
            // `allowsHitTesting(false)` around the UIKit menu and AirPlay
            // buttons leaves them dead after it is turned back on.
            controls
                // The space offered, never the controls' own width: controls
                // too wide for the screen (before it has been measured) would
                // otherwise widen the whole player, and the measurement with it.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .opacity(showControls ? 1 : 0)

            if controller.isPlayingExternally {
                VStack(spacing: 12) {
                    Image(systemName: "tv")
                        .font(.system(size: 56, weight: .medium))
                    Text("Playing on Another Screen")
                        .font(.title3.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
                .accessibilityElement(children: .combine)
                .allowsHitTesting(false)
            }

            // Over the controls' scrims, which would dim them, and moved up
            // above the scrubber while the controls show.
            // While casting, the receiver shows the subtitles.
            if !controller.isCasting {
                GeometryReader { proxy in
                    SubtitleLayer(primary: controller.subtitles.primaryCues, secondary: controller.subtitles.secondaryCues,
                                  style: subtitleStyle, size: proxy.size,
                                  bottomInset: showControls ? subtitleInsets.bottom : 0,
                                  topInset: showControls ? subtitleInsets.top : 0)
                        .animation(.smooth(duration: 0.3), value: showControls)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            // Shown while an intro or credits play, whether or not the other
            // controls are showing, like a streaming app's.
            if let segment = controller.activeSegment {
                skipSegmentButton(segment)
            }

            if isAdjustingTiming {
                SubtitleTimingPanel(subtitles: controller.subtitles) {
                    withAnimation(.smooth(duration: 0.25)) { isAdjustingTiming = false }
                    menuClosed()
                }
                // Over the transport buttons, clear of the subtitles at the
                // top and bottom, which show the change as it is made.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            }

            if let toast {
                Text(toast)
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .frame(height: 50)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityIdentifier("Toast")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 90 + topBarExtraHeight)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .fileImporter(isPresented: $isPickingSubtitles, allowedContentTypes: Self.subtitleTypes,
                      allowsMultipleSelection: false) { result in
            menuClosed()
            guard case let .success(urls) = result, let url = urls.first else { return }
            Task { await controller.subtitles.addFile(url, video: video.url) }
        }
        .alert("Can’t Cast This Video", isPresented: Binding(
            get: { controller.castError != nil },
            set: { if !$0 { controller.castError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.castError ?? "")
        }
        .alert("Subtitles", isPresented: Binding(
            get: { controller.subtitles.errorMessage != nil },
            set: { if !$0 { controller.subtitles.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.subtitles.errorMessage ?? "")
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            queue.repeatMode = PlaybackQueue<VideoItem>.Repeat(rawValue: storedRepeat) ?? .off
            if storedShuffle { queue.setShuffled(true) }
            startController()
            scheduleHide()
            // The hidden volume view also hides the system's own volume
            // indicator, so the player shows its own for the volume buttons.
            if swipeVolume {
                systemVolume.observe { level in
                    if activeSwipe == nil { flash(.volume(level)) }
                }
            }
        }
        .onDisappear {
            hideTask?.cancel()
            hudHideTask?.cancel()
            systemVolume.stopObserving()
            nowPlaying?.end()
            nowPlaying = nil
            saveProgress()
            controller.stop()
        }
        // The system may end the app while it is in the background, so the
        // position is saved there too, not only when the player closes.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { saveProgress() }
        }
        // A new controller starts at 0, which is not an end.
        .onChange(of: controller.endCount) { _, count in
            if count > 0 { videoEnded() }
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing { scheduleHide() } else { reveal() }
            nowPlaying?.update()
        }
        // The Lock Screen moves the position on by itself from the rate, so
        // it only needs the new values after a seek, a length or a speed.
        .onChange(of: controller.duration) { nowPlaying?.update() }
        .onChange(of: subtitleSize) { controller.subtitles.engineScale = subtitleSize.engineScale }
        .onChange(of: controller.rate) { nowPlaying?.update() }
        .onChange(of: Int(controller.currentTime) / 5) { nowPlaying?.update() }
        // A Cast session started or ended: hand the video over, or take it back.
        .onChange(of: cast.changes) {
            if cast.isConnected { castVideo() } else { controller.endRemotePlayback() }
        }
        // Other subtitles go to the receiver with the video, so it is sent again.
        .onChange(of: controller.subtitles.primaryID) { recastIfSubtitlesChanged() }
        .onChange(of: isAdjustingTiming) { recastIfSubtitlesChanged() }
    }

    // MARK: Casting

    /// The main subtitles as the receiver would get them.
    private var subtitlesForCast: (signature: String, subtitles: CastEngine.Subtitles?) {
        guard let main = controller.subtitles.primaryTrackCues else { return ("none", nil) }
        let subtitles = CastEngine.Subtitles(webVTT: WebVTTWriter.document(main.cues, delay: main.delay),
                                             language: main.track.language,
                                             name: main.track.title(number: controller.subtitles.number(of: main.track)))
        return ("\(main.track.id)|\(main.delay)", subtitles)
    }

    /// Plays the video on the connected Cast receiver.
    private func castVideo() {
        guard let client = cast.client, let name = cast.deviceName, controller.errorMessage == nil else { return }
        let engine = CastEngine(client: client, deviceName: name, title: video.title)
        let subtitles = subtitlesForCast
        engine.subtitles = subtitles.subtitles
        castSubtitles = subtitles.signature
        Task { await controller.beginRemotePlayback(on: engine, deviceName: name) }
    }

    private func recastIfSubtitlesChanged() {
        guard controller.isCasting, !isAdjustingTiming, subtitlesForCast.signature != castSubtitles else { return }
        castVideo()
    }

    private func saveProgress() {
        // A stream is not in the library, so it keeps no place.
        guard !video.isStream else { return }
        library.saveProgress(for: video, time: controller.currentTime, duration: controller.duration)
    }

    // MARK: Playlist

    private func startController() {
        controller.preferredAudioLanguages = PlayerSettings.preferredAudioLanguages(preferredAudioLanguage)
        controller.subtitles.preferredLanguages = PlayerSettings.preferredSubtitleLanguages(preferredSubtitleLanguage)
        controller.subtitles.secondLanguage = secondSubtitleLanguage.isEmpty ? nil : secondSubtitleLanguage
        controller.subtitles.showsFilesAutomatically = showSubtitleFiles
        controller.subtitles.engineScale = subtitleSize.engineScale
        #if DEBUG
        let starting = controller.start(autoplay: DebugTestHooks.autoplay)
        #else
        let starting = controller.start()
        #endif
        // With a Cast session on, the video goes to the receiver once open here.
        if cast.isConnected {
            let opened = controller
            Task {
                await starting?.value
                if opened === controller, cast.isConnected { castVideo() }
            }
        }
        controller.autoSkip = PlayerSettings.autoSkipKinds(intro: autoSkipIntro, credits: autoSkipCredits)
        nowPlaying = NowPlayingSession(
            controller: controller, title: video.title,
            skipBackward: Double(skipBackward), skipForward: Double(skipForward),
            onNext: queue.items.count > 1 ? { playNextVideo() } : nil,
            onPrevious: queue.items.count > 1 ? { playPreviousVideo() } : nil
        )
    }

    /// Saves the current video's place and opens the queue's current one,
    /// at its saved place if the Resume setting says so, at the same speed.
    private func switchTo(_ newQueue: PlaybackQueue<VideoItem>) {
        saveProgress()
        nowPlaying?.end()
        let rate = controller.rate
        controller.stop()
        queue = newQueue
        let saved = library.resumeTime(for: video)
        let start = resumeBehavior == .resume ? saved : 0
        controller = PlayerController(url: video.url, startAt: start)
        controller.setRate(rate)
        zoom = VideoZoom()
        startController()
        reveal()
    }

    private func playNextVideo() {
        var next = queue
        guard next.next() != nil else { return }
        switchTo(next)
    }

    /// Past the first 3 s, Previous goes back to the start of this video.
    private func playPreviousVideo() {
        var previous = queue
        if controller.currentTime > 3 || previous.previous() == nil {
            controller.seek(to: 0)
        } else {
            switchTo(previous)
        }
    }

    private func videoEnded() {
        var next = queue
        switch next.endAction(continuous: playNext) {
        case .replay: controller.play()
        case .play: switchTo(next)
        case .stop: break
        }
    }

    private func setRepeat(_ mode: PlaybackQueue<VideoItem>.Repeat) {
        queue.repeatMode = mode
        storedRepeat = mode.rawValue
    }

    private func setShuffle(_ on: Bool) {
        queue.setShuffled(on)
        storedShuffle = on
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            // A video that failed to load cannot play or skip, and the centred
            // transport would sit on top of the centred error message.
            if controller.errorMessage == nil {
                transport
                    .allowsHitTesting(showControls)
            }
            Spacer(minLength: 0)
            scrubber
                .allowsHitTesting(showControls)
        }
        .padding(.horizontal, sideMargin)
        .padding(.vertical, 20)
        .background {
            // Scrims behind the top bar and the scrubber. Glass lets bright
            // video through (and lifts it slightly), so white text needs about
            // 65% black behind it to stay at 5:1 contrast even over a white
            // frame. The middle stays clear so the video itself is not dimmed.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.68), location: 0),
                    .init(color: .black.opacity(0.64), location: 0.13),
                    .init(color: .clear, location: 0.32),
                    .init(color: .clear, location: 0.68),
                    .init(color: .black.opacity(0.62), location: 0.85),
                    .init(color: .black.opacity(0.70), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // MARK: Layout for the space available

    /// The width the safe area leaves, 0 until it has been measured.
    private var safeWidth: CGFloat {
        max(screenSize.width - safeInsets.leading - safeInsets.trailing, 0)
    }

    /// An iPhone in portrait, or a narrow iPad window.
    private var isNarrow: Bool { safeWidth > 0 && safeWidth < 600 }

    private var sideMargin: CGFloat { isNarrow ? 16 : 28 }

    /// The width the controls are laid out in.
    private var controlsWidth: CGFloat { safeWidth - sideMargin * 2 }

    /// The top bar in one row: the close button, at least a short title,
    /// and every button. The Cast button is always counted, even while
    /// Google hides it, so the bar doesn't switch back and forth as it
    /// comes and goes.
    private var fullTopBarWidth: CGFloat {
        let button: CGFloat = 50 + 14
        let title: CGFloat = 140 + 14
        let speed: CGFloat = 80 + 14
        let others = CGFloat(barItems.count - 1) * button
        let airPlay = controller.isCasting ? 0 : button
        return button + title + speed + others + button + airPlay
    }

    /// Two rows when one doesn't fit: close, title, Cast and AirPlay on
    /// top; speed, subtitles, Picture in Picture and More below.
    private var isTopBarCompact: Bool { safeWidth > 0 && controlsWidth < fullTopBarWidth }

    /// The second row's height and spacing, which the toast, the gesture
    /// display and the top subtitles move down by.
    private var topBarExtraHeight: CGFloat { isTopBarCompact ? 50 + 12 : 0 }

    /// Smaller transport buttons when the full row doesn't fit.
    private var isTransportCompact: Bool {
        safeWidth > 0 && controlsWidth < (hasPlaylist ? 556 : 348)
    }

    /// How far subtitles stay from the screen's edges while the controls
    /// show. The fixed values suit an iPad; narrow screens and the two-row
    /// bar work them out from the safe area and the bars' heights.
    private var subtitleInsets: (top: CGFloat, bottom: CGFloat) {
        guard isNarrow || isTopBarCompact else { return (70, 90) }
        let top = safeInsets.top + 20 + 50 + topBarExtraHeight + 8
        let bottom = safeInsets.bottom + 20 + 52 + 8
        return (top, bottom)
    }

    // MARK: Top bar

    /// The top bar's menus and buttons, in order, besides close, Cast and
    /// AirPlay.
    private enum BarItem: Hashable {
        case speed, picture, playbackOrder, chapters, quality, tracks, subtitles, screenshot, pictureInPicture
    }

    private var barItems: [BarItem] {
        var items: [BarItem] = [.speed]
        if !controller.isCasting { items.append(.picture) }
        items.append(.playbackOrder)
        if !controller.chapters.isEmpty { items.append(.chapters) }
        // The picture, its tracks and Picture in Picture belong to this
        // device's engine, so they go while casting.
        if !controller.qualities.isEmpty, !controller.isCasting { items.append(.quality) }
        if !controller.audioTracks.isEmpty || controller.videoTracks.count > 1, !controller.isCasting {
            items.append(.tracks)
        }
        items.append(.subtitles)
        if !controller.isCasting { items.append(.screenshot) }
        if controller.canPictureInPicture || controller.isPictureInPictureActive, !controller.isCasting {
            items.append(.pictureInPicture)
        }
        return items
    }

    /// The buttons the two-row bar keeps; the rest go in its More menu.
    private static let compactBarItems: Set<BarItem> = [.speed, .subtitles, .pictureInPicture]

    private var moreItems: [BarItem] { barItems.filter { !Self.compactBarItems.contains($0) } }

    @ViewBuilder
    private func barItem(_ item: BarItem) -> some View {
        switch item {
        case .speed: speedMenu
        case .picture: pictureMenu
        case .playbackOrder: playbackOrderMenu
        case .chapters: chaptersMenu
        case .quality: qualityMenu
        case .tracks: tracksMenu
        case .subtitles: subtitlesMenu
        case .screenshot: screenshotMenu
        case .pictureInPicture: pictureInPictureButton
        }
    }

    @ViewBuilder
    private var topBar: some View {
        if isTopBarCompact {
            VStack(alignment: .trailing, spacing: 12) {
                HStack(spacing: 14) {
                    closeButton
                    titleLabel
                    Spacer(minLength: 0)
                    GlassEffectContainer(spacing: 14) {
                        HStack(spacing: 14) { castAndAirPlay }
                    }
                }
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        ForEach(barItems.filter(Self.compactBarItems.contains), id: \.self) { barItem($0) }
                        if !moreItems.isEmpty { moreMenu }
                    }
                }
            }
        } else {
            HStack(spacing: 14) {
                closeButton
                titleLabel
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        ForEach(barItems, id: \.self) { barItem($0) }
                        castAndAirPlay
                    }
                }
            }
        }
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .keyboardShortcut(.cancelAction)
        .allowsHitTesting(showControls)
    }

    private var titleLabel: some View {
        Text(video.title)
            .font(.headline)
            .lineLimit(1)
            // The library's cards stay in the accessibility tree behind
            // the player, so tests find the title by this.
            .accessibilityIdentifier("Player Title")
            .padding(.horizontal, 20)
            .frame(height: 50)
            .glassEffect(.regular, in: .capsule)
            .allowsHitTesting(showControls)
    }

    @ViewBuilder
    private var castAndAirPlay: some View {
        // Kept in the bar while Google hides it, at no width and with the
        // bar's spacing taken back, so it can show again.
        CastButton(isEnabled: showControls, isShown: $isCastButtonShown)
            .frame(width: isCastButtonShown ? 50 : 0, height: 50)
            .glassEffect(.regular.interactive(), in: .circle)
            .opacity(isCastButtonShown ? 1 : 0)
            .padding(.leading, isCastButtonShown ? 0 : -14)

        if !controller.isCasting {
            AirPlayButton(isEnabled: showControls)
                .frame(width: 50, height: 50)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    /// The two-row bar's menu for the buttons it has no room for: each
    /// one's menu as a submenu, with what it is set to underneath.
    private var moreMenu: some View {
        Image(systemName: "ellipsis")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "More", isEnabled: showControls,
                            onOpen: menuOpened, onClose: menuClosed) {
                    moreItems.compactMap(moreSubmenu)
                }
            }
    }

    private func moreSubmenu(_ item: BarItem) -> UIMenuElement? {
        func submenu(_ title: String, _ value: String?, _ symbol: String, _ children: [UIMenuElement]) -> UIMenu {
            UIMenu(title: title, subtitle: value, image: UIImage(systemName: symbol), children: children)
        }
        switch item {
        case .picture: return submenu("Picture Size", pictureValue, "aspectratio", pictureMenuItems)
        case .playbackOrder: return submenu("Playback Order", playbackOrderValue, playbackOrderSymbol, playbackOrderItems)
        case .chapters: return submenu("Chapters", chapterValue, "list.bullet.rectangle", chapterItems)
        case .quality: return submenu("Quality", qualityValue, "dial.medium", qualityItems)
        case .tracks: return submenu("Audio", audioValue, "speaker.wave.2", trackItems)
        case .screenshot: return UIMenu(title: "", options: .displayInline, children: screenshotItems)
        case .speed, .subtitles, .pictureInPicture: return nil
        }
    }

    private var pictureInPictureButton: some View {
        let active = controller.isPictureInPictureActive
        return Button {
            controller.togglePictureInPicture()
        } label: {
            Image(systemName: active ? "pip.exit" : "pip.enter")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(active ? "Stop Picture in Picture" : "Picture in Picture")
        .allowsHitTesting(showControls)
    }

    private var speedMenu: some View {
        Text("\(controller.rate.formatted())×")
            .font(.headline.monospacedDigit())
            .foregroundStyle(.white)
            .frame(minWidth: 50, minHeight: 50)
            .padding(.horizontal, 6)
            .glassEffect(.regular, in: .capsule)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Playback Speed", isEnabled: showControls,
                            accessibilityValue: "\(controller.rate.formatted())×",
                            onOpen: menuOpened, onClose: menuClosed) {
                    Self.speeds.map { speed in
                        ControlMenu.choice("\(speed.formatted())×", isOn: controller.rate == speed) {
                            controller.setRate(speed)
                        }
                    }
                }
            }
    }

    /// Scaling, aspect ratio and zoom reset.
    private var pictureMenu: some View {
        Image(systemName: "aspectratio")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Picture Size", isEnabled: showControls,
                            accessibilityValue: pictureValue,
                            onOpen: menuOpened, onClose: menuClosed) {
                    pictureMenuItems
                }
            }
    }

    private var pictureValue: String {
        "\(framing.scaling.rawValue), \(framing.aspectRatio.rawValue)" + (zoom.isZoomed ? ", zoomed" : "")
    }

    private var pictureMenuItems: [UIMenuElement] {
        let scaling = VideoFraming.Scaling.allCases.map { scaling in
            ControlMenu.choice(scaling.rawValue, isOn: framing.scaling == scaling) {
                choose(\.scaling, scaling)
            }
        }
        // Stretch always takes the screen's shape, so the ratios are greyed out.
        let ratios = VideoFraming.AspectRatio.allCases.map { ratio in
            ControlMenu.choice(ratio.rawValue, isOn: framing.aspectRatio == ratio,
                               isEnabled: framing.scaling != .stretch) {
                choose(\.aspectRatio, ratio)
            }
        }
        var items: [UIMenuElement] = [
            UIMenu(title: "Scaling", options: .displayInline, children: scaling),
            UIMenu(title: "Aspect Ratio", options: .displayInline, children: ratios),
        ]
        if zoom.isZoomed {
            items.append(UIAction(title: "Reset Zoom", image: UIImage(systemName: "arrow.counterclockwise")) { _ in
                withAnimation(.smooth) { zoom = VideoZoom() }
            })
        }
        return items
    }

    private var playbackOrderSymbol: String {
        if queue.repeatMode == .one { return "repeat.1" }
        if queue.isShuffled { return "shuffle" }
        return queue.repeatMode == .all ? "repeat" : "list.bullet"
    }

    private var playbackOrderMenu: some View {
        Image(systemName: playbackOrderSymbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Playback Order", isEnabled: showControls,
                            accessibilityValue: playbackOrderValue,
                            onOpen: menuOpened, onClose: menuClosed) {
                    playbackOrderItems
                }
            }
    }

    private var playbackOrderValue: String {
        "Repeat \(queue.repeatMode.title), Shuffle \(queue.isShuffled ? "On" : "Off"), Play Next \(playNext ? "On" : "Off")"
    }

    private var playbackOrderItems: [UIMenuElement] {
        let repeats = PlaybackQueue<VideoItem>.Repeat.allCases.map { mode in
            ControlMenu.choice(mode.menuTitle, isOn: queue.repeatMode == mode) { setRepeat(mode) }
        }
        return [
            UIMenu(title: "Repeat", options: .displayInline, children: repeats),
            UIMenu(title: "", options: .displayInline, children: [
                ControlMenu.choice("Shuffle", isOn: queue.isShuffled) { setShuffle(!queue.isShuffled) },
                ControlMenu.choice("Play Next Automatically", isOn: playNext) { playNext.toggle() },
            ]),
        ]
    }

    private var chaptersMenu: some View {
        Image(systemName: "list.bullet.rectangle")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Chapters", isEnabled: showControls,
                            accessibilityValue: chapterValue,
                            onOpen: menuOpened, onClose: menuClosed) {
                    chapterItems
                }
            }
    }

    private var chapterValue: String? {
        controller.currentChapterIndex.map { controller.chapters[$0].title }
    }

    private var chapterItems: [UIMenuElement] {
        let current = controller.currentChapterIndex
        return controller.chapters.enumerated().map { index, chapter in
            let item = ControlMenu.choice(chapter.title, isOn: index == current) {
                controller.goToChapter(index)
            }
            item.subtitle = formatTime(chapter.start)
            return item
        }
    }

    /// The audio tracks, with their channels and codec, and the video
    /// tracks when there is more than one.
    private var tracksMenu: some View {
        Image(systemName: "speaker.wave.2")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Audio", isEnabled: showControls, accessibilityValue: audioValue,
                            onOpen: menuOpened, onClose: menuClosed) {
                    trackItems
                }
            }
    }

    /// The audio track playing.
    private var audioValue: String? {
        let audio = controller.audioTracks
        return audio.firstIndex(where: \.isSelected).map { audio[$0].title(number: $0 + 1) }
    }

    private var trackItems: [UIMenuElement] {
        var sections = [trackSection("Audio", controller.audioTracks)]
        if controller.videoTracks.count > 1 { sections.append(trackSection("Video", controller.videoTracks)) }
        return sections
    }

    /// An adaptive stream's Quality menu: Auto, or the highest picture
    /// height to play. Its value says what is playing now.
    private var qualityMenu: some View {
        Image(systemName: "dial.medium")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Quality", isEnabled: showControls, accessibilityValue: qualityValue,
                            onOpen: menuOpened, onClose: menuClosed) {
                    qualityItems
                }
            }
    }

    private var playingQuality: String? { controller.playingHeight.map { "\($0)p" } }

    private var qualityValue: String {
        controller.quality.map(\.title) ?? (playingQuality.map { "Auto · \($0)" } ?? "Auto")
    }

    private var qualityItems: [UIMenuElement] {
        let auto = ControlMenu.choice("Auto", isOn: controller.quality == nil) { controller.setQuality(nil) }
        auto.subtitle = playingQuality.map { "Playing \($0)" }
        let choices = controller.qualities.map { quality in
            let item = ControlMenu.choice(quality.title, isOn: controller.quality == quality) {
                controller.setQuality(quality)
            }
            item.subtitle = quality.detail
            return item
        }
        return [UIMenu(title: "Quality", options: .displayInline, children: [auto] + choices)]
    }

    private func trackSection(_ title: String, _ tracks: [MediaTrack]) -> UIMenu {
        UIMenu(title: title, options: .displayInline, children: tracks.enumerated().map { index, track in
            let item = ControlMenu.choice(track.title(number: index + 1), isOn: track.isSelected) {
                controller.selectTrack(track)
            }
            item.subtitle = track.detail
            return item
        })
    }

    // MARK: Subtitles

    private var subtitleStyle: SubtitleStyle {
        SubtitleStyle(typeface: subtitleTypeface, size: subtitleSize, color: subtitleColor,
                      background: subtitleBackground, shadow: subtitleShadow, bottomMargin: subtitleBottomMargin,
                      secondPlacement: subtitleSecondPlacement, overridesFileStyles: subtitleOverride)
    }

    /// The subtitle formats the Files picker offers.
    static let subtitleTypes: [UTType] = SubtitleFiles.types

    /// The subtitle tracks for the first and second slots, the timing panel,
    /// and adding a subtitle file.
    private var subtitlesMenu: some View {
        let subtitles = controller.subtitles
        let showing = subtitles.track(for: .primary).map { $0.title(number: subtitles.number(of: $0)) }
        return Image(systemName: subtitles.primaryID == nil ? "captions.bubble" : "captions.bubble.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Subtitles", isEnabled: showControls,
                            accessibilityValue: showing ?? "Off",
                            onOpen: menuOpened, onClose: menuClosed) {
                    subtitleMenuItems
                }
            }
    }

    private var subtitleMenuItems: [UIMenuElement] {
        let subtitles = controller.subtitles
        func choices(_ slot: SubtitleController.Slot) -> [UIMenuElement] {
            let off = ControlMenu.choice("Off", isOn: subtitles.id(for: slot) == nil) {
                Task { await subtitles.select(nil, slot: slot) }
            }
            return [off] + subtitles.tracks.map { track in
                let item = ControlMenu.choice(track.title(number: subtitles.number(of: track)),
                                              isOn: subtitles.id(for: slot) == track.id) {
                    Task { await subtitles.select(track.id, slot: slot) }
                }
                item.subtitle = track.detail
                return item
            }
        }
        var items: [UIMenuElement] = [UIMenu(title: "Subtitles", options: .displayInline, children: choices(.primary))]
        if !subtitles.tracks.isEmpty {
            let second = UIMenu(title: "Second Subtitles", subtitle: subtitles.track(for: .secondary).map {
                $0.title(number: subtitles.number(of: $0))
            } ?? "Off", image: UIImage(systemName: "captions.bubble"), children: choices(.secondary))
            items.append(UIMenu(title: "", options: .displayInline, children: [second]))
        }
        var actions: [UIMenuElement] = []
        if subtitles.primaryID != nil || subtitles.secondaryID != nil {
            actions.append(UIAction(title: "Adjust Timing…", image: UIImage(systemName: "timer")) { _ in
                // The menu closes after this; the panel keeps the controls up.
                DispatchQueue.main.async {
                    menuOpened()
                    withAnimation(.smooth(duration: 0.25)) { isAdjustingTiming = true }
                }
            })
        }
        // A stream has no folder to keep a subtitle file beside it.
        if !video.isStream {
            actions.append(UIAction(title: "Add Subtitle File…", image: UIImage(systemName: "doc.badge.plus")) { _ in
                DispatchQueue.main.async {
                    menuOpened()
                    isPickingSubtitles = true
                }
            })
        }
        if !actions.isEmpty { items.append(UIMenu(title: "", options: .displayInline, children: actions)) }
        return items
    }

    // MARK: Screenshots

    private var screenshotMenu: some View {
        Image(systemName: "camera")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .glassEffect(.regular, in: .circle)
            .accessibilityHidden(true)
            .allowsHitTesting(showControls)
            .overlay {
                ControlMenu(accessibilityLabel: "Screenshot", isEnabled: showControls && !isCapturing,
                            onOpen: menuOpened, onClose: menuClosed) {
                    screenshotItems
                }
            }
    }

    /// Greyed out while a screenshot is being saved.
    private var screenshotItems: [UIMenuElement] {
        let attributes: UIMenuElement.Attributes = isCapturing ? .disabled : []
        return [
            UIAction(title: "Take Screenshot", image: UIImage(systemName: "camera"), attributes: attributes) { _ in
                takeScreenshot(withSubtitles: false)
            },
            UIAction(title: "Take Screenshot with Subtitles", image: UIImage(systemName: "captions.bubble"),
                     attributes: attributes) { _ in
                takeScreenshot(withSubtitles: true)
            },
        ]
    }

    /// Captures the frame showing, with the subtitles showing at that
    /// moment if asked, and saves it to Photos.
    private func takeScreenshot(withSubtitles: Bool) {
        let primary = withSubtitles ? controller.subtitles.primaryCues : []
        let secondary = withSubtitles ? controller.subtitles.secondaryCues : []
        let style = subtitleStyle
        isCapturing = true
        Task {
            defer { isCapturing = false }
            guard let frame = await controller.engine.currentFrame(withSubtitles: withSubtitles) else {
                showToast(Screenshot.Failure.noFrame.message)
                return
            }
            let image = Screenshot.compose(frame: frame, primary: primary, secondary: secondary, style: style)
            do {
                try await Screenshot.saveToPhotos(image)
                showToast(withSubtitles ? "Screenshot with Subtitles Saved to Photos" : "Screenshot Saved to Photos")
            } catch let failure as Screenshot.Failure {
                showToast(failure.message)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.smooth(duration: 0.25)) { toast = message }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.4)) { toast = nil }
        }
    }

    private func skipSegmentButton(_ segment: SkippableSegment) -> some View {
        Button {
            controller.skipActiveSegment()
        } label: {
            Label(segment.buttonTitle, systemImage: "forward.fill")
                .font(.headline)
                .padding(.horizontal, 22)
                .frame(height: 50)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .keyboardShortcut("s", modifiers: [])
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 28)
        // Above the scrubber when the controls show; lower when they don't.
        .padding(.bottom, showControls ? 110 : 40)
        .transition(.opacity)
        .animation(.smooth(duration: 0.3), value: showControls)
    }

    private func choose<Value>(_ keyPath: WritableKeyPath<VideoFraming, Value>, _ value: Value) {
        withAnimation(.smooth) {
            framing[keyPath: keyPath] = value
            zoom = VideoZoom()       // a new framing starts unzoomed
        }
    }

    // MARK: Video and zoom

    private var videoLayer: some View {
        GeometryReader { proxy in
            let layout = framing.layout(in: proxy.size)
            PlayerSurface(engine: controller.engine, gravity: layout.gravity, size: layout.size)
                // A new view when the controller falls back to another engine.
                .id(ObjectIdentifier(controller.engine))
                .frame(width: layout.size.width, height: layout.size.height)
                .scaleEffect(zoom.scale)
                .offset(zoom.offset)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            screenSize = size
            zoom.offset = clamped(zoom.offset, scale: zoom.scale)
        }
    }

    private func clamped(_ offset: CGSize, scale: CGFloat) -> CGSize {
        VideoZoom.clampedOffset(offset, scale: scale,
                                content: framing.layout(in: screenSize).size, container: screenSize)
    }

    private func pinchChanged(_ value: MagnifyGesture.Value) {
        // The first finger of a pinch may already have started a swipe.
        cancelSwipe()
        let start = zoomAtGestureStart ?? zoom
        zoomAtGestureStart = start
        let scale = VideoZoom.clampedScale(start.scale * value.magnification)
        zoom = VideoZoom(scale: scale, offset: clamped(zoom.offset, scale: scale))
        if !isPinching { withAnimation(.smooth(duration: 0.2)) { isPinching = true } }
    }

    private func panChanged(_ value: DragGesture.Value) {
        guard zoom.isZoomed else {
            swipeChanged(value)
            return
        }
        let start = zoomAtGestureStart ?? zoom
        zoomAtGestureStart = start
        let proposed = CGSize(width: start.offset.width + value.translation.width,
                              height: start.offset.height + value.translation.height)
        zoom.offset = clamped(proposed, scale: zoom.scale)
    }

    private func gestureEnded() {
        zoomAtGestureStart = nil
        endSwipe()
        // A pinch that ends just above 1× snaps back to the whole picture.
        if zoom.scale < 1.05 {
            withAnimation(.smooth) { zoom = VideoZoom() }
        }
        withAnimation(.smooth(duration: 0.4)) { isPinching = false }
    }

    // MARK: Swipes and double taps

    private var enabledSwipes: Set<SwipeControl> {
        var controls = PlayerSettings.swipeControls(seek: swipeSeek, brightness: swipeBrightness, volume: swipeVolume)
        if controller.duration <= 0 || controller.errorMessage != nil { controls.remove(.seek) }
        return controls
    }

    private func swipeChanged(_ value: DragGesture.Value) {
        guard !isPinching else { return }
        if activeSwipe == nil {
            guard let control = SwipeControl.decide(start: value.startLocation, translation: value.translation,
                                                    in: screenSize, enabled: enabledSwipes) else { return }
            switch control {
            case .seek:
                activeSwipe = ActiveSwipe(control: control, startValue: controller.currentTime)
                // The scrubber and its preview show where the swipe lands.
                hideTask?.cancel()
                reveal()
                controller.beginScrubbing()
            case .brightness:
                activeSwipe = ActiveSwipe(control: control, startValue: ScreenBrightness.level)
            case .volume:
                activeSwipe = ActiveSwipe(control: control, startValue: systemVolume.level)
            }
        }
        guard let swipe = activeSwipe else { return }
        switch swipe.control {
        case .seek:
            let target = SwipeControl.seekTarget(startTime: swipe.startValue, translation: value.translation.width,
                                                 width: screenSize.width, duration: controller.duration)
            controller.scrub(to: target)
            show(.seek(to: target, from: swipe.startValue))
        case .brightness:
            let level = SwipeControl.level(startLevel: swipe.startValue, translation: value.translation.height,
                                           height: screenSize.height)
            ScreenBrightness.level = level
            show(.brightness(level))
        case .volume:
            let level = SwipeControl.level(startLevel: swipe.startValue, translation: value.translation.height,
                                           height: screenSize.height)
            systemVolume.set(level)
            show(.volume(level))
        }
    }

    private func endSwipe() {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        if swipe.control == .seek {
            controller.endScrubbing()
            scheduleHide()
        }
        hideHUD()
    }

    /// Puts things back as they were before the swipe.
    private func cancelSwipe() {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        switch swipe.control {
        case .seek:
            controller.scrub(to: swipe.startValue)
            controller.endScrubbing()
            scheduleHide()
        case .brightness:
            ScreenBrightness.level = swipe.startValue
        case .volume:
            systemVolume.set(swipe.startValue)
        }
        hudHideTask?.cancel()
        hud = nil
    }

    /// The left third skips back, the right third forward, the middle plays
    /// or pauses.
    private func doubleTapped(at location: CGPoint) {
        guard controller.errorMessage == nil, screenSize.width > 0 else { return }
        let third = screenSize.width / 3
        if location.x < third {
            controller.skip(by: -Double(skipBackward))
            flash(.skip(seconds: skipBackward, forward: false))
        } else if location.x > third * 2 {
            controller.skip(by: Double(skipForward))
            flash(.skip(seconds: skipForward, forward: true))
        } else {
            controller.togglePlay()
        }
    }

    private func show(_ newHUD: GestureHUD) {
        hudHideTask?.cancel()
        if hud == nil {
            withAnimation(.smooth(duration: 0.2)) { hud = newHUD }
        } else {
            hud = newHUD
        }
    }

    /// Shows `hud` for a moment.
    private func flash(_ newHUD: GestureHUD) {
        show(newHUD)
        hideHUD()
    }

    private func hideHUD() {
        hudHideTask?.cancel()
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.4)) { hud = nil }
        }
    }

    // MARK: Transport

    /// Diameters and symbol sizes of the transport buttons: previous and
    /// next, skip, and play. The compact set fits a 375-point-wide iPhone.
    private var transportSizes: (end: CGFloat, skip: CGFloat, play: CGFloat, spacing: CGFloat) {
        isTransportCompact ? (44, 56, 80, 14) : (60, 76, 108, 44)
    }

    private func transportFont(_ diameter: CGFloat) -> Font {
        // As in the full size: 22 on 60, 28 on 76, 44 on 108.
        .system(size: (diameter * (diameter >= 100 ? 0.41 : 0.37)).rounded(), weight: .semibold)
    }

    private var transport: some View {
        let sizes = transportSizes
        // Glass shapes closer than the container's spacing melt together,
        // so the compact row, with its buttons 14 points apart, uses less.
        return GlassEffectContainer(spacing: isTransportCompact ? 8 : 40) {
            HStack(spacing: sizes.spacing) {
                if hasPlaylist {
                    transportButton("backward.end.fill", diameter: sizes.end, font: transportFont(sizes.end)) {
                        playPreviousVideo()
                    }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .accessibilityLabel("Previous Video")
                }

                transportButton(PlayerSettings.skipSymbol(seconds: skipBackward, forward: false),
                                diameter: sizes.skip, font: transportFont(sizes.skip)) {
                    controller.skip(by: -Double(skipBackward))
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel(PlayerSettings.skipLabel(seconds: skipBackward, forward: false))

                transportButton(controller.isPlaying ? "pause.fill" : "play.fill",
                                diameter: sizes.play,
                                font: transportFont(sizes.play)) {
                    controller.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")

                transportButton(PlayerSettings.skipSymbol(seconds: skipForward, forward: true),
                                diameter: sizes.skip, font: transportFont(sizes.skip)) {
                    controller.skip(by: Double(skipForward))
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel(PlayerSettings.skipLabel(seconds: skipForward, forward: true))

                if hasPlaylist {
                    transportButton("forward.end.fill", diameter: sizes.end, font: transportFont(sizes.end)) {
                        playNextVideo()
                    }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(!queue.hasNext)
                    .opacity(queue.hasNext ? 1 : 0.4)
                    .accessibilityLabel("Next Video")
                }
            }
        }
    }

    private var hasPlaylist: Bool { queue.items.count > 1 }

    private func transportButton(
        _ symbol: String,
        diameter: CGFloat,
        font: Font,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            scheduleHide()
        } label: {
            Image(systemName: symbol)
                .font(font)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: diameter, height: diameter)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private var scrubber: some View {
        HStack(spacing: isNarrow ? 10 : 16) {
            Text(formatTime(controller.currentTime))
                .frame(minWidth: 56, alignment: .leading)

            Slider(
                value: Binding(
                    get: { controller.currentTime },
                    set: { controller.scrub(to: $0) }
                ),
                in: 0...max(controller.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        hideTask?.cancel()
                        controller.beginScrubbing()
                    } else {
                        controller.endScrubbing()
                        scheduleHide()
                    }
                }
            )
            .disabled(controller.duration <= 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.scrubberSpace)) } action: { frame in
                sliderFrame = frame
            }

            Text("-" + formatTime(max(controller.duration - controller.currentTime, 0)))
                .frame(minWidth: 56, alignment: .trailing)
        }
        .font(.subheadline.weight(.medium).monospacedDigit())
        .padding(.horizontal, isNarrow ? 16 : 24)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .capsule)
        // A drag anywhere on the bar seeks. The slider itself follows only a
        // drag that starts on its thumb; any other drag here went on to the
        // player's zoom transition, which took it as a swipe to close.
        .contentShape(.capsule)
        .highPriorityGesture(
            DragGesture(minimumDistance: 2)
                .updating($isDraggingSeekBar) { _, dragging, _ in dragging = true }
                .onChanged(seekBarDragChanged)
        )
        .onChange(of: isDraggingSeekBar) { _, dragging in
            if !dragging { endSeekBarDrag() }   // lifted or cancelled
        }
        .overlay(alignment: .topLeading) {
            if controller.isScrubbing {
                seekPreview
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { previewSize = $0 }
                    // Centred over the slider's thumb, just above the capsule.
                    .offset(x: thumbX - previewSize.width / 2, y: -previewSize.height - 12)
                    .transition(.opacity)
            }
        }
        .coordinateSpace(.named(Self.scrubberSpace))
        .frame(maxWidth: 960)
    }

    private static let scrubberSpace = "Scrubber"

    private func seekBarDragChanged(_ value: DragGesture.Value) {
        guard controller.duration > 0, controller.errorMessage == nil else { return }
        if seekBarDragStart == nil {
            seekBarDragStart = controller.currentTime
            hideTask?.cancel()
            controller.beginScrubbing()
        }
        guard let start = seekBarDragStart else { return }
        controller.scrub(to: SeekBarDrag.target(startTime: start, translation: value.translation.width,
                                                sliderWidth: sliderFrame.width, duration: controller.duration))
    }

    private func endSeekBarDrag() {
        guard seekBarDragStart != nil else { return }
        seekBarDragStart = nil
        controller.endScrubbing()
        scheduleHide()
    }

    /// Where the slider's thumb is, in the scrubber's coordinates.
    private var thumbX: CGFloat {
        let fraction = controller.duration > 0 ? min(max(controller.currentTime / controller.duration, 0), 1) : 0
        // The thumb's centre stops short of the track's ends by about half its width.
        let inset = SeekBarDrag.thumbInset
        return sliderFrame.minX + inset + (sliderFrame.width - inset * 2) * fraction
    }

    /// The frame at the place the slider or a swipe is about to seek to.
    private var seekPreview: some View {
        VStack(spacing: 6) {
            Group {
                if let image = controller.preview.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    // Until the first frame arrives, or when the engine has none.
                    Color.black
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { ProgressView().opacity(controller.preview.isLoading ? 1 : 0) }
                }
            }
            .frame(width: 240)
            .clipShape(.rect(cornerRadius: 12))

            Text(formatTime(controller.currentTime))
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .padding(8)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Seek Preview")
        .accessibilityValue(controller.preview.image == nil ? "No frame" : formatTime(controller.preview.imageTime ?? 0))
        .accessibilityIdentifier("Seek Preview")
    }

    // MARK: Auto hide

    private func toggleControls() {
        guard !isMenuOpen, Date.now.timeIntervalSince(menuClosedAt) > 0.5 else { return }
        if showControls {
            hideTask?.cancel()
            withAnimation(.smooth(duration: 0.3)) { showControls = false }
        } else {
            reveal()
            scheduleHide()
        }
    }

    /// Keeps the controls up while a menu is open; closing it, with or
    /// without a choice, restarts the timer.
    private func menuOpened() {
        isMenuOpen = true
        hideTask?.cancel()
    }

    private func menuClosed() {
        isMenuOpen = false
        menuClosedAt = .now
        scheduleHide()
    }

    private func reveal() {
        withAnimation(.smooth(duration: 0.3)) { showControls = true }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, controller.isPlaying, !controller.isScrubbing else { return }
            withAnimation(.smooth(duration: 0.4)) { showControls = false }
        }
    }
}

