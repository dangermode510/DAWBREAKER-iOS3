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
