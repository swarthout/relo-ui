import Foundation
#if canImport(os)
import os
#endif

/// Opt-in diagnostics; disabled builds retain only a branch at each measurement point.
/// Counters and bounded CPU samples supplement Instruments, and do not represent displayed fps.
@MainActor public enum ReloPerformance {
    public static var enabled = ProcessInfo.processInfo.environment["RELO_PERFORMANCE_DIAGNOSTICS"] == "1"
    public private(set) static var counters: [String: Int] = [:]
    public private(set) static var milliseconds: [String: [Double]] = [:]
    #if canImport(os)
    private static let log = OSLog(subsystem: "com.reloui", category: "Performance")
    #endif
    public static func reset() { counters.removeAll(); milliseconds.removeAll() }
    public static func increment(_ name: String, by amount: Int = 1) {
        guard enabled else { return }; counters[name, default: 0] += amount
    }
    public static func begin(_ name: String) -> ContinuousClock.Instant? {
        guard enabled else { return nil }
        #if canImport(os)
        os_signpost(.event, log: log, name: "Relo phase", "%{public}s begin", name)
        #endif
        return .now
    }
    public static func end(_ name: String, _ start: ContinuousClock.Instant?) {
        guard let start else { return }
        let elapsed = start.duration(to: .now).components
        var samples = milliseconds[name, default: []]
        if samples.count == 512 { samples.removeFirst() }
        samples.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
        milliseconds[name] = samples
        #if canImport(os)
        os_signpost(.event, log: log, name: "Relo phase", "%{public}s end", name)
        #endif
    }
}
