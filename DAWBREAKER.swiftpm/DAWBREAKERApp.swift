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

@main
struct DAWBREAKERApp: App {
    private let core = DAWBREAKERCore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(core.session)
                .environmentObject(core.clock)
                // The selected colour palette (Settings › Appearance), injected into this
                // scene; every new window (scene) gets the same call, so all windows match.
                .paletteScene()
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                // A sound shared from Splice, Files or another app (Share › DAWBREAKER):
                // into Library › Samples › Opened and onto the Tracks area at the playhead.
                .onOpenURL { url in core.session.openSharedAudio(url) }
        }
    }
}
