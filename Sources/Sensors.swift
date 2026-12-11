import Foundation
import IOKit

// Optional telemetry. The app build contains only reads. Writes compile only into the separate helper.
// This undocumented interface can change. Always keep the OS thermal signal independent.
final class SensorReader {
    private var connection: io_connect_t = 0
    private var gpu = [UInt32]()
    private var fans = [UInt32]()
    private var fanCount: Int?
    #if FAN_HELPER
    private(set) var writeFailure: BoostReply?
    #endif
    private var verifiedModes = [Int:UInt32]()
    private var metadata = [UInt32:(UInt32,UInt32)]()
    private enum Read: UInt32 { case value = 5, index = 8, info = 9 }

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service,mach_task_self_,0,&connection) == KERN_SUCCESS else { return nil }
        if let total = number(Self.key("#KEY")), total > 0, total < 16384 {
            for i in 0..<Int(total) {
                guard let key = query(.index,index:UInt32(i))?.first else { continue }
                if key >> 16 == 0x5467 { gpu.append(key) } // Tg* on Apple Silicon
            }
        }
        if let n = number(Self.key("FNum")), (0...8).contains(n), n.rounded() == n {
            fanCount = Int(n)
            fans = (0..<Int(n)).map { Self.key("F\($0)Ac") }
        }
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }
    private static func key(_ s: String) -> UInt32 {
        s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
    private func query(_ op: Read, key: UInt32 = 0, index: UInt32 = 0,
                       size: UInt32 = 0, type: UInt32 = 0) -> [UInt32]? {
        // The 80-byte SMC message carries metadata at 28, command at 42 and data at 48.
        var input = [UInt32](repeating:0,count:20)
        var output = input
        input[0] = key
        input[7] = size
        input[8] = type
        input[10] = op.rawValue << 16
        input[11] = index
        var length = 80
        let code = input.withUnsafeBytes { bytes in
            output.withUnsafeMutableBytes { out in
                IOConnectCallStructMethod(connection,2,bytes.baseAddress,80,out.baseAddress,&length)
            }
        }
        guard code == KERN_SUCCESS, length == 80, output[10] & 0xff == 0 else { return nil }
        return output
    }
    static func decode(_ bits: UInt32, type: UInt32, size: UInt32) -> Double? {
        switch (type,size) {
        case (key("flt "),4): return Double(Float(bitPattern:bits))
        case (key("sp78"),2): return Double(Int16(bitPattern:UInt16(truncatingIfNeeded:bits).bigEndian))/256
        case (key("fpe2"),2): return Double(UInt16(truncatingIfNeeded:bits).bigEndian)/4
        case (key("ui8 "),1): return Double(bits & 255)
        case (key("ui32"),4): return Double(bits.bigEndian)
        default: return nil
        }
    }
    private func number(_ k: UInt32) -> Double? {
        if metadata[k] == nil, let info = query(.info,key:k) {
            metadata[k] = (info[7],info[8])
        }
        guard let (size,type) = metadata[k], size > 0, size <= 4,
              let out = query(.value,key:k,size:size,type:type),
              let value = Self.decode(out[12],type:type,size:size), value.isFinite else { return nil }
        return value
    }
    private func fanKey(_ index:Int, _ suffix:String) -> UInt32 { Self.key("F\(index)" + suffix) }
    private func modeKey(_ index:Int) -> UInt32? {
        if let key = verifiedModes[index] { return key }
        for suffix in ["md","Md"] {
            let k = fanKey(index,suffix)
            if number(k) != nil, metadata[k]?.0 == 1, metadata[k]?.1 == Self.key("ui8 ") { verifiedModes[index] = k; return k }
        }
        return nil
    }
    func states() -> [FanState]? {
        guard let n = fanCount, n > 0, number(Self.key("FNum")) == Double(n) else { return nil }
        var rows = [FanState]()
        for i in 0..<n {
            let key = fanKey(i,"Tg")
            guard let mode = modeKey(i), let m = number(mode), m == 0 || m == 1,
                  let rpm = number(fanKey(i,"Ac")), let low = number(fanKey(i,"Mn")),
                  let high = number(fanKey(i,"Mx")), let target = number(key),
                  metadata[key]?.1 == Self.key("flt "), metadata[key]?.0 == 4,
                  [rpm,low,high,target].allSatisfy({ (0...20000).contains($0) }) else { return nil }
            let row = FanState(index:i,low:Int(low.rounded(.up)),high:Int(high.rounded(.down)),
                               actual:Int(rpm.rounded()),target:Int(target.rounded()),mode:Int(m))
            guard row.valid else { return nil }
            rows.append(row)
        }
        return rows
    }
    func sample() -> (gpu:[Double],fans:[Int],count:Int?) {
        let temps = gpu.compactMap(number)
        let rpm = fans.compactMap(number).filter { (0...20000).contains($0) }.map { Int($0.rounded()) }
        return (temps,rpm,fanCount)
    }
}

#if FAN_HELPER
extension SensorReader: FanDevice {
    private func storeFan(_ key:UInt32, bits:UInt32, size:UInt32) -> Bool {
        writeFailure = nil
        guard geteuid() == 0, let (width,format) = metadata[key], width == size else { return false }
        var input = [UInt32](repeating:0,count:20)
        var output = input
        input[0] = key
        // Mirror the type and width previously reported for this exact key.
        input[7] = width
        input[8] = format
        input[10] = 6 << 16
        input[12] = bits
        var length = 80
        let rc = input.withUnsafeBytes { src in
            output.withUnsafeMutableBytes { dest in
                IOConnectCallStructMethod(connection,2,src.baseAddress,80,dest.baseAddress,&length)
            }
        }
        let result = output[10] & 255
        if rc == kIOReturnNotPrivileged || rc == kIOReturnNotPermitted { writeFailure = .permissionDenied }
        else if result == 0x82 { writeFailure = .firmwareDenied }
        return rc == KERN_SUCCESS && length == 80 && result == 0
    }
    func mode(_ index:Int, manual:Bool) -> Bool {
        guard fans.indices.contains(index), let key = modeKey(index) else { return false }
        return storeFan(key,bits:manual ? 1 : 0,size:1)
    }
    func target(_ index:Int, rpm:Int) -> Bool {
        guard fans.indices.contains(index), let low = number(fanKey(index,"Mn")),
              let high = number(fanKey(index,"Mx")), low <= Double(rpm), Double(rpm) <= high else { return false }
        let key = fanKey(index,"Tg")
        guard metadata[key]?.1 == Self.key("flt ") else { return false }
        return storeFan(key,bits:Float(rpm).bitPattern,size:4)
    }
}
#endif
