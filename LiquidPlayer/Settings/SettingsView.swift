import SwiftUI

/// Playback settings: skip lengths and how part-watched videos start.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(PlayerSettings.skipBackwardKey) private var skipBackward = PlayerSettings.defaultSkip
    @AppStorage(PlayerSettings.skipForwardKey) private var skipForward = PlayerSettings.defaultSkip
    @AppStorage(PlayerSettings.resumeBehaviorKey) private var resumeBehavior = ResumeBehavior.resume
    @AppStorage(PlayerSettings.playNextKey) private var playNext = false
    @AppStorage(PlayerSettings.autoSkipIntroKey) private var autoSkipIntro = false
    @AppStorage(PlayerSettings.autoSkipCreditsKey) private var autoSkipCredits = false
    @AppStorage(PlayerSettings.swipeSeekKey) private var swipeSeek = true
    @AppStorage(PlayerSettings.swipeBrightnessKey) private var swipeBrightness = true
    @AppStorage(PlayerSettings.swipeVolumeKey) private var swipeVolume = true
    @AppStorage(PlayerSettings.doubleTapSkipKey) private var doubleTapSkip = true
    @AppStorage(PlayerSettings.preferredAudioLanguageKey) private var preferredAudioLanguage = PlayerSettings.fileDefaultLanguage
    @AppStorage(PlayerSettings.spatializeStereoKey) private var spatializeStereo = true

    /// The languages offered, in alphabetical order of their names.
    private var audioLanguages: [(code: String, name: String)] {
        PlayerSettings.audioLanguageChoices
            .map { (code: $0, name: Locale.current.localizedString(forLanguageCode: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    skipPicker("Skip Back", selection: $skipBackward)
                    skipPicker("Skip Forward", selection: $skipForward)
                } header: {
                    Text("Skipping")
                } footer: {
                    Text("Used by the player’s skip buttons, the arrow keys and the Lock Screen.")
                }

                Section {
                    Picker("Resume", selection: $resumeBehavior) {
                        ForEach(ResumeBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Videos You Have Started")
                } footer: {
                    Text("Positions are saved either way, so changing this later still finds your place.")
                }

                Section {
                    Picker("Preferred Language", selection: $preferredAudioLanguage) {
                        Text("File’s Default").tag(PlayerSettings.fileDefaultLanguage)
                        Text("Device Language").tag(PlayerSettings.deviceLanguage)
                        ForEach(audioLanguages, id: \.code) { language in
                            Text(language.name).tag(language.code)
                        }
                    }
                    Toggle("Spatialize Stereo", isOn: $spatializeStereo)
                } header: {
                    Text("Audio")
                } footer: {
                    Text("When a video has audio in more than one language, this one plays; otherwise the file’s default does. With headphones that support Spatial Audio, multichannel audio is spatialized; Spatialize Stereo does the same for mono and stereo in MP4, MOV and M4V videos.")
                }

                Section {
                    Toggle("Play Next Video Automatically", isOn: $playNext)
                } header: {
                    Text("Playlist")
                } footer: {
                    Text("The player goes through the library in the order shown, or the search results if you searched. Repeat and Shuffle are in the player’s Playback Order menu.")
                }

                Section {
                    Toggle("Skip Intros Automatically", isOn: $autoSkipIntro)
                    Toggle("Skip Credits Automatically", isOn: $autoSkipCredits)
                } header: {
                    Text("Intros and Credits")
                } footer: {
                    Text("Found from chapter names such as “Intro”, “Opening” or “End Credits”. When these are off, the player shows a Skip Intro or Skip Credits button instead.")
                }

                Section {
                    Toggle("Swipe Sideways to Seek", isOn: $swipeSeek)
                    Toggle("Swipe Up or Down on the Left for Brightness", isOn: $swipeBrightness)
                    Toggle("Swipe Up or Down on the Right for Volume", isOn: $swipeVolume)
                    Toggle("Double-Tap the Sides to Skip", isOn: $doubleTapSkip)
                } header: {
                    Text("Gestures")
                } footer: {
                    Text("On the video, when it is not zoomed in. A double tap on the left or right skips by the lengths above; in the middle it plays or pauses.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func skipPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: Binding(
            get: { PlayerSettings.skipSeconds(selection.wrappedValue) },
            set: { selection.wrappedValue = $0 }
        )) {
            ForEach(PlayerSettings.skipChoices, id: \.self) { seconds in
                Text("\(seconds) seconds").tag(seconds)
            }
        }
    }
}
