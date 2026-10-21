import Foundation
import ReloRustInternalFFI

public enum MotionPolicy: String, Sendable, Codable { case system, reduced, off }
private struct MotionKey: Hashable { let source: String, states: UInt32, reduced: Bool }
private final class MotionCache: @unchecked Sendable {
    private let lock=NSLock()
    private var values:[MotionKey:MotionPlan]=[:]
    func get(_ key:MotionKey)->MotionPlan? { lock.lock();defer {lock.unlock()};return values[key] }
    func put(_ key:MotionKey,_ value:MotionPlan) {lock.lock();defer {lock.unlock()};if values.count>=512 {values.removeAll(keepingCapacity:true)};values[key]=value}
}

public struct MotionSettings: Codable, Sendable {
    public let engine: UInt32
    public let mass, stiffness, damping, duration, delay: Double
    public let ease: UInt32
}
public struct MotionPlan: Codable, Sendable {
    private static let cache=MotionCache()
    public let logical_x: Bool
    public let mask: UInt32
    public let settings: MotionSettings
    public let enter_settings, exit_settings: MotionSettings
    public let layout, disabled: Bool
    public let looping: UInt32
    public let style: String
    public let enter, exit, recognized: [String]
    public let enter_target, exit_target: MotionEndpoint
    public let transform, origin: [Double]
    public let full: [Bool]
    public static func compile(_ source: String, states: UInt32 = 0, reduced: Bool = false) throws -> MotionPlan {
        let key=MotionKey(source:source,states:states,reduced:reduced)
        if let cached=cache.get(key) {return cached}
        guard let pointer = source.withCString({ relo_motion_compile($0, states, reduced ? 1 : 0) }) else { throw ReloError(message: "Motion compilation failed") }
        defer { relo_motion_free(pointer) }
        let data = Data(String(cString: pointer).utf8)
        if let error = try JSONSerialization.jsonObject(with: data) as? [String: String], let message = error["error"] { throw ReloError(message: message) }
        let plan=try JSONDecoder().decode(MotionPlan.self, from: data)
        cache.put(key,plan);return plan
    }
}
public struct MotionEndpoint: Codable, Sendable {
    public let logical_x: Bool
    public let transform: [Double?], full: [Bool]
    public let opacity, border_width, shadow, width, height: Double?
    public let background, foreground, border, radius: String?
}

/// Fixed native-owned storage. Rust is the sole sampler; no object marshalling,
/// allocation, callback, parsing or document evaluation takes place in a frame.
public final class MotionBuffer {
    public static let capacity = 1024, stride = 32
    private let rows = UnsafeMutablePointer<Double>.allocate(capacity: capacity * stride)
    private var used = [Bool](repeating: false, count: capacity)
    private var count = 0
    public init() { rows.initialize(repeating: 0, count: Self.capacity * Self.stride) }
    deinit { rows.deinitialize(count: Self.capacity * Self.stride); rows.deallocate() }
    public func allocate(_ values: [Double], normalized: Bool = false, color: Bool = false) -> Int? {
        guard !values.isEmpty, values.count <= Self.capacity else { return nil }
        for i in 0...Self.capacity-values.count where used[i..<i+values.count].allSatisfy({ !$0 }) {
            for (j, x) in values.enumerated() {
                let index = i+j; used[index] = true
                let r = rows.advanced(by: index * Self.stride)
                r.initialize(repeating: 0, count: Self.stride)
                r[0] = x; r[2] = x; r[3] = x
                r[13] = normalized ? 0.001 : 0.1; r[14] = normalized ? 0.01 : 1
                r[15] = normalized ? 0 : -.greatestFiniteMagnitude
                r[16] = normalized ? 1 : .greatestFiniteMagnitude
                r[18] = color && j == 0 ? 1 : 0
            }
            count = max(count, i+values.count); return i
        }
        return nil
    }
    public func free(_ index: Int, count: Int = 1) {
        for i in index..<index+count { used[i] = false; rows[i*Self.stride+17] = 0; rows[i*Self.stride+18] = 0 }
        while self.count > 0 && !used[self.count-1] { self.count -= 1 }
    }
    public func value(_ i: Int) -> Double { rows[i*Self.stride] }
    public func seed(_ i: Int, value: Double, velocity: Double) { let r=rows.advanced(by:i*Self.stride);r[0]=value;r[1]=velocity;r[2]=value;r[3]=value;r[4]=velocity;r[17]=0 }
    public func display(_ i: Int) -> Double { rows[i*Self.stride+20] }
    public static func color(_ rgba: [Double]) -> [Double] { var result = rgba; result.withUnsafeMutableBufferPointer { relo_motion_color($0.baseAddress!) }; return result }
    public func velocity(_ i: Int) -> Double { rows[i*Self.stride+1] }
    public func active(_ i: Int) -> Bool { rows[i*Self.stride+17] != 0 }
    public func target(_ i: Int) -> Double { rows[i*Self.stride+2] }
    public func set(_ i: Int, target: Double, settings: MotionSettings, now: Double, animated: Bool, lower: Double? = nil, upper: Double? = nil) {
        let r = rows.advanced(by: i*Self.stride)
        if let lower { r[15] = lower }; if let upper { r[16] = upper }
        configure(r,settings)
        relo_motion_retarget(r, target, now, animated ? 1 : 0)
    }
    private func configure(_ r:UnsafeMutablePointer<Double>,_ settings:MotionSettings) {
        r[6]=settings.mass;r[7]=settings.stiffness;r[8]=settings.damping;r[9]=Double(settings.engine);r[10]=settings.duration;r[11]=Double(settings.ease);r[21]=settings.delay
    }
    public func rebase(_ i:Int, delta:Double, settings:MotionSettings, now:Double, animated:Bool) {let r=rows.advanced(by:i*Self.stride);configure(r,settings);relo_motion_rebase(r,delta,now,animated ? 1:0)}
    public func loop(_ i:Int, mode:UInt32, start:Double) {let r=rows.advanced(by:i*Self.stride);r[9]=mode==0 ? 0:Double(mode+1);r[5]=start;r[17]=mode==0 ? 0:1}
    @discardableResult public func sample(_ now: Double) -> Int { Int(relo_motion_sample(rows, UInt32(count), now)) }
}

/// Presence decisions use the same Rust policy as DOM and Android. Native code
/// supplies appearance/measurement; the policy preserves interruption velocity.
public struct MotionTransition {
    public let state, actions, eligible, animated: UInt32
    public var phaseActive: Bool { state & 4 != 0 }
    public var seedEnter: Bool { actions & 1 != 0 }
    public var resetVelocity: Bool { actions & 2 != 0 }
    public var useExit: Bool { actions & 4 != 0 }
    public var heightReveal: Bool { actions & 32 != 0 }
    public func settings(_ plan: MotionPlan) -> MotionSettings {
        actions & 16 != 0 ? plan.exit_settings : actions & 8 != 0 ? plan.enter_settings : plan.settings
    }
    public func selects(_ channel: Int) -> Bool { eligible & (1 << channel) != 0 }
    public func animates(_ channel: Int) -> Bool { animated & (1 << channel) != 0 }
    public static func resolve(_ plan: MotionPlan, initialized: Bool, shown: Bool, phaseActive: Bool,
                               requested: Bool, enabled: Bool, running: Bool, visible: Bool) -> MotionTransition {
        let state: UInt32 = (initialized ? 1 : 0) | (shown ? 2 : 0) | (phaseActive ? 4 : 0)
        var features: UInt32 = (requested ? 1 : 0) | (enabled ? 2 : 0) | (running ? 4 : 0) | (visible ? 8 : 0)
        if !plan.enter.isEmpty { features |= 16 }; if !plan.exit.isEmpty { features |= 32 }
        if plan.enter_target.width != nil || plan.exit_target.width != nil { features |= 64 }
        if plan.enter_target.height != nil || plan.exit_target.height != nil { features |= 128 }
        var words = [UInt32](repeating: 0, count: 4)
        words.withUnsafeMutableBufferPointer { relo_motion_transition(state, features, plan.mask, $0.baseAddress!) }
        return MotionTransition(state: words[0], actions: words[1], eligible: words[2], animated: words[3])
    }
}
