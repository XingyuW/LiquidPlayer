import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// What a gesture shows while it acts: a symbol with a level (brightness,
/// volume) or with text (a seek or a skip).
struct GestureHUD: Equatable {
    let symbol: String
    var text: String?
    var level: Double?

    static func seek(to target: Double, from start: Double) -> GestureHUD {
        let delta = target - start
        let sign = delta < 0 ? "−" : "+"
        return GestureHUD(symbol: delta < 0 ? "backward.fill" : "forward.fill",
                          text: "\(formatTime(target))  (\(sign)\(formatTime(abs(delta))))")
    }

    static func skip(seconds: Int, forward: Bool) -> GestureHUD {
        GestureHUD(symbol: forward ? "forward.fill" : "backward.fill",
                   text: "\(forward ? "+" : "−")\(seconds) s")
    }

    static func brightness(_ level: Double) -> GestureHUD {
        GestureHUD(symbol: "sun.max.fill", level: level)
    }

    static func volume(_ level: Double) -> GestureHUD {
        GestureHUD(symbol: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", level: level)
    }
}

struct GestureHUDView: View {
    let hud: GestureHUD

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: hud.symbol)
                .frame(width: 24)
            if let level = hud.level {
                ProgressView(value: level)
                    .frame(width: 140)
                    .accessibilityValue("\(Int((level * 100).rounded())) percent")
            }
            if let text = hud.text {
                Text(text)
            }
        }
        .font(.headline.monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 48)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Gesture Feedback")
    }
}

/// The screen the player is on, whose brightness the left-side swipe sets.
@MainActor
enum ScreenBrightness {
    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    static var level: Double {
        get { Double(screen?.brightness ?? 0.5) }
        set { screen?.brightness = CGFloat(min(max(newValue, 0), 1)) }
    }
}

/// The system volume, which iOS lets apps set only through the slider inside
/// an `MPVolumeView`. The player keeps one, nearly transparent, in its view
/// hierarchy; while it is there the system's own volume indicator also stays
/// out of the way.
@MainActor
final class SystemVolume {
    fileprivate weak var view: MPVolumeView?
    private var observation: NSKeyValueObservation?

    var level: Double { Double(AVAudioSession.sharedInstance().outputVolume) }

    /// Calls `onChange` when the volume changes, by a swipe or the buttons.
    func observe(_ onChange: @escaping @MainActor (Double) -> Void) {
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in onChange(Double(value)) }
        }
    }

    func stopObserving() {
        observation?.invalidate()
        observation = nil
    }

    func set(_ level: Double) {
        guard let slider = view?.subviews.lazy.compactMap({ $0 as? UISlider }).first else { return }
        slider.setValue(Float(min(max(level, 0), 1)), animated: false)
        slider.sendActions(for: .valueChanged)
    }
}

/// Hosts the `MPVolumeView` that `SystemVolume` works through.
struct SystemVolumeHost: UIViewRepresentable {
    let volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        volume.view = view
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        volume.view = view
    }
}
