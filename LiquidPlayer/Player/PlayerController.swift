import AVFoundation
import Observation

/// Wraps AVPlayer and publishes the state the controls need.
/// The initializer is deliberately cheap; call `start()` when the view appears.
@MainActor
@Observable
final class PlayerController {
    let player = AVPlayer()

    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var rate: Float = 1
    private(set) var isScrubbing = false
    private(set) var errorMessage: String?

    private let url: URL
    private let startAt: Double
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var started = false

    init(url: URL, startAt: Double) {
        self.url = url
        self.startAt = startAt
    }

    func start(autoplay: Bool = true) {
        guard !started else { return }
        started = true

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }

        Task {
            do {
                let (length, playable) = try await item.asset.load(.duration, .isPlayable)
                guard playable else {
                    errorMessage = "This format is not supported by iPadOS. MP4, M4V and MOV files play best."
                    return
                }
                duration = length.seconds.isFinite ? length.seconds : 0
                if startAt > 5, startAt < duration - 5 {
                    currentTime = startAt
                    _ = await player.seek(
                        to: CMTime(seconds: startAt, preferredTimescale: 600),
                        toleranceBefore: .zero,
                        toleranceAfter: .zero
                    )
                }
                if autoplay { play() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player.replaceCurrentItem(with: nil)
        isPlaying = false
    }

    // MARK: Transport

    func play() {
        if duration > 0, currentTime >= duration - 0.5 {
            currentTime = 0
            seek(to: 0, precise: true)
        }
        player.play()          // plays at `defaultRate`
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func skip(by delta: Double) {
        let target = min(max(currentTime + delta, 0), max(duration, 0))
        currentTime = target
        seek(to: target, precise: true)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.defaultRate = newRate
        if isPlaying { player.rate = newRate }
    }

    // MARK: Scrubbing

    func beginScrubbing() { isScrubbing = true }

    func scrub(to time: Double) {
        currentTime = time
        seek(to: time, precise: false)   // fast, approximate while dragging
    }

    func endScrubbing() {
        isScrubbing = false
        seek(to: currentTime, precise: true)
    }

    // MARK: Private

    private func seek(to seconds: Double, precise: Bool) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        if precise {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    private func tick(_ time: CMTime) {
        if !isScrubbing, time.seconds.isFinite {
            currentTime = time.seconds
        }
        isPlaying = player.timeControlStatus != .paused
        if let item = player.currentItem, item.status == .failed {
            errorMessage = item.error?.localizedDescription ?? "Playback failed."
        }
    }
}
