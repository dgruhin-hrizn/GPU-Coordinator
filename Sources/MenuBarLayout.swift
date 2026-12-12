import AppKit

struct MenuBarLayout {
    static let font = NSFont.monospacedDigitSystemFont(ofSize:11,weight:.semibold)
    private static let number: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor.black]
    private static let caption: [NSAttributedString.Key:Any] = [
        .font:NSFont.systemFont(ofSize:8,weight:.bold),.foregroundColor:NSColor.black.withAlphaComponent(0.72)
    ]
    let frames: [NSRect]
    let size: NSSize
    var statusItemWidth: CGFloat { size.width + 8 }

    init(_ columns:[MenuReadout.Column]) {
        var x:CGFloat = 19
        frames = columns.map { column in
            let width = ceil((column.reserve as NSString).size(withAttributes:Self.number).width)
            defer { x += width + 6 }
            return NSRect(x:x,y:0,width:width,height:22)
        }
        size = NSSize(width:x-4,height:22)
    }

    func image(columns:[MenuReadout.Column],icon:NSImage) -> NSImage {
        let image = NSImage(size:size,flipped:false) { _ in
            icon.draw(in:NSRect(x:0,y:3,width:16,height:16))
            for (column,frame) in zip(columns,frames) {
                let text = column.text as NSString
                let w = text.size(withAttributes:Self.number).width
                text.draw(at:NSPoint(x:frame.maxX-w,y:-1),withAttributes:Self.number)
                let title = column.label as NSString
                title.draw(at:NSPoint(x:frame.maxX-title.size(withAttributes:Self.caption).width,y:11),withAttributes:Self.caption)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
