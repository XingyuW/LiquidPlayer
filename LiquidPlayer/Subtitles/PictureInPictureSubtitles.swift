import SwiftUI

/// Keeps a `SubtitleBurnIn` filled while Picture in Picture shows: the
/// subtitles of the next stretch of the video, each change drawn once as
/// the player draws them (`SubtitleLayer`, in the current style) at the
/// video's own size, and cut down to the part with text in it.
@MainActor
final class PictureInPictureSubtitles {
    let burnIn = SubtitleBurnIn()
    /// How far ahead of the playhead, and behind it, subtitles are ready.
    static let ahead = 20.0
    static let behind = 2.0

    private var images: [Key: (image: CGImage, rect: CGRect)?] = [:]
    private var timer: Timer?

    private struct Key: Hashable {
        let primary: [Cue]
        let secondary: [Cue]
    }

    /// A cue as drawn: its text and placement, not its times.
    private struct Cue: Hashable {
        let text: [String]
        let styles: [Int]
        let colors: [UInt32?]
        let top: Bool

        init(_ cue: SubtitleCue) {
            text = cue.runs.map(\.text)
            styles = cue.runs.map { ($0.isItalic ? 1 : 0) | ($0.isBold ? 2 : 0) | ($0.isUnderlined ? 4 : 0) }
            colors = cue.runs.map(\.color)
            top = cue.placement == .top
        }
    }

    /// Fills the burn-in now and every second until `stop`, from what the
    /// arguments return each time.
    func start(time: @escaping () -> Double, subtitles: SubtitleController,
               style: @escaping () -> SubtitleStyle, videoSize: @escaping () -> CGSize?) {
        stop()
        let fill = { [weak self] in
            guard let self, let size = videoSize() else { return }
            burnIn.set(segments(from: time(), subtitles: subtitles, style: style(), size: size))
        }
        fill()
        let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { fill() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        burnIn.set([])
        images = [:]
    }

    /// The subtitles from a little before `time` to `ahead` after it, as
    /// stretches in which the same cues show.
    func segments(from time: Double, subtitles: SubtitleController, style: SubtitleStyle,
                  size: CGSize) -> [SubtitleBurnIn.Segment] {
        let slots: [(cues: [SubtitleCue], delay: Double)] = SubtitleController.Slot.allCases.map { slot in
            (subtitles.allCues(for: slot), subtitles.delay(for: slot))
        }
        let end = time + Self.ahead
        var start = max(0, time - Self.behind)
        var result: [SubtitleBurnIn.Segment] = []
        var used: Set<Key> = []
        while start < end, result.count < 200 {
            let showing = slots.map { $0.cues.showing(at: start - $0.delay) }
            let next = slots.compactMap { slot in slot.cues.nextChange(after: start - slot.delay).map { $0 + slot.delay } }.min()
            let stop = min(next ?? end, end)
            guard stop > start else { break }
            if !showing[0].isEmpty || !showing[1].isEmpty {
                let key = Key(primary: showing[0].map(Cue.init), secondary: showing[1].map(Cue.init))
                used.insert(key)
                if images[key] == nil {
                    images[key] = Self.render(primary: showing[0], secondary: showing[1], style: style, size: size)
                }
                if let drawn = images[key] ?? nil {
                    result.append(.init(start: start, end: stop, image: drawn.image, rect: drawn.rect))
                }
            }
            start = stop
        }
        images = images.filter { used.contains($0.key) }
        return result
    }

    /// The cues drawn on a clear frame of `size`, cut down to the pixels
    /// they cover. Nil if nothing was drawn.
    static func render(primary: [SubtitleCue], secondary: [SubtitleCue], style: SubtitleStyle,
                       size: CGSize) -> (image: CGImage, rect: CGRect)? {
        let renderer = ImageRenderer(content: SubtitleLayer(primary: primary, secondary: secondary, style: style, size: size)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(size)
        renderer.isOpaque = false
        guard let image = renderer.cgImage, let rect = drawnRect(of: image),
              let cropped = image.cropping(to: rect) else { return nil }
        return (cropped, rect)
    }

    /// The smallest rectangle holding every pixel of `image` that is not
    /// clear, in pixels from the top left.
    static func drawnRect(of image: CGImage) -> CGRect? {
        let width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let found: CGRect? = alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var minX = width, minY = height, maxX = -1, maxY = -1
            let pixels = buffer.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width where pixels[row + x] != 0 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        return found
    }
}
