import Foundation
import Darwin

@main struct SDKCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        precondition(GPUClient("../invalid",root:root) == nil)
        let client = GPUClient("swift",root:root)!
        precondition(client.begin())
        let path = root.appendingPathComponent("state.json")
        func write(_ age: Double) throws {
            let t = Date().timeIntervalSince1970-age
            try Data("{\"cpuTargets\":{\"swift\":20},\"targets\":{\"swift\":50},\"timestamp\":\(t),\"version\":1}".utf8).write(to:path)
        }
        try write(0)
        precondition(client.budget() == 50)
        let cpu = GPUClient("swift",cpu:true,root:root)!
        precondition(cpu.begin() && cpu.budget() == 20)
        cpu.idle()
        var sync = false
        let start = Date()
        _ = client.batch(synchronize:{ sync = true }) { usleep(15000) }
        precondition(sync && Date().timeIntervalSince(start) >= 0.029)
        client.report(tokensPerSecond:120)
        precondition(FileManager.default.fileExists(atPath:root.appendingPathComponent("rate-swift").path))
        try write(3)
        usleep(60000)
        precondition(client.budget() == 100)
        client.idle()
        print("PASS Swift lease, completion barrier, pacing, rate, expiry")
    }
}
