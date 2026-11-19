// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import ObjectiveC
import SwiftUI
import UIKit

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
        // Q-Sampler's samples live with the project's audio; Recorder mode uses this engine's input.
        QuickSamplerHost.engine = engine
        QuickSamplerHost.audioFolder = store.audioFolder
        // CONVEROOM's own impulse responses live beside the songs.
        ImpulseFiles.folder = store.documents.appendingPathComponent("Impulses", isDirectory: true)
        ImpulseFiles.install()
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

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CommandQGuard.install()
        MainMenuQuit.remove()
        return true
    }

    /// Older iPadOS asks the delegate for the menu bar: the same ⌘Q removal.
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        MainMenuQuit.strip(builder)
    }
}

/// ⌘Q is the piano roll's Quick Quantize (UI/Shortcuts.swift) and never quits the app
/// (`CommandQGuard` below takes the press before any menu sees it). The iPad
/// menu bar's Quit command (and any other ⌘Q command in it) comes out. The SwiftUI app owns the
/// app delegate, so the delegate's `buildMenu` alone is not enough: from iPadOS 26 the main menu
/// is built through the main menu system's own build handler, set here at launch. The app's own
/// ⌘Q key command also sits on the window's root (`WindowSpace` in UI/KeyHost.swift), so the
/// press goes to Quick Quantize whatever holds the keyboard.
@MainActor
enum MainMenuQuit {
    /// Called at launch and each time the key host joins a window (after SwiftUI has set up its
    /// own menu), so the removal is always the last word.
    static func remove() {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            UIMainMenuSystem.shared.setBuildConfiguration(UIMainMenuSystem.Configuration()) { builder in
                strip(builder, mainOnly: false)
            }
            return
        }
        #endif
        UIMenuSystem.main.setNeedsRebuild()
    }

    static func strip(_ builder: UIMenuBuilder, mainOnly: Bool = true) {
        if mainOnly && builder.system != .main { return }
        builder.remove(menu: .quit)
        // Every menu of the bar, however deep: any ⌘Q command or Quit item comes out.
        let top = (builder.menu(for: .root)?.children ?? []).compactMap { ($0 as? UIMenu)?.identifier }
        for id in top where builder.menu(for: id) != nil {
            builder.replaceChildren(ofMenu: id) { cleaned($0) }
        }
    }

    private static func cleaned(_ elements: [UIMenuElement]) -> [UIMenuElement] {
        elements.compactMap { e in
            if isQuit(e) { return nil }
            if let m = e as? UIMenu { return m.replacingChildren(cleaned(m.children)) }
            return e
        }
    }

    private static func isQuit(_ element: UIMenuElement) -> Bool {
        if let k = element as? UIKeyCommand, k.input?.lowercased() == "q", k.modifierFlags.contains(.command) { return true }
        if let c = element as? UICommand, c.title.hasPrefix("Quit") { return true }
        return false
    }
}

/// The last word on ⌘Q: every key press passes through `UIApplication.sendEvent` before UIKit
/// matches it to a menu or key command, so ⌘Q is taken there. Its press goes to Quick Quantize
/// (opens it, or keeps and closes it) and never reaches the menu bar's Quit, whatever iPadOS
/// puts in the menu and whatever holds the keyboard. Every other press passes untouched.
@MainActor
enum CommandQGuard {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let cls: AnyClass = UIApplication.self
        guard let original = class_getInstanceMethod(cls, #selector(UIApplication.sendEvent(_:))),
              let ours = class_getInstanceMethod(cls, #selector(UIApplication.dawbreakerSendEvent(_:))) else { return }
        method_exchangeImplementations(original, ours)
    }

    /// True when `event` is a ⌘Q press (taken: never passed on). Its key-down opens or closes
    /// Quick Quantize; the key-up and repeats are swallowed with it.
    static func take(_ event: UIEvent) -> Bool {
        guard let presses = event as? UIPressesEvent else { return false }
        var isCommandQ = false, down = false
        for p in presses.allPresses {
            guard let key = p.key, key.charactersIgnoringModifiers.lowercased() == "q",
                  key.modifierFlags.contains(.command) else { continue }
            isCommandQ = true
            if p.phase == .began { down = true }
        }
        guard isCommandQ else { return false }
        if down { WindowSpace.host?.windowShortcut(WindowSpace.quantizeShortcut) }
        return true
    }
}

extension UIApplication {
    /// Swapped with `sendEvent(_:)` by `CommandQGuard.install()`: calling it here calls the original.
    @objc dynamic func dawbreakerSendEvent(_ event: UIEvent) {
        if CommandQGuard.take(event) { return }
        dawbreakerSendEvent(event)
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
