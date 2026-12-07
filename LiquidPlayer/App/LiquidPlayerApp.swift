import SwiftUI
import AVFoundation

@main
struct LiquidPlayerApp: App {
    @State private var library = VideoLibrary()

    init() {
        // Play sound even when the silent switch is on, as a video app should.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
        }
    }
}
