// Draws a tray icon: tray <mood> <size> <file>. White ghost with a dark outline, readable on light and dark taskbars.
import AppKit
let a = CommandLine.arguments, n = Int(a[2])!, s = CGFloat(n)
let mood: Ghost.Mood = a[1] == "awake" ? .awake : a[1] == "asleep" ? .asleep : .scared
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
c.translateBy(x: 0, y: s); c.scaleBy(x: s / 100, y: -s / 100)
let ink = CGColor(red: 0.15, green: 0.20, blue: 0.28, alpha: 1)
c.setAlpha(mood == .asleep ? 0.7 : 1)
c.setLineWidth(7); c.setLineJoin(.round); c.setStrokeColor(ink); c.addPath(Ghost.body); c.strokePath()
c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(Ghost.body); c.fillPath()
c.setFillColor(ink); c.addPath(Ghost.face(mood)); c.fillPath()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[3]))
