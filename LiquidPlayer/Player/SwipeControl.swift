import CoreGraphics
import Foundation

/// What a one-finger swipe on the unzoomed video does: sideways seeks,
/// up and down on the left half sets the screen brightness, and on the right
/// half the volume. The direction is decided once, from the first movement,
/// and kept until the finger lifts.
enum SwipeControl: Equatable {
    case seek
    case brightness
    case volume

    /// Movement before a direction is decided, in points.
    static let threshold: CGFloat = 16

    /// The control for a swipe that started at `start` and has moved by
    /// `translation`, or nil while it has not moved far enough, or when the
    /// control it would be is turned off in Settings.
    static func decide(start: CGPoint, translation: CGSize, in size: CGSize,
                       enabled: Set<SwipeControl>) -> SwipeControl? {
        guard hypot(translation.width, translation.height) >= threshold, size.width > 0 else { return nil }
        let control: SwipeControl
        if abs(translation.width) > abs(translation.height) {
            control = .seek
        } else {
            control = start.x < size.width / 2 ? .brightness : .volume
        }
        return enabled.contains(control) ? control : nil
    }

    /// A swipe across the whole width moves this far, or the whole video if shorter.
    static let secondsPerWidth: Double = 90

    /// Where a seek swipe that began at `startTime` lands, within the video.
    static func seekTarget(startTime: Double, translation: CGFloat, width: CGFloat, duration: Double) -> Double {
        guard width > 0, duration > 0 else { return startTime }
        let span = min(duration, secondsPerWidth)
        let target = startTime + Double(translation / width) * span
        return min(max(target, 0), duration)
    }

    /// A swipe up two thirds of the height goes from 0 to 1.
    static func level(startLevel: Double, translation: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return startLevel }
        let change = Double(-translation / (height * 2 / 3))
        return min(max(startLevel + change, 0), 1)
    }
}

/// A drag on the seek bar, which may start anywhere on it (the thumb, the
/// track or the time labels): the video moves by the part of the track the
/// finger moves across, so a drag that starts on the thumb keeps it under
/// the finger, and one that starts elsewhere does not jump.
enum SeekBarDrag {
    /// How far the thumb's centre stops short of each end of the slider.
    static let thumbInset: CGFloat = 12

    /// Where a drag that began at `startTime` lands, within the video, for a
    /// slider `sliderWidth` wide.
    static func target(startTime: Double, translation: CGFloat, sliderWidth: CGFloat, duration: Double) -> Double {
        let track = sliderWidth - thumbInset * 2
        guard track > 0, duration > 0 else { return startTime }
        let target = startTime + Double(translation / track) * duration
        return min(max(target, 0), duration)
    }
}
