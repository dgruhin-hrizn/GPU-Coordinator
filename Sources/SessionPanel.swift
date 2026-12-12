import SwiftUI
import Charts
import AppKit

struct SessionPoint: Identifiable {
    let id = UUID()
    let time: Date
    let app: String
    let value: Double
    let metric: String
}

struct SharingChange: Identifiable {
    let id = UUID()
    let time: Date
    let shared: Bool
}

extension Controller {
    func recordSession(_ state: Snapshot, at now:Date) {
        let cutoff = now.addingTimeInterval(-900)
        measurements.removeAll { $0.time < cutoff }
        transitions.removeAll { $0.time < cutoff }
        let shared = state.mode != .off && state.targets.count > 1
        if shared != wasSharing {
            if shared || wasSharing != nil { transitions.append(.init(time:now,shared:shared)) }
            wasSharing = shared
        }
        renderLog.poll(now:now)
        if !state.clients.contains("comfyui") || renderLog.acknowledgement == nil { acknowledged = nil; lastAck = renderLog.acknowledgement?.0 }
        else if let change = renderLog.acknowledgement, change.0 > (lastAck ?? .distantPast) {
            acknowledged = change.1; lastAck = change.0
        }
        func append(_ id:String, _ value:Double, _ metric:String) {
            measurements.append(.init(time:now,app:id,value:value,metric:metric))
        }
        for (id,rate) in state.rates { append(id,rate,"tok/s") }
        for (id,seconds) in state.stepSeconds ?? [:] {
            if let stamp = state.stepTimestamps?[id], stamp != lastStepStamps[id] {
                append(id,seconds,"s/step")
                lastStepStamps[id] = stamp
            }
        }
        if policy.apps.contains(where:{ $0.id == "comfyui" }), state.stepSeconds?["comfyui"] == nil,
           let (time,seconds) = renderLog.step, time > (lastLogStep ?? .distantPast) {
            if let exact = renderLog.completedStep, exact.0 == time {
                append("comfyui",exact.1,"s/step")
            } else {
                append("comfyui",seconds,"s/it")
            }
            lastLogStep = time
        }
    }

    func connection(_ app:Workload,cpu:Bool) -> String {
        let target = (cpu ? snap.cpuTargets : snap.targets)[app.id]
        let connected = cpu ? target != nil : snap.clients.contains(app.id)
        if connected {
            if let ms = (cpu ? snap.cpuPauseMS : snap.gpuPauseMS)?[app.id] {
                return String(format:"Pause measured · %.1f ms",ms)
            }
            if !cpu && app.id == "comfyui", let acknowledged, acknowledged == target, acknowledged < 100 {
                return "Adapter acknowledged \(acknowledged)%"
            }
            return target == 100 ? "Connected · unrestricted" : "Connected · awaiting pause report"
        }
        if !cpu && target != nil { return "Activity detected · observe only" }
        if snap.includedApps?.values.contains(app.id) == true || snap.detected.contains(app.id) || snap.status[app.id] == "Adapter ready" { return "Detected · waiting for work" }
        return cpu ? "Waiting for CPU adapter" : snap.status[app.id] ?? "Waiting for adapter"
    }

    func chooseRenderLog() {
        let panel = NSOpenPanel()
        panel.message = "Choose the ComfyUI server log. Hot Load reads new progress and pacing messages locally."
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        setRenderLog(path)
    }
    func setRenderLog(_ path:String) {
        renderLog = RenderLog(); renderLog.path = path
        UserDefaults.standard.set(path,forKey:"renderLog")
        lastAck = nil; lastLogStep = nil; acknowledged = nil
        renderLog.poll(now:Date()); objectWillChange.send()
    }
}

struct SessionPanel: View {
    @ObservedObject var model:Controller
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Session performance").font(.headline)
                Spacer()
                Text("Last 15 min").font(.caption).foregroundColor(muted)
            }
            ForEach(["tok/s","s/step","s/it"],id:\.self) { metric in
                let points = model.measurements.filter { $0.metric == metric }
                if !points.isEmpty {
                    Text(metric == "tok/s" ? "Generation · tokens/sec" : metric == "s/step" ? "Render · seconds/step" : "Progress estimate · seconds/iteration").font(.subheadline)
                    let end = model.lastPoint
                    Chart {
                        ForEach(points) { p in
                            PointMark(x:.value("Time",p.time),y:.value(metric,p.value))
                                .foregroundStyle(palette[model.policy.apps.firstIndex(where:{ $0.id == p.app }) ?? 0])
                                .symbolSize(8)
                        }
                        ForEach(model.transitions) { change in
                            RuleMark(x:.value("Sharing change",change.time))
                                .lineStyle(StrokeStyle(lineWidth:1,dash:[2,3]))
                                .foregroundStyle(change.shared ? Color.mint : Color.secondary)
                        }
                    }.chartXScale(domain:end.addingTimeInterval(-900)...end)
                        .chartXAxis {
                            AxisMarks(values:.stride(by:.minute,count:5)) { _ in
                                AxisGridLine(); AxisValueLabel(format:.dateTime.hour().minute())
                            }
                        }.chartLegend(.hidden).frame(height:58)
                    let latest = Dictionary(grouping:points,by:\.app).compactMapValues(\.last)
                    ForEach(latest.keys.sorted(),id:\.self) { id in
                        if let p = latest[id] {
                            Text("\(model.policy.apps.first { $0.id == id }?.name ?? id) · \(p.value.formatted(.number.precision(.fractionLength(1)))) \(metric) · \(p.time.formatted(date:.omitted,time:.standard))")
                                .font(.caption).monospacedDigit().foregroundColor(palette[model.policy.apps.firstIndex(where:{ $0.id == id }) ?? 0])
                        }
                    }
                }
            }
            if model.measurements.isEmpty {
                Text("Waiting for token rate or a completed render iteration.").font(.caption).foregroundColor(muted)
            }
            if let change = model.transitions.last {
                Text("GPU sharing \(change.shared ? "started" : "ended") at \(change.time.formatted(date:.omitted,time:.standard)) · dashed markers on charts")
                    .font(.caption).foregroundColor(muted)
            }
            if let (time,pause) = model.renderLog.lastPause {
                Text("Last completed ComfyUI prompt · \(pause.formatted()) s paused · \(time.formatted(date:.omitted,time:.standard))").font(.caption)
            }
        }
    }
}
