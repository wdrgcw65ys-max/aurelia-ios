import AVFoundation
import SwiftUI

@main
struct AURELIAApp: App {
    init() {
        Self.configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }

    /// Keeps editor preview audio audible with the silent switch on.
    ///
    /// WKWebView media follows the app's AVAudioSession; with the default
    /// (ambient) category the ring/silent switch mutes preview playback,
    /// which reads as "the sound disappeared" in the editor.
    ///
    /// `.playAndRecord` rather than `.playback`: the web app also records
    /// narration through getUserMedia, and a playback-only category can
    /// leave mic capture silent/failing in WKWebView. `.defaultToSpeaker`
    /// keeps preview audio on the loudspeaker instead of the earpiece,
    /// which is where playAndRecord would otherwise route it.
    private static func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            // Non-fatal: the editor still works, audio just follows the
            // silent switch until the next launch.
        }
    }
}
