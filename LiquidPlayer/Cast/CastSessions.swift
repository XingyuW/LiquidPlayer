import GoogleCast
import Observation
import SwiftUI

/// The Google Cast session, if any: which receiver the app is connected
/// to. The player watches it and hands its video to a `CastEngine` while a
/// session lasts.
@MainActor
@Observable
final class CastSessions: NSObject, GCKSessionManagerListener {
    static let shared = CastSessions()

    /// The receiver's name, such as "Living Room TV", while connected.
    private(set) var deviceName: String?
    /// Goes up each time a session starts or ends, for views to follow.
    private(set) var changes = 0
    /// The connected session's media controls.
    @ObservationIgnored private(set) var client: GCKRemoteMediaClient?
    var isConnected: Bool { client != nil }

    /// Sets up Google Cast with the Default Media Receiver. Devices are
    /// looked for only once the Cast button is first tapped, which is when
    /// iPadOS asks for access to the local network.
    static func setUp() {
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        options.startDiscoveryAfterFirstTapOnCastButton = true
        GCKCastContext.setSharedInstanceWith(options)
        let manager = GCKCastContext.sharedInstance().sessionManager
        manager.add(shared)
        if let session = manager.currentCastSession { shared.connected(session) }
    }

    private func connected(_ session: GCKCastSession) {
        client = session.remoteMediaClient
        deviceName = session.device.friendlyName ?? "Chromecast"
        changes += 1
    }

    private func disconnected() {
        guard client != nil else { return }
        client = nil
        deviceName = nil
        changes += 1
    }

    // MARK: GCKSessionManagerListener (called on the main thread)

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKCastSession) {
        MainActor.assumeIsolated { connected(session) }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didResumeCastSession session: GCKCastSession) {
        MainActor.assumeIsolated { connected(session) }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKCastSession, withError error: (any Error)?) {
        MainActor.assumeIsolated { disconnected() }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didSuspend session: GCKCastSession, with reason: GCKConnectionSuspendReason) {
        MainActor.assumeIsolated { disconnected() }
    }
}

/// Google's Cast button: lists the receivers on the network, connects to
/// one, and shows when a session is on.
///
/// Google hides the button while it can't cast, such as for the first
/// seconds after launch, while it checks the network, and with no Wi-Fi.
/// It has to stay in the view hierarchy to show itself again, so
/// `isShown` tells the player when to draw its circle around it.
struct CastButton: UIViewRepresentable {
    /// False while the controls are hidden.
    var isEnabled = true
    /// Whether Google's button is showing, updated as it changes.
    @Binding var isShown: Bool

    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        button.tintColor = .white
        button.accessibilityLabel = "Cast"
        context.coordinator.watch(button)
        return button
    }

    func updateUIView(_ button: GCKUICastButton, context: Context) {
        button.isUserInteractionEnabled = isEnabled
        context.coordinator.isShown = $isShown
    }

    func makeCoordinator() -> Coordinator { Coordinator(isShown: $isShown) }

    @MainActor
    final class Coordinator {
        var isShown: Binding<Bool>
        private var observation: NSKeyValueObservation?

        init(isShown: Binding<Bool>) { self.isShown = isShown }

        func watch(_ button: GCKUICastButton) {
            report(!button.isHidden)
            observation = button.observe(\.isHidden, options: [.new]) { [weak self] button, _ in
                MainActor.assumeIsolated { self?.report(!button.isHidden) }
            }
        }

        /// Reported after the current update: SwiftUI state can't change
        /// while it is making or updating views.
        private func report(_ shown: Bool) {
            Task { @MainActor [weak self] in
                guard let self, self.isShown.wrappedValue != shown else { return }
                self.isShown.wrappedValue = shown
            }
        }
    }
}
