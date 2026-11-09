// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The session without watching it
//
// `@EnvironmentObject var session: Session` redraws a view on EVERY one of the session's
// published changes (selection, a held key, a flash message, a window opening…), whether the
// view reads that value or not. A mixer full of strips, each with dozens of small controls doing
// that, rebuilt hundreds of views per change. `@SessionRef` reaches the same session for actions
// (and for reads at the moment of a tap) without subscribing: the view redraws only from its own
// inputs and the small boxes it observes (ChannelLive, ParameterLive, meters).
//
// `.sessionScene(session)` puts the session in both places; use it wherever a window, sheet or
// popover used to get `.environmentObject(session)`.

struct SessionHandle: Equatable {
    weak var session: Session?
    static func == (a: SessionHandle, b: SessionHandle) -> Bool { a.session === b.session }
}

private struct SessionHandleKey: EnvironmentKey { static let defaultValue = SessionHandle(session: nil) }

extension EnvironmentValues {
    var sessionHandle: SessionHandle {
        get { self[SessionHandleKey.self] }
        set { self[SessionHandleKey.self] = newValue }
    }
}

/// The session for actions and tap-time reads; never redraws the view.
@propertyWrapper
struct SessionRef: DynamicProperty {
    @Environment(\.sessionHandle) private var handle
    init() {}
    var wrappedValue: Session {
        guard let s = handle.session else { fatalError("SessionRef: no session in the environment (use .sessionScene)") }
        return s
    }
}

extension View {
    /// The session for views that watch it (`@EnvironmentObject`) and views that only act on it (`@SessionRef`).
    func sessionScene(_ session: Session) -> some View {
        environmentObject(session).environment(\.sessionHandle, SessionHandle(session: session))
    }
}
