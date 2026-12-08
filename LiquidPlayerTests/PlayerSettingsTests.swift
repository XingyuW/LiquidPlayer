import Testing
import UIKit
@testable import LiquidPlayer

@Suite("Player settings")
struct PlayerSettingsTests {
    @Test("A video never started always starts at the beginning", arguments: ResumeBehavior.allCases)
    func unstartedVideoStartsAtZero(behavior: ResumeBehavior) {
        #expect(StartDecision(behavior: behavior, savedTime: 0) == .start(at: 0))
    }

    @Test func resumeStartsAtTheSavedPosition() {
        #expect(StartDecision(behavior: .resume, savedTime: 95) == .start(at: 95))
    }

    @Test func beginningIgnoresTheSavedPosition() {
        #expect(StartDecision(behavior: .beginning, savedTime: 95) == .start(at: 0))
    }

    @Test func askOffersTheSavedPosition() {
        #expect(StartDecision(behavior: .ask, savedTime: 95) == .ask(resumeAt: 95))
    }

    @Test("Only Resume Where I Left Off shows how far a video was watched", arguments: ResumeBehavior.allCases)
    func savedPositionShowsOnlyWhenResuming(behavior: ResumeBehavior) {
        #expect(behavior.showsSavedPosition == (behavior == .resume))
    }

    @Test func everySkipChoiceHasASymbolAndLabel() {
        for seconds in PlayerSettings.skipChoices {
            #expect(PlayerSettings.skipSymbol(seconds: seconds, forward: true) == "goforward.\(seconds)")
            #expect(PlayerSettings.skipSymbol(seconds: seconds, forward: false) == "gobackward.\(seconds)")
            #expect(PlayerSettings.skipLabel(seconds: seconds, forward: false) == "Back \(seconds) Seconds")
            for forward in [true, false] {
                let name = PlayerSettings.skipSymbol(seconds: seconds, forward: forward)
                #expect(UIImage(systemName: name) != nil, "no SF Symbol \(name)")
            }
        }
    }

    @Test("A stored length that is not offered falls back to 10 s", arguments: [0, 7, -5, 600])
    func unknownSkipFallsBack(stored: Int) {
        #expect(PlayerSettings.skipSeconds(stored) == 10)
        #expect(PlayerSettings.skipSymbol(seconds: stored, forward: true) == "goforward.10")
    }

    @Test func swipeControlsFollowTheirSettings() {
        #expect(PlayerSettings.swipeControls(seek: true, brightness: true, volume: true) == [.seek, .brightness, .volume])
        #expect(PlayerSettings.swipeControls(seek: false, brightness: true, volume: false) == [.brightness])
        #expect(PlayerSettings.swipeControls(seek: false, brightness: false, volume: false).isEmpty)
    }

    @Test func gestureSettingsAreResetWithTheOthers() {
        for key in [PlayerSettings.swipeSeekKey, PlayerSettings.swipeBrightnessKey,
                    PlayerSettings.swipeVolumeKey, PlayerSettings.doubleTapSkipKey] {
            #expect(PlayerSettings.allKeys.contains(key))
        }
    }
}
