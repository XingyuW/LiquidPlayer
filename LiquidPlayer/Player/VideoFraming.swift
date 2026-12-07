import CoreGraphics

/// How the picture sits on the screen: a scaling mode and an optional forced
/// aspect ratio. Pure geometry, so the rules are tested without any video.
struct VideoFraming: Equatable {
    enum Scaling: String, CaseIterable, Identifiable {
        case fit = "Fit"
        case fill = "Fill"
        case stretch = "Stretch"

        var id: Self { self }
    }

    enum AspectRatio: String, CaseIterable, Identifiable {
        case original = "Original"
        case wide = "16:9"
        case standard = "4:3"
        case flat = "1.85:1"
        case scope = "2.39:1"
        case square = "1:1"

        var id: Self { self }

        /// Width divided by height, or nil for the video's own shape.
        var value: CGFloat? {
            switch self {
            case .original: nil
            case .wide: 16.0 / 9.0
            case .standard: 4.0 / 3.0
            case .flat: 1.85
            case .scope: 2.39
            case .square: 1
            }
        }
    }

    /// The size of the video view, centred in the screen, and how the engine
    /// should draw into it.
    struct Layout: Equatable {
        var size: CGSize
        var gravity: VideoGravity
    }

    var scaling: Scaling = .fit
    var aspectRatio: AspectRatio = .original

    /// Stretch ignores the aspect ratio. A forced ratio sizes the view to
    /// that shape (inside the screen for Fit, covering it for Fill) and
    /// stretches the picture to it. The video's own shape is left to the
    /// engine, which knows it (including non-square pixels).
    func layout(in container: CGSize) -> Layout {
        guard container.width > 0, container.height > 0, scaling != .stretch else {
            return Layout(size: container, gravity: scaling == .stretch ? .stretch : .fit)
        }
        guard let ratio = aspectRatio.value else {
            return Layout(size: container, gravity: scaling == .fill ? .fill : .fit)
        }
        let isWiderThanContainer = ratio > container.width / container.height
        // Fit is limited by the screen's width when the picture is wider than
        // the screen; Fill is limited the other way round.
        let matchesWidth = isWiderThanContainer == (scaling == .fit)
        let size = matchesWidth
            ? CGSize(width: container.width, height: container.width / ratio)
            : CGSize(width: container.height * ratio, height: container.height)
        return Layout(size: size, gravity: .stretch)
    }
}

/// Pinch zoom and pan, about the centre of the screen.
struct VideoZoom: Equatable {
    static let scaleRange: ClosedRange<CGFloat> = 1...5

    var scale: CGFloat = 1
    var offset: CGSize = .zero

    var isZoomed: Bool { scale > 1.001 }

    static func clampedScale(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return scaleRange.lowerBound }
        return min(max(scale, scaleRange.lowerBound), scaleRange.upperBound)
    }

    /// Limits a pan so the zoomed picture never slides away from a screen
    /// edge it covers. `content` is the unzoomed picture area (the video
    /// view, at most the screen's size), so a letterboxed picture can only
    /// be panned once it is zoomed past the screen.
    static func clampedOffset(_ offset: CGSize, scale: CGFloat, content: CGSize, container: CGSize) -> CGSize {
        let visible = CGSize(width: min(content.width, container.width), height: min(content.height, container.height))
        let maxX = max(0, (visible.width * scale - container.width) / 2)
        let maxY = max(0, (visible.height * scale - container.height) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
    }
}
