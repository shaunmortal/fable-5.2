// For bench.py: draws a made-up screen and prints, for every case, the exact request Jarvis would send about it.
// Usage: bench PICTURE.jpg < cases, one per line as name<TAB>words. Nothing of the real screen is in it.
import AppKit
import JarvisCore

let size = CGSize(width: 1280, height: 800)
let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)

/// Places are measured from the top left, as in a screenshot.
func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> NSRect { NSRect(x: x, y: size.height - y - height, width: width, height: height) }
func fill(_ path: NSBezierPath, _ color: NSColor) { color.setFill(); path.fill() }
func write(_ text: String, _ x: Double, _ y: Double, _ points: Double = 15, _ color: NSColor = .black) {
    (text as NSString).draw(in: box(x, y, 600, points * 1.5), withAttributes: [.font: NSFont.systemFont(ofSize: points), .foregroundColor: color])
}

fill(NSBezierPath(rect: box(0, 0, 1280, 800)), NSColor(white: 0.35, alpha: 1))
fill(NSBezierPath(rect: box(0, 0, 1280, 24)), .white)
write("Player    File    Edit    Controls    Window    Help", 40, 3, 13)
fill(NSBezierPath(roundedRect: box(160, 90, 960, 600), xRadius: 10, yRadius: 10), .white)
write("Player", 610, 98, 14, .darkGray)
write("Title", 220, 170)
fill(NSBezierPath(rect: box(220, 195, 420, 34)), NSColor(white: 0.9, alpha: 1))
for (index, name) in ["Shuffle", "Play", "Queue"].enumerated() {
    fill(NSBezierPath(roundedRect: box(220 + Double(index) * 150, 270, 120, 40), xRadius: 8, yRadius: 8), .systemBlue)
    write(name, 250 + Double(index) * 150, 279, 15, .white)
}
fill(NSBezierPath(ovalIn: box(870, 430, 36, 36)), .systemGreen)
fill(NSBezierPath(ovalIn: box(960, 560, 36, 36)), .systemOrange)
fill(NSBezierPath(rect: box(300, 520, 36, 36)), .systemRed)
NSGraphicsContext.current?.flushGraphics()
let jpeg = picture.representation(using: .jpeg, properties: [.compressionFactor: 0.6])!
try jpeg.write(to: URL(filePath: CommandLine.arguments[1]))

let screen = """
    Time: Thursday 17 December 2026, 18:00
    Screenshot: display 1 of 1, 1280x800 pixels
    App in front: Player
    Windows from front to back (x, y, width, height in screenshot pixels):
    - Player "Player" 160, 90, 960, 600
    User's mouse pointer: 640, 740
    """
let config = RequestConfig(system: Prompt.system(facts: [], instructions: "", job: nil), tools: Toolbox.tools(forBackground: false), brain: .light)
while let line = readLine() {
    let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
    let message: JSON = ["role": "user", "content": [
        ["type": "text", "text": .string("<screen>\n\(screen)\n</screen>\n\nThe user says: \"\(parts[1])\"")],
        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(jpeg.base64EncodedString())]]]]
    let body = try JSON.parse(Conversation().request(config, sending: message.encoded()).body)
    print(String(decoding: JSON.object(["name": .string(parts[0]), "body": body]).encoded(), as: UTF8.self))
}
