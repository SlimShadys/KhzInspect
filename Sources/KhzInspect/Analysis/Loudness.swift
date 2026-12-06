import Accelerate

/// ITU-R BS.1770-4 / EBU R128 loudness meter (integrated, LRA, momentary,
/// short-term), plus sample peak, 4x oversampled true peak and clip count.
final class LoudnessMeter {
    let sampleRate: Double
    let channels: Int
    private let weights: [Double]
    private var setups: [vDSP_biquad_Setup] = []
    private var delays: [[Float]]
    private var scratch: [Float] = []
    private var scratchCap = 0

    private let segLen: Int
    private var segFill = 0
    private var segAccum = 0.0
    private var segments: [Double] = []   // Σ G_i · Σ x_i² per 100 ms

    private var samplePeak: Float = 0
    private var clipped = 0
    private var truePeaks: [TruePeakDetector]

    init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
        if channels >= 6 {
            // L R C LFE Ls Rs (+ extra channels at unity)
            var w: [Double] = [1, 1, 1, 0, 1.41, 1.41]
            w += Array(repeating: 1, count: channels - 6)
            weights = w
        } else {
            weights = Array(repeating: 1, count: channels)
        }
        segLen = max(1, Int((sampleRate * 0.1).rounded()))
        delays = Array(repeating: [Float](repeating: 0, count: 2 * 2 + 2), count: channels)
        truePeaks = (0..<channels).map { _ in TruePeakDetector() }
        segments.reserveCapacity(4096)

        let coeffs = Self.kWeighting(fs: sampleRate)
        for _ in 0..<channels {
            coeffs.withUnsafeBufferPointer { setups.append(vDSP_biquad_CreateSetup($0.baseAddress!, 2)!) }
        }
    }

    deinit { setups.forEach { vDSP_biquad_DestroySetup($0) } }

    /// Two cascaded biquads: [b0, b1, b2, a1, a2] × 2, valid for any rate.
    static func kWeighting(fs: Double) -> [Double] {
        // Stage 1: high shelf
        var f0 = 1681.974450955533
        let g = 3.999843853973347
        var q = 0.7071752369554196
        var k = tan(Double.pi * f0 / fs)
        let vh = pow(10, g / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let s1 = [(vh + vb * k / q + k * k) / a0,
                  2 * (k * k - vh) / a0,
                  (vh - vb * k / q + k * k) / a0,
                  2 * (k * k - 1) / a0,
                  (1 - k / q + k * k) / a0]
        // Stage 2: high pass (RLB)
        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / fs)
        a0 = 1 + k / q + k * k
        let s2 = [1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
        return s1 + s2
    }

    func process(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int) {
        if scratchCap < frames {
            scratchCap = frames
            scratch = [Float](repeating: 0, count: frames * channels)
        }
        scratch.withUnsafeMutableBufferPointer { sp in
            let base = sp.baseAddress!
            for c in 0..<channels {
                let x = UnsafePointer(data[c])
                vDSP_biquad(setups[c], &delays[c], x, 1, base + c * scratchCap, 1, vDSP_Length(frames))

                var m: Float = 0
                vDSP_maxmgv(x, 1, &m, vDSP_Length(frames))
                samplePeak = max(samplePeak, m)
                if m >= 0.9999 {
                    for i in 0..<frames where abs(x[i]) >= 0.9999 { clipped += 1 }
                }
                truePeaks[c].process(x, frames)
            }

            var pos = 0
            while pos < frames {
                let take = min(segLen - segFill, frames - pos)
                var e = 0.0
                for c in 0..<channels where weights[c] > 0 {
                    var s: Float = 0
                    vDSP_svesq(base + c * scratchCap + pos, 1, &s, vDSP_Length(take))
                    e += weights[c] * Double(s)
                }
                segAccum += e
                segFill += take
                pos += take
                if segFill == segLen {
                    segments.append(segAccum)
                    segAccum = 0
                    segFill = 0
                }
            }
        }
    }

    private static func lufs(_ z: Double) -> Double { z > 0 ? -0.691 + 10 * log10(z) : -.infinity }

    /// Mean-square values of sliding blocks `k` segments long (100 ms hop).
    private func blocks(_ k: Int) -> [Double] {
        guard segments.count >= k else { return [] }
        let denom = Double(k * segLen)
        var out = [Double]()
        out.reserveCapacity(segments.count - k + 1)
        var run = segments[0..<k].reduce(0, +)
        out.append(run / denom)
        for i in k..<segments.count {
            run += segments[i] - segments[i - k]
            out.append(max(run, 0) / denom)
        }
        return out
    }

    func result() -> LoudnessStats {
        let mom = blocks(4)
        let st = blocks(30)
        let lufs = Self.lufs

        // Integrated (gated)
        var integrated = -Double.infinity
        let absGated = mom.filter { lufs($0) > -70 }
        if !absGated.isEmpty {
            let rel = lufs(absGated.reduce(0, +) / Double(absGated.count)) - 10
            let gated = absGated.filter { lufs($0) > rel }
            if !gated.isEmpty { integrated = lufs(gated.reduce(0, +) / Double(gated.count)) }
        }

        // Loudness range (EBU Tech 3342)
        var lra = 0.0
        let stAbs = st.filter { lufs($0) > -70 }
        if !stAbs.isEmpty {
            let rel = lufs(stAbs.reduce(0, +) / Double(stAbs.count)) - 20
            let vals = stAbs.map(lufs).filter { $0 > rel }.sorted()
            if vals.count > 1 {
                func pct(_ p: Double) -> Double { vals[min(vals.count - 1, Int((Double(vals.count - 1) * p).rounded()))] }
                lra = pct(0.95) - pct(0.10)
            }
        }

        let tp = max(truePeaks.map(\.peak).max() ?? 0, samplePeak)
        func db(_ v: Float) -> Double { v > 0 ? 20 * log10(Double(v)) : -.infinity }

        return LoudnessStats(
            integrated: integrated,
            range: lra,
            maxMomentary: mom.map(lufs).max() ?? -.infinity,
            maxShortTerm: st.map(lufs).max() ?? -.infinity,
            truePeak: db(tp),
            samplePeak: db(samplePeak),
            clippedSamples: clipped
        )
    }
}

/// 4x polyphase interpolator used to estimate inter-sample peaks.
final class TruePeakDetector {
    static let phases = 4
    static let taps = 16
    /// Reversed per-phase coefficients, ready for correlation via vDSP_conv.
    static let filters: [[Float]] = {
        let total = phases * taps
        let mid = Double(total - 1) / 2
        var h = [Double](repeating: 0, count: total)
        for k in 0..<total {
            let x = (Double(k) - mid) / Double(phases)
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            // Blackman-Harris window
            let t = 2 * Double.pi * Double(k) / Double(total - 1)
            let w = 0.35875 - 0.48829 * cos(t) + 0.14128 * cos(2 * t) - 0.01168 * cos(3 * t)
            h[k] = sinc * w
        }
        return (0..<phases).map { p in
            var c = (0..<taps).map { h[p + phases * $0] }
            let sum = c.reduce(0, +)
            c = c.map { $0 / sum }
            return c.reversed().map { Float($0) }
        }
    }()

    private(set) var peak: Float = 0
    private var ext: [Float] = [Float](repeating: 0, count: taps - 1)
    private var out: [Float] = []

    func process(_ x: UnsafePointer<Float>, _ n: Int) {
        let t = Self.taps
        ext.removeFirst(ext.count - (t - 1))
        ext.append(contentsOf: UnsafeBufferPointer(start: x, count: n))
        if out.count < n { out = [Float](repeating: 0, count: n) }
        for f in Self.filters {
            vDSP_conv(ext, 1, f, 1, &out, 1, vDSP_Length(n), vDSP_Length(t))
            var m: Float = 0
            vDSP_maxmgv(out, 1, &m, vDSP_Length(n))
            peak = max(peak, m)
        }
    }
}
