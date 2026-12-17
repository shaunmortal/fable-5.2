import AppKit

// Draws the app icon: the burst on a light tile. scripts/icon.sh compiles this together with JarvisCore, which has the shapes.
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

fill(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil), from: color(255, 255, 255), to: color(250, 240, 232))

let orb = Shapes.burst(in: tile.insetBy(dx: 125, dy: 125))
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: color(150, 70, 30, 0.28))
context.addPath(orb)
context.setFillColor(color(217, 119, 87))
context.fillPath()
context.restoreGState()
fill(orb, from: color(230, 136, 100), to: color(206, 104, 70))

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
