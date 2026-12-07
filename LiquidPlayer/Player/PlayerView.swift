import SwiftUI
import AVFoundation

/// Full screen player with floating Liquid Glass controls.
struct PlayerView: View {
    let video: VideoItem

    @Environment(VideoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var controller: PlayerController
    @State private var showControls = true
    @State private var fillScreen = false
    @State private var hideTask: Task<Void, Never>?
    /// While a menu is open, and for a moment after: the tap that dismisses
    /// a menu also reaches the video, and must not hide the controls.
    @State private var isMenuOpen = false
    @State private var menuClosedAt: Date = .distantPast

    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(video: VideoItem, startTime: Double) {
        self.video = video
        _controller = State(initialValue: PlayerController(url: video.url, startAt: startTime))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { proxy in
                PlayerSurface(engine: controller.engine, gravity: fillScreen ? .fill : .fit, size: proxy.size)
                    // A new view when the controller falls back to another engine.
                    .id(ObjectIdentifier(controller.engine))
            }
                .ignoresSafeArea()
                // libVLC adds its own touch-handling views inside the surface,
                // so taps are caught by a layer above it instead.
                .allowsHitTesting(false)

            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture { toggleControls() }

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
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            library.saveProgress(for: video, time: controller.currentTime, duration: controller.duration)
            controller.stop()
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing { scheduleHide() } else { reveal() }
        }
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

                    Button {
                        withAnimation(.smooth) { fillScreen.toggle() }
                        scheduleHide()
                    } label: {
                        Image(systemName: fillScreen
                              ? "arrow.down.right.and.arrow.up.left"
                              : "arrow.up.left.and.arrow.down.right")
                            .font(.title3.weight(.semibold))
                            .frame(width: 50, height: 50)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(fillScreen ? "Fit to Screen" : "Fill Screen")
                    .allowsHitTesting(showControls)

                    AirPlayButton(isEnabled: showControls)
                        .frame(width: 50, height: 50)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
        }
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

    private var transport: some View {
        GlassEffectContainer(spacing: 40) {
            HStack(spacing: 44) {
                transportButton("gobackward.10", diameter: 76, font: .system(size: 28, weight: .semibold)) {
                    controller.skip(by: -10)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel("Back 10 Seconds")

                transportButton(controller.isPlaying ? "pause.fill" : "play.fill",
                                diameter: 108,
                                font: .system(size: 44, weight: .semibold)) {
                    controller.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")

                transportButton("goforward.10", diameter: 76, font: .system(size: 28, weight: .semibold)) {
                    controller.skip(by: 10)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel("Forward 10 Seconds")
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
