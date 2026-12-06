import Accelerate

/// Streaming short-time Fourier transform that averages power into a fixed
/// number of time columns, so a whole track always fits one image.
final class STFTAccumulator {
    let n: Int
    let half: Int
    let log2n: vDSP_Length
    let hop: Int
    let columns: Int
    let totalFrames: Int

    private let setup: FFTSetup
    private let window: [Float]

    private var pending: [Float]
    private var start = 0
    private var windowStart: Int          // frame index of pending[start]
    private(set) var power: [Float]       // columns * half, raw |X|^2 sums
    private(set) var counts: [Int32]

    private var real: [Float]
    private var imag: [Float]
    private var windowed: [Float]
    private var mags: [Float]

    init(log2n: Int, columns: Int, totalFrames: Int, setup: FFTSetup, window: [Float]) {
        self.n = 1 << log2n
        self.half = n / 2
        self.log2n = vDSP_Length(log2n)
        self.columns = columns
        self.totalFrames = max(totalFrames, 1)
        // Small enough that every column receives at least one window.
        self.hop = max(1, min(n / 2, self.totalFrames / max(columns, 1)))
        self.setup = setup
        self.window = window
        // Pad the start so the first window is centred on frame 0.
        self.pending = [Float](repeating: 0, count: n / 2)
        self.pending.reserveCapacity(1 << 17)
        self.windowStart = -(n / 2)
        self.power = [Float](repeating: 0, count: columns * (n / 2))
        self.counts = [Int32](repeating: 0, count: columns)
        self.real = [Float](repeating: 0, count: n / 2)
        self.imag = [Float](repeating: 0, count: n / 2)
        self.windowed = [Float](repeating: 0, count: n)
        self.mags = [Float](repeating: 0, count: n / 2)
    }

    func append(_ p: UnsafePointer<Float>, _ count: Int) {
        pending.append(contentsOf: UnsafeBufferPointer(start: p, count: count))
        drain()
    }

    func finish() {
        let pad = [Float](repeating: 0, count: half)
        pad.withUnsafeBufferPointer { append($0.baseAddress!, half) }
    }

    private func drain() {
        while pending.count - start >= n {
            pending.withUnsafeBufferPointer { buf in
                processWindow(buf.baseAddress! + start)
            }
            start += hop
            windowStart += hop
        }
        if start > (1 << 16) {
            pending.removeFirst(start)
            start = 0
        }
    }

    private func processWindow(_ src: UnsafePointer<Float>) {
        let half = self.half
        vDSP_vmul(src, 1, window, 1, &windowed, 1, vDSP_Length(n))
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                mags.withUnsafeMutableBufferPointer { mp in
                    vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(half))
                    mp[0] = rp[0] * rp[0] // drop the packed Nyquist term
                }
            }
        }
        let center = windowStart + half
        var col = Int(Int64(max(center, 0)) * Int64(columns) / Int64(totalFrames))
        col = min(max(col, 0), columns - 1)
        power.withUnsafeMutableBufferPointer { pp in
            let dst = pp.baseAddress! + col * half
            vDSP_vadd(dst, 1, mags, 1, dst, 1, vDSP_Length(half))
        }
        counts[col] += 1
    }

    /// Normalisation so that a full-scale sine reads 0 dB:
    /// zrip output is 2x the DFT and a Hann window gives |X| = N/4.
    var powerNorm: Float { 4 / Float(n * n) }

    func makeSpectrogram(sampleRate: Double, duration: Double) -> Spectrogram {
        var data = [UInt8](repeating: 0, count: columns * half)
        var tmp = [Float](repeating: 0, count: half)
        var count = Int32(half)
        let range = Spectrogram.maxDB - Spectrogram.minDB

        for c in 0..<columns {
            var src = c
            if counts[c] == 0 {
                // Nearest filled neighbour.
                var d = 1
                src = -1
                while d < columns {
                    if c - d >= 0, counts[c - d] > 0 { src = c - d; break }
                    if c + d < columns, counts[c + d] > 0 { src = c + d; break }
                    d += 1
                }
                if src < 0 { continue }
            }
            var scale = powerNorm / Float(counts[src])
            var tiny: Float = 1e-20
            power.withUnsafeBufferPointer { pp in
                vDSP_vsmsa(pp.baseAddress! + src * half, 1, &scale, &tiny, &tmp, 1, vDSP_Length(half))
            }
            vvlog10f(&tmp, tmp, &count)
            // dB = 10*log10(p); q = (dB - min) / range * 255
            var mul: Float = 10 * 255 / range
            var add: Float = -Spectrogram.minDB * 255 / range
            vDSP_vsmsa(tmp, 1, &mul, &add, &tmp, 1, vDSP_Length(half))
            var lo: Float = 0, hi: Float = 255
            vDSP_vclip(tmp, 1, &lo, &hi, &tmp, 1, vDSP_Length(half))
            data.withUnsafeMutableBufferPointer { dp in
                vDSP_vfixru8(tmp, 1, dp.baseAddress! + c * half, 1, vDSP_Length(half))
            }
        }
        return Spectrogram(columns: columns, bins: half, sampleRate: sampleRate, duration: duration, data: data)
    }
}
