import AppKit

struct MenuBarLayout {
    static let font = NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)
    private static let attributes: [NSAttributedString.Key:Any] = [
        .font: font, .foregroundColor: NSColor.black
    ]

    let frames: [NSRect]
    let size: NSSize
    var statusItemWidth: CGFloat { size.width + 16 }

    init(_ columns: [MenuReadout.Column]) {
        let height: CGFloat = 22
        var x: CGFloat = 24
        frames = columns.map { column in
            let width = ceil((column.reserve as NSString).size(withAttributes:Self.attributes).width)
            defer { x += width }
            return NSRect(x:x,y:0,width:width,height:height)
        }
        size = NSSize(width:x,height:height)
    }

    func image(columns: [MenuReadout.Column], icon: NSImage) -> NSImage {
        let image = NSImage(size:size,flipped:false) { _ in
            icon.draw(in:NSRect(x:0,y:2,width:18,height:18))
            for (column,frame) in zip(columns,frames) {
                let text = column.text as NSString
                let bounds = text.size(withAttributes:Self.attributes)
                let x = column.trailing ? frame.maxX - bounds.width : frame.minX
                text.draw(at:NSPoint(x:x,y:(frame.height-bounds.height)/2),withAttributes:Self.attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
