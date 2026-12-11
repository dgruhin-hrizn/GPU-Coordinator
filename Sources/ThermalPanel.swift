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
            HStack(spacing:7) {
                Image(systemName:"thermometer.medium").foregroundColor(mint)
                Text("Thermals").fontWeight(.semibold)
                Text(degrees(s.hardware.average)).foregroundColor(muted)
                    .frame(width:59,alignment:.trailing)
                if let rpm = s.hardware.fans.max() {
                    Image(systemName:"fanblades.fill").foregroundColor(boost.running ? mint : muted)
                    Text(String(rpm) + " RPM").foregroundColor(muted)
                        .frame(width:75,alignment:.leading).help("Measured speed of the fastest fan. Click to see all fans and their targets.")
                }
                Spacer(minLength:1)
                Text(s.scale < 100 ? "Pacing × \(s.scale)%" : s.pressure.rawValue)
                    .foregroundColor(s.scale < 100 || [.serious,.critical].contains(s.pressure) ? .orange : mint)
                Image(systemName:"chevron.right").font(.caption2).foregroundColor(muted)
            }.font(.system(size:12)).monospacedDigit().lineLimit(1)
                .frame(height:22).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.top,10)
            .help("Open Thermals to inspect each fan, choose a cooling profile and see the hottest GPU reading.")
    }
}

struct CurvePlot: View {
    let low:Int, high:Int, start:Int, end:Int
    let value:Double?
    var body:some View {
        VStack(spacing:6) {
            Canvas { context,size in
                let x:(Double)->CGFloat = { t in 5 + min(1,max(0,(t-35)/65))*(size.width-10) }
                let y:(Double)->CGFloat = { pct in 6 + (1-pct/100)*(size.height-12) }
                for level in [0.0,50,100] {
                    var guide = Path()
                    guide.move(to:.init(x:0,y:y(level)))
                    guide.addLine(to:.init(x:size.width,y:y(level)))
                    context.stroke(guide,with:.color(.white.opacity(0.16)),style:.init(lineWidth:1,dash:[2,4]))
                }
                var curve = Path()
                let a = CGPoint(x:x(Double(start)),y:y(Double(low)))
                let b = CGPoint(x:x(Double(end)),y:y(Double(high)))
                curve.move(to:.init(x:x(35),y:low==100 ? a.y : y(0)))
                if low != 100 { curve.addLine(to:.init(x:a.x,y:y(0))) }
                curve.addLine(to:a); curve.addLine(to:b); curve.addLine(to:.init(x:x(100),y:b.y))
                var area = curve
                area.addLine(to:.init(x:x(100),y:y(0)))
                area.addLine(to:.init(x:x(35),y:y(0)))
                area.closeSubpath()
                context.fill(area,with:.linearGradient(Gradient(colors:[mint.opacity(0.2),mint.opacity(0.01)]),
                    startPoint:.zero,endPoint:.init(x:0,y:size.height)))
                context.stroke(curve,with:.color(mint),style:.init(lineWidth:2,lineCap:.round,lineJoin:.round))
                for p in [a,b] {
                    context.fill(Path(ellipseIn:CGRect(x:p.x-2.75,y:p.y-2.75,width:5.5,height:5.5)),with:.color(.white))
                }
                if let t = value {
                    var marker = Path()
                    marker.move(to:.init(x:x(t),y:0)); marker.addLine(to:.init(x:x(t),y:size.height))
                    context.stroke(marker,with:.color(.orange),style:.init(lineWidth:1.5,dash:[3,2]))
                    let fraction = min(1,max(0,(t-Double(start))/Double(end-start)))
                    let at = t < Double(start) && low != 100 ? 0 : Double(low) + fraction * Double(high-low)
                    let dot = Path(ellipseIn:CGRect(x:x(t)-4,y:y(at)-4,width:8,height:8))
                    context.fill(dot,with:.color(.orange))
                    context.stroke(dot,with:.color(.black.opacity(0.6)),lineWidth:1)
                }
            }.frame(height:58)
            HStack {
                Text("Start  \(start)°C · \(low)%")
                Spacer()
                Text("\(end)°C · \(high)%  " + (low == 100 ? "Floor" : "Peak"))
            }.font(.system(size:11)).monospacedDigit().foregroundColor(muted)
        }.help(low == 100 ? "Orange marks the current GPU temperature. The line shows how much of each worker’s target remains as the Mac heats up." :
            "Orange marks the current GPU temperature. The mint line shows a percentage of the fan’s speed range. The early-start option can move the start point by 5°C.")
    }
}

private struct ThermalReadings: View {
    let hw: HardwareSample
    let pressure: Pressure
    var warning: Bool { pressure == .serious || pressure == .critical }
    var body: some View {
        VStack(spacing:11) {
            HStack(spacing:0) {
                metric("GPU AVERAGE",degrees(hw.average))
                    .help("Mean of \(hw.channels) valid GPU temperature readings")
                metric("HOTTEST GPU",degrees(hw.hottest))
                    .help("The highest valid GPU sensor reading. Choose Hottest GPU on the curve to react to the warmest area.")
                metric("PRESSURE",pressure.rawValue,pressure == .unknown ? muted : warning ? .orange : mint)
                    .help("macOS reports heat stress across the Mac. Serious or critical pressure ends an active boost and can reduce workload targets.")
            }
            Divider()
            if hw.fanCount == 0 {
                Label("No fans reported on this Mac",systemImage:"info.circle")
                    .foregroundColor(muted).font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading)
            } else {
                VStack(spacing:6) {
                    HStack(spacing:0) {
                        Text("FAN").frame(width:60,alignment:.leading)
                        Text("LIVE RPM").frame(width:88,alignment:.trailing)
                        Text("TARGET").frame(width:93,alignment:.trailing)
                        Text("CONTROL").frame(maxWidth:.infinity,alignment:.trailing)
                    }.font(.system(size:10,weight:.semibold)).tracking(0.5).foregroundColor(muted)
                    let count = hw.fanCount ?? 2
                    if count > 2 {
                        ScrollView { VStack(spacing:5) { fanRows(count) } }.frame(height:47)
                    } else { fanRows(count) }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius:13).fill(.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius:13).stroke(.white.opacity(0.07)))
    }
    func metric(_ title:String,_ value:String,_ color:Color = .primary) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.system(size:10,weight:.semibold)).tracking(0.5).foregroundColor(muted)
            Text(value).font(.system(size:20,weight:.semibold,design:.rounded))
                .monospacedDigit().foregroundColor(color).lineLimit(1).minimumScaleFactor(0.84)
        }.frame(width:122,height:44,alignment:.leading)
    }
    func fanRows(_ count:Int) -> some View {
        ForEach(0..<count,id:\.self) { i in
            let actual = hw.fans.indices.contains(i) ? String(hw.fans[i]) : "—"
            let mode = hw.owner(i)
            HStack(spacing:0) {
                HStack(spacing:6) {
                    Image(systemName:"fanblades.fill").foregroundColor(muted)
                    Text("\(i+1)").fontWeight(.medium)
                }.frame(width:60,alignment:.leading)
                Text(actual).fontWeight(.semibold).frame(width:88,alignment:.trailing)
                Text(hw.target(i).map(String.init) ?? "—").foregroundColor(muted)
                    .frame(width:93,alignment:.trailing)
                HStack(spacing:5) {
                    Circle().fill(mode == nil ? muted : mode == "Automatic" ? mint : Color.orange)
                        .frame(width:5,height:5)
                    Text(mode ?? "Unknown").font(.system(size:12,weight:.medium))
                }.frame(maxWidth:.infinity,alignment:.trailing)
            }.lineLimit(1).font(.system(size:13)).monospacedDigit().frame(height:20)
                .help("Live RPM is measured speed. Target is the requested speed. Automatic means macOS is in control. After stopping boost, check that all fans return to Automatic.")
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("Fan \(i+1), \(actual) RPM, target \(hw.target(i).map(String.init) ?? "unavailable"), \(mode ?? "unknown control")")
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
        VStack(alignment:.leading,spacing:13) {
            ThermalReadings(hw:hw,pressure:status.pressure)
            #if ENABLE_FAN_BOOST
            HStack(spacing:0) {
                tab("Workload pacing","speedometer",false)
                tab("Fan boost","fanblades",true)
            }
            if model.fanTab { fans } else { pacing }
            #else
            Text("Workload pacing").font(.headline)
            pacing
            #endif
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundColor(.orange) }
        }.frame(width:394,alignment:.leading)
    }
    func tab(_ title:String,_ symbol:String,_ fan:Bool) -> some View {
        let selected = model.fanTab == fan
        return Button { model.fanTab = fan } label: {
            VStack(spacing:9) {
                Label(title,systemImage:symbol)
                    .font(.system(size:13,weight:.semibold))
                    .foregroundColor(selected ? mint : muted)
                Rectangle().fill(selected ? mint : Color.white.opacity(0.12)).frame(height:2)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .help(fan ? "Choose a fan curve and start a temporary session with administrator approval. Viewing this tab makes no fan changes." :
                "Choose how temperature or macOS pressure affects cooperating workers. This tab does not start or stop fan control.")
    }
    func caption(_ text:String) -> some View {
        Text(text).font(.system(size:12)).foregroundColor(muted)
            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
    }
    func field(_ title:String,_ value:Binding<Int>,_ range:ClosedRange<Int>,_ suffix:String,_ instruction:String) -> some View {
        HStack(spacing:8) {
            Text(title).font(.system(size:12))
            Spacer()
            Text(String(value.wrappedValue)+suffix).monospacedDigit()
                .font(.system(size:12,weight:.semibold)).frame(width:80,alignment:.trailing)
            Stepper(title,value:value,in:range).controlSize(.small).labelsHidden()
        }.frame(height:21).help(instruction)
    }
    func plot(_ label:String,_ low:Int,_ high:Int,_ start:Int,_ end:Int) -> some View {
        VStack(spacing:7) {
            HStack {
                Text(label).font(.system(size:12,weight:.semibold))
                Spacer()
                Circle().fill(.orange).frame(width:6,height:6)
                Picker("Temperature source",selection:model.thermalField(\.source)) {
                    ForEach(TemperatureSource.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                }.labelsHidden().controlSize(.small).frame(width:121)
                    .help("Choose the GPU average for a steadier signal or the hottest reading for earlier intervention. Both curves use this setting.")
            }
            CurvePlot(low:low,high:high,start:start,end:end,value:hw.temperature(policy.source))
        }.padding(.horizontal,13).padding(.vertical,10)
            .background(RoundedRectangle(cornerRadius:11).fill(.white.opacity(0.045)))
    }
    @ViewBuilder var pacing: some View {
        ProfilePicker(label:"Workload pacing",selection:model.thermalField(\.profile))
        HStack {
            Text(status.reason).fontWeight(.medium)
            Spacer()
            Text("\(status.scale)% of target").foregroundColor(mint).monospacedDigit()
                .frame(width:119,alignment:.trailing)
        }.font(.system(size:13)).lineLimit(1).frame(height:18)
            .help("The percentage is applied to each eligible worker’s target after priorities are allocated.")
        if let c = policy.curve {
            plot("Workload target",100,c.floor,c.start,c.end)
        }
        if policy.profile == .monitor {
            caption("Monitoring leaves workload targets unchanged. Choose Auto to ease GPU work when macOS reports serious or critical thermal pressure.")
        } else {
            VStack(spacing:7) {
                if policy.profile == .custom {
                    field("Start reducing",model.thermalField(\.start),40...min(90,policy.end-5),"°C","Choose when to begin reducing the GPU time requested by cooperating workers.")
                    field("Reach minimum",model.thermalField(\.end),(policy.start+5)...100,"°C","At this temperature the curve reaches the minimum share set below.")
                    field("Minimum share of target",model.thermalField(\.floor),10...95,"%","This scales each workload’s target. For example, 50% of a 60% target leaves 30%. Thermal pressure can lower it further.")
                }
                field("Wait before recovery",model.thermalField(\.recovery),3...60," s","Choose how long to wait after cooling before restoring workload targets.")
                Toggle("Include protected apps",isOn:model.thermalField(\.includeProtected))
                    .font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading)
                    .help("Allow thermal pacing to reduce even apps marked Keep at full speed. Leave unchecked to keep them exempt.")
            }
            caption("macOS thermal pressure can reduce targets further. Recovery adds 5 points every 2 seconds. Off disables pacing.")
        }
        #if ENABLE_FAN_BOOST
        if boost.running { boostControls }
        #else
        caption("Fan monitoring is read-only in the standard edition.")
        #endif
    }
    #if ENABLE_FAN_BOOST
    var blocked: String? {
        if hw.fanCount == 0 { return "No controllable fans detected." }
        if hw.channels == 0 || hw.fans.isEmpty { return "Waiting for valid temperature and fan readings." }
        if ![Pressure.nominal,.fair].contains(status.pressure) { return "Unavailable at the current thermal pressure." }
        if !hw.canBoost { return "Both automatic mode and supported controls are required." }
        return nil
    }
    func action(_ text:String,_ color:Color) -> some View {
        Text(text).font(.system(size:12,weight:.semibold)).foregroundColor(Color(white:0.07))
            .frame(width:110,height:31).background(RoundedRectangle(cornerRadius:8).fill(color))
            .contentShape(Rectangle())
    }
    var boostControls: some View {
        let normalStop = boost.status == "Fan boost off" || boost.status == "Off · returned to macOS"
        let message = normalStop ? blocked ?? boost.status : boost.status
        let neutral = message == "Fan boost off" || message == "Off · returned to macOS"
        return HStack(spacing:10) {
            VStack(alignment:.leading,spacing:4) {
                Text(message).foregroundColor(boost.running ? mint : neutral ? .primary : .orange)
                    .font(.system(size:12,weight:.semibold)).monospacedDigit()
                    .lineLimit(2).minimumScaleFactor(0.92).help(message)
                if !boost.running && neutral {
                    Text("30 min · Admin approval required").font(.system(size:11)).foregroundColor(muted)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if boost.running {
                Button { boost.stop() } label: { action("Stop boost",.orange) }
                    .buttonStyle(.plain)
                    .help("Request automatic control now. Check the Control column for every fan before quitting.")
            } else {
                Button { boost.start() } label: { action("Start boost…",mint) }
                    .buttonStyle(.plain).disabled(blocked != nil).opacity(blocked == nil ? 1 : 0.5)
                    .help(blocked ?? "Close other fan controllers first. Confirm and authorize up to 30 minutes. Boost waits until the curve asks for a higher speed.")
            }
        }.frame(height:42).padding(.vertical,7).padding(.horizontal,12)
            .background(RoundedRectangle(cornerRadius:11).fill(.white.opacity(0.065)))
    }
    @ViewBuilder var fans: some View {
        ProfilePicker(label:"Fan profile",selection:model.fanField(\.preset))
        let c = fan.points
        plot("Fan speed · % of range",40,c.2,c.0,c.1)
        if fan.preset == .custom {
            VStack(spacing:7) {
                field("Begin boost",model.fanField(\.start),45...min(85,fan.full-5),"°C","Choose the temperature where an authorized session can start raising fan targets.")
                field("Reach peak",model.fanField(\.full),(fan.start+5)...95,"°C","The requested speed rises up to this temperature. It must be at least 5°C above the start.")
                field("Peak boost",model.fanField(\.peak),60...100,"%","Choose how far between each fan’s minimum and maximum RPM the curve can go. Boost never requests a slowdown.")
            }
        }
        Toggle("Start 5°C earlier after 5 s at ≥80% GPU load",isOn:model.fanField(\.anticipate))
            .font(.system(size:12))
            .help("After five seconds at or above 80% GPU load, lower the start temperature by 5°C. The peak stays the same.")
        boostControls
        caption("Experimental. Boost runs independently of pacing. Stop boost to return control to macOS, then check for Automatic above.")
    }
    #endif
}
