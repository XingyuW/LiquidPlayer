import CoreGraphics
import Testing
@testable import LiquidPlayer

@Suite("VideoFraming")
struct VideoFramingTests {
    /// iPad Pro 13-inch in landscape and portrait, in points.
    let landscape = CGSize(width: 1376, height: 1032)
    let portrait = CGSize(width: 1032, height: 1376)

    private func layout(_ scaling: VideoFraming.Scaling, _ ratio: VideoFraming.AspectRatio, in container: CGSize)
        -> VideoFraming.Layout {
        VideoFraming(scaling: scaling, aspectRatio: ratio).layout(in: container)
    }

    @Test func originalShapeIsLeftToTheEngine() {
        #expect(layout(.fit, .original, in: landscape) == .init(size: landscape, gravity: .fit))
        #expect(layout(.fill, .original, in: landscape) == .init(size: landscape, gravity: .fill))
    }

    @Test func stretchFillsTheScreenWhateverTheRatio() {
        for ratio in VideoFraming.AspectRatio.allCases {
            #expect(layout(.stretch, ratio, in: portrait) == .init(size: portrait, gravity: .stretch))
        }
    }

    @Test("A forced ratio sizes the view to it", arguments: [
        // 16:9 on a 4:3 landscape screen: Fit uses the full width (bars above
        // and below), Fill uses the full height (sides cropped).
        (VideoFraming.Scaling.fit, VideoFraming.AspectRatio.wide, CGSize(width: 1376, height: 774)),
        (.fill, .wide, CGSize(width: 1834.667, height: 1032)),
        // 4:3 on a 4:3 screen is exact either way.
        (.fit, .standard, CGSize(width: 1376, height: 1032)),
        (.fill, .standard, CGSize(width: 1376, height: 1032)),
        // 1:1 is narrower than the screen: Fit uses the height, Fill the width.
        (.fit, .square, CGSize(width: 1032, height: 1032)),
        (.fill, .square, CGSize(width: 1376, height: 1376)),
        (.fit, .scope, CGSize(width: 1376, height: 575.732)),
        (.fit, .flat, CGSize(width: 1376, height: 743.784)),
    ])
    func forcedRatio(scaling: VideoFraming.Scaling, ratio: VideoFraming.AspectRatio, expected: CGSize) {
        let result = layout(scaling, ratio, in: landscape)
        #expect(result.gravity == .stretch)
        #expect(abs(result.size.width - expected.width) < 0.01)
        #expect(abs(result.size.height - expected.height) < 0.01)
    }

    @Test func forcedRatioInPortrait() {
        let fit = layout(.fit, .wide, in: portrait)
        #expect(fit.size.width == 1032)
        #expect(abs(fit.size.height - 580.5) < 0.01)
        let fill = layout(.fill, .wide, in: portrait)
        #expect(fill.size.height == 1376)
        #expect(abs(fill.size.width - 2446.222) < 0.01)
    }

    @Test func emptyContainerDoesNotDivideByZero() {
        #expect(layout(.fit, .wide, in: .zero) == .init(size: .zero, gravity: .fit))
    }
}

@Suite("VideoZoom")
struct VideoZoomTests {
    let screen = CGSize(width: 1376, height: 1032)

    @Test("Zoom stays between 1× and 5×", arguments: [
        (0.5, 1.0), (1.0, 1.0), (2.5, 2.5), (5.0, 5.0), (9.0, 5.0), (.nan, 1.0), (.infinity, 1.0),
    ] as [(CGFloat, CGFloat)])
    func scaleIsClamped(input: CGFloat, expected: CGFloat) {
        #expect(VideoZoom.clampedScale(input) == expected)
    }

    @Test func noPanAtOneTimes() {
        let offset = VideoZoom.clampedOffset(CGSize(width: 300, height: -200), scale: 1, content: screen, container: screen)
        #expect(offset == .zero)
    }

    @Test func panStopsAtTheEdgeOfTheZoomedPicture() {
        // At 2× a full-screen picture is twice the screen: a quarter of each
        // side is out of view, so it can move by half a screen width.
        let offset = VideoZoom.clampedOffset(CGSize(width: 5000, height: -5000), scale: 2, content: screen, container: screen)
        #expect(offset == CGSize(width: 688, height: -516))
        let inside = VideoZoom.clampedOffset(CGSize(width: 100, height: 50), scale: 2, content: screen, container: screen)
        #expect(inside == CGSize(width: 100, height: 50))
    }

    @Test func letterboxedPictureOnlyPansOnceItOverflows() {
        // A 2.39:1 picture fitted to the width is 576 points tall.
        let content = CGSize(width: 1376, height: 575.732)
        let at1_5 = VideoZoom.clampedOffset(CGSize(width: 0, height: 400), scale: 1.5, content: content, container: screen)
        #expect(at1_5.height == 0)                       // 864 points tall: still inside the screen
        let at3 = VideoZoom.clampedOffset(CGSize(width: 0, height: 400), scale: 3, content: content, container: screen)
        #expect(abs(at3.height - (575.732 * 3 - 1032) / 2) < 0.01)
    }

    @Test func filledPictureLargerThanTheScreenPansLikeTheScreen() {
        // Fill crops to the screen, so the cropped parts are not panned to.
        let content = CGSize(width: 1834.667, height: 1032)
        let offset = VideoZoom.clampedOffset(CGSize(width: 5000, height: 0), scale: 2, content: content, container: screen)
        #expect(offset.width == 688)
    }
}
