import SwiftUI
import AVFoundation

/// Full screen player with floating Liquid Glass controls.
struct PlayerView: View {
    let video: VideoItem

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

    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(video: VideoItem, startTime: Double) {
        self.video = video
        _controller = State(initialValue: PlayerController(url: video.url, startAt: startTime))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            videoLayer
                .ignoresSafeArea()
                // libVLC adds its own touch-handling views inside the surface,
                // so taps are caught by a layer above it instead.
                .allowsHitTesting(false)

            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture { toggleControls() }
                .gesture(MagnifyGesture().onChanged(pinchChanged).onEnded { _ in gestureEnded() })
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged(panChanged).onEnded { _ in gestureEnded() })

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
                .opacity(showControls ? 1 : 0)
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            #if DEBUG
            controller.start(autoplay: DebugTestHooks.autoplay)
            #else
            controller.start()
            #endif
            nowPlaying = NowPlayingSession(controller: controller, title: video.title,
                                           skipBackward: Double(skipBackward),
                                           skipForward: Double(skipForward))
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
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
        .onChange(of: controller.isPlaying) { _, playing in
            if playing { scheduleHide() } else { reveal() }
            nowPlaying?.update()
        }
        // The Lock Screen moves the position on by itself from the rate, so
        // it only needs the new values after a seek, a length or a speed.
        .onChange(of: controller.duration) { nowPlaying?.update() }
        .onChange(of: controller.rate) { nowPlaying?.update() }
        .onChange(of: Int(controller.currentTime) / 5) { nowPlaying?.update() }
    }

    private func saveProgress() {
        library.saveProgress(for: video, time: controller.currentTime, duration: controller.duration)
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
        .padding(.horizontal, 28)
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

    private var topBar: some View {
        HStack(spacing: 14) {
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

            Text(video.title)
                .font(.headline)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(height: 50)
                .glassEffect(.regular, in: .capsule)
                .allowsHitTesting(showControls)

            Spacer(minLength: 0)

            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 14) {
                    speedMenu

                    pictureMenu

                    if controller.canPictureInPicture || controller.isPictureInPictureActive {
                        pictureInPictureButton
                    }

                    AirPlayButton(isEnabled: showControls)
                        .frame(width: 50, height: 50)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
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
                            accessibilityValue: "\(framing.scaling.rawValue), \(framing.aspectRatio.rawValue)"
                                + (zoom.isZoomed ? ", zoomed" : ""),
                            onOpen: menuOpened, onClose: menuClosed) {
                    pictureMenuItems
                }
            }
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
        let start = zoomAtGestureStart ?? zoom
        zoomAtGestureStart = start
        let scale = VideoZoom.clampedScale(start.scale * value.magnification)
        zoom = VideoZoom(scale: scale, offset: clamped(zoom.offset, scale: scale))
        if !isPinching { withAnimation(.smooth(duration: 0.2)) { isPinching = true } }
    }

    private func panChanged(_ value: DragGesture.Value) {
        guard zoom.isZoomed else { return }
        let start = zoomAtGestureStart ?? zoom
        zoomAtGestureStart = start
        let proposed = CGSize(width: start.offset.width + value.translation.width,
                              height: start.offset.height + value.translation.height)
        zoom.offset = clamped(proposed, scale: zoom.scale)
    }

    private func gestureEnded() {
        zoomAtGestureStart = nil
        // A pinch that ends just above 1× snaps back to the whole picture.
        if zoom.scale < 1.05 {
            withAnimation(.smooth) { zoom = VideoZoom() }
        }
        withAnimation(.smooth(duration: 0.4)) { isPinching = false }
    }

    private var transport: some View {
        GlassEffectContainer(spacing: 40) {
            HStack(spacing: 44) {
                transportButton(PlayerSettings.skipSymbol(seconds: skipBackward, forward: false),
                                diameter: 76, font: .system(size: 28, weight: .semibold)) {
                    controller.skip(by: -Double(skipBackward))
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel(PlayerSettings.skipLabel(seconds: skipBackward, forward: false))

                transportButton(controller.isPlaying ? "pause.fill" : "play.fill",
                                diameter: 108,
                                font: .system(size: 44, weight: .semibold)) {
                    controller.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")

                transportButton(PlayerSettings.skipSymbol(seconds: skipForward, forward: true),
                                diameter: 76, font: .system(size: 28, weight: .semibold)) {
                    controller.skip(by: Double(skipForward))
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel(PlayerSettings.skipLabel(seconds: skipForward, forward: true))
            }
        }
    }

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
        HStack(spacing: 16) {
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

            Text("-" + formatTime(max(controller.duration - controller.currentTime, 0)))
                .frame(minWidth: 56, alignment: .trailing)
        }
        .font(.subheadline.weight(.medium).monospacedDigit())
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 960)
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

