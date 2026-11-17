// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - App entry point
//
// DAWBREAKER is four long-lived objects, created once here:
//   AudioEngine   iOS audio, the realtime graph, the mailbox, the transport (Engine/)
//   ProjectStore  files, autosave, recovery, chain presets (Model/ProjectStore.swift)
//   Session       the edit funnel: project value, undo, engine hand-off (Model/Session.swift)
//   DisplayClock  the one display link that feeds every meter (UI/DisplayClock.swift)
//
// Views watch small objects (a channel's `ChannelLive`, a knob's `ParameterLive`, a strip's
// `ChannelMeter`), never the engine, so a moving meter redraws a meter and nothing else.

final class DAWBREAKERCore {
    static let shared = DAWBREAKERCore()

    let engine: AudioEngine
    let store: ProjectStore
    let session: Session
    let clock: DisplayClock

    private init() {
        engine = AudioEngine()
        engine.start()                // negotiate the sample rate before any processor is prepared
        store = ProjectStore()
        session = Session(engine: engine, store: store)
        // Quick Sampler's samples live with the project's audio; Recorder mode uses this engine's input.
        QuickSamplerHost.engine = engine
        QuickSamplerHost.audioFolder = store.audioFolder
        clock = DisplayClock(engine: engine)
        clock.tapeDeck = session.tapeDeck
        let displayClock = clock
        session.tapeDeck.wakeDisplay = { [weak displayClock] in displayClock?.wake() }
        SelfTest.runInBackground()   // debug builds only; see Tests/SelfTest.swift
    }
}

/// Landscape only. Info.plist still lists all four orientations, because App Store Connect
/// requires them of a resizable iPad app (Stage Manager, external displays); the app itself
/// turns only between the two landscapes, so the iPad screen never shows it in portrait.
final class LandscapeOnly: UIResponder, UIApplicationDelegate {
    static let orientations: UIInterfaceOrientationMask = .landscape

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }

    /// ⌘Q is the piano roll's Quantize (UI/Shortcuts.swift), so the iPad menu bar's own ⌘Q
    /// command (quit / close) comes out and the press reaches the app's key commands.
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builder.remove(menu: .quit)
        for id: UIMenu.Identifier in [.application, .file, .close, .window] where builder.menu(for: id) != nil {
            builder.replaceChildren(ofMenu: id) { $0.filter { !Self.isCommandQ($0) } }
        }
    }

    private static func isCommandQ(_ element: UIMenuElement) -> Bool {
        guard let k = element as? UIKeyCommand else { return false }
        return k.input?.lowercased() == "q" && k.modifierFlags.contains(.command)
    }
}

@main
struct DAWBREAKERApp: App {
    @UIApplicationDelegateAdaptor(LandscapeOnly.self) private var landscapeOnly
    private let core = DAWBREAKERCore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .sessionScene(core.session)
                .environmentObject(core.clock)
                // The selected colour palette (Settings › Appearance), injected into this
                // scene; every new window (scene) gets the same call, so all windows match.
                .paletteScene()
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                // A sound shared from Files or another app (Share › DAWBREAKER):
                // into Library › Samples › Opened and onto the Tracks area at the playhead.
                .onOpenURL { url in core.session.openSharedAudio(url) }
        }
        // ⌘Q is Quantize in the piano roll, never quit: the system menu's ⌘Q command is taken out.
        .commands { CommandGroup(replacing: .appTermination) {} }
    }
}
