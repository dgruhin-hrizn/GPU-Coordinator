import SwiftUI

func degrees(_ v:Double?) -> String { v.map { String(format:"%.1f°C",$0) } ?? "—" }

extension Controller {
    var thermal: ThermalPolicy { policy.thermal ?? ThermalPolicy() }
    var fanSettings: BoostSettings { policy.boost ?? BoostSettings() }
    func thermalField<T>(_ key:WritableKeyPath<ThermalPolicy,T>) -> Binding<T> {
        Binding(get:{ self.thermal[keyPath:key] },set:{ value in
            var v = self.thermal
            v[keyPath:key] = value
            self.update { $0.thermal = v }
        })
    }
    func fanField<T>(_ key:WritableKeyPath<BoostSettings,T>) -> Binding<T> {
        Binding(get:{ self.fanSettings[keyPath:key] },set:{ value in
            var v = self.fanSettings
            v[keyPath:key] = value
            self.update { $0.boost = v }
        })
    }
}

struct ThermalBar: View {
    @ObservedObject var model:Controller
    @ObservedObject var boost:BoostSession
    var body:some View {
        let s = model.snap.cooling ?? CoolingStatus()
        Button {
            model.thermalOpen = true
            model.fanTab = boost.running
        } label: {
            HStack(spacing:6) {
                Image(systemName:"thermometer.medium")
                Text("Thermals").fontWeight(.medium)
                if let avg = s.hardware.average { Text("·  " + degrees(avg) + " avg").monospacedDigit() }
                Spacer()
                if boost.running { Image(systemName:"fanblades.fill").foregroundColor(mint) }
                Text(s.scale < 100 ? "Pacing × \(s.scale)%" : s.pressure.rawValue)
                    .foregroundColor(s.scale < 100 || [.serious,.critical].contains(s.pressure) ? .orange : mint)
                Image(systemName:"chevron.right").font(.caption2)
            }.foregroundColor(muted).font(.system(size:12)).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.top,12)
    }
}

struct CurvePlot: View {
    let low:Int, high:Int, start:Int, end:Int
    let value:Double?
    var body:some View {
        VStack(spacing:6) {
            Canvas { context,size in
                let x:(Double)->CGFloat = { t in 4 + min(1,max(0,(t-35)/65))*(size.width-8) }
                let y:(Double)->CGFloat = { pct in 5 + (1-pct/100)*(size.height-10) }
                for level in [0.0,50,100] {
                    var guide = Path()
                    guide.move(to:.init(x:0,y:y(level)))
                    guide.addLine(to:.init(x:size.width,y:y(level)))
                    context.stroke(guide,with:.color(.white.opacity(0.17)),style:.init(lineWidth:1,dash:[2,4]))
                }
                var curve = Path()
                let a = CGPoint(x:x(Double(start)),y:y(Double(low)))
                let b = CGPoint(x:x(Double(end)),y:y(Double(high)))
                curve.move(to:.init(x:x(35),y:low==100 ? a.y : y(0)))
                if low != 100 { curve.addLine(to:.init(x:a.x,y:y(0))) }
                curve.addLine(to:a); curve.addLine(to:b); curve.addLine(to:.init(x:x(100),y:b.y))
                context.stroke(curve,with:.color(mint),lineWidth:2)
                for p in [a,b] {
                    context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.white))
                }
                if let t = value {
                    var marker = Path()
                    marker.move(to:.init(x:x(t),y:0)); marker.addLine(to:.init(x:x(t),y:size.height))
                    context.stroke(marker,with:.color(.orange),lineWidth:2)
                }
            }.frame(height:48)
            HStack {
                Text("\(start)°C  ·  \(low)%")
                Spacer()
                Text("\(end)°C  ·  \(high)%")
            }.font(.caption).monospacedDigit().foregroundColor(muted)
        }
    }
}

struct ThermalPanel: View {
    @ObservedObject var model:Controller
    @ObservedObject var boost:BoostSession
    var status:CoolingStatus { model.snap.cooling ?? CoolingStatus() }
    var hw:HardwareSample { status.hardware }
    var policy:ThermalPolicy { model.thermal }
    var fan:BoostSettings { model.fanSettings }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Thermals").font(.system(size:19,weight:.semibold))
                Spacer()
                Button("Done") { model.thermalOpen = false }.keyboardShortcut(.defaultAction)
            }
            VStack(spacing:11) {
                HStack {
                    metric("GPU AVERAGE",degrees(hw.average))
                    Spacer()
                    metric("HOTTEST GPU",degrees(hw.hottest))
                    Spacer()
                    metric("PRESSURE",status.pressure.rawValue)
                }
                Divider()
                if hw.fans.isEmpty {
                    Text(hw.fanCount == 0 ? "No fans reported" : "Fan speed unavailable")
                        .font(.caption).foregroundColor(muted)
                } else {
                    ForEach(hw.fans.indices,id:\.self) { index in
                        HStack(spacing:6) {
                            Image(systemName:"fanblades").foregroundColor(mint)
                            Text("Fan \(index+1)").foregroundColor(muted)
                            Text("\(hw.fans[index]) RPM").monospacedDigit().fontWeight(.semibold)
                            Spacer()
                            if let target = hw.target(index) {
                                Text("Target \(target)").monospacedDigit().foregroundColor(muted)
                            }
                            if let mode = hw.owner(index) {
                                Text(mode).foregroundColor(mode == "Automatic" ? mint : .orange)
                            }
                        }.font(.system(size:12))
                    }
                }
            }.padding(13).background(RoundedRectangle(cornerRadius:12).fill(.white.opacity(0.06)))
            #if ENABLE_FAN_BOOST
            Picker("Controls",selection:$model.fanTab) {
                Text("Workload pacing").tag(false)
                Text("Fan boost").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            #else
            Text("Workload pacing").font(.headline)
            #endif
            HStack {
                Text("Temperature").font(.system(size:12,weight:.medium))
                Spacer()
                Picker("Temperature source",selection:model.thermalField(\.source)) {
                    ForEach(TemperatureSource.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                }.labelsHidden().fixedSize()
            }
            #if ENABLE_FAN_BOOST
            if model.fanTab { fans } else { pacing }
            #else
            pacing
            caption("This edition reads fan speed and leaves the controls unchanged.")
            #endif
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundColor(.orange) }
            caption(hw.channels > 0 ?
                "Average uses \(hw.channels) GPU readings. The orange line marks the current temperature." :
                "GPU temperature unavailable. Active pacing profiles still respond to macOS thermal pressure.")
        }
    }
    func metric(_ title:String,_ value:String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.system(size:10,weight:.semibold)).foregroundColor(muted)
            Text(value).font(.system(size:18,weight:.semibold,design:.rounded)).monospacedDigit()
        }
    }
    func caption(_ text:String) -> some View {
        Text(text).font(.system(size:12)).foregroundColor(muted).fixedSize(horizontal:false,vertical:true)
    }
    func field(_ title:String,_ value:Binding<Int>,_ range:ClosedRange<Int>,_ suffix:String) -> some View {
        HStack {
            Text(title).font(.system(size:12))
            Spacer()
            Text(String(value.wrappedValue)+suffix).monospacedDigit()
            Stepper(title,value:value,in:range).controlSize(.small).labelsHidden()
        }
    }
    @ViewBuilder var pacing: some View {
        Picker("Pacing profile",selection:model.thermalField(\.profile)) {
            ForEach(CoolingProfile.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
        }.pickerStyle(.segmented).labelsHidden()
        HStack {
            Text(status.reason).fontWeight(.medium)
            Spacer()
            Text("\(status.scale)% of target").foregroundColor(mint).monospacedDigit()
        }.font(.system(size:13))
        if let c = policy.curve {
            CurvePlot(low:100,high:c.floor,start:c.start,end:c.end,value:hw.temperature(policy.source))
            if policy.profile == .custom {
                field("Start reducing",model.thermalField(\.start),40...min(90,policy.end-5),"°C")
                field("Reach minimum",model.thermalField(\.end),(policy.start+5)...100,"°C")
                field("Minimum share of target",model.thermalField(\.floor),10...95,"%")
            }
        }
        if policy.profile == .monitor {
            caption("Monitor shows temperatures without reducing work. Auto follows macOS thermal pressure. Quiet and Sustained also respond to GPU temperature.")
        } else {
            field("Wait before recovery",model.thermalField(\.recovery),3...60," s")
            Toggle("Include protected apps",isOn:model.thermalField(\.includeProtected)).font(.system(size:12))
            caption("Serious or critical pressure can lower targets further. Recovery adds 5 points every 2 seconds. Off disables workload pacing.")
        }
        if boost.running { Text(boost.status).foregroundColor(mint).font(.caption) }
    }
    #if ENABLE_FAN_BOOST
    @ViewBuilder var fans: some View {
        Picker("Fan profile",selection:model.fanField(\.preset)) {
            ForEach(FanPreset.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
        }.pickerStyle(.segmented).labelsHidden()
        let c = fan.points
        CurvePlot(low:40,high:c.2,start:c.0,end:c.1,value:hw.temperature(policy.source))
        if fan.preset == .custom {
            field("Begin boost",model.fanField(\.start),45...min(85,fan.full-5),"°C")
            field("Reach peak",model.fanField(\.full),(fan.start+5)...95,"°C")
            field("Peak boost",model.fanField(\.peak),60...100,"% of range")
        }
        Toggle("Start 5°C earlier after 5 s at ≥80% GPU load",isOn:model.fanField(\.anticipate))
            .font(.system(size:12))
        Text(boost.status).foregroundColor(boost.running ? mint : .orange)
            .font(.system(size:12,weight:.medium)).fixedSize(horizontal:false,vertical:true)
        HStack {
            if boost.running {
                Button("Stop boost") { boost.stop() }.buttonStyle(.borderedProminent)
            } else {
                Button("Start 30-minute boost…") { boost.start() }
                    .disabled(hw.channels == 0 || hw.fans.isEmpty || !hw.canBoost ||
                              ![Pressure.nominal,.fair].contains(status.pressure))
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
            Text("Experimental").font(.caption).foregroundColor(muted)
        }
        caption(hw.canBoost || boost.running ?
            "Admin approval required. Percentages use each fan’s RPM range. Stopping requests automatic mode. Fan boost runs independently of pacing." :
            "Boost requires automatic fan mode, supported controls and valid readings. Thermal pacing is available without fans.")
    }
    #endif
}
