import Foundation

/// How a video that was left part way through starts again.
enum ResumeBehavior: String, CaseIterable, Identifiable {
    case resume, beginning, ask

    var id: Self { self }

    var title: String {
        switch self {
        case .resume: "Resume Where I Left Off"
        case .beginning: "Always Start from the Beginning"
        case .ask: "Ask Each Time"
        }
    }

    /// Whether the library shows how far a video was watched (the bar on
    /// its card, "Resume at", and the percentage on its Play button): only
    /// when that is where it will start again. The saved position is kept
    /// either way, so it shows again when the setting is changed back.
    var showsSavedPosition: Bool { self == .resume }
}

/// Where a video should start, given the saved position and the setting.
enum StartDecision: Equatable {
    case start(at: Double)
    /// Offer to resume at the given time or start from the beginning.
    case ask(resumeAt: Double)

    init(behavior: ResumeBehavior, savedTime: Double) {
        guard savedTime > 0 else {
            self = .start(at: 0)
            return
        }
        switch behavior {
        case .resume: self = .start(at: savedTime)
        case .beginning: self = .start(at: 0)
        case .ask: self = .ask(resumeAt: savedTime)
        }
    }
}

/// The app's settings, kept in `UserDefaults` and read with `@AppStorage`.
enum PlayerSettings {
    static let skipBackwardKey = "skipBackwardSeconds"
    static let skipForwardKey = "skipForwardSeconds"
    static let resumeBehaviorKey = "resumeBehavior"
    /// Whether the next video starts when one ends.
    static let playNextKey = "playNextAutomatically"
    /// A `PlaybackQueue.Repeat` raw value.
    static let repeatKey = "repeatMode"
    static let shuffleKey = "shuffle"
    /// Whether intros and end credits are skipped without asking.
    static let autoSkipIntroKey = "skipIntrosAutomatically"
    static let autoSkipCreditsKey = "skipCreditsAutomatically"
    /// Gestures on the video, each on by default.
    static let swipeSeekKey = "swipeSidewaysToSeek"
    static let swipeBrightnessKey = "swipeLeftSideForBrightness"
    static let swipeVolumeKey = "swipeRightSideForVolume"
    static let doubleTapSkipKey = "doubleTapSidesToSkip"
    static let preferredAudioLanguageKey = "preferredAudioLanguage"
    static let spatializeStereoKey = "spatializeStereo"
    static let allKeys = [skipBackwardKey, skipForwardKey, resumeBehaviorKey, playNextKey, repeatKey, shuffleKey,
                          autoSkipIntroKey, autoSkipCreditsKey,
                          swipeSeekKey, swipeBrightnessKey, swipeVolumeKey, doubleTapSkipKey,
                          preferredAudioLanguageKey, spatializeStereoKey] + subtitleKeys

    /// The stored audio language that means the file's default track.
    static let fileDefaultLanguage = ""
    /// The stored audio language that means the languages set for the device.
    static let deviceLanguage = "device"
    /// Languages offered for audio, besides the two above.
    static let audioLanguageChoices = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh", "ru",
                                       "ar", "hi", "nl", "sv", "pl", "tr"]

    /// The languages to choose an audio track by, best first, for the stored
    /// choice. Empty keeps the file's default track.
    static func preferredAudioLanguages(_ stored: String,
                                        device: [String] = Locale.preferredLanguages) -> [String] {
        switch stored {
        case fileDefaultLanguage: []
        case deviceLanguage: device
        default: [stored]
        }
    }

    /// Whether mono and stereo audio are spatialized too (on by default).
    static func spatializeStereo(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: spatializeStereoKey) as? Bool ?? true
    }

    /// The swipe controls turned on in Settings.
    static func swipeControls(seek: Bool, brightness: Bool, volume: Bool) -> Set<SwipeControl> {
        var controls: Set<SwipeControl> = []
        if seek { controls.insert(.seek) }
        if brightness { controls.insert(.brightness) }
        if volume { controls.insert(.volume) }
        return controls
    }

    /// The segment kinds to skip automatically, from the two settings.
    static func autoSkipKinds(intro: Bool, credits: Bool) -> Set<SkippableSegment.Kind> {
        var kinds: Set<SkippableSegment.Kind> = []
        if intro { kinds.insert(.intro) }
        if credits { kinds.insert(.credits) }
        return kinds
    }

    static let defaultSkip = 10
    /// The skip lengths offered, each with a matching SF Symbol.
    static let skipChoices = [5, 10, 15, 30, 45, 60, 75, 90]

    /// A stored length that is not one of the choices (edited by hand, or
    /// from an older version) falls back to the default.
    static func skipSeconds(_ stored: Int) -> Int {
        skipChoices.contains(stored) ? stored : defaultSkip
    }

    static func skipSymbol(seconds: Int, forward: Bool) -> String {
        "\(forward ? "goforward" : "gobackward").\(skipSeconds(seconds))"
    }

    static func skipLabel(seconds: Int, forward: Bool) -> String {
        "\(forward ? "Forward" : "Back") \(skipSeconds(seconds)) Seconds"
    }
}
