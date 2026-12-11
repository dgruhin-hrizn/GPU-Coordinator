import SwiftUI

struct IncludedAppsPanel: View {
    @ObservedObject var model: Controller

    private var included: [Workload] { model.policy.apps.filter { $0.includedBundle != nil } }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Open included apps as usual. Busy adapters follow the CPU and GPU rules you set on the main page.")
                .font(.system(size:12)).foregroundColor(muted)
                .fixedSize(horizontal:false,vertical:true)

            if included.isEmpty {
                Text("Choose an app to start watching its launches.")
                    .font(.system(size:13)).foregroundColor(muted)
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
            } else {
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(included) { app in
                            row(app)
                            Divider()
                        }
                    }
                }.frame(height:min(250,CGFloat(included.count)*58))
            }

            if !model.message.isEmpty {
                Text(model.message).font(.caption).foregroundColor(.orange)
            }
            HStack {
                Spacer()
                Button("Choose Apps…") { model.chooseIncludedApp() }.buttonStyle(.borderedProminent)
                    .help("Select applications by bundle. You can choose several at once.")
            }
        }
    }

    private func row(_ app: Workload) -> some View {
        let open = app.includedBundle.flatMap { model.snap.includedApps?[$0] } == app.id
        let cpu = model.snap.cpuTargets[app.id] != nil
        let gpu = model.snap.clients.contains(app.id)
        let status = open ? (cpu || gpu ? "Open" : "Open · watch only") : "Closed"
        return HStack(spacing:8) {
            VStack(alignment:.leading,spacing:4) {
                Text(app.name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                Text(status).font(.system(size:11)).foregroundColor(muted)
            }
            Spacer()
            if open {
                connection("CPU",cpu)
                connection("GPU",gpu)
            }
            Button {
                model.update { policy in
                    if policy.apps.count > 1 {
                        policy.remove(app.id)
                    } else if let index = policy.apps.firstIndex(where:{ $0.id == app.id }) {
                        policy.apps[index].includeOnLaunch = nil
                        policy.apps[index].bundleID = nil
                        policy.apps[index].source = .client
                    }
                }
            } label: {
                Image(systemName:"minus.circle").foregroundColor(muted)
            }.buttonStyle(.plain).accessibilityLabel("Remove " + app.name)
                .help("Stop watching this app. If it is the last workload, keep its priority row available for an adapter.")
        }.padding(.vertical,9).help(app.includedBundle ?? app.name)
    }

    private func connection(_ resource: String, _ active: Bool) -> some View {
        Text(resource + (active ? " managed" : " waiting"))
            .font(.system(size:10,weight:.medium)).foregroundColor(active ? mint : muted)
            .help(active ? "A busy adapter is receiving this resource’s target." :
                "This resource needs a busy adapter to apply its priority or maximum.")
    }
}
