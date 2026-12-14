import CoreGraphics
import Testing
@testable import LiquidPlayer

@Suite("Swipe controls")
struct SwipeControlTests {
    let screen = CGSize(width: 1000, height: 800)
    let all: Set<SwipeControl> = [.seek, .brightness, .volume]

    @Test func smallMovementsDecideNothing() {
        #expect(SwipeControl.decide(start: CGPoint(x: 100, y: 400), translation: CGSize(width: 8, height: 8),
                                    in: screen, enabled: all) == nil)
    }

    @Test func sidewaysSeeksAnywhere() {
        for x in [100.0, 900.0] {
            #expect(SwipeControl.decide(start: CGPoint(x: x, y: 400), translation: CGSize(width: -30, height: 10),
                                        in: screen, enabled: all) == .seek)
        }
    }

    @Test func upAndDownDependOnTheSide() {
        #expect(SwipeControl.decide(start: CGPoint(x: 200, y: 400), translation: CGSize(width: 3, height: -40),
                                    in: screen, enabled: all) == .brightness)
        #expect(SwipeControl.decide(start: CGPoint(x: 800, y: 400), translation: CGSize(width: 3, height: 40),
                                    in: screen, enabled: all) == .volume)
    }

    @Test func turnedOffControlsDoNothing() {
        #expect(SwipeControl.decide(start: CGPoint(x: 800, y: 400), translation: CGSize(width: 0, height: 40),
                                    in: screen, enabled: [.seek, .brightness]) == nil)
        #expect(SwipeControl.decide(start: CGPoint(x: 800, y: 400), translation: CGSize(width: 40, height: 0),
                                    in: screen, enabled: [.volume]) == nil)
    }

    @Test func seekTargets() {
        // Half the width is 45 s on a long video…
        #expect(SwipeControl.seekTarget(startTime: 100, translation: 500, width: 1000, duration: 600) == 145)
        #expect(SwipeControl.seekTarget(startTime: 100, translation: -250, width: 1000, duration: 600) == 77.5)
        // …and half the video on a short one.
        #expect(SwipeControl.seekTarget(startTime: 10, translation: 500, width: 1000, duration: 30) == 25)
        // Clamped to the video.
        #expect(SwipeControl.seekTarget(startTime: 10, translation: -900, width: 1000, duration: 600) == 0)
        #expect(SwipeControl.seekTarget(startTime: 590, translation: 900, width: 1000, duration: 600) == 600)
    }

    @Test func levels() {
        #expect(SwipeControl.level(startLevel: 0.5, translation: -300, height: 900) == 1)
        #expect(SwipeControl.level(startLevel: 0.5, translation: -150, height: 900) == 0.75)
        #expect(SwipeControl.level(startLevel: 0.5, translation: 600, height: 900) == 0)
    }
}

@Suite("Seek bar drags")
struct SeekBarDragTests {
    // A 624-point slider has a 600-point track.
    @Test func movesByThePartOfTheTrackCrossed() {
        #expect(SeekBarDrag.target(startTime: 10, translation: 150, sliderWidth: 624, duration: 120) == 40)
        #expect(SeekBarDrag.target(startTime: 40, translation: -60, sliderWidth: 624, duration: 120) == 28)
    }

    @Test func staysWithinTheVideo() {
        #expect(SeekBarDrag.target(startTime: 100, translation: 600, sliderWidth: 624, duration: 120) == 120)
        #expect(SeekBarDrag.target(startTime: 5, translation: -600, sliderWidth: 624, duration: 120) == 0)
    }

    @Test func noTrackOrNoLengthLeavesTheTime() {
        #expect(SeekBarDrag.target(startTime: 7, translation: 50, sliderWidth: 20, duration: 120) == 7)
        #expect(SeekBarDrag.target(startTime: 7, translation: 50, sliderWidth: 624, duration: 0) == 7)
    }
}
