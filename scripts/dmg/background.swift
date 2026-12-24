// Draws the disk image's background. Usage: swift background.swift <output.png> <scale>
import AppKit

let scale = CGFloat(Double(CommandLine.arguments[2])!)
let size = CGSize(width: 640, height: 400)
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let ink = NSColor(red: 0.10, green: 0.06, blue: 0.20, alpha: 1)

NSGradient(
    starting: NSColor(red: 1, green: 0.84, blue: 0.42, alpha: 1), ending: NSColor(red: 1, green: 0.71, blue: 0.22, alpha: 1))!
    .draw(in: CGRect(origin: .zero, size: size), angle: -90)

func write(_ text: String, size points: CGFloat, weight: NSFont.Weight, y: CGFloat) {
    let text = NSAttributedString(
        string: text, attributes: [.font: NSFont.systemFont(ofSize: points, weight: weight), .foregroundColor: ink])
    text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: y))
}
write("Drag the app onto the Applications folder", size: 22, weight: .semibold, y: 330)

// The icons are centred 200 points from the top.
let arrow = NSBezierPath()
arrow.move(to: CGPoint(x: 270, y: 200))
arrow.line(to: CGPoint(x: 366, y: 200))
arrow.move(to: CGPoint(x: 342, y: 224))
arrow.line(to: CGPoint(x: 368, y: 200))
arrow.line(to: CGPoint(x: 342, y: 176))
arrow.lineWidth = 9
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
ink.setStroke()
arrow.stroke()

try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
