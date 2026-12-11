import Foundation

enum Mode: String, CaseIterable, Codable {
    case auto = "Auto", adaptive = "Adaptive", fixed = "Fixed", off = "Off"
}
enum Source: String, Codable {
    case generation, client, frontmost, running
}
struct Workload: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var weight: Int
    var source: Source
    var bundleID: String? = nil
    var adapter: String? = nil
    var port: Int? = nil
    var goal: Int? = nil
    var protect: Bool? = nil
}
struct Policy: Codable, Equatable {
    var mode: Mode = .auto
    var apps: [Workload] = [
        .init(id: "comfyui", name: "ComfyUI", weight: 50, source: .client, adapter:"client"),
        .init(id: "omlx", name: "oMLX", weight: 50, source: .client, adapter:"client")
    ]
    var thermal: ThermalPolicy? = nil
    var boost: BoostSettings? = nil
    var valid: Bool {
        (thermal?.valid ?? true) && (boost?.valid ?? true) &&
        (1...12).contains(apps.count) && Set(apps.map(\.id)).count == apps.count &&
        apps.allSatisfy { (1...100).contains($0.weight) && !$0.name.isEmpty && $0.name.count <= 80 &&
            (1...100000).contains($0.goal ?? 1) && (1...65535).contains($0.port ?? 1) &&
            ($0.source != .generation || $0.id == "omlx") &&
            ($0.adapter == nil || EngineKind(rawValue:$0.adapter!) != nil) &&
            $0.id.range(of: "^[a-z][a-z0-9-]{0,47}\\z", options: .regularExpression) != nil } &&
        apps.map(\.weight).reduce(0, +) == 100
    }
    // Largest remainders keep integer allocations exact. A configured app always has at least 1%.
    static func divide(_ weights: [Int], _ total: Int = 100) -> [Int] {
        guard !weights.isEmpty else { return [] }
        precondition(total >= weights.count)
        let sum = weights.reduce(0,+)
        var result = weights.map { max(1, $0 * total / sum) }
        let ideal = weights.map { Double($0 * total) / Double(sum) }
        var delta = total - result.reduce(0,+)
        while delta != 0 {
            let step = delta > 0 ? 1 : -1
            let idx = result.indices.filter { result[$0] + step > 0 }.max { a,b in
                (ideal[a] - Double(result[a])) * Double(step) < (ideal[b] - Double(result[b])) * Double(step)
            }!
            result[idx] += step
            delta -= step
        }
        return result
    }
    mutating func set(_ id: String, _ requested: Int, baseline: [Workload]? = nil) {
        guard let i = apps.firstIndex(where: { $0.id == id }) else { return }
        let others = apps.indices.filter { $0 != i }
        let weight = others.isEmpty ? 100 : max(1, min(100 - others.count, requested))
        let original = baseline ?? apps
        let pool = Self.divide(others.map { original[$0].weight }, 100 - weight)
        for (idx,value) in zip(others,pool) { apps[idx].weight = value }
        apps[i].weight = weight
    }
    mutating func add(_ item: Workload) {
        guard apps.count < 12, !apps.contains(where: { $0.id == item.id }) else { return }
        apps.append(item)
        set(item.id, 100/apps.count)
    }
    mutating func remove(_ id: String) {
        guard apps.count > 1 else { return }
        apps.removeAll { $0.id == id }
        for (i,w) in Self.divide(apps.map(\.weight)).enumerated() { apps[i].weight = w }
    }
    mutating func balance() {
        for (i,w) in Self.divide(apps.map { _ in 1 }).enumerated() { apps[i].weight = w }
    }
    func targets(_ active: Set<String>) -> [String:Int] {
        let selected = apps.filter { active.contains($0.id) }
        let values: [Int]
        switch mode {
        case .auto, .adaptive: values = Self.divide(selected.map(\.weight))
        case .fixed: values = selected.map(\.weight)
        case .off: values = selected.map { _ in 100 }
        }
        return Dictionary(uniqueKeysWithValues: zip(selected.map(\.id),values))
    }
}

struct Snapshot: Codable, Equatable {
    var version = 1
    var timestamp: Double = 0
    var mode: Mode = .auto
    var targets: [String:Int] = [:]
    var clients: [String] = []
    var status: [String:String] = [:]
    var load: Int? = nil
    var cooling: CoolingStatus? = nil
    var allocations: [String:Int] = [:]
    var rates: [String:Double] = [:]
    var detected: [String] = []
    var levels: [String:String] = [:]
}

struct Store {
    let root: URL
    static var standard: Store {
        Store(root: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GPU Coordinator"))
    }
    func file(_ name: String) -> URL { root.appendingPathComponent(name) }
    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_uid == getuid() else { throw CocoaError(.fileReadNoPermission) }
        // Never chmod a directory supplied to a test or benchmark on the command line.
        if root == Self.standard.root && info.st_mode & 0o077 != 0 {
            guard fchmod(fd,0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        }
    }
    func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
        guard let bytes = try? Data(contentsOf:file(name)) else { return nil }
        return try? JSONDecoder().decode(type, from:bytes)
    }
    func write<T: Encodable>(_ value:T, _ name:String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to:file(name),options:.atomic)
    }
    func policy() throws -> Policy {
        if !FileManager.default.fileExists(atPath:file("policy.json").path) {
            let p = Policy()
            try write(p,"policy.json")
            return p
        }
        guard let p = read("policy.json",Policy.self), p.valid else {
            throw NSError(domain:"GPUCoordinator", code:1, userInfo:[NSLocalizedDescriptionKey:"Invalid policy.json. Restore a valid policy that totals 100%."])
        }
        return p
    }
}
