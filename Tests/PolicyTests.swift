import Foundation

@main struct Tests {
    static func main() {
        var p = Policy()
        for n in 2...12 {
            if n > 2 { p.add(Workload(id:"test-\(n)",name:"Test",weight:1,source:.client)) }
            for value in 0...100 {
                p.set(p.apps[value % n].id,value)
                precondition(p.valid && p.apps.count == n)
                let selected = Set(p.apps.prefix((value % n)+1).map(\.id))
                let targets = p.targets(selected)
                precondition(targets.values.reduce(0,+) == 100 && targets.values.min()! >= 1)
            }
        }
        for n in (3...12).reversed() { p.remove("test-\(n)"); precondition(p.valid) }
        p.balance()
        p.set("comfyui",20)
        precondition(p.targets(["comfyui"]) == ["comfyui":100])
        p.mode = .fixed
        precondition(p.targets(["comfyui"]) == ["comfyui":20])
        p.mode = .off
        precondition(p.targets(["omlx","comfyui"]) == ["omlx":100,"comfyui":100])
        precondition(LocalProbe.generating(["active_models":["models":[["generating":[],"prefilling":[1]]]]]) == false)
        precondition(LocalProbe.generating(["active_models":["models":[["generating":[1]]]]]) == true)
        precondition(LocalProbe.generating([:]) == nil)
        var feedback = Feedback()
        p.mode = .adaptive
        p.balance()
        p.apps[1].goal = 100
        let both: Set<String> = ["comfyui","omlx"]
        func share(_ rate: Double, _ now: Double) -> Int {
            feedback.allocate(p,both,rates:["omlx":rate],now:now)["omlx"]!
        }
        precondition(share(40,0) == 55 && share(40,0.4) == 55 && share(40,1) == 60)
        precondition(share(101,2) == 60 && share(180,3) == 55)
        precondition(feedback.allocate(p,both,rates:[:],now:4)["omlx"] == 50)
        for i in 5...18 { _ = share(5,Double(i)) }
        precondition(share(5,19) == 90)
        precondition(feedback.allocate(p,["comfyui"],rates:[:],now:20) == ["comfyui":100])
        for n in 3...12 {
            p.add(Workload(id:"worker-\(n)",name:"Other",weight:1,source:.client,goal:100))
            for tick in 0...100 {
                p.set("comfyui",tick)
                let apps = Set(p.apps.map(\.id))
                let rate = Dictionary(uniqueKeysWithValues:apps.map { ($0, Double(tick+1)) })
                let t = feedback.allocate(p,apps,rates:rate,now:Double(tick))
                precondition(t.values.reduce(0,+)==100 && t.values.min()! > 0)
            }
        }
        let busy = "llamacpp:requests_processing 1\n"
        precondition(Signal.metrics(busy,kind:.llama)?.active == true)
        precondition(Signal.metrics(busy,kind:.strata) == nil)
        precondition(Signal.metrics(busy + "strata:requests_total 4\n",kind:.strata)?.active == true)
        precondition(Signal.metrics(busy + "strata:requests_total 4\n",kind:.llama) == nil)
        let metrics = "vllm:num_requests_running{rank=\"0\"} 1\nvllm:generation_tokens_total{label=\"a b\"} 1234\n"
        precondition(Signal.metrics(metrics,kind:.vllm) == Signal(active:true,counter:1234))
        precondition(Signal.metrics("invalid",kind:.llama) == nil)
        let entries = try! JSONDecoder().decode([Entry].self,from:Data(contentsOf:URL(fileURLWithPath:"Registry/engines.json")))
        precondition(entries.allSatisfy(\.valid) && Set(entries.map(\.id)).count == entries.count)
        print("PASS adaptive feedback, 1,010 multi-goal allocations, metrics, registry")
        print("PASS 1,111 allocation edits, active subsets, presets, removals, and detection")
    }
}
