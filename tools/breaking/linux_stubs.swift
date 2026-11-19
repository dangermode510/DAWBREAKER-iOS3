// Linux stand-ins for tools/breaking/check.sh only (the iPad build uses the real ones).
import Foundation
typealias os_unfair_lock = pthread_mutex_t     // all-zero = PTHREAD_MUTEX_INITIALIZER on glibc
func os_unfair_lock_lock(_ l: UnsafeMutablePointer<pthread_mutex_t>) { pthread_mutex_lock(l) }
func os_unfair_lock_unlock(_ l: UnsafeMutablePointer<pthread_mutex_t>) { pthread_mutex_unlock(l) }
func os_unfair_lock_trylock(_ l: UnsafeMutablePointer<pthread_mutex_t>) -> Bool { pthread_mutex_trylock(l) == 0 }
extension Comparable { func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) } }
enum AudioFormats {
    static func isAudio(_ url: URL) -> Bool { isAudio(ext: url.pathExtension) }
    static func isAudio(ext: String) -> Bool { ["wav", "aif", "aiff", "caf"].contains(ext.lowercased()) }
}
struct mach_timebase_info_data_t { var numer: UInt32 = 1; var denom: UInt32 = 1 }
func mach_timebase_info(_ info: UnsafeMutablePointer<mach_timebase_info_data_t>) {}
func mach_absolute_time() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
extension URL {
    func startAccessingSecurityScopedResource() -> Bool { true }
    func stopAccessingSecurityScopedResource() {}
}

// Model/ImportLimits.swift builds its file-on-disk check only on Apple systems (cloud download
// state); the same rule on Linux from the file's size on disk.
extension ImportLimits {
    static func refusal(_ url: URL, kind: Kind, checkExtension: Bool = true) -> String? {
        let name = url.lastPathComponent
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return "\(name.uppercased()) ISN'T A FILE" }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        return refusal(name: name, bytes: bytes, kind: kind, checkExtension: checkExtension)
    }
}
