import SwiftUI
import AppKit

struct SettingsPanel: View {
    @ObservedObject var model: Controller
    func section(_ title:String) -> some View {
        Text(title).font(.system(size:11,weight:.semibold)).tracking(0.7).foregroundColor(muted)
    }
    func row(_ title:String,_ icon:String,_ hint:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:icon).frame(width:18).foregroundColor(mint)
                Text(title)
                Spacer()
                Image(systemName:"chevron.right").font(.caption2).foregroundColor(muted)
            }.frame(height:29).contentShape(Rectangle())
        }.buttonStyle(.plain).help(hint)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            section("MENU BAR")
            VStack(spacing:3) {
                ForEach(MenuReadout.allCases,id:\.self) { option in
                    let chosen = model.readout == option
                    Button { model.readout = option } label: {
                        HStack {
                            Image(systemName:chosen ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(chosen ? mint : muted)
                            Text(option.rawValue)
                            Spacer()
                        }.frame(height:28).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                        .help("Show this layout when the panel closes. Hover over the menu bar for the other readings.")
                }
                Divider().padding(.vertical,4)
                Toggle("Animate fan",isOn:$model.animateFan).toggleStyle(.switch).controlSize(.small)
                    .frame(maxWidth:.infinity,alignment:.leading).disabled(!model.readout.showsFans)
                    .help("Animate the fan beside the RPM reading. macOS Reduce Motion keeps the icon still.")
            }.padding(12).background(RoundedRectangle(cornerRadius:12).fill(.white.opacity(0.055)))
            Text("Changes are saved immediately. The menu bar refreshes when you close this panel.")
                .font(.system(size:12)).foregroundColor(muted).fixedSize(horizontal:false,vertical:true)
            section(model.cpuPage ? "CPU PRIORITY PRESETS" : "GPU PRIORITY PRESETS").padding(.top,4)
            HStack {
                Button("Equalize") { model.update { $0.balance(cpu:model.cpuPage) } }.help("Divide priority equally across all apps.")
                if model.policy.apps.contains(where:{ $0.id == "omlx" }) {
                    Button("Inference 75%") { model.update { $0.set("omlx",75,cpu:model.cpuPage) } }.help("Give oMLX 75% and share the rest among other apps.")
                }
                if model.policy.apps.contains(where:{ $0.id == "comfyui" }) {
                    Button("Rendering 75%") { model.update { $0.set("comfyui",75,cpu:model.cpuPage) } }.help("Give ComfyUI 75% and share the rest among other apps.")
                }
            }
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundColor(.orange) }
            Divider()
            VStack(spacing:2) {
                row("Choose ComfyUI progress log…","waveform.path.ecg","Read new iteration estimates and pacing messages from a local server log.") { model.chooseRenderLog() }
                if !model.renderLog.path.isEmpty {
                    Button("Disconnect " + URL(fileURLWithPath:model.renderLog.path).lastPathComponent) { model.setRenderLog("") }.font(.caption)
                }
                row("Open integration guide","book","Read the setup instructions bundled with the app.") {
                    if let file = Bundle.main.url(forResource:"Guide",withExtension:"txt") { NSWorkspace.shared.open(file) }
                }
                row("Privacy and permissions","hand.raised","See local files, network checks and removal instructions.") {
                    if let file = Bundle.main.url(forResource:"PRIVACY",withExtension:"md") {
                        NSWorkspace.shared.open([file],withApplicationAt:URL(fileURLWithPath:"/System/Applications/TextEdit.app"),configuration:NSWorkspace.OpenConfiguration())
                    }
                }
                row("Show settings folder","folder","Reveal policy.json and live coordinator status in Finder.") {
                    NSWorkspace.shared.open(model.store.root)
                }
            }
            Divider()
            HStack {
                Text("Hot Load " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""))
                    .foregroundColor(muted).font(.caption)
                Spacer()
                Button("Quit Hot Load") { NSApp.terminate(nil) }.keyboardShortcut("q")
                    .help("Stop fan control first and check that every fan says Automatic before quitting.")
            }
        }.font(.system(size:13))
    }
}
