import AppKit

// Draws the app icon: the orb on a light tile. scripts/icon.sh compiles this together with JarvisCore, which has the shapes.
let side = 1024.0
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)  // the margins Apple's icon grid asks for
let space = CGColorSpace(name: CGColorSpace.displayP3)!
let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.translateBy(x: 0, y: side)
context.scaleBy(x: 1, y: -1)

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])! }
func fill(_ path: CGPath, from top: CGColor, to bottom: CGColor) {
    let box = path.boundingBox
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: nil)!,
                               start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY), options: [])
    context.restoreGState()
}

fill(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil), from: color(255, 255, 255), to: color(226, 238, 250))

let orb = Shapes.flower(in: tile.insetBy(dx: 120, dy: 120))
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: color(30, 80, 160, 0.35))
context.addPath(orb)
context.setFillColor(color(70, 150, 255))
context.fillPath()
context.restoreGState()
fill(orb, from: color(112, 216, 255), to: color(40, 110, 255))

context.saveGState()
context.addPath(orb)
context.clip()
context.setShadow(offset: .zero, blur: 46, color: color(255, 255, 255, 0.95))
context.addPath(orb)
context.setStrokeColor(color(255, 255, 255, 0.9))
context.setLineWidth(16)
context.strokePath()
context.restoreGState()

fill(Shapes.cursor(in: CGRect(x: 400, y: 396, width: 240, height: 240)), from: color(16, 42, 84), to: color(6, 18, 44))

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
