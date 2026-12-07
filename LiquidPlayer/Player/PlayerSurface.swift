import SwiftUI
import AVKit

/// Hosts the playback engine's video view, with no system controls, so the
/// custom Liquid Glass controls can float on top.
struct PlayerSurface: UIViewRepresentable {
    let engine: any PlaybackEngine
    var fill: Bool

    func makeUIView(context: Context) -> UIView {
        let view = engine.makeVideoView()
        engine.updateVideoView(view, fill: fill)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        engine.updateVideoView(view, fill: fill)
    }
}

/// The system AirPlay route picker, sized to sit inside a glass circle.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
