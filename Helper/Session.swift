import Foundation
import Darwin

// Fixed RPM is pinned at launch. In that mode the socket accepts only hold or stop.
// Independent wall-clock and monotonic deadlines also cover sleep and clock changes.
func serveBoost(_ fd:Int32, device:FanDevice, timeout:Double = BoostLink.expiry,
                maxAge:Double = BoostLink.maximum, fixedRPM:Int? = nil, stopReason:()->BoostReply?) -> BoostReply {
    let guardrail = FanGuard(device)
    let start = ProcessInfo.processInfo.systemUptime
    let began = Date()
    var last = Date(), lastUptime = start
    var allowNext = start
    var reason = BoostReply.released
    while true {
        var p = pollfd(fd:fd,events:Int16(POLLIN),revents:0)
        let result = poll(&p,1,Int32(timeout*1000))
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        guard result > 0, p.revents == Int16(POLLIN),
              (0..<timeout).contains(now.timeIntervalSince(last)), uptime-lastUptime < timeout,
              fixedRPM != nil || (uptime-start < maxAge && now.timeIntervalSince(began) < maxAge) else { break }
        var byte:UInt8 = 0
        guard recv(fd,&byte,1,0) == 1, byte != BoostLink.stop else { break }
        if fixedRPM != nil && byte != BoostLink.hold { reason = .refused; break }
        if let stop = stopReason() { reason = stop; break }
        let wasActive = guardrail.controlling
        let requested = uptime < allowNext ? 0 : Int(byte)
        guard guardrail.apply(requested,fixedRPM:fixedRPM) else { reason = guardrail.failure; break }
        if !guardrail.controlling && wasActive { allowNext = uptime + 15 }
        let reply:BoostReply = guardrail.controlling ? .active : .waiting
        guard BoostLink.send(reply.rawValue,fd) else { break }
        last = now
        lastUptime = uptime
    }
    // Stop, disconnect, timeout and partial writes all converge here.
    for _ in 0..<4 {
        if guardrail.restore() {
            _ = BoostLink.send(reason.rawValue,fd)
            return reason
        }
    }
    _ = BoostLink.send(BoostReply.restoreFailed.rawValue,fd)
    return .restoreFailed
}
