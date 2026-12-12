import SwiftUI

struct OverviewPanel: View {
    @ObservedObject var model: Controller

    var body: some View {
        let hw = model.snap.cooling?.hardware ?? HardwareSample()
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                load("CPU",model.cpuLoad ?? model.cpuHistory.last,model.cpuHistory)
                load("GPU",model.snap.load,model.history)
            }
            Divider()
            ForEach(model.policy.apps,id:\.id) { app in
                ForEach([false,true],id:\.self) { cpu in
                    if let target = (cpu ? model.snap.cpuTargets : model.snap.targets)[app.id] {
                        Button {
                            model.cpuPage = cpu
                            model.mainTab = .workloads
                        } label: {
                            VStack(alignment:.leading,spacing:2) {
                                Text("\(app.name) · \(cpu ? "CPU" : "GPU") \(target)% \(!cpu && !model.snap.clients.contains(app.id) ? "reservation" : "target")").fontWeight(.medium)
                                Text(model.snap.reason(app,policy:model.policy,cpu:cpu)).font(.caption).foregroundColor(muted)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }.buttonStyle(.plain)
                    }
                }
            }
            SessionPanel(model:model)
            Divider()
            HStack {
                Label("GPU temperature",systemImage:"thermometer.medium")
                Spacer()
                Text(degrees(hw.average)).monospacedDigit()
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Label("Fans",systemImage:"fanblades")
                    Text(hw.fans.isEmpty ? "RPM unavailable" : hw.fans.map(String.init).joined(separator:" / ") + " RPM")
                        .monospacedDigit().foregroundColor(muted)
                }
                Spacer()
                Button("Manage fans") { model.mainTab = .fans }
            }
        }.font(.system(size:13)).padding(14)
            .background(RoundedRectangle(cornerRadius:12).fill(.white.opacity(0.055)))
    }

    private func load(_ label:String,_ value:Int?,_ history:[Int]) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.caption).foregroundColor(muted)
            Text(value.map { "\($0)%" } ?? "—").font(.title2).monospacedDigit()
            Sparkline(values:history).frame(height:24)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
