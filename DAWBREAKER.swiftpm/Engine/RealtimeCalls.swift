// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Darwin)
import Darwin
import AudioToolbox
#endif

// MARK: - System calls Swift is not given (audio workgroups, the floating-point mode)
//
// Apple's SDK hides two sets of plain C calls from Swift: the os_workgroup calls (marked
// "Swift is not supported for use with audio realtime threads", together with
// `AUAudioUnit.osWorkgroup`) and <fenv.h> (fegetenv / fesetenv, not imported by the iPadOS
// SDK). Both are ordinary exported C functions, so they are looked up by name once, on the
// main thread (`RealtimeCalls.prepare()`), and called through C function pointers. A call
// through a pointer allocates nothing and takes no lock, so it is as safe on a realtime thread
// as calling the function directly. The Linux checks never reach any of this (no Darwin).

#if canImport(Darwin)
enum RealtimeCalls {
    /// Looks every call up now (the main thread), so a render thread never does the lookup.
    static func prepare() {
        _ = workgroupCalls
        _ = envCalls
    }

    /// dlsym(RTLD_DEFAULT, name): the C macro RTLD_DEFAULT is ((void *)-2) on Darwin.
    fileprivate static func lookUp<T>(_ name: String, as type: T.Type) -> T? {
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    // os_workgroup (<os/workgroup_object.h>, iOS 14+).
    fileprivate typealias TestCancel = @convention(c) (UnsafeMutableRawPointer) -> Bool
    fileprivate typealias MaxParallel = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer?) -> Int32
    fileprivate typealias Join = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32
    fileprivate typealias Leave = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Void
    fileprivate struct WorkgroupCalls {
        let testCancel: TestCancel
        let maxParallel: MaxParallel
        let join: Join
        let leave: Leave
    }
    /// nil when any of the four is missing: then nothing joins a workgroup.
    fileprivate static let workgroupCalls: WorkgroupCalls? = {
        guard let testCancel = lookUp("os_workgroup_testcancel", as: TestCancel.self),
              let maxParallel = lookUp("os_workgroup_max_parallel_threads", as: MaxParallel.self),
              let join = lookUp("os_workgroup_join", as: Join.self),
              let leave = lookUp("os_workgroup_leave", as: Leave.self) else { return nil }
        return WorkgroupCalls(testCancel: testCancel, maxParallel: maxParallel, join: join, leave: leave)
    }()

    // <fenv.h>: int fegetenv(fenv_t *), int fesetenv(const fenv_t *).
    fileprivate typealias EnvCall = @convention(c) (UnsafeMutableRawPointer) -> Int32
    fileprivate struct EnvCalls {
        let get: EnvCall
        let set: EnvCall
    }
    fileprivate static let envCalls: EnvCalls? = {
        guard let get = lookUp("fegetenv", as: EnvCall.self),
              let set = lookUp("fesetenv", as: EnvCall.self) else { return nil }
        return EnvCalls(get: get, set: set)
    }()
}

/// The audio device's workgroup (an os_workgroup_t object, kept as a plain object reference).
struct AudioWorkgroup {
    let object: AnyObject

    fileprivate var raw: UnsafeMutableRawPointer { Unmanaged.passUnretained(object).toOpaque() }

    /// Main thread. The workgroup of the output unit's I/O thread
    /// (kAudioOutputUnitProperty_OSWorkgroup); nil when the unit has none or the calls are missing.
    static func of(outputUnit unit: AudioUnit?) -> AudioWorkgroup? {
        guard let unit, RealtimeCalls.workgroupCalls != nil else { return nil }
        let osWorkgroupProperty: AudioUnitPropertyID = 2015    // kAudioOutputUnitProperty_OSWorkgroup
        var value: UnsafeMutableRawPointer? = nil
        var size = UInt32(MemoryLayout<UnsafeMutableRawPointer?>.size)
        let status = AudioUnitGetProperty(unit, osWorkgroupProperty, kAudioUnitScope_Global, 0, &value, &size)
        guard status == noErr, let value else { return nil }
        // Kept without consuming a retain: if the getter hands one over, the group only outlives
        // its device (it is the same object each time, so nothing grows); never an over-release.
        return AudioWorkgroup(object: Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue())
    }

    /// The group has been cancelled (its device went away).
    var isCancelled: Bool { RealtimeCalls.workgroupCalls.map { $0.testCancel(raw) } ?? true }

    /// Apple's recommended number of threads working in parallel; 0 or less means no advice.
    var maxParallelThreads: Int { RealtimeCalls.workgroupCalls.map { Int($0.maxParallel(raw, nil)) } ?? 0 }

    /// The calling thread's place in a workgroup (one per thread, used only on that thread).
    final class Membership {
        /// os_workgroup_join_token_s is 40 bytes (a 4-byte signature + 36 opaque); 64 is room to spare.
        private let token = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        private var group: AudioWorkgroup? = nil

        init() { token.initializeMemory(as: UInt8.self, repeating: 0, count: 64) }
        deinit { leave(); token.deallocate() }

        /// Leaves the group it is in (if any) and joins `newGroup` (nil = none).
        func join(_ newGroup: AudioWorkgroup?) {
            leave()
            guard let newGroup, let calls = RealtimeCalls.workgroupCalls, !newGroup.isCancelled else { return }
            if calls.join(newGroup.raw, token) == 0 { group = newGroup }
        }

        func leave() {
            guard let joined = group, let calls = RealtimeCalls.workgroupCalls else { return }
            calls.leave(joined.raw, token)
            group = nil
        }
    }
}
#endif

// MARK: - Denormals off on the render threads
//
// A filter, reverb or delay tail decaying toward silence passes through "denormal" numbers
// (below about 1e-38) before it reaches zero; on many chips each such number is far slower to
// compute than a normal one, so a quiet tail can cost more than loud audio. Every render
// thread (the audio device's, the render workers, an offline render) turns on the processor's
// flush-to-zero mode at the start of its work, as desktop hosts do: those values become 0,
// which is 700 dB below anything audible. fegetenv / fesetenv only read and write the FPCR
// register (no system call, no lock), so they are safe on a realtime thread.
enum DenormalGuard {
    @inline(__always) static func flushToZero() {
        #if canImport(Darwin) && arch(arm64)
        guard let calls = RealtimeCalls.envCalls else { return }
        // fenv_t on arm64 Darwin: { unsigned long long __fpsr; unsigned long long __fpcr; }.
        var env: (fpsr: UInt64, fpcr: UInt64) = (0, 0)
        withUnsafeMutableBytes(of: &env) { bytes in
            guard let p = bytes.baseAddress, calls.get(p) == 0 else { return }
            let flushBit: UInt64 = 1 << 24       // FPCR.FZ
            let fpcr = p.load(fromByteOffset: 8, as: UInt64.self)
            if fpcr & flushBit == 0 {
                p.storeBytes(of: fpcr | flushBit, toByteOffset: 8, as: UInt64.self)
                _ = calls.set(p)
            }
        }
        #endif
    }
}
