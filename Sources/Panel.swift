import SwiftUI
import AppKit
import UniformTypeIdentifiers

let mint = Color(red:0.34,green:0.90,blue:0.78)
let muted = Color(white:0.71)
let palette: [Color] = [Color(red:0.42,green:0.66,blue:1), mint, .orange, .pink, .purple, .yellow, .cyan, .indigo, .green, .red, .brown, .gray]

enum MainTab: String, CaseIterable {
    case overview = "Overview", workloads = "Workloads", fans = "Fans"
}

final class Controller: ObservableObject {
    let store: Store
    let engine: Engine
    @Published var policy: Policy
    @Published var snap = Snapshot()
    private var usage = CPUUsage()
    private(set) var cpuLoad: Int?
    @Published var cpuHistory: [Int] = []
    @Published var history: [Int] = []
    @Published var message = ""
    @Published var cpuPage = false
    @Published var adding = false
    @Published var includedAppsOpen = false
    @Published var catalog = false
    @Published var scanLibrary = false {
        didSet { engine.discovery.scanning = scanLibrary && catalog }
    }
    @Published var thermalOpen = false
    @Published var settingsOpen = false
    @Published var rpmDraft: String?
    @Published var readout = MenuReadout(rawValue:UserDefaults.standard.string(forKey:"menuReadout") ?? "") ?? .combined {
        didSet {
            if !CommandLine.arguments.contains("--preview") {
                UserDefaults.standard.set(readout.rawValue,forKey:"menuReadout")
            }
            onTick?(snap)
        }
    }
    @Published var animateFan = UserDefaults.standard.object(forKey:"animateMenuFan") as? Bool ?? true {
        didSet {
            if !CommandLine.arguments.contains("--preview") {
                UserDefaults.standard.set(animateFan,forKey:"animateMenuFan")
            }
            onTick?(snap)
        }
    }
    @Published var mainTab = MainTab(rawValue:UserDefaults.standard.string(forKey:"mainTab") ?? "") ?? .overview {
        didSet {
            thermalOpen = false
            includedAppsOpen = false
            catalog = false
            scanLibrary = false
            if !CommandLine.arguments.contains("--preview") { UserDefaults.standard.set(mainTab.rawValue,forKey:"mainTab") }
        }
    }
    let boost = BoostSession(simulation:CommandLine.arguments.contains("--preview"))
    @Published var name = ""
    @Published var source = Source.client
    @Published var bundleID: String?
    var base: [Workload]?
    var policyChecked = Date.distantPast
    var renderLog = RenderLog()
    var acknowledged: Int?
    var lastAck: Date?
    var lastStepStamps = [String:Double]()
    var lastLogStep: Date?
    var wasSharing: Bool?
    var measurements = [SessionPoint]()
    var transitions = [SharingChange]()
    var lastPoint = Date.distantPast
    var onTick: ((Snapshot) -> Void)?
    init(_ store: Store) throws {
        self.store = store
        engine = try Engine(store)
        renderLog.path = UserDefaults.standard.string(forKey:"renderLog") ?? ""
        policy = try store.policy()
    }
    func update(_ change: (inout Policy)->Void) {
        var next = policy
        change(&next)
        guard next.valid else { message = "Invalid allocation"; return }
        do {
            try store.write(next,"policy.json")
            policy = next
            message = ""
            refresh()
        } catch { message = error.localizedDescription }
    }
    func editMax(_ app:Workload, cpu:Bool) {
        let dialog = NSAlert()
        dialog.messageText = app.name + (cpu ? " · CPU maximum" : " · GPU maximum")
        dialog.informativeText = "Enter 1–100% of worker time. This limit applies even when working alone. Clear it for full speed when idle. Requires a connected worker."
        let field = NSTextField(frame:NSRect(x:0,y:0,width:230,height:24))
        field.placeholderString = "No limit"
        field.stringValue = (cpu ? app.cpuMax : app.gpuMax).map(String.init) ?? ""
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle:"Save")
        dialog.addButton(withTitle:"Cancel")
        dialog.addButton(withTitle:"Clear limit")
        while true {
            let choice = dialog.runModal()
            guard choice == .alertFirstButtonReturn || choice == .alertThirdButtonReturn else { return }
            let raw = field.stringValue.trimmingCharacters(in:.whitespaces)
            guard let value = choice == .alertThirdButtonReturn || raw.isEmpty ? 100 : Int(raw),
                  (1...100).contains(value) else {
                dialog.informativeText = "Use a whole number from 1 to 100, or clear the limit."
                continue
            }
            update { p in
                guard let i = p.apps.firstIndex(where: { $0.id == app.id }) else { return }
                if cpu { p.apps[i].cpuMax = value == 100 ? nil : value }
                else { p.apps[i].gpuMax = value == 100 ? nil : value }
            }
            return
        }
    }
    func refresh() {
        do {
            if base == nil && Date().timeIntervalSince(policyChecked) > 0.25 {
                policyChecked = Date()
                if let saved = store.read("policy.json", Policy.self), saved.valid,
                   saved != policy && saved.apps.map(\.id) == policy.apps.map(\.id) {
                    policy = saved
                }
            }
            let now = try engine.tick(policy)
            boost.tick(now,policy:thermal,settings:fanSettings)
            let snapshotChanged = now != snap
            if snapshotChanged { snap = now }
            let previousCPU = cpuLoad
            if Date().timeIntervalSince(lastPoint) >= 1 {
                cpuLoad = usage.sample()
                if let load = cpuLoad { cpuHistory = Array((cpuHistory + [load]).suffix(60)) }
                if let load = now.load {
                    history = Array((history + [load]).suffix(60))
                }
                lastPoint = Date()
                recordSession(now,at:lastPoint)
                objectWillChange.send()
            }
            if snapshotChanged || cpuLoad != previousCPU { onTick?(snap) }
        } catch { message = error.localizedDescription }
    }
    func chooseIncludedApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath:"/Applications")
        picker.allowsMultipleSelection = true
        picker.prompt = "Include"
        guard picker.runModal() == .OK else { return }
        var skipped = [String]()
        update { policy in
            for url in picker.urls {
                let name = url.deletingPathExtension().lastPathComponent
                guard let bundle = Bundle(url:url)?.bundleIdentifier, Workload.validBundleID(bundle),
                      bundle != Bundle.main.bundleIdentifier else {
                    skipped.append(name)
                    continue
                }
                if let index = policy.apps.firstIndex(where: { $0.bundleID == bundle }) {
                    policy.apps[index].includeOnLaunch = true
                    continue
                }
                guard policy.apps.count < 12 else { skipped.append(name); continue }
                let label = String(name.prefix(80))
                let slug = name.lowercased().replacingOccurrences(of:"[^a-z0-9]+",with:"-",options:.regularExpression)
                    .trimmingCharacters(in:CharacterSet(charactersIn:"-"))
                let base = String((slug.first?.isLetter == true ? slug : "app-" + slug).prefix(42))
                var id = base
                var suffix = 2
                while policy.apps.contains(where:{ $0.id == id }) {
                    id = base + "-" + String(suffix)
                    suffix += 1
                }
                policy.add(Workload(id:id, name:label, weight:1, source:.client,
                                    bundleID:bundle, includeOnLaunch:true))
            }
        }
        if message.isEmpty && !skipped.isEmpty { message = "Couldn’t include " + skipped.joined(separator:", ") + "." }
    }
    func add(_ name:String, _ source: Source, bundleID:String? = nil) -> Bool {
        let label = String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        let slug = label.lowercased().replacingOccurrences(of:"[^a-z0-9]+",with:"-",options:.regularExpression)
            .trimmingCharacters(in:CharacterSet(charactersIn:"-"))
        let id = slug.first?.isLetter == true ? slug : "app-" + slug
        guard !label.isEmpty, !policy.apps.contains(where: { $0.id == id || (bundleID != nil && $0.bundleID == bundleID) }) else {
            message = "Choose a unique app name."; return false
        }
        update { $0.add(Workload(id:id, name:label, weight:1, source:source, bundleID:bundleID)) }
        return policy.apps.contains { $0.id == id }
    }
}

struct Sparkline: View {
    let values:[Int]
    var body: some View {
        Canvas { context, size in
            for y in [0.0, 0.5, 1.0] {
                var line = Path()
                line.move(to: .init(x:0,y:size.height*y))
                line.addLine(to:.init(x:size.width,y:size.height*y))
                context.stroke(line, with:.color(.white.opacity(0.12)),style:.init(lineWidth:0.6,dash:[3,3]))
            }
            guard !values.isEmpty else { return }
            var line = Path()
            let x0 = size.width * CGFloat(60-values.count)/59
            var end = CGPoint.zero
            for (i,value) in values.enumerated() {
                end = CGPoint(x:x0 + size.width*CGFloat(i)/59,y:size.height*(1-Double(value)/100))
                if i == 0 { line.move(to:end) } else { line.addLine(to:end) }
            }
            var fill = line
            fill.addLine(to:.init(x:size.width,y:size.height))
            fill.addLine(to:.init(x:x0,y:size.height)); fill.closeSubpath()
            context.fill(fill,with:.linearGradient(Gradient(colors:[mint.opacity(0.28), mint.opacity(0.01)]), startPoint:.zero,endPoint:.init(x:0,y:size.height)))
            context.stroke(line,with:.color(mint),lineWidth:1.8)
            context.fill(Path(ellipseIn:CGRect(x:end.x-3,y:end.y-3,width:6,height:6)),with:.color(mint))
        }
    }
}

struct AppRow: View {
    @ObservedObject var model: Controller
    let app: Workload
    let color: Color

    var body: some View {
        let cpu = model.cpuPage
        let weight = app.share(cpu)
        let cap = app.ceiling(cpu)
        let participating = cpu ? model.snap.cpuTargets[app.id] != nil : model.snap.clients.contains(app.id)
        let limited = !cpu && (model.snap.cooling?.reduced.contains(app.id) ?? false)
        let active = cpu ? model.snap.cpuTargets[app.id] : limited ? model.snap.targets[app.id] : (model.snap.allocations[app.id] ?? model.snap.targets[app.id])
        VStack(spacing:5) {
            HStack(spacing:8) {
                RoundedRectangle(cornerRadius:3).fill(color).frame(width:10,height:10)
                Text(app.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                Spacer()
                if let target = active {
                    Text((!cpu && app.protect == true && !limited ? "Reserved " : participating ? "Target " : "Demand ") + "\(target)%")
                        .font(.system(size:11,weight:.medium)).foregroundColor(participating ? mint : muted)
                        .help(limited ? "Thermal pacing is reducing this target." : !cpu && app.protect == true ? "Reserved GPU share. Only explicit limits apply." : participating ? "Reported target for the cooperating client" : "Observed activity can make other apps yield. This app has no connected pacing client.")
                }
                Menu {
                    Button("Copy app ID  ·  " + app.id) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(app.id,forType:.string)
                    }
                    Button("Favor this app · 75%") { model.update { $0.set(app.id,75,cpu:cpu) } }
                    if cpu {
                        Button("Copy CPU launch command") {
                            let path = Bundle.main.resourceURL!.appendingPathComponent("Adapters/gpucoord.py").path
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("python3 -B " + ("'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'") + " --cpu " + app.id + " -- ",forType:.string)
                        }
                    } else {
                        if app.bundleID != nil && app.includedBundle == nil {
                            Button(app.source == .frontmost ? "Request while open" : "Request while frontmost") {
                                model.update { p in
                                    if let i = p.apps.firstIndex(where: { $0.id == app.id }) {
                                        p.apps[i].source = app.source == .frontmost ? .running : .frontmost
                                    }
                                }
                            }
                        }
                        Divider()
                        if app.id == "omlx" {
                            Button(app.source == .generation ? "Stop observing oMLX" : "Observe oMLX activity…") {
                                model.toggleObservation(app)
                            }
                        }
                        Button(app.protect == true ? "Allow pacing" : "Keep at full speed") {
                            model.update { p in
                                if let i = p.apps.firstIndex(where:{ $0.id == app.id }) {
                                    p.apps[i].protect = app.protect != true
                                }
                            }
                        }
                        Button("Set token goal…") { model.editNumber(app,port:false) }
                        if app.port != nil {
                            Button("Change local port…") { model.editNumber(app,port:true) }
                            Button("Copy relay command") {
                                let relay = Bundle.main.resourceURL!.appendingPathComponent("Adapters/relay.py").path
                                let path = relay.replacingOccurrences(of:"'",with:"'\\''")
                                let relayPort = 19770 + (model.policy.apps.firstIndex(where:{ $0.id == app.id }) ?? 0)
                                let cmd = "python3 -B '\(path)' \(app.id) --upstream \(app.port!) --listen \(relayPort)"
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(cmd,forType:.string)
                            }
                        }
                    }
                    if model.policy.apps.count > 1 {
                        Button("Remove app",role:.destructive) { model.update { $0.remove(app.id) } }
                    }
                } label: { Image(systemName:"ellipsis.circle").foregroundColor(muted) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for " + app.name)
                    .help("Copy the workload ID or configure this resource. CPU launch commands are for single-process batch jobs only.")
            }
            HStack(spacing:12) {
                Slider(value:Binding(get:{ Double(weight) },set:{ value in
                    model.update { $0.set(app.id,Int(value.rounded()),cpu:cpu,baseline:model.base?.map(\.id) == model.policy.apps.map(\.id) ? model.base : nil) }
                }),in:1...Double(101-model.policy.apps.count),onEditingChanged:{ editing in
                    model.base = editing ? model.policy.apps : nil
                }).tint(color).accessibilityLabel(app.name + " priority")
                    .help("Drag to change this app’s priority. Other shares adjust to keep the total at 100%. Only connected workers can slow down.")
                Text("\(weight)%").font(.system(size:16,weight:.semibold,design:.rounded)).monospacedDigit().frame(width:47,alignment:.trailing)
                    .help("This is the configured priority. Auto may assign more when another app is idle.")
                Stepper("Adjust",onIncrement:{model.update { $0.set(app.id,weight+1,cpu:cpu) }},
                        onDecrement:{model.update { $0.set(app.id,weight-1,cpu:cpu) }}).labelsHidden().controlSize(.small)
                    .help("Raise or lower priority by one percentage point.")
            }
            HStack(spacing:6) {
                Circle().fill(participating ? mint : active != nil ? Color.orange : Color.gray).frame(width:6,height:6)
                Text(model.connection(app,cpu:cpu)).lineLimit(1).font(.caption).foregroundColor(muted)
                    .help("A connected worker holds an activity lease. Pause measured means the worker reported a completed wait in the last two seconds.")
                Spacer()
                Button(cap == 100 ? "Set max…" : "Max \(cap)%") { model.editMax(app,cpu:cpu) }
                    .buttonStyle(.plain).font(.system(size:11,weight:.medium)).foregroundColor(cap == 100 ? mint : .orange)
                    .fixedSize().help("Set or clear a maximum for this resource, even when the app runs alone.")
                if !cpu && (app.goal != nil || model.snap.rates[app.id] != nil) {
                    let speed = model.snap.rates[app.id].map { String(format:"%.1f",$0) } ?? "—"
                    let goal = app.goal.map { " / " + String($0) } ?? ""
                    Text(speed + goal + " tok/s").font(.system(size:11,design:.rounded)).monospacedDigit()
                        .foregroundColor(app.goal == nil || model.policy.mode == .adaptive ? mint : muted)
                        .help("Current tokens per second and optional goal. Use the row menu to set a goal, then select Adaptive. A dash means no fresh measurement.")
                } else if !cpu && app.source == .client && app.id != "comfyui" {
                    Text(app.id).font(.system(size:10,design:.monospaced)).foregroundColor(muted)
                        .help("Use this ID in the worker adapter. Open the row menu to copy it.")
                }
            }
            if active != nil {
                Text(model.snap.reason(app,policy:model.policy,cpu:cpu)).font(.caption2)
                    .foregroundColor(muted).frame(maxWidth:.infinity,alignment:.leading)
            }
            if !participating {
                Button("Adapter setup…") {
                    if let file = Bundle.main.url(forResource:"Guide",withExtension:"txt") { NSWorkspace.shared.open(file) }
                }.buttonStyle(.link).font(.caption2).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(.vertical,10)
    }
}

struct Panel: View {
    @ObservedObject var model: Controller
    var about: String {
        if model.cpuPage && model.policy.mode != .off { return "Busy CPU workers share time. Max also applies when alone." }
        switch model.policy.mode {
        case .adaptive: return "Adjust shares toward token goals when live rates are available."
        case .auto: return "Idle shares go to active apps in proportion to priority."
        case .off: return "Pacing is off. All connected apps can run at full speed."
        }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                if model.thermalOpen || model.settingsOpen || model.includedAppsOpen {
                    Button {
                        if model.settingsOpen { model.settingsOpen = false }
                        else if model.thermalOpen { model.thermalOpen = false }
                        else { model.includedAppsOpen = false; model.message = "" }
                    } label: {
                        Image(systemName:"chevron.left").font(.system(size:13,weight:.bold))
                            .frame(width:26,height:26).background(Circle().fill(.white.opacity(0.09)))
                    }.buttonStyle(.plain).accessibilityLabel("Back").keyboardShortcut(.cancelAction)
                    .help("Return to the previous page. An active fan session continues.")
                    Text(model.settingsOpen ? "Settings" : model.thermalOpen ? "Thermals" : "Include Apps").font(.system(size:18,weight:.semibold))
                } else {
                    Image(systemName:"cpu").font(.system(size:19,weight:.medium)).foregroundColor(mint)
                    Text("Hot Load").font(.system(size:17,weight:.semibold))
                }
                Spacer()
                if !model.settingsOpen {
                    Button { model.settingsOpen = true } label: {
                        Image(systemName:"gearshape").font(.system(size:15)).frame(width:26,height:26)
                    }.buttonStyle(.plain).accessibilityLabel("Settings and presets")
                        .help("Choose menu bar readings and animation, apply a priority preset or open the integration guide.")
                }
            }.padding(.bottom,16)
            if !model.settingsOpen {
                Picker("Page",selection:$model.mainTab) {
                    ForEach(MainTab.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().padding(.bottom,14)
            }
            if model.settingsOpen {
                SettingsPanel(model:model)
            } else if model.mainTab == .fans || model.thermalOpen {
                ThermalPanel(model:model,boost:model.boost)
            } else if model.mainTab == .overview {
                ScrollView { OverviewPanel(model:model) }.frame(height:min(510, CGFloat(290 + model.policy.apps.count*35 + (model.measurements.isEmpty ? 0 : 140))))
            } else if model.includedAppsOpen {
                IncludedAppsPanel(model:model)
            } else if model.catalog {
                CatalogPanel(model:model)
            } else {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:2) {
                    Text(model.cpuPage ? "CPU LOAD" : "GPU LOAD").font(.system(size:10,weight:.bold)).tracking(1.1).foregroundColor(muted)
                    Text((model.cpuPage ? model.cpuHistory.last : model.snap.load).map { "\($0)%" } ?? "—").font(.system(size:31,weight:.semibold,design:.rounded)).monospacedDigit()
                }.frame(width:97,alignment:.leading)
                    .help("Overall utilization across all apps for the selected resource.")
                Sparkline(values:model.cpuPage ? model.cpuHistory : model.history).frame(height:38).padding(.trailing,4).accessibilityLabel("Last minute of system load")
                    .help("The last minute of activity across the entire Mac. This graph includes apps outside the coordinator.")
            }.padding(14).background(RoundedRectangle(cornerRadius:13).fill(.white.opacity(0.055)))
            ThermalBar(model:model,boost:model.boost)
            ProfilePicker(label:"Scheduling mode",selection:Binding(get:{ model.policy.mode },set:{ mode in
                model.update { $0.mode = mode }
            })).padding(.top,14)
            Text(about).font(.system(size:12)).foregroundColor(muted).frame(maxWidth:.infinity,alignment:.leading).padding(.top,7)
            HStack {
                Picker("Priority",selection:$model.cpuPage) {
                    Text("GPU").tag(false)
                    Text("CPU").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:155)
                    .help("Adjust CPU and GPU separately. Each group totals 100%.")
                Spacer()
                Text("\(model.policy.apps.map { $0.share(model.cpuPage) }.reduce(0,+))% total").font(.system(size:12,weight:.medium)).foregroundColor(mint)
            }.padding(.top,20)
            GeometryReader { geo in
                HStack(spacing:0) {
                    ForEach(Array(model.policy.apps.enumerated()),id:\.element.id) { i,app in
                        palette[i].frame(width:geo.size.width * CGFloat(app.share(model.cpuPage))/100)
                    }
                }.clipShape(Capsule())
            }.frame(height:7).padding(.top,7).padding(.bottom,5)
                .help("Colors match the apps below. Drag a slider to redistribute priority.")
            ScrollView {
                VStack(spacing:0) {
                    ForEach(Array(model.policy.apps.enumerated()),id:\.element.id) { i,item in
                        AppRow(model:model,app:item,color:palette[i])
                        Divider()
                    }
                }.padding(.trailing,4)
            }.frame(height:model.adding ? 175 : min(285,CGFloat(model.policy.apps.count)*91))
            if model.adding {
                VStack(spacing:8) {
                    HStack {
                        TextField("Workload name",text:$model.name).textFieldStyle(.roundedBorder)
                            .help("Enter a unique name for your script or adapter. You can copy its ID from the row menu after adding it.")
                        Button("Choose .app…") {
                            let picker = NSOpenPanel()
                            picker.allowedContentTypes = [.applicationBundle]
                            picker.directoryURL = URL(fileURLWithPath:"/Applications")
                            picker.allowsMultipleSelection = false
                            if picker.runModal() == .OK, let url = picker.url, let id = Bundle(url:url)?.bundleIdentifier {
                                model.name = url.deletingPathExtension().lastPathComponent
                                model.bundleID = id; model.source = .frontmost
                            }
                        }.help("Select a Mac app to request priority when it is frontmost or running. This does not install an adapter.")
                    }
                    HStack {
                        if model.bundleID != nil {
                            Picker("When",selection:$model.source) {
                                Text("Frontmost").tag(Source.frontmost)
                                Text("While open").tag(Source.running)
                            }.labelsHidden().frame(width:135)
                    .help("Frontmost requests priority while you use the app. While open keeps its request active in the background.")
                        } else { Text("SDK or command line").font(.caption).foregroundColor(muted) }
                        Spacer()
                        Button("Cancel") { model.adding = false; model.message = "" }
                        Button("Add") { if model.add(model.name,model.source,bundleID:model.bundleID) { model.adding = false } }
                            .disabled(model.name.trimmingCharacters(in:.whitespaces).isEmpty).buttonStyle(.borderedProminent)
                    .help("Add this workload and redistribute shares. You can adjust the split afterward.")
                    }
                }.padding(.top,10)
            } else {
                HStack {
                    Button { model.name = ""; model.bundleID = nil; model.source = .client; model.adding = true } label: {
                        Label("Add app",systemImage:"plus.circle").font(.system(size:13,weight:.medium))
                    }.buttonStyle(.plain).foregroundColor(mint).disabled(model.policy.apps.count >= 12)
                    .help("Choose a Mac app or name a script. You can add up to twelve workloads.")
                    Button {
                        model.message = ""
                        model.includedAppsOpen = true
                    } label: {
                        Label("Include Apps",systemImage:"macwindow").font(.system(size:13,weight:.medium))
                    }.buttonStyle(.plain).foregroundColor(mint)
                        .help("Choose desktop apps to watch when opened from the Dock or Finder.")
                    Spacer()
                    Button { model.showCatalog(true) } label: {
                        Label("Engines",systemImage:"square.grid.2x2").font(.system(size:13,weight:.medium))
                    }.buttonStyle(.plain).foregroundColor(mint)
                    .help("Start here for a local model server. Choose an engine and check its port before adding it.")
                    Spacer()
                    Button("Equalize") { model.update { $0.balance(cpu:model.cpuPage) } }.buttonStyle(.plain).foregroundColor(muted)
                    .help("Split priority evenly across all listed apps. This replaces your current percentages.")
                }.padding(.top,13)
            }
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundColor(.orange).padding(.top,6) }
            Text(model.cpuPage ? "Use ••• → Copy CPU launch command for a batch tool, or connect a CPU adapter." : "Targets guide connected apps. Observed apps only signal demand.")
                .font(.system(size:11)).foregroundColor(muted).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.top,13)
            }
        }.padding(19).frame(width:432).background(Color(red:0.085,green:0.098,blue:0.13))
            .foregroundColor(.white).preferredColorScheme(.dark)
    }
}
