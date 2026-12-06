// Renders the KhzInspect icon artwork.
// usage: swift make_icon.swift <out_dir>
// Produces: icon_full.png (1024, full-bleed squircle with shadow, for .icns)
//           layer_bg.png / layer_fg.png (1024 square layers for Icon Composer)
import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r / 255, g / 255, b / 255, a])!
}

func context() -> CGContext {
    let c = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setAllowsAntialiasing(true)
    c.interpolationQuality = .high
    return c
}

func save(_ c: CGContext, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}

/// Apple-style continuous-corner squircle (superellipse approximation).
func squircle(_ r: CGRect) -> CGPath {
    let p = CGMutablePath()
    let n = 5.0, steps = 720
    let cx = r.midX, cy = r.midY, a = r.width / 2, b = r.height / 2
    for i in 0...steps {
        let t = Double(i) / Double(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * CGFloat(copysign(pow(abs(c), 2 / n), c))
        let y = cy + b * CGFloat(copysign(pow(abs(s), 2 / n), s))
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

// MARK: Artwork pieces (drawn in a 1024 square; `inset` maps into the icon body)

func drawBackground(_ c: CGContext, in rect: CGRect) {
    let bg = CGGradient(colorsSpace: cs, colors: [rgb(38, 26, 70), rgb(16, 12, 34), rgb(6, 5, 14)] as CFArray,
                        locations: [0, 0.55, 1])!
    c.drawLinearGradient(bg, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    // Warm glow rising from the bottom.
    let glow = CGGradient(colorsSpace: cs, colors: [rgb(255, 90, 60, 0.38), rgb(200, 40, 120, 0.12), rgb(0, 0, 0, 0)] as CFArray,
                          locations: [0, 0.45, 1])!
    c.drawRadialGradient(glow, startCenter: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.12), startRadius: 0,
                         endCenter: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.12), endRadius: rect.width * 0.75, options: [])
}

/// Spectrogram-like columns + the cutoff line.
func drawForeground(_ c: CGContext, in rect: CGRect) {
    let heights: [CGFloat] = [0.46, 0.70, 0.88, 0.64, 0.96, 1.00, 0.78, 0.92, 0.68, 0.84, 0.50]
    let area = rect.insetBy(dx: rect.width * 0.155, dy: 0)
    let bottom = rect.minY + rect.height * 0.20
    let top = rect.minY + rect.height * 0.74
    let count = CGFloat(heights.count)
    let gapRatio: CGFloat = 0.45
    let barW = area.width / (count + (count - 1) * gapRatio)
    let gap = barW * gapRatio

    let fire = CGGradient(colorsSpace: cs, colors: [
        rgb(255, 250, 215), rgb(255, 196, 64), rgb(250, 92, 38), rgb(222, 38, 92), rgb(140, 36, 170), rgb(70, 40, 190),
    ] as CFArray, locations: [0, 0.16, 0.38, 0.6, 0.82, 1])!

    let bars = CGMutablePath()
    for (i, h) in heights.enumerated() {
        let x = area.minX + CGFloat(i) * (barW + gap)
        let r = CGRect(x: x, y: bottom, width: barW, height: (top - bottom) * h)
        bars.addPath(CGPath(roundedRect: r, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
    }

    // Glow pass
    c.saveGState()
    c.setShadow(offset: .zero, blur: rect.width * 0.05, color: rgb(255, 80, 70, 0.55))
    c.addPath(bars)
    c.setFillColor(rgb(255, 120, 60, 0.9))
    c.fillPath()
    c.restoreGState()

    // Gradient fill
    c.saveGState()
    c.addPath(bars)
    c.clip()
    c.drawLinearGradient(fire, start: CGPoint(x: 0, y: bottom), end: CGPoint(x: 0, y: top), options: [])
    c.restoreGState()

    // Cutoff marker: a crisp cyan line just above the bars.
    let lineY = top + rect.height * 0.045
    let lx0 = area.minX - rect.width * 0.02, lx1 = area.maxX + rect.width * 0.02
    c.saveGState()
    c.setShadow(offset: .zero, blur: rect.width * 0.025, color: rgb(90, 230, 255, 0.9))
    c.setStrokeColor(rgb(150, 240, 255))
    c.setLineWidth(rect.width * 0.014)
    c.setLineCap(.round)
    c.setLineDash(phase: 0, lengths: [rect.width * 0.045, rect.width * 0.028])
    c.move(to: CGPoint(x: lx0, y: lineY))
    c.addLine(to: CGPoint(x: lx1, y: lineY))
    c.strokePath()
    c.restoreGState()
}

// 1) Classic macOS icon: 824pt body on the 1024 grid, with drop shadow.
do {
    let c = context()
    let body = CGRect(x: 100, y: 100, width: 824, height: 824).offsetBy(dx: 0, dy: 6)
    let shape = squircle(body)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0, 0, 0, 0.45))
    c.addPath(shape); c.setFillColor(rgb(10, 8, 20)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    drawBackground(c, in: body)
    drawForeground(c, in: body)
    // Subtle top highlight + inner rim
    let hl = CGGradient(colorsSpace: cs, colors: [rgb(255, 255, 255, 0.10), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(hl, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY + 120), options: [])
    c.restoreGState()
    c.addPath(shape); c.setStrokeColor(rgb(255, 255, 255, 0.10)); c.setLineWidth(3); c.strokePath()
    save(c, "icon_full.png")
}

// 2) Layers for Icon Composer (.icon): full-bleed square art.
do {
    let full = CGRect(x: 0, y: 0, width: S, height: S)
    let bg = context(); drawBackground(bg, in: full); save(bg, "layer_bg.png")
    let fg = context(); drawForeground(fg, in: full); save(fg, "layer_fg.png")
}
print("ok")
