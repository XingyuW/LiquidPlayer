import SwiftUI

/// How the player draws the subtitles it draws itself (text subtitle files,
/// and text tracks in MP4 and QuickTime files), from Settings.
struct SubtitleStyle: Equatable {
    enum Typeface: String, CaseIterable, Identifiable {
        case system = "System"
        case rounded = "Rounded"
        case serif = "Serif"
        case monospaced = "Monospaced"
        case avenir = "Avenir Next"
        case georgia = "Georgia"

        var id: Self { self }

        func font(size: CGFloat) -> Font {
            switch self {
            case .system: .system(size: size, weight: .semibold)
            case .rounded: .system(size: size, weight: .semibold, design: .rounded)
            case .serif: .system(size: size, weight: .semibold, design: .serif)
            case .monospaced: .system(size: size, weight: .medium, design: .monospaced)
            case .avenir: .custom("AvenirNext-DemiBold", fixedSize: size)
            case .georgia: .custom("Georgia-Bold", fixedSize: size)
            }
        }
    }

    enum Size: String, CaseIterable, Identifiable {
        case small = "Small"
        case medium = "Medium"
        case large = "Large"
        case extraLarge = "Extra Large"

        var id: Self { self }

        /// Text height as a share of the shorter side of the area subtitles
        /// are drawn over (the height of a landscape screen or video).
        var share: CGFloat {
            switch self {
            case .small: 0.032
            case .medium: 0.042
            case .large: 0.054
            case .extraLarge: 0.07
            }
        }

        /// For libVLC, which draws some tracks itself: its own scale.
        var engineScale: Double {
            Double(share / Size.medium.share)
        }
    }

    enum TextColor: String, CaseIterable, Identifiable {
        case white = "White"
        case yellow = "Yellow"
        case cyan = "Cyan"
        case green = "Green"
        case pink = "Pink"

        var id: Self { self }

        var color: Color {
            switch self {
            case .white: .white
            case .yellow: Color(red: 1, green: 0.92, blue: 0.23)
            case .cyan: Color(red: 0.4, green: 0.93, blue: 1)
            case .green: Color(red: 0.45, green: 1, blue: 0.5)
            case .pink: Color(red: 1, green: 0.6, blue: 0.85)
            }
        }
    }

    enum Background: String, CaseIterable, Identifiable {
        case none = "None"
        case translucent = "Translucent Box"
        case solid = "Solid Box"

        var id: Self { self }
    }

    enum Shadow: String, CaseIterable, Identifiable {
        case none = "None"
        case drop = "Drop Shadow"
        case outline = "Outline"

        var id: Self { self }
    }

    /// Where the second subtitle track goes when two are shown.
    enum SecondPlacement: String, CaseIterable, Identifiable {
        case top = "Top of the Screen"
        case abovePrimary = "Above the First"

        var id: Self { self }
    }

    var typeface: Typeface = .system
    var size: Size = .medium
    var color: TextColor = .white
    var background: Background = .none
    var shadow: Shadow = .outline
    /// The gap below the subtitles, as a share of the height.
    var bottomMargin: Double = 0.06
    var secondPlacement: SecondPlacement = .top
    /// Draw files' own colours, bold and placement (ASS styles, <font>
    /// colours) in this style instead.
    var overridesFileStyles = false

    /// The margins offered, as shares of the height.
    static let bottomMargins: [Double] = [0.02, 0.06, 0.1, 0.15, 0.2, 0.25]

    /// The text size for an area of `size`, from its shorter side, so a
    /// portrait screen does not get larger text than a landscape one.
    func fontSize(for size: CGSize) -> CGFloat {
        max(14, (min(size.width, size.height) * self.size.share).rounded())
    }
}

/// The subtitle settings' keys and how they are read.
extension PlayerSettings {
    static let subtitleTypefaceKey = "subtitleTypeface"
    static let subtitleSizeKey = "subtitleSize"
    static let subtitleColorKey = "subtitleColor"
    static let subtitleBackgroundKey = "subtitleBackground"
    static let subtitleShadowKey = "subtitleShadow"
    static let subtitleBottomMarginKey = "subtitleBottomMargin"
    static let subtitleSecondPlacementKey = "subtitleSecondPlacement"
    static let subtitleOverrideKey = "subtitleOverridesFileStyles"
    /// "" (off), "device", or a language code.
    static let preferredSubtitleLanguageKey = "preferredSubtitleLanguage"
    /// "" (none) or a language code, shown with the first.
    static let secondSubtitleLanguageKey = "secondSubtitleLanguage"
    /// Whether a subtitle file beside the video shows by itself (on by default).
    static let showSubtitleFilesKey = "showSubtitleFilesAutomatically"

    static let subtitleKeys = [subtitleTypefaceKey, subtitleSizeKey, subtitleColorKey, subtitleBackgroundKey,
                               subtitleShadowKey, subtitleBottomMarginKey, subtitleSecondPlacementKey,
                               subtitleOverrideKey, preferredSubtitleLanguageKey, secondSubtitleLanguageKey,
                               showSubtitleFilesKey]

    /// The stored subtitle language that means no subtitles unless chosen.
    static let subtitlesOff = ""

    /// The languages to choose a subtitle track by, best first; empty
    /// shows none.
    static func preferredSubtitleLanguages(_ stored: String, device: [String] = Locale.preferredLanguages) -> [String] {
        switch stored {
        case subtitlesOff: []
        case deviceLanguage: device
        default: [stored]
        }
    }

    static func subtitleStyle(_ defaults: UserDefaults) -> SubtitleStyle {
        var style = SubtitleStyle()
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        style.typeface = value(subtitleTypefaceKey, style.typeface)
        style.size = value(subtitleSizeKey, style.size)
        style.color = value(subtitleColorKey, style.color)
        style.background = value(subtitleBackgroundKey, style.background)
        style.shadow = value(subtitleShadowKey, style.shadow)
        style.secondPlacement = value(subtitleSecondPlacementKey, style.secondPlacement)
        if let margin = defaults.object(forKey: subtitleBottomMarginKey) as? Double { style.bottomMargin = margin }
        style.overridesFileStyles = defaults.bool(forKey: subtitleOverrideKey)
        return style
    }
}

/// The subtitles showing now, drawn in `style` over an area of `size`: the
/// first track's at the bottom, the second's at the top or above the first.
/// Used both on the player and for screenshots, so they match.
struct SubtitleLayer: View {
    let primary: [SubtitleCue]
    let secondary: [SubtitleCue]
    let style: SubtitleStyle
    let size: CGSize
    /// Extra room at the bottom and top, while the player's controls show.
    var bottomInset: CGFloat = 0
    var topInset: CGFloat = 0

    var body: some View {
        let fontSize = style.fontSize(for: size)
        let bottom = CGFloat(style.bottomMargin) * size.height + bottomInset
        let top = max(size.height * 0.04, 12) + topInset
        // Cues that ask for the top (ASS alignment, WebVTT line settings)
        // go there unless the file's styles are overridden.
        let primaryTop = style.overridesFileStyles ? [] : primary.filter { $0.placement == .top }
        let primaryBottom = style.overridesFileStyles ? primary : primary.filter { $0.placement != .top }
        let secondOnTop = style.secondPlacement == .top

        ZStack {
            VStack(spacing: fontSize * 0.3) {
                if secondOnTop { block(secondary, fontSize: fontSize, identifier: "Second Subtitle") }
                block(primaryTop, fontSize: fontSize, identifier: "Subtitle")
                Spacer(minLength: 0)
            }
            .padding(.top, top)

            VStack(spacing: fontSize * 0.3) {
                Spacer(minLength: 0)
                if !secondOnTop { block(secondary, fontSize: fontSize, identifier: "Second Subtitle") }
                block(primaryBottom, fontSize: fontSize, identifier: "Subtitle")
            }
            .padding(.bottom, bottom)
        }
        .padding(.horizontal, size.width * 0.08)
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private func block(_ cues: [SubtitleCue], fontSize: CGFloat, identifier: String) -> some View {
        if !cues.isEmpty {
            VStack(spacing: fontSize * 0.15) {
                ForEach(Array(cues.enumerated()), id: \.offset) { _, cue in
                    cueText(cue, fontSize: fontSize)
                        .accessibilityIdentifier(identifier)
                        .accessibilityLabel(cue.text)
                }
            }
        }
    }

    private func cueText(_ cue: SubtitleCue, fontSize: CGFloat) -> some View {
        var text = Text(verbatim: "")
        for run in cue.runs {
            var piece = Text(verbatim: run.text)
                .italic(run.isItalic)
                .underline(run.isUnderlined)
            if !style.overridesFileStyles {
                piece = piece.bold(run.isBold)
                if let color = run.color {
                    piece = piece.foregroundStyle(Color(red: Double((color >> 16) & 0xFF) / 255,
                                                        green: Double((color >> 8) & 0xFF) / 255,
                                                        blue: Double(color & 0xFF) / 255))
                }
            }
            text = Text("\(text)\(piece)")
        }
        return text
            .font(style.typeface.font(size: fontSize))
            .foregroundStyle(style.color.color)
            .multilineTextAlignment(.center)
            .lineSpacing(fontSize * 0.08)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, style.background == .none ? 0 : fontSize * 0.4)
            .padding(.vertical, style.background == .none ? 0 : fontSize * 0.12)
            .background {
                switch style.background {
                case .none: EmptyView()
                case .translucent: RoundedRectangle(cornerRadius: fontSize * 0.2).fill(.black.opacity(0.55))
                case .solid: RoundedRectangle(cornerRadius: fontSize * 0.2).fill(.black)
                }
            }
            .modifier(SubtitleShadow(shadow: style.shadow, fontSize: fontSize))
    }
}

private struct SubtitleShadow: ViewModifier {
    let shadow: SubtitleStyle.Shadow
    let fontSize: CGFloat

    func body(content: Content) -> some View {
        switch shadow {
        case .none:
            content
        case .drop:
            content.shadow(color: .black.opacity(0.85), radius: fontSize * 0.08, x: 0, y: fontSize * 0.06)
        case .outline:
            // Tight dark halos stacked read as an outline around each letter.
            let radius = max(1, fontSize * 0.045)
            content
                .shadow(color: .black, radius: radius)
                .shadow(color: .black, radius: radius)
                .shadow(color: .black.opacity(0.8), radius: radius * 1.6)
        }
    }
}
