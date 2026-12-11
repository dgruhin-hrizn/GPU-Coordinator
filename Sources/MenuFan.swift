import AppKit

// One visible turn per four seconds at 1,000 RPM. Scale down to avoid
// strobing and cap exceptionally high readings well below frame aliasing.
struct Rotor {
    static let blades = 5
    static let frames = 24
    private(set) var phase = 0.0
    private(set) var rate = 0.0
    private var last: Double?
    var frame: Int { Int(phase * Double(Self.frames)) % Self.frames }
    mutating func set(rpm: Int, now: Double) {
        advance(to: now)
        rate = min(1.0, max(0, Double(rpm) / 4000))
        last = rate == 0 ? nil : now
    }
    mutating func advance(to now: Double) {
        defer { last = now }
        guard let last, now > last, now-last < 0.5 else { return }
        phase = (phase + (now-last) * rate * Double(Self.blades)).truncatingRemainder(dividingBy: 1)
    }

    static func image(_ frame: Int) -> NSImage {
        let size = NSSize(width:18,height:18)
        let result = NSImage(size:size,flipped:false) { _ in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            var transform = AffineTransform()
            transform.translate(x:9,y:9)
            transform.rotate(byDegrees: -CGFloat(frame) * 360 / CGFloat(frames * blades))
            (transform as NSAffineTransform).concat()
            NSColor.black.setFill()
            // A swept blade with rounded ends and a clear gap around the hub.
            let blade = NSBezierPath()
            blade.move(to:.init(x:-0.8,y:2.1))
            blade.curve(to:.init(x:0.45,y:7.9),controlPoint1:.init(x:-2.9,y:4.1),controlPoint2:.init(x:-2.65,y:7.9))
            blade.curve(to:.init(x:3.75,y:6.45),controlPoint1:.init(x:2.2,y:7.9),controlPoint2:.init(x:3.9,y:7.35))
            blade.curve(to:.init(x:0.7,y:2.12),controlPoint1:.init(x:3.45,y:4.6),controlPoint2:.init(x:2.1,y:2.8))
            blade.close()
            var turn = AffineTransform()
            turn.rotate(byDegrees:360 / CGFloat(blades))
            for _ in 0..<blades {
                blade.fill()
                (turn as NSAffineTransform).concat()
            }
            NSBezierPath(ovalIn:NSRect(x:-1.45,y:-1.45,width:2.9,height:2.9)).fill()
            return true
        }
        result.isTemplate = true
        result.accessibilityDescription = "Hot Load"
        return result
    }
}

// AppKit templates follow the menu bar tint. Reuse a single blade period,
// independently of the sampling interval and the scheduler's heartbeat.
final class MenuFan {
    private let images = (0..<Rotor.frames).map(Rotor.image)
    private let chip = NSImage(systemSymbolName:"cpu",accessibilityDescription:"Hot Load") ?? NSImage(size:NSSize(width:18,height:18))
    private let onFrame: (NSImage) -> Void
    private var rotor = Rotor()
    private var timer: Timer?
    private var displayed: Int?
    private var rpm: Int?
    private var enabled = true
    private var paused = false
    private var observer: NSObjectProtocol?

    init(onFrame: @escaping (NSImage) -> Void) {
        self.onFrame = onFrame
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object:nil,queue:.main) { [weak self] _ in self?.refresh() }
        refresh()
    }
    deinit {
        timer?.invalidate()
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
    func pause() {
        paused = true
        timer?.invalidate()
        timer = nil
    }
    func update(rpm: Int?, enabled: Bool) {
        guard paused || self.rpm != rpm || self.enabled != enabled else { return }
        paused = false
        self.rpm = rpm
        self.enabled = enabled
        refresh()
    }
    private func refresh() {
        guard !paused else { return }
        let animate = enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        rotor.set(rpm:animate ? rpm ?? 0 : 0,now:ProcessInfo.processInfo.systemUptime)
        draw()
        if rotor.rate == 0 {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let tick = Timer(timeInterval:1.0/24,repeats:true) { [weak self] _ in self?.draw() }
            tick.tolerance = 0.004
            timer = tick
            RunLoop.main.add(tick,forMode:.common)
        }
    }
    private func draw() {
        rotor.advance(to:ProcessInfo.processInfo.systemUptime)
        let frame = rpm == nil ? -1 : rotor.frame
        guard displayed != frame else { return }
        displayed = frame
        onFrame(frame < 0 ? chip : images[frame])
    }
}
