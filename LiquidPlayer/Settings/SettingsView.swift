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
    @AppStorage(PlayerSettings.preferredSubtitleLanguageKey) private var preferredSubtitleLanguage = PlayerSettings.subtitlesOff
    @AppStorage(PlayerSettings.secondSubtitleLanguageKey) private var secondSubtitleLanguage = ""
    @AppStorage(PlayerSettings.showSubtitleFilesKey) private var showSubtitleFiles = true
    @AppStorage(PlayerSettings.subtitleTypefaceKey) private var subtitleTypeface = SubtitleStyle.Typeface.system
    @AppStorage(PlayerSettings.subtitleSizeKey) private var subtitleSize = SubtitleStyle.Size.medium
    @AppStorage(PlayerSettings.subtitleColorKey) private var subtitleColor = SubtitleStyle.TextColor.white
    @AppStorage(PlayerSettings.subtitleBackgroundKey) private var subtitleBackground = SubtitleStyle.Background.none
    @AppStorage(PlayerSettings.subtitleShadowKey) private var subtitleShadow = SubtitleStyle.Shadow.outline
    @AppStorage(PlayerSettings.subtitleBottomMarginKey) private var subtitleBottomMargin = SubtitleStyle().bottomMargin
    @AppStorage(PlayerSettings.subtitleSecondPlacementKey) private var subtitleSecondPlacement = SubtitleStyle.SecondPlacement.top
    @AppStorage(PlayerSettings.subtitleOverrideKey) private var subtitleOverride = false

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
                    Picker("Language", selection: $preferredSubtitleLanguage) {
                        Text("Off").tag(PlayerSettings.subtitlesOff)
                        Text("Device Language").tag(PlayerSettings.deviceLanguage)
                        ForEach(audioLanguages, id: \.code) { language in
                            Text(language.name).tag(language.code)
                        }
                    }
                    Picker("Second Language", selection: $secondSubtitleLanguage) {
                        Text("None").tag("")
                        ForEach(audioLanguages, id: \.code) { language in
                            Text(language.name).tag(language.code)
                        }
                    }
                    .disabled(preferredSubtitleLanguage == PlayerSettings.subtitlesOff)
                    Toggle("Show Subtitle Files Automatically", isOn: $showSubtitleFiles)
                } header: {
                    Text("Subtitles")
                } footer: {
                    Text("Subtitles in this language show when a video has them, in the file or as a subtitle file beside it (such as “Movie.en.srt”). A second language shows at the same time, for learning or for viewers who speak different languages. With Show Subtitle Files Automatically, a subtitle file in the video’s folder shows when nothing in your language does: one named after the video (“Movie.ass”), one with the same episode number (“S01E02”), or any, when the video is the only one in its folder.")
                }

                Section {
                    subtitlePreview
                    Picker("Font", selection: $subtitleTypeface) {
                        ForEach(SubtitleStyle.Typeface.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Size", selection: $subtitleSize) {
                        ForEach(SubtitleStyle.Size.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Color", selection: $subtitleColor) {
                        ForEach(SubtitleStyle.TextColor.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Background", selection: $subtitleBackground) {
                        ForEach(SubtitleStyle.Background.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Shadow", selection: $subtitleShadow) {
                        ForEach(SubtitleStyle.Shadow.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Position", selection: $subtitleBottomMargin) {
                        ForEach(SubtitleStyle.bottomMargins, id: \.self) { margin in
                            Text(margin == SubtitleStyle().bottomMargin ? "\(Int(margin * 100))% from the Bottom (Default)"
                                 : "\(Int(margin * 100))% from the Bottom").tag(margin)
                        }
                    }
                    Picker("Second Subtitles", selection: $subtitleSecondPlacement) {
                        ForEach(SubtitleStyle.SecondPlacement.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Override File Styles", isOn: $subtitleOverride)
                } header: {
                    Text("Subtitle Style")
                } footer: {
                    Text("Override File Styles draws subtitles that bring their own colours, bold text and placement (such as ASS files) in this style; italics are kept. Subtitles that VLC draws itself (picture-based ones such as PGS, VobSub and DVB, and text the app cannot read itself) follow the Size and timing only. Timing is adjusted from the player’s Subtitles menu.")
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

    private var subtitleStyle: SubtitleStyle {
        SubtitleStyle(typeface: subtitleTypeface, size: subtitleSize, color: subtitleColor,
                      background: subtitleBackground, shadow: subtitleShadow, bottomMargin: subtitleBottomMargin,
                      secondPlacement: subtitleSecondPlacement, overridesFileStyles: subtitleOverride)
    }

    /// The style on a sample frame, as a 16:9 slice of a 13-inch screen.
    private var subtitlePreview: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width, height: proxy.size.width * 9 / 16)
            ZStack {
                LinearGradient(colors: [Color(red: 0.35, green: 0.55, blue: 0.8), Color(red: 0.9, green: 0.8, blue: 0.6)],
                               startPoint: .top, endPoint: .bottom)
                SubtitleLayer(primary: [SubtitleCue(start: 0, end: 1, runs: [
                                  SubtitleCue.Run(text: "The quick brown fox "),
                                  SubtitleCue.Run(text: "jumps", isItalic: true),
                                  SubtitleCue.Run(text: " over the lazy dog."),
                              ])],
                              secondary: secondSubtitleLanguage.isEmpty ? [] : [SubtitleCue(start: 0, end: 1, text: "Second language")],
                              style: subtitleStyle, size: size)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: 12))
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Subtitle preview")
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
