import AVFoundation
import Testing
import UIKit
@testable import LiquidPlayer

/// Two faults of libVLC that the VLCKit engine works around.
@MainActor
@Suite("VLCKit video size and sound after interruptions", .serialized)
struct VLCPlaybackIssueTests {
    private func clip(audio: Bool = false) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "VLCIssues-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 8, type: .mp4, seed: 0,
                                      audio: audio ? [DebugTestHooks.TestAudio(language: "eng")] : [])
        return url
    }

    private func window() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        window.isHidden = false
        return window
    }

    /// libVLC's display view, inside the view libVLC adds to ours.
    private func display(in view: UIView) -> UIView? {
        view.subviews.first?.subviews.first { "\(type(of: $0))".contains("SampleBufferDisplayView") }
    }

    /// A view given its size a few milliseconds after `play()` (as the
    /// player's view is when VLCKit takes over an MP4 from AVFoundation)
    /// used to leave libVLC drawing at a fraction of it in the top-left
    /// corner for good: 160 × 90 here, in an 800 × 450 view.
    @Test(arguments: [3, 4, 5, 6, 7])
    func aViewSizedJustAfterPlayIsFilled(delay: Int) async throws {
        let url = try clip()
        defer { try? FileManager.default.removeItem(at: url) }
        let window = try window()
        defer { window.isHidden = true }
        let engine = VLCKitEngine()
        let view = engine.makeVideoView()
        window.addSubview(view)
        _ = try await engine.load(url)
        engine.play()
        try await Task.sleep(for: .milliseconds(delay))
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 450)
        try await Task.sleep(for: .milliseconds(1500))

        let shown = try #require(display(in: view), "libVLC made no display view")
        #expect(shown.frame.size == view.bounds.size)
        engine.stop()
        try await Task.sleep(for: .milliseconds(500))
    }

    /// After an interruption ends, once libVLC plays again the engine pauses
    /// and plays once, which starts libVLC's audio renderer again. (These are
    /// the system's notifications posted by the test: libVLC itself takes
    /// no notice of them here, so this checks the engine's part only.)
    @Test func theSoundIsRestartedWhenPlayingAgainAfterAnInterruption() async throws {
        let url = try clip(audio: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let window = try window()
        defer { window.isHidden = true }
        let engine = VLCKitEngine()
        let view = engine.makeVideoView()
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 450)
        window.addSubview(view)
        var playing = false, time = 0.0
        engine.onEvent = { if case let .tick(t, p) = $0 { time = t; playing = p } }
        _ = try await engine.load(url)
        engine.play()
        func wait(until done: () -> Bool) async {
            let deadline = ContinuousClock.now + .seconds(4)
            while !done(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        }
        await wait { playing && time > 0.5 }
        #expect(playing)

        let session = AVAudioSession.sharedInstance()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
        ])
        try await Task.sleep(for: .milliseconds(500))
        #expect(engine.soundRestarts == 0)

        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
        ])
        await wait { engine.soundRestarts == 1 && playing }
        #expect(engine.soundRestarts == 1, "paused and played once after libVLC resumed")
        let resumedAt = time
        // libVLC's time moves in steps of about a second here.
        try await Task.sleep(for: .milliseconds(2000))
        #expect(playing && time > resumedAt + 0.5, "plays on")
        engine.stop()
        try await Task.sleep(for: .milliseconds(500))
    }

    /// Nothing is done for an interruption that began while paused, or
    /// when the user pauses before it ends.
    @Test func noRestartWhenPausedOrPausedByTheUser() async throws {
        let url = try clip(audio: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = VLCKitEngine()
        _ = try await engine.load(url)
        engine.play()
        try await Task.sleep(for: .milliseconds(800))
        let session = AVAudioSession.sharedInstance()
        func post(_ began: Bool) {
            var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: (began ? AVAudioSession.InterruptionType.began : .ended).rawValue]
            if !began { info[AVAudioSessionInterruptionOptionKey] = AVAudioSession.InterruptionOptions.shouldResume.rawValue }
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: info)
        }
        post(true)
        engine.pause()          // the user pauses during the interruption
        post(false)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(engine.soundRestarts == 0)

        post(true)              // began while paused
        post(false)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(engine.soundRestarts == 0)
        engine.stop()
        try await Task.sleep(for: .milliseconds(500))
    }
}
