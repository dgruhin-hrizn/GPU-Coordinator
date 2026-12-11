import Foundation
import Darwin

/// A synchronous, single-worker lease. Use on a submission worker, never the UI thread.
public final class GPUClient {
    private struct State: Decodable {
        var timestamp: Double
        var version: Int
        var cpuTargets: [String:Int]?
        var targets: [String:Int]
    }
    private let root: URL
    private let cpu: Bool
    private let id: String
    private var fd: Int32 = -1
    private var refresh = 0.0
    private var cached = 100
    private let clock = ProcessInfo.processInfo

    public init?(_ id: String, cpu: Bool = false, root: URL = FileManager.default.homeDirectoryForCurrentUser
                 .appendingPathComponent("Library/Application Support/GPU Coordinator")) {
        guard id.range(of:"^[a-z][a-z0-9-]{0,47}\\z",options:.regularExpression) != nil else { return nil }
        self.id = id
        self.cpu = cpu
        self.root = root
    }

    @discardableResult public func begin() -> Bool {
        guard fd < 0 else { return true }
        try? FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,
                                                 attributes:[.posixPermissions:0o700])
        fd = open(root.appendingPathComponent((cpu ? "cpu-" : "client-") + id + ".lock").path,
                  O_RDWR|O_CREAT|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd >= 0, flock(fd,LOCK_SH|LOCK_NB) == 0 else { idle(); return false }
        return true
    }

    public func idle() {
        if fd >= 0 { close(fd); fd = -1 }
        cached = 100
        refresh = 0
    }
    deinit { idle() }

    public func budget() -> Int {
        guard fd >= 0 else { return 100 }
        guard clock.systemUptime >= refresh else { return cached }
        refresh = clock.systemUptime + 0.05
        cached = 100
        guard let data = try? Data(contentsOf:root.appendingPathComponent("state.json")),
              let state = try? JSONDecoder().decode(State.self,from:data), state.version == 1,
              (0...2).contains(Date().timeIntervalSince1970 - state.timestamp),
              let share = (cpu ? state.cpuTargets : state.targets)?[id], (1...100).contains(share) else { return 100 }
        cached = share
        return share
    }

    public func report(tokensPerSecond rate: Double) {
        guard !cpu, fd >= 0, rate > 0, rate <= 1e6 else { return }
        let sample = "\(Date().timeIntervalSince1970) \(rate)\n"
        try? Data(sample.utf8).write(to:root.appendingPathComponent("rate-\(id)"),options:.atomic)
    }

    public func batch<T>(synchronize: () -> Void = {}, cancelled: () -> Bool = { false },
                         _ work: () throws -> T) rethrows -> T {
        let start = clock.systemUptime
        let result = try work()
        if budget() < 100 {
            synchronize()
            let end = clock.systemUptime
            while !cancelled() {
                let p = Double(budget())
                let left = (end-start)*(100-p)/p - (clock.systemUptime-end)
                if left <= 0 { break }
                Thread.sleep(forTimeInterval:min(0.02,left))
            }
        }
        return result
    }
}
