import SwiftUI

@main
struct OpenGlassesWatchApp: App {
    /// Owned here, not by the view, so the session with the phone is up whenever the app runs —
    /// including a launch in the background to take a status update, where no view is drawn.
    @StateObject private var connectivity: WatchConnectivityService
    /// Owned here for the same reason, and so a recording outlives any view.
    @StateObject private var recorder: WatchRecorder
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let connectivity = WatchConnectivityService()
        let recorder = WatchRecorder()
        connectivity.recorder = recorder
        _connectivity = StateObject(wrappedValue: connectivity)
        _recorder = StateObject(wrappedValue: recorder)
    }

    var body: some Scene {
        WindowGroup {
            WatchMainView(connectivity: connectivity, recorder: recorder)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { recorder.sendWhatIsWaiting() }
        }
    }
}
