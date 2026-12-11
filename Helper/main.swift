import Foundation
import Darwin

// No listener and no installation. A fresh administrator authorization launches
// one session connecting to one private, local socket of the requesting user.
let args = CommandLine.arguments
guard (3...4).contains(args.count), geteuid() == 0, let uid = uid_t(args[1]), uid > 0,
      args[2].range(of:"^/private/tmp/gpucoord-[a-fA-F0-9-]{36}/control\\z",options:.regularExpression) != nil
else { exit(2) }
let fixedRPM: Int?
if args.count == 4 {
    guard let value = BoostSettings.parseRPM(args[3],in:1...18000) else { exit(2) }
    fixedRPM = value
} else { fixedRPM = nil }
let fd = socket(AF_UNIX,SOCK_STREAM,0)
guard fd >= 0, BoostLink.endpoint(fd,path:args[2],bindServer:false),
      BoostLink.peer(fd,is:uid) else { exit(3) }
var stopping = false
for sig in [SIGINT,SIGTERM,SIGHUP] { signal(sig) { _ in stopping = true } }
guard let reader = SensorReader(), let rows = reader.states(), rows.allSatisfy({ $0.mode == 0 }) else {
    _ = BoostLink.send(BoostReply.refused.rawValue,fd)
    exit(4)
}
let reply = serveBoost(fd,device:reader,fixedRPM:fixedRPM) {
    if stopping { return .released }
    switch ProcessInfo.processInfo.thermalState {
    case .nominal, .fair: break
    default: return .thermalStop
    }
    let data = reader.sample()
    guard !data.gpu.isEmpty, data.gpu.contains(where: { (15...120).contains($0) && $0 != 40 }),
          data.count == data.fans.count else { return .sensorStop }
    guard data.gpu.allSatisfy({ $0.isFinite && $0 < 100 }) else { return .thermalStop }
    return stopping ? .released : nil
}
close(fd)
exit(reply == .released ? 0 : 1)
