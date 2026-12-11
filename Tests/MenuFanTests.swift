import AppKit

@main struct MenuFanTests {
    static func main() {
        var blade = Rotor()
        blade.set(rpm:1000,now:0)
        blade.advance(to:0.2)
        precondition(blade.frame == 6)
        blade.set(rpm:2000,now:0.2)
        blade.advance(to:0.4)
        precondition(blade.frame == 18)
        blade.set(rpm:0,now:0.4)
        blade.advance(to:0.6)
        precondition(blade.frame == 18)
        blade.set(rpm:20_000,now:0.6)
        precondition(blade.rate == 1)
        blade.advance(to:500) // no catch-up after sleep
        precondition(blade.frame == 18)
        blade.advance(to:500.125)
        precondition(blade.frame == 9)
        let frames = (0..<Rotor.frames).map(Rotor.image)
        precondition(frames.allSatisfy { $0.isTemplate && $0.size == NSSize(width:18,height:18) })
        print("PASS rotor speed, continuous phase, speed limit, sleep, zero RPM and template dimensions")
    }
}
