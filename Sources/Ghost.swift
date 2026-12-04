import SwiftUI

/// The cloud-ghost mark. Drawn on a 100×100 grid so the window, menu bar and app icon share one shape.
enum Ghost {
    enum Mood { case awake, asleep, scared }

    static let body: CGPath = {
        func puff(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil)
        }
        // A sheet that flares towards a soft three-wave hem, under a cloud of three puffs.
        let sheet = CGMutablePath()
        sheet.move(to: CGPoint(x: 17, y: 42))
        sheet.addCurve(to: CGPoint(x: 10, y: 82), control1: CGPoint(x: 17, y: 65), control2: CGPoint(x: 12.5, y: 70.5))
        for i in 0...90 {
            let t = CGFloat(i) / 90
            sheet.addLine(to: CGPoint(x: 10 + 82 * t, y: 88 - 6 * cos(6 * .pi * t)))
        }
        sheet.addCurve(to: CGPoint(x: 83, y: 42), control1: CGPoint(x: 89, y: 70.5), control2: CGPoint(x: 83, y: 65))
        sheet.closeSubpath()
        return [puff(47, 25, 20), puff(29, 38, 15), puff(68, 35, 16)].reduce(sheet as CGPath) { $0.union($1) }
    }()

    /// Filled shapes for the face.
    static func face(_ mood: Mood) -> CGPath {
        let p = CGMutablePath()
        switch mood {
        case .awake:
            p.addEllipse(in: CGRect(x: 36, y: 44, width: 8, height: 13))
            p.addEllipse(in: CGRect(x: 56, y: 44, width: 8, height: 13))
        case .asleep:
            for x: CGFloat in [34, 54] {
                let lid = CGMutablePath()
                lid.move(to: CGPoint(x: x, y: 50))
                lid.addQuadCurve(to: CGPoint(x: x + 12, y: 50), control: CGPoint(x: x + 6, y: 58))
                p.addPath(lid.copy(strokingWithWidth: 3.6, lineCap: .round, lineJoin: .round, miterLimit: 1))
            }
        case .scared:
            p.addEllipse(in: CGRect(x: 34, y: 41, width: 12, height: 14))
            p.addEllipse(in: CGRect(x: 54, y: 41, width: 12, height: 14))
            p.addEllipse(in: CGRect(x: 45.5, y: 62, width: 9, height: 11))
        }
        return p
    }

    /// Black silhouette with a cut-out face; macOS recolors it to suit the menu bar.
    static func menuBarImage(_ mood: Mood) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.translateBy(x: 0, y: -0.6)
            c.scaleBy(x: rect.width / 100, y: rect.width / 100)
            c.addPath(body)
            c.setFillColor(CGColor(gray: 0, alpha: mood == .asleep ? 0.55 : 1))
            c.fillPath()
            c.setBlendMode(.destinationOut)
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.addPath(face(mood))
            c.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct GhostShape: Shape, @unchecked Sendable {
    let path: CGPath
    func path(in rect: CGRect) -> Path {
        Path(path).applying(CGAffineTransform(scaleX: rect.width / 100, y: rect.height / 100))
    }
}

struct GhostView: View {
    let mood: Ghost.Mood
    var size: CGFloat = 104

    var body: some View {
        ZStack {
            GhostShape(path: Ghost.body)
                .fill(LinearGradient(colors: [.white, Color(red: 0.87, green: 0.92, blue: 0.97)], startPoint: .top, endPoint: .bottom))
                .overlay(GhostShape(path: Ghost.body).stroke(.white, lineWidth: 1.5))
                .opacity(mood == .asleep ? 0.6 : 1)
                .shadow(color: Color.haze.opacity(mood == .asleep ? 0.25 : 0.45), radius: size * 0.1, y: size * 0.06)
            GhostShape(path: Ghost.face(mood)).fill(mood == .asleep ? Color.ink.opacity(0.6) : Color.ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension Color {
    static let ink = Color(red: 0.15, green: 0.20, blue: 0.28)
    static let haze = Color(red: 0.36, green: 0.50, blue: 0.68)
    static let alarm = Color(red: 0.72, green: 0.20, blue: 0.16)
}
