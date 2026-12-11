import Foundation
import Darwin

// Fan output is an explicit session. No enabled flag is ever persisted.
enum FanPreset: String, Codable, CaseIterable {
    case early = "Early", balanced = "Balanced", late = "Late", custom = "Custom"
}
struct BoostSettings: Codable, Equatable {
    var preset: FanPreset = .balanced
    var start = 68
    var full = 88
    var peak = 100
    var anticipate = true
    // Only remember the chosen page and number. Authorization is never saved.
    var fixedRPM: Int?
    var preferCurve: Bool?
    var showCurve: Bool {
        get { preferCurve ?? false }
        set { preferCurve = newValue }
    }
    static func parseRPM(_ text: String, in range: ClosedRange<Int>?) -> Int? {
        let digits = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let range, (1...5).contains(digits.utf8.count),
              digits.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(digits),
              (1...18000).contains(value), range.contains(value) else { return nil }
        return value
    }
    var valid: Bool {
        (fixedRPM.map { (1...18000).contains($0) } ?? true) && (45...85).contains(start) && full >= start+5 && full <= 95 && (60...100).contains(peak)
    }
    var points: (Int,Int,Int) {
        switch preset {
        case .early: return (55,78,100)
        case .balanced: return (65,85,100)
        case .late: return (75,90,100)
        case .custom: return (start,full,peak)
        }
    }
    func percent(temperature: Double, sustained: Bool) -> Int {
        let (start,end,maxPct) = points
        let threshold = start - (sustained && anticipate ? 5 : 0)
        guard valid, temperature.isFinite, temperature >= Double(threshold) else { return 0 }
        let t = min(1,(temperature-Double(threshold))/Double(end-threshold))
        return 40 + Int((t*Double(maxPct-40)).rounded())
    }
}
struct BoostCurve {
    private var busySince: Double?
    private var filtered: Double?
    private var last: Double?
    mutating func sample(_ degrees:Double, load:Int?, now:Double, settings:BoostSettings) -> Int {
        if let t = last, now-t > 5 || now < t { filtered = nil; busySince = nil }
        if (load ?? 0) >= 80 { if busySince == nil { busySince = now } }
        else { busySince = nil }
        let old = filtered ?? degrees
        let dt = max(0,now-(last ?? now))
        filtered = old + (degrees-old) * (1 - exp(-dt/(degrees > old ? 3 : 10)))
        last = now
        return settings.percent(temperature:filtered ?? degrees,
                                sustained:busySince.map { now-$0 >= 5 } ?? false)
    }
}

struct FanState: Equatable {
    let index:Int, low:Int, high:Int, actual:Int, target:Int, mode:Int
    var valid: Bool {
        (0..<8).contains(index) && low >= 0 && low < high && (500...18000).contains(high)
            && (0...high+500).contains(actual) && (0...high+100).contains(target)
    }
}

protocol FanDevice: AnyObject {
    var writeFailure: BoostReply? { get }
    func states() -> [FanState]?
    func mode(_ index:Int, manual:Bool) -> Bool
    func target(_ index:Int, rpm:Int) -> Bool
}

extension FanDevice {
    var writeFailure: BoostReply? { nil }
}

// Only own a fan after seeing it in automatic mode. Never fight a reclaimed fan,
// lower an existing target, or write any chipset's thermal-manager override flag.
final class FanGuard {
    private let device: FanDevice
    private(set) var failure = BoostReply.refused
    private var pending = Set<Int>()
    private var owned = Set<Int>()
    private var lastRequest = [Int:Int]()
    private var previous: [FanState]?
    private let clock: () -> Double
    private let waitForSample: () -> Void
    init(_ device: FanDevice, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         waitForSample: @escaping () -> Void = { usleep(25_000) }) {
        self.device = device
        self.clock = clock
        self.waitForSample = waitForSample
    }
    deinit { _ = restore() }
    var controlling: Bool { !owned.isEmpty }

    func restore() -> Bool {
        for _ in 0..<3 {
            if owned.isEmpty { return true }
            // A firmware handback may already have released one of our fans.
            if let rows = device.states() {
                for row in rows where row.mode == 0 && !pending.contains(row.index) { owned.remove(row.index); lastRequest[row.index] = nil }
            }
            for index in owned.sorted() {
                if device.mode(index,manual:false) { pending.remove(index) }
            }
            // Two fresh observations avoid mistaking the previous automatic
            // sample for a completed handback immediately after a transition.
            if let first = device.states() {
                usleep(45_000)
                if let second = device.states() {
                    for row in second where row.mode == 0 &&
                        first.contains(where: { $0.index == row.index && $0.mode == 0 }) {
                        owned.remove(row.index)
                        pending.remove(row.index)
                        lastRequest[row.index] = nil
                    }
                }
            }
            if !owned.isEmpty { usleep(100000) }
        }
        return owned.isEmpty
    }

    func apply(_ percent:Int, fixedRPM:Int? = nil) -> Bool {
        failure = .refused
        let validRequest = fixedRPM == nil ? percent == 0 || (40...100).contains(percent) : percent == Int(BoostLink.hold)
        guard validRequest, let rows = device.states(),
              (1...8).contains(rows.count), rows.allSatisfy(\.valid),
              rows.map(\.index) == Array(0..<rows.count),
              rows.allSatisfy({ $0.mode == (owned.contains($0.index) ? 1 : 0) }) else {
            _ = restore(); return false
        }
        if let p = previous, p.count != rows.count || zip(p,rows).contains(where: { $0.low != $1.low || $0.high != $1.high }) {
            _ = restore(); return false
        }
        if let rpm = fixedRPM {
            guard rpm > 0, rows.allSatisfy({ ($0.low...$0.high).contains(rpm) }) else {
                failure = .outOfRange
                _ = restore()
                return false
            }
        }
        let tolerance = fixedRPM == nil ? 75 : 5
        previous = rows
        if percent == 0 { return restore() }
        var changed = false
        for fan in rows {
            let goal = fixedRPM ?? (fan.low + (fan.high-fan.low)*percent/100)
            let i = fan.index
            if owned.contains(i) {
                guard let last = lastRequest[i], abs(last-fan.target) <= tolerance else { _ = restore(); return false }
                // A falling curve hands back to firmware. Never command a slowdown.
                if goal+100 < last { return restore() }
                if goal < last+40 && goal < fan.high { continue }
                if goal == last { continue }
            } else {
                guard goal > max(fan.target,fan.actual) + (fixedRPM == nil ? 35 : 0) else { continue }
                owned.insert(i) // A write that reports an error may still have taken effect.
                pending.insert(i)
                guard device.mode(i,manual:true) else {
                    failure = device.writeFailure ?? .modeDenied
                    _ = restore(); return false
                }
            }
            guard device.target(i,rpm:goal) else {
                failure = device.writeFailure ?? .targetDenied
                _ = restore(); return false
            }
            changed = true
            lastRequest[i] = goal
        }
        guard changed else { return true }
        // The controller may continue reporting the prior sample just after
        // accepting a write. Poll readback only. Never reassert a manual mode.
        let deadline = clock() + 0.45
        repeat {
            guard let live = device.states(), live.count == rows.count,
                  live.map(\.index) == rows.map(\.index), live.allSatisfy(\.valid) else {
                failure = .readbackFailed
                break
            }
            if !owned.allSatisfy({ live[$0].mode == 1 }) {
                failure = .modeUnconfirmed
            } else if !owned.allSatisfy({ i in lastRequest[i].map { abs(live[i].target-$0) <= tolerance } ?? false }) {
                failure = .targetUnconfirmed
            } else {
                pending.removeAll()
                return true
            }
            waitForSample()
        } while clock() < deadline
        _ = restore()
        return false
    }
}

enum BoostReply: UInt8 {
    case waiting = 1, active = 2, released = 3, refused = 4, restoreFailed = 5
    case modeDenied = 6, targetDenied, modeUnconfirmed, targetUnconfirmed, readbackFailed
    case firmwareDenied, permissionDenied, thermalStop, sensorStop, outOfRange
}
enum BoostLink {
    static let hold: UInt8 = 1
    static let stop: UInt8 = 255
    static let expiry = 4.0
    static let maximum = 1800.0
    static func endpoint(_ fd:Int32, path:String, bindServer:Bool) -> Bool {
        var addr = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue:addr.sun_path) else { return false }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path) { raw in
            raw.copyBytes(from:bytes.map { UInt8(bitPattern:$0) })
        }
        var yes:Int32 = 1
        setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,socklen_t(MemoryLayout<Int32>.size))
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to:&addr) { ptr in
            ptr.withMemoryRebound(to:sockaddr.self,capacity:1) {
                bindServer ? Darwin.bind(fd,$0,length) == 0 : Darwin.connect(fd,$0,length) == 0
            }
        }
    }
    static func peer(_ fd:Int32, is uid:uid_t) -> Bool {
        var user = uid_t.max, group = gid_t.max
        return getpeereid(fd,&user,&group) == 0 && user == uid
    }
    static func send(_ byte: UInt8, _ fd:Int32) -> Bool {
        var value = byte
        return Darwin.send(fd,&value,1,MSG_DONTWAIT) == 1
    }
}
