import SwiftUI

/// Spectrogram image with frequency/time axes, a dB colour bar and a hover readout.
struct SpectrogramPanel: View {
    let spec: Spectrogram
    let image: CGImage
    let scale: FreqScale
    let palette: Palette
    let floorDB: Double
    var interactive = true
    /// Detected highest frequency, drawn as a marker line.
    var cutoffHz: Double? = nil
    var cutoffColor: Color = .white

    @State private var hover: CGPoint?

    private let leftW: CGFloat = 58
    private let rightW: CGFloat = 74
    private let bottomH: CGFloat = 24
    private let topPad: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: leftW, y: topPad,
                              width: max(10, geo.size.width - leftW - rightW),
                              height: max(10, geo.size.height - topPad - bottomH))
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .frame(width: plot.width, height: plot.height)
                    .position(x: plot.midX, y: plot.midY)

                Canvas { ctx, size in drawAxes(ctx, plot: plot) }
                    .allowsHitTesting(false)

                if interactive, let p = hover, plot.contains(p) {
                    readout(at: p, plot: plot, size: geo.size)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard interactive else { return }
                switch phase {
                case .active(let p): hover = p
                case .ended: hover = nil
                }
            }
        }
    }

    // MARK: Mapping

    private func freq(atY y: CGFloat, plot: CGRect) -> Double {
        let t = Double(1 - (y - plot.minY) / plot.height)   // 0 bottom … 1 top
        switch scale {
        case .linear: return t * spec.nyquist
        case .log:
            let fmin = max(SpectrogramRenderer.logMinHz, spec.binHz)
            return fmin * pow(spec.nyquist / fmin, t)
        }
    }

    private func y(forFreq f: Double, plot: CGRect) -> CGFloat {
        let t: Double
        switch scale {
        case .linear: t = f / spec.nyquist
        case .log:
            let fmin = max(SpectrogramRenderer.logMinHz, spec.binHz)
            t = log(f / fmin) / log(spec.nyquist / fmin)
        }
        return plot.maxY - CGFloat(t) * plot.height
    }

    // MARK: Axes

    private func label(_ s: String, size: CGFloat = 10, color: Color = .white.opacity(0.62)) -> Text {
        Text(s).font(.system(size: size, weight: .medium).monospacedDigit()).foregroundColor(color)
    }

    private func drawAxes(_ ctx: GraphicsContext, plot: CGRect) {
        let tick = Color.white.opacity(0.35)
        let grid = Color.white.opacity(0.07)

        // Frequency ticks
        for f in frequencyTicks() {
            let y = y(forFreq: f, plot: plot)
            guard y >= plot.minY - 0.5, y <= plot.maxY + 0.5 else { continue }
            var line = Path(); line.move(to: CGPoint(x: plot.minX - 5, y: y)); line.addLine(to: CGPoint(x: plot.minX, y: y))
            ctx.stroke(line, with: .color(tick), lineWidth: 1)
            if y > plot.minY + 1 && y < plot.maxY - 1 {
                var g = Path(); g.move(to: CGPoint(x: plot.minX, y: y)); g.addLine(to: CGPoint(x: plot.maxX, y: y))
                ctx.stroke(g, with: .color(grid), lineWidth: 0.5)
            }
            ctx.draw(label(freqLabel(f)), at: CGPoint(x: plot.minX - 8, y: y), anchor: .trailing)
        }

        // Time ticks
        let dur = spec.duration
        let step = niceTimeStep(dur, width: plot.width)
        var t = 0.0
        while t <= dur + 1e-6 {
            let x = plot.minX + CGFloat(t / dur) * plot.width
            var line = Path(); line.move(to: CGPoint(x: x, y: plot.maxY)); line.addLine(to: CGPoint(x: x, y: plot.maxY + 5))
            ctx.stroke(line, with: .color(tick), lineWidth: 1)
            // Skip the last regular tick if it would collide with the end label.
            if dur - t > step * 0.45 || t == 0 {
                ctx.draw(label(Fmt.time(t)), at: CGPoint(x: x, y: plot.maxY + 7), anchor: .top)
            }
            t += step
        }
        ctx.draw(label(Fmt.time(dur)), at: CGPoint(x: plot.maxX, y: plot.maxY + 7), anchor: .top)

        // Plot border
        ctx.stroke(Path(plot), with: .color(.white.opacity(0.22)), lineWidth: 1)

        // Cutoff marker (skipped when content reaches the top of the scale)
        if let fc = cutoffHz, fc < spec.nyquist * 0.985 {
            let y = y(forFreq: fc, plot: plot)
            var m = Path(); m.move(to: CGPoint(x: plot.minX, y: y)); m.addLine(to: CGPoint(x: plot.maxX, y: y))
            ctx.stroke(m, with: .color(cutoffColor.opacity(0.9)), style: StrokeStyle(lineWidth: 1.25, dash: [6, 4]))
            let text = ctx.resolve(Text("Highest \(Fmt.hz(fc))")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundColor(.black))
            let size = text.measure(in: CGSize(width: 300, height: 40))
            let h = size.height + 5
            // Sit above the line, or below it when there's no room at the top.
            let above = y - h - 4 >= plot.minY + 3
            let pill = CGRect(x: plot.maxX - size.width - 18, y: above ? y - h - 4 : y + 4, width: size.width + 12, height: h)
            ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(cutoffColor))
            ctx.draw(text, at: CGPoint(x: pill.midX, y: pill.midY), anchor: .center)
        }

        // Colour bar
        let bar = CGRect(x: plot.maxX + 14, y: plot.minY, width: 10, height: plot.height)
        let shape = Path(roundedRect: bar, cornerRadius: 3)
        ctx.fill(shape, with: .linearGradient(palette.gradient, startPoint: CGPoint(x: bar.midX, y: bar.maxY), endPoint: CGPoint(x: bar.midX, y: bar.minY)))
        ctx.stroke(shape, with: .color(.white.opacity(0.15)), lineWidth: 0.5)
        let dbStep = floorDB >= -100 ? 10.0 : 20.0
        var d = 0.0
        while d >= floorDB - 1e-6 {
            let y = bar.minY + CGFloat(d / floorDB) * bar.height
            var l = Path(); l.move(to: CGPoint(x: bar.maxX, y: y)); l.addLine(to: CGPoint(x: bar.maxX + 4, y: y))
            ctx.stroke(l, with: .color(tick), lineWidth: 1)
            ctx.draw(label("\(Int(d)) dB"), at: CGPoint(x: bar.maxX + 7, y: y), anchor: .leading)
            d -= dbStep
        }
    }

    private func frequencyTicks() -> [Double] {
        switch scale {
        case .log:
            return [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000].filter { $0 <= spec.nyquist }
        case .linear:
            let nyq = spec.nyquist
            let step = [1000.0, 2000, 2500, 5000, 10000, 20000].first { nyq / $0 <= 10 } ?? 20000
            var out: [Double] = []
            var f = 0.0
            while f <= nyq + 1 { out.append(f); f += step }
            if nyq - (out.last ?? 0) > step * 0.4 { out.append(nyq) }
            return out
        }
    }

    private func freqLabel(_ f: Double) -> String {
        if f == 0 { return "0" }
        if f < 1000 { return "\(Int(f)) Hz" }
        let k = f / 1000
        return k == k.rounded() ? "\(Int(k)) kHz" : String(format: "%.1f kHz", k)
    }

    private func niceTimeStep(_ dur: Double, width: CGFloat) -> Double {
        let maxTicks = max(2, Double(width / 70))
        let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 20, 30, 60, 120, 300, 600, 900, 1800]
        return steps.first { dur / $0 <= maxTicks } ?? 3600
    }

    // MARK: Hover

    @ViewBuilder
    private func readout(at p: CGPoint, plot: CGRect, size: CGSize) -> some View {
        let f = freq(atY: p.y, plot: plot)
        let tFrac = Double((p.x - plot.minX) / plot.width)
        let col = Int(tFrac * Double(spec.columns))
        let level = spec.db(col: col, bin: Int((f / spec.binHz).rounded()))

        Path { path in
            path.move(to: CGPoint(x: plot.minX, y: p.y)); path.addLine(to: CGPoint(x: plot.maxX, y: p.y))
            path.move(to: CGPoint(x: p.x, y: plot.minY)); path.addLine(to: CGPoint(x: p.x, y: plot.maxY))
        }
        .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
        .allowsHitTesting(false)

        let flip = p.x > plot.maxX - 190
        let below = p.y < plot.minY + 70
        let c = palette.rgb((level - floorDB) / (0 - floorDB))
        let silent = level <= Double(Spectrogram.minDB) + 0.5
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(Fmt.hz(f)).fontWeight(.semibold)
                Text("at \(Fmt.time(tFrac * spec.duration, tenths: true))").foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(red: c.x / 255, green: c.y / 255, blue: c.z / 255))
                    .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 0.5))
                    .frame(width: 8, height: 8)
                Text(silent ? "< \(Int(Spectrogram.minDB)) dB" : "\(Fmt.num(level, 0)) dB")
                    .fontWeight(.medium)
                Text("· " + Self.describe(level)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize()
        .alignmentGuide(.leading) { d in flip ? d.width - (p.x - 12) : -(p.x + 12) }
        .alignmentGuide(.top) { d in below ? -(p.y + 14) : d.height - (p.y - 14) }
        .allowsHitTesting(false)
    }

    /// Plain-language meaning of a spectral level (dB relative to a full-scale sine).
    static func describe(_ db: Double) -> String {
        if db >= -20 { return "very strong" }
        if db >= -45 { return "strong" }
        if db >= -70 { return "moderate" }
        if db >= -95 { return "faint" }
        if db >= -115 { return "noise floor" }
        return "silence"
    }
}
