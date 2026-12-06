import CoreGraphics
import SwiftUI

enum Palette: String, CaseIterable, Identifiable, Sendable {
    case classic = "Classic", magma = "Magma", ice = "Ice", mono = "Mono"
    var id: String { rawValue }

    var stops: [(Double, SIMD3<Double>)] {
        switch self {
        case .classic:
            return [(0.00, [0, 0, 0]), (0.17, [12, 6, 80]), (0.33, [105, 20, 135]),
                    (0.50, [195, 30, 85]), (0.66, [235, 55, 25]), (0.83, [252, 200, 45]),
                    (1.00, [255, 255, 245])]
        case .magma:
            return [(0.00, [0, 0, 4]), (0.25, [80, 18, 123]), (0.50, [182, 54, 121]),
                    (0.75, [251, 136, 97]), (1.00, [252, 253, 191])]
        case .ice:
            return [(0.00, [0, 0, 0]), (0.30, [10, 30, 90]), (0.60, [20, 140, 190]),
                    (0.85, [140, 230, 240]), (1.00, [255, 255, 255])]
        case .mono:
            return [(0, [0, 0, 0]), (1, [255, 255, 255])]
        }
    }

    func rgb(_ t: Double) -> SIMD3<Double> {
        let t = min(max(t, 0), 1)
        let s = stops
        for i in 1..<s.count where t <= s[i].0 {
            let (t0, c0) = s[i - 1], (t1, c1) = s[i]
            let f = (t - t0) / max(t1 - t0, 1e-9)
            return c0 + (c1 - c0) * f
        }
        return s.last!.1
    }

    var gradient: Gradient {
        Gradient(stops: stops.map { .init(color: Color(red: $0.1.x / 255, green: $0.1.y / 255, blue: $0.1.z / 255), location: $0.0) })
    }
}

enum SpectrogramRenderer {
    static let logMinHz = 20.0

    static func image(_ s: Spectrogram, scale: FreqScale, palette: Palette, floorDB: Double) -> CGImage? {
        // Lookup table from quantised value to packed RGBA (memory order R,G,B,A).
        var lut = [UInt32](repeating: 0, count: 256)
        let range = Double(Spectrogram.maxDB - Spectrogram.minDB)
        for q in 0..<256 {
            let db = Double(Spectrogram.minDB) + Double(q) / 255 * range
            let c = palette.rgb((db - floorDB) / (0 - floorDB))
            lut[q] = UInt32(c.x.rounded()) | UInt32(c.y.rounded()) << 8 | UInt32(c.z.rounded()) << 16 | 0xFF00_0000
        }

        let w = s.columns
        let bins = s.bins
        let h = scale == .linear ? bins : 1024
        var pixels = [UInt32](repeating: 0, count: w * h)

        // Row → source bins mapping.
        struct RowMap { var lo: Int; var hi: Int; var frac: Float; var maxOver: Bool }
        var maps = [RowMap]()
        maps.reserveCapacity(h)
        if scale == .linear {
            for r in 0..<h { maps.append(RowMap(lo: bins - 1 - r, hi: bins - 1 - r, frac: 0, maxOver: false)) }
        } else {
            let fmin = max(logMinHz, s.binHz), fmax = s.nyquist
            let ratio = fmax / fmin
            func pos(_ t: Double) -> Double { fmin * pow(ratio, t) / s.binHz }
            for r in 0..<h {
                let tTop = 1 - Double(r) / Double(h)
                let tBot = 1 - Double(r + 1) / Double(h)
                let lo = pos(tBot), hi = pos(tTop)
                if hi - lo < 1.5 {
                    let c = pos((tTop + tBot) / 2)
                    let i = min(max(Int(c), 0), bins - 1)
                    maps.append(RowMap(lo: i, hi: min(i + 1, bins - 1), frac: Float(c - Double(i)), maxOver: false))
                } else {
                    let a = min(max(Int(lo.rounded()), 0), bins - 1)
                    let b = min(max(Int(hi.rounded()), a), bins - 1)
                    maps.append(RowMap(lo: a, hi: b, frac: 0, maxOver: true))
                }
            }
        }

        s.data.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                for col in 0..<w {
                    let base = col * bins
                    for r in 0..<h {
                        let m = maps[r]
                        let v: UInt8
                        if m.maxOver {
                            var mx: UInt8 = 0
                            for b in m.lo...m.hi { mx = max(mx, src[base + b]) }
                            v = mx
                        } else if m.lo == m.hi {
                            v = src[base + m.lo]
                        } else {
                            let a = Float(src[base + m.lo]), b = Float(src[base + m.hi])
                            v = UInt8(a + (b - a) * m.frac)
                        }
                        dst[r * w + col] = lut[Int(v)]
                    }
                }
            }
        }

        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
