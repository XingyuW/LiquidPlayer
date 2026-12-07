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
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
        }
    }
}
