import SwiftUI

/// Moves each subtitle track showing earlier or later, independently: for
/// a file made for another cut of the video, or a second language that is
/// out of step with the first.
struct SubtitleTimingPanel: View {
    let subtitles: SubtitleController
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Subtitle Timing")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDone)
                    .font(.headline)
                    .keyboardShortcut(.defaultAction)
            }
            ForEach(SubtitleController.Slot.allCases, id: \.self) { slot in
                if let track = subtitles.track(for: slot) {
                    row(slot, title: track.title(number: subtitles.number(of: track)))
                }
            }
            Text("Later shows subtitles after the moment they were timed for; Earlier, before it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: 560)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal, 28)
    }

    private func row(_ slot: SubtitleController.Slot, title: String) -> some View {
        let name = slot == .primary ? "Subtitles" : "Second Subtitles"
        let delay = subtitles.delay(for: slot)
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(name): \(title)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 10) {
                step(-0.5, slot: slot, name: name)
                step(-0.1, slot: slot, name: name)
                Text(Self.format(delay))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 96)
                    .accessibilityIdentifier("\(name) Delay")
                    .accessibilityLabel("\(name) delay")
                    .accessibilityValue(Self.format(delay))
                step(0.1, slot: slot, name: name)
                step(0.5, slot: slot, name: name)
                Spacer(minLength: 0)
                Button("Reset") { subtitles.setDelay(0, slot: slot) }
                    .disabled(delay == 0)
                    .accessibilityLabel("Reset \(name) Timing")
            }
        }
    }

    private func step(_ seconds: Double, slot: SubtitleController.Slot, name: String) -> some View {
        let label = (seconds > 0 ? "+" : "−") + abs(seconds).formatted(.number.precision(.fractionLength(1)))
        return Button {
            subtitles.adjustDelay(by: seconds, slot: slot)
        } label: {
            Text(label)
                .font(.body.monospacedDigit().weight(.medium))
                .frame(width: 58, height: 40)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("\(name) \(seconds > 0 ? "Later" : "Earlier") \(abs(seconds).formatted()) Seconds")
    }

    /// "+0.5 s", "−1.2 s" or "0.0 s".
    static func format(_ delay: Double) -> String {
        let magnitude = abs(delay).formatted(.number.precision(.fractionLength(1)))
        if abs(delay) < 0.05 { return "0.0 s" }
        return "\(delay > 0 ? "+" : "−")\(magnitude) s"
    }
}
