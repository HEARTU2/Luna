// Draws Luna's original crescent icon. Usage: swift scripts/make-icon.swift Assets/LunaMoon.png
import AppKit

let side = 1024
let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets/LunaMoon.png")
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255,
                                            CGFloat(hex & 255) / 255, alpha])!
}

// macOS icon grid: an 824 point rounded square centered on the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.35))
context.addPath(shape)
context.setFillColor(color(0x3A1D8A))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(shape)
context.clip()
let sky = CGGradient(colorsSpace: space, colors: [color(0x5B9BFF), color(0x9020D8)] as CFArray, locations: [0, 1])!
context.drawLinearGradient(sky, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])

// A crescent: one disc minus an offset disc.
context.beginTransparencyLayer(auxiliaryInfo: nil)
context.setFillColor(color(0xF6F0FF))
context.fillEllipse(in: CGRect(x: 262, y: 252, width: 470, height: 470))
context.setBlendMode(.clear)
context.fillEllipse(in: CGRect(x: 392, y: 352, width: 430, height: 430))
context.setBlendMode(.normal)
context.endTransparencyLayer()

func sparkle(center: CGPoint, radius: CGFloat) {
    let path = CGMutablePath()
    let waist = radius * 0.2
    path.move(to: CGPoint(x: center.x, y: center.y + radius))
    for (tip, bend) in [(CGPoint(x: radius, y: 0), CGPoint(x: waist, y: waist)),
                        (CGPoint(x: 0, y: -radius), CGPoint(x: waist, y: -waist)),
                        (CGPoint(x: -radius, y: 0), CGPoint(x: -waist, y: -waist)),
                        (CGPoint(x: 0, y: radius), CGPoint(x: -waist, y: waist))] {
        path.addQuadCurve(to: CGPoint(x: center.x + tip.x, y: center.y + tip.y),
                          control: CGPoint(x: center.x + bend.x, y: center.y + bend.y))
    }
    context.addPath(path)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
}
sparkle(center: CGPoint(x: 668, y: 640), radius: 118)
sparkle(center: CGPoint(x: 790, y: 505), radius: 44)
context.restoreGState()

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: output)
print(output.path)
