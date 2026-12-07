import SwiftUI
import AVKit

/// Hosts the playback engine's video view, with no system controls, so the
/// custom Liquid Glass controls can float on top.
struct PlayerSurface: UIViewRepresentable {
    let engine: any PlaybackEngine
    var gravity: VideoGravity
    /// The size the player lays the view out at.
    var size: CGSize

    func makeUIView(context: Context) -> UIView {
        let view = engine.makeVideoView()
        engine.updateVideoView(view, gravity: gravity, size: size)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        engine.updateVideoView(view, gravity: gravity, size: size)
    }
}

/// The system AirPlay route picker, sized to sit inside a glass circle.
struct AirPlayButton: UIViewRepresentable {
    /// False while the controls are hidden.
    var isEnabled = true

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.isUserInteractionEnabled = isEnabled
    }
}
