import Foundation

enum ChannelMode: String, CaseIterable, Identifiable, Sendable {
    case mix = "Mix", left = "L", right = "R"
    var id: String { rawValue }
}

enum FreqScale: String, CaseIterable, Identifiable, Sendable {
    case linear = "Linear", log = "Log"
    var id: String { rawValue }
}

struct AudioInfo: Sendable {
    var codec: String
    var sampleRate: Double
    var bitDepth: Int?
    var isFloat: Bool
    var channels: Int
    var duration: Double
    var fileSize: Int64
    var isLossless: Bool

    var bitrate: Double? { duration > 0 ? Double(fileSize) * 8 / duration : nil }

    var sampleRateText: String {
        let k = sampleRate / 1000
        return k.rounded() == k ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)
    }

    var channelText: String {
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(channels) ch"
        }
    }

    var bitDepthText: String? {
        if isFloat { return "\(bitDepth ?? 32)-bit float" }
        if let b = bitDepth, b > 0 { return "\(b)-bit" }
        return nil
    }

    var bitrateText: String? {
        guard let b = bitrate else { return nil }
        return "\(Int((b / 1000).rounded())) kbps"
    }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    /// Short line for the sidebar.
    var shortSummary: String {
        [codec, sampleRateText, bitDepthText ?? bitrateText].compactMap { $0 }.joined(separator: " · ")
    }

    var fullSummary: [String] {
        [codec, sampleRateText, bitDepthText, channelText, Fmt.time(duration), fileSizeText, bitrateText]
            .compactMap { $0 }
    }
}

struct LoudnessStats: Sendable {
    var integrated: Double      // LUFS
    var range: Double           // LU
    var maxMomentary: Double    // LUFS
    var maxShortTerm: Double    // LUFS
    var truePeak: Double        // dBTP
    var samplePeak: Double      // dBFS
    var clippedSamples: Int

    var plr: Double? {
        guard integrated.isFinite, truePeak.isFinite else { return nil }
        return truePeak - integrated
    }
}

enum VerdictLevel: Sendable { case good, warning, neutral }

struct SpectrumStats: Sendable {
    var cutoffHz: Double
    var nyquist: Double
    var dropDB: Double?
    var verdict: String
    var level: VerdictLevel
}

struct AnalysisResult: @unchecked Sendable {
    var info: AudioInfo
    var loudness: LoudnessStats
    var spectrum: SpectrumStats
    var spectrograms: [ChannelMode: Spectrogram]
    var averageSpectrum: [Double]   // typical level per bin, dB
}

/// Quantised spectrogram, column-major (`col * bins + bin`), bin 0 = DC.
final class Spectrogram: @unchecked Sendable {
    static let minDB: Float = -140
    static let maxDB: Float = 0

    let columns: Int
    let bins: Int
    let sampleRate: Double
    let duration: Double
    let data: [UInt8]

    init(columns: Int, bins: Int, sampleRate: Double, duration: Double, data: [UInt8]) {
        self.columns = columns
        self.bins = bins
        self.sampleRate = sampleRate
        self.duration = duration
        self.data = data
    }

    var nyquist: Double { sampleRate / 2 }
    var binHz: Double { nyquist / Double(bins) }

    func db(col: Int, bin: Int) -> Double {
        let c = min(max(col, 0), columns - 1)
        let b = min(max(bin, 0), bins - 1)
        let q = Double(data[c * bins + b])
        return Double(Self.minDB) + q / 255 * Double(Self.maxDB - Self.minDB)
    }

    /// Per-bin mean level in dB over the non-silent columns. Averaging in dB
    /// (rather than power) reflects the visible ceiling instead of being
    /// dominated by a few bright transients.
    func typicalSpectrumDB() -> [Double] {
        let scale = Double(Self.maxDB - Self.minDB) / 255
        let refLo = max(1, Int(1000 / binHz)), refHi = min(bins, Int(4000 / binHz))
        var sum = [Double](repeating: 0, count: bins)
        var used = 0
        data.withUnsafeBufferPointer { d in
            for c in 0..<columns {
                let base = c * bins
                var mid = 0
                for b in refLo..<refHi { mid += Int(d[base + b]) }
                let midDB = Double(Self.minDB) + Double(mid) / Double(max(refHi - refLo, 1)) * scale
                if midDB < -100 { continue } // skip silence / fade tails
                for b in 0..<bins { sum[b] += Double(d[base + b]) }
                used += 1
            }
        }
        guard used > 0 else { return [Double](repeating: Double(Self.minDB), count: bins) }
        return sum.map { Double(Self.minDB) + $0 / Double(used) * scale }
    }
}

enum Fmt {
    static func time(_ s: Double, tenths: Bool = false) -> String {
        guard s.isFinite, s >= 0 else { return "–" }
        let m = Int(s) / 60
        let sec = s - Double(m * 60)
        if tenths { return String(format: "%d:%04.1f", m, sec) }
        return String(format: "%d:%02d", m, Int(sec))
    }

    static func num(_ v: Double, _ digits: Int = 1, signed: Bool = false) -> String {
        guard v.isFinite else { return "–" }
        var s = String(format: "%.\(digits)f", v)
        if s.hasPrefix("-"), Double(s) == 0 { s.removeFirst() } // no "−0.0"
        if signed && Double(s)! > 0 { return "+" + s }
        return s.replacingOccurrences(of: "-", with: "−")
    }

    static func hz(_ f: Double) -> String {
        f >= 1000 ? String(format: f >= 10000 ? "%.1f kHz" : "%.2f kHz", f / 1000) : String(format: "%.0f Hz", f)
    }
}
