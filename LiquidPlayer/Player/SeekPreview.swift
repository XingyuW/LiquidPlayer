import CoreGraphics
import Foundation
import Observation

/// The frame shown above the scrubber while dragging it.
///
/// Decoding a frame takes longer than the slider takes to move, so at most
/// one frame is being made at a time; when it is done, only the latest
/// position asked for is made next, and the positions skipped meanwhile are
/// dropped. Positions are rounded to `step` seconds, so dragging within the
/// same second asks for nothing new.
@MainActor
@Observable
final class SeekPreview {
    private(set) var image: CGImage?
    /// The position `image` shows.
    private(set) var imageTime: Double?
    private(set) var isLoading = false

    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var lastAsked: Double?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let step: Double
    @ObservationIgnored private let load: (Double) async -> CGImage?

    init(step: Double = 1, load: @escaping (Double) async -> CGImage?) {
        self.step = step
        self.load = load
    }

    func request(_ time: Double) {
        let rounded = (max(time, 0) / step).rounded() * step
        guard rounded != lastAsked else { return }
        lastAsked = rounded
        wanted = rounded
        guard !isLoading else { return }
        isLoading = true
        Task { await run() }
    }

    /// Forgets the image, for example when dragging ends. A frame still
    /// being made is thrown away when it arrives.
    func clear() {
        generation += 1
        wanted = nil
        lastAsked = nil
        image = nil
        imageTime = nil
    }

    private func run() async {
        while let time = wanted {
            wanted = nil
            let started = generation
            let frame = await load(time)
            if started == generation, let frame {
                image = frame
                imageTime = time
            }
        }
        isLoading = false
    }
}
