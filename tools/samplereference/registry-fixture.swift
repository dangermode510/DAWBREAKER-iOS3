import Foundation

// The production SampleReferences registry is compiled into this Linux test. Only the
// Apple-specific bookmark/scope resolver is replaced; all locking, stale-source admission,
// queued saves, offline tracking and replacement logic run in the actual source.
#if os(Linux)
extension URL {
    init(resolvingBookmarkData data: Data, options: [Int], relativeTo: URL?, bookmarkDataIsStale: inout Bool) throws {
        bookmarkDataIsStale = false
        self.init(fileURLWithPath: String(decoding: data, as: UTF8.self))
    }
}
#endif
enum FileLoading { static let queue = DispatchQueue(label: "registry-test-worker", attributes: .concurrent) }
enum ClipLocator {
    struct Opened { let url: URL; let source: ClipSource; let close: () -> Void }
    static var openHook: ((ClipSource) -> Opened?)? = nil
    static func source(for url: URL, origin: SampleOrigin, folderBookmark: Data? = nil, folderRoot: URL? = nil, documents: URL) -> ClipSource? {
        ClipSource(path: url.path)
    }
    static func holdScopes(url: URL, folderBookmark: Data?) -> () -> Void { {} }
    static func open(_ source: ClipSource, documents: URL) -> Opened? {
        if let openHook { return openHook(source) }
        let url = URL(fileURLWithPath: source.path)
        return FileManager.default.fileExists(atPath: url.path) ? Opened(url: url, source: source, close: {}) : nil
    }
}
