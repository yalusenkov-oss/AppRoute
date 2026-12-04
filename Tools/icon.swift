// Draws the app icon from Sources/Ghost.swift. Usage: see make-icon.sh
import AppKit

let side = Int(CommandLine.arguments[1])!, s = CGFloat(side)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
c.translateBy(x: 0, y: s); c.scaleBy(x: s / 1024, y: -s / 1024)
func gradient(_ a: [CGFloat], _ b: [CGFloat]) -> CGGradient {
    CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: a + b, locations: [0, 1], count: 2)!
}
c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
c.clip()
c.drawLinearGradient(gradient([0.94, 0.97, 1, 1], [0.70, 0.81, 0.93, 1]), start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
c.translateBy(x: 212, y: 222); c.scaleBy(x: 6, y: 6)
c.saveGState()
c.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.05, color: CGColor(red: 0.2, green: 0.35, blue: 0.55, alpha: 0.45))
c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(Ghost.body); c.fillPath()
c.restoreGState()
c.setFillColor(CGColor(red: 0.15, green: 0.20, blue: 0.28, alpha: 1)); c.addPath(Ghost.face(.awake)); c.fillPath()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
