import SwiftUI
import AVFoundation

@main
struct LiquidPlayerApp: App {
    @State private var library: VideoLibrary

    init() {
        #if DEBUG
        // UI test launch arguments; must run before the library reads Documents.
        DebugTestHooks.applyLaunchArguments()
        #endif
        _library = State(initialValue: VideoLibrary())

        // Play sound even when the silent switch is on, as a video app should.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // 5.1 and 7.1 tracks reach outputs with that many channels (HDMI,
        // AirPlay receivers) instead of being mixed down to stereo first.
        try? AVAudioSession.sharedInstance().setSupportsMultichannelContent(true)

        CastSessions.setUp()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
        }
    }
}
