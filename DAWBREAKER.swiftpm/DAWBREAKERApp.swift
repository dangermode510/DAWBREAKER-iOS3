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
        engine = AudioEngine(ownsAudioDevice: true)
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
        // UIKit owns App Switcher thumbnails. Ask it to refresh the actual scene that just
        // went to the background, rather than using a global window or rendering a bitmap.
        NotificationCenter.default.addObserver(self, selector: #selector(refreshSceneSnapshot(_:)),
                                               name: UIScene.didEnterBackgroundNotification, object: nil)
        return true
    }

    @objc private func refreshSceneSnapshot(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene,
              scene.session.role == .windowApplication else { return }
        // One layout pass at the lifecycle boundary only. Never touch the audio engine,
        // schedule a display link, allocate a screenshot or destroy another scene.
        for window in scene.windows where !window.isHidden && window.alpha > 0 {
            window.layoutIfNeeded()
        }
        UIApplication.shared.requestSceneSessionRefresh(scene.session)
    }

    /// The menu bar before iPadOS 26: Quit and every ⌘Q command come out (MainMenuQuit).
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        MainMenuQuit.strip(builder)
    }

}

/// ⌘Q never quits DAWBREAKER: Quit and any ⌘Q command are taken out of every menu of the menu
/// bar (⌘Q is the piano roll's Quick Quantize, caught first by `CommandQGuard`).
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
        // Explicitly reserve the main-menu accelerator for our action, not Quit.
        // The recursive cleanup above also removes an older copy on rebuild.
        let command = UIKeyCommand(input: "q", modifierFlags: .command,
                                   action: #selector(UIResponder.dawbreakerWindowQuantize(_:)))
        guard let binding = ShortcutTable.published.first(where: { $0.chord == ShortcutCustomizing.quantizeChord }) else { return }
        command.title = binding.name
        command.wantsPriorityOverSystemBehavior = true
        if builder.menu(for: .edit) != nil {
            builder.insertChild(UIMenu(title: "", options: .displayInline, children: [command]), atEndOfMenu: .edit)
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
        if let k = element as? UIKeyCommand, k.input?.lowercased() == "q", k.modifierFlags.intersection([.command, .shift, .alternate, .control]) == .command { return true }
        if let c = element as? UICommand, c.title.hasPrefix("Quit") { return true }
        return false
    }
}

/// ⌘Q is caught as soon as it reaches the app, before any menu or key command is matched, so it
/// can never quit: key-down opens or closes Quick Quantize. Every other press passes untouched.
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

    static func isReserved(_ key: UIKey) -> Bool {
        key.modifierFlags.intersection([.command, .shift, .alternate, .control]) == .command &&
        (key.keyCode == .keyboardQ || key.charactersIgnoringModifiers.lowercased() == "q")
    }

    /// True when `event` is a ⌘Q press (⌘ with or without other keys: none of them may quit);
    /// key-down opens or closes Quick Quantize. Its key-up and repeats are swallowed with it.
    static func take(_ event: UIEvent) -> Bool {
        guard let presses = event as? UIPressesEvent else { return false }
        var isCommandQ = false, down = false
        for p in presses.allPresses {
            guard let key = p.key, isReserved(key) else { continue }
            isCommandQ = true
            if p.phase == .began { down = true }
        }
        guard isCommandQ else { return false }
        if down { WindowSpace.host?.windowShortcut(ShortcutCustomizing.quantizeChord) }
        return true
    }
}

extension UIApplication {
    /// Swapped with `sendEvent(_:)` by `CommandQGuard.install()`: calling it here calls the original.
    @objc dynamic func dawbreakerSendEvent(_ event: UIEvent) {
        // ⌘ held for the secondary tool, from every key event in the app (UI/ToolCursor.swift).
        CmdKeyWatch.observe(event)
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
        .commands { CommandGroup(replacing: .appTermination) { EmptyView() } }
    }
}
