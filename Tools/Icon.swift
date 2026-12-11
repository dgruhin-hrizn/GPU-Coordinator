import AppKit

// Pixel-aligned layers drawn from vectors at each macOS icon size.
let directory = URL(fileURLWithPath:CommandLine.arguments[1])
let teal = NSColor(srgbRed:0.29,green:0.94,blue:0.76,alpha:1)
let blue = NSColor(srgbRed:0.36,green:0.64,blue:1,alpha:1)
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let side = n*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
            bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        let ctx = NSGraphicsContext.current!.cgContext
        let factor = CGFloat(side)/1024
        ctx.scaleBy(x:factor,y:factor)
        let tile = NSBezierPath(roundedRect:NSRect(x:82,y:82,width:860,height:860),xRadius:194,yRadius:194)
        NSGradient(starting:NSColor(srgbRed:0.18,green:0.24,blue:0.34,alpha:1),
                   ending:NSColor(srgbRed:0.05,green:0.07,blue:0.13,alpha:1))!.draw(in:tile,angle:-90)
        NSColor.white.withAlphaComponent(0.2).setStroke()
        tile.lineWidth = 8
        tile.stroke()
        for index in 0..<2 {
            let path = NSBezierPath()
            let center = NSPoint(x:512,y:512)
            path.appendArc(withCenter:center,radius:266,startAngle:index == 0 ? 15 : 195,
                           endAngle:index == 0 ? 165 : 345)
            path.lineWidth = 92
            path.lineCapStyle = .round
            (index == 0 ? teal : blue).setStroke()
            path.stroke()
        }
        for (i,height) in [110,238,164].enumerated() {
            let bar = NSRect(x:CGFloat(384+i*94),y:512-CGFloat(height)/2,width:68,height:CGFloat(height))
            NSColor.white.setFill()
            NSBezierPath(roundedRect:bar,xRadius:34,yRadius:34).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(file))
    }
}
