import AVFoundation
import Accelerate

enum AnalyzerError: LocalizedError {
    case empty, setup
    var errorDescription: String? {
        switch self {
        case .empty: return "The file contains no audio."
        case .setup: return "Could not initialise the analyser."
        }
    }
}

enum Analyzer {
    static let columns = 2048
    static let log2n = 12          // 4096-point FFT

    /// Decodes the file once, streaming, and computes everything in that pass.
    static func analyze(url: URL, progress: @escaping @Sendable (Double) -> Void) throws -> AnalysisResult {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = file.processingFormat
        let sr = fmt.sampleRate
        let channels = Int(fmt.channelCount)
        let total = Int(max(file.length, 0))
        guard total > 0, channels > 0 else { throw AnalyzerError.empty }

        let n = 1 << log2n
        guard let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2)) else { throw AnalyzerError.setup }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_DENORM))

        func makeSTFT() -> STFTAccumulator {
            STFTAccumulator(log2n: log2n, columns: columns, totalFrames: total, setup: setup, window: window)
        }
        let mix = makeSTFT()
        let left = channels == 2 ? makeSTFT() : nil
        let right = channels == 2 ? makeSTFT() : nil
        let meter = LoudnessMeter(sampleRate: sr, channels: channels)

        let chunk: AVAudioFrameCount = 1 << 15
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { throw AnalyzerError.setup }
        var mixBuf = [Float](repeating: 0, count: Int(chunk))
        var processed = 0
        var lastReport = 0.0

        while true {
            if Task.isCancelled { throw CancellationError() }
            if file.framePosition >= file.length { break }
            do {
                try file.read(into: buf, frameCount: chunk)
            } catch {
                if processed > 0 { break } // tolerate a truncated tail
                throw error
            }
            let frames = Int(buf.frameLength)
            if frames == 0 { break }
            guard let data = buf.floatChannelData else { break }

            meter.process(data, frames: frames)

            if channels == 1 {
                mix.append(data[0], frames)
            } else {
                mixBuf.withUnsafeMutableBufferPointer { mb in
                    let m = mb.baseAddress!
                    let len = vDSP_Length(frames)
                    vDSP_vadd(data[0], 1, data[1], 1, m, 1, len)
                    for c in 2..<channels { vDSP_vadd(m, 1, data[c], 1, m, 1, len) }
                    var s = 1 / Float(channels)
                    vDSP_vsmul(m, 1, &s, m, 1, len)
                    mix.append(m, frames)
                }
                left?.append(data[0], frames)
                right?.append(data[1], frames)
            }

            processed += frames
            let p = Double(processed) / Double(total)
            if p - lastReport >= 0.02 {
                lastReport = p
                progress(min(p, 1))
            }
        }
        guard processed > 0 else { throw AnalyzerError.empty }

        let duration = Double(processed) / sr
        var info = makeInfo(file: file, url: url)
        info.duration = duration

        mix.finish(); left?.finish(); right?.finish()
        var specs: [ChannelMode: Spectrogram] = [.mix: mix.makeSpectrogram(sampleRate: sr, duration: duration)]
        if let l = left, let r = right {
            specs[.left] = l.makeSpectrogram(sampleRate: sr, duration: duration)
            specs[.right] = r.makeSpectrogram(sampleRate: sr, duration: duration)
        }

        let ltas = specs[.mix]!.typicalSpectrumDB()
        let spectrum = CutoffDetector.detect(
            spectrumDB: ltas,
            sampleRate: sr,
            lossless: info.isLossless
        )
        progress(1)
        return AnalysisResult(info: info, loudness: meter.result(), spectrum: spectrum, spectrograms: specs, averageSpectrum: ltas)
    }

    static func makeInfo(file: AVAudioFile, url: URL) -> AudioInfo {
        let asbd = file.fileFormat.streamDescription.pointee
        let ext = url.pathExtension.lowercased()
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)

        var codec: String
        var lossless = false
        var bitDepth: Int? = nil
        var isFloat = false

        func depthFromFlags(_ flags: UInt32) -> Int? {
            switch flags {
            case 1: return 16
            case 2: return 20
            case 3: return 24
            case 4: return 32
            default: return nil
            }
        }

        switch asbd.mFormatID {
        case kAudioFormatLinearPCM:
            lossless = true
            isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
            bitDepth = Int(asbd.mBitsPerChannel)
            switch ext {
            case "wav", "wave", "bwf": codec = "WAV"
            case "aif", "aiff", "aifc": codec = "AIFF"
            case "caf": codec = "CAF"
            default: codec = "PCM"
            }
        case kAudioFormatFLAC:
            codec = "FLAC"; lossless = true; bitDepth = depthFromFlags(asbd.mFormatFlags)
        case kAudioFormatAppleLossless:
            codec = "ALAC"; lossless = true; bitDepth = depthFromFlags(asbd.mFormatFlags)
        case kAudioFormatMPEGLayer3: codec = "MP3"
        case kAudioFormatMPEGLayer2: codec = "MP2"
        case kAudioFormatMPEG4AAC: codec = "AAC"
        case kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: codec = "HE-AAC"
        case kAudioFormatOpus: codec = "Opus"
        case kAudioFormatAC3: codec = "AC-3"
        case kAudioFormatEnhancedAC3: codec = "E-AC-3"
        default:
            let id = asbd.mFormatID.bigEndian
            codec = withUnsafeBytes(of: id) { String(decoding: $0, as: UTF8.self) }
                .trimmingCharacters(in: .whitespaces).uppercased()
        }

        return AudioInfo(
            codec: codec,
            sampleRate: file.fileFormat.sampleRate,
            bitDepth: bitDepth,
            isFloat: isFloat,
            channels: Int(file.fileFormat.channelCount),
            duration: 0,
            fileSize: size,
            isLossless: lossless
        )
    }
}

/// Finds the highest frequency with real content and judges whether the
/// spectrum ends in an encoder-style brick wall.
enum CutoffDetector {
    static func detect(spectrumDB db: [Double], sampleRate: Double, lossless: Bool) -> SpectrumStats {
        let bins = db.count
        let nyquist = sampleRate / 2
        let binHz = nyquist / Double(bins)
        guard bins > 16 else {
            return SpectrumStats(cutoffHz: nyquist, nyquist: nyquist, dropDB: nil, verdict: "—", level: .neutral)
        }

        // ~150 Hz moving average in dB
        let h = max(1, Int(75 / binHz))
        var ps = [Double](repeating: 0, count: bins + 1)
        for i in 0..<bins { ps[i + 1] = ps[i] + db[i] }
        let sm = (0..<bins).map { i -> Double in
            let a = max(0, i - h), b = min(bins, i + h + 1)
            return (ps[b] - ps[a]) / Double(b - a)
        }

        // Threshold relative to the track's mid-band level (~1–4 kHz), so a
        // quiet master is judged the same way as a loud one.
        let startBin = min(bins - 1, Int(1000 / binHz))
        let refEnd = min(bins, Int(4000 / binHz))
        let ref = refEnd > startBin ? sm[startBin..<refEnd].reduce(0, +) / Double(refEnd - startBin) : -40
        let threshold = min(max(ref - 50, -115), -80)

        // 1) Edge: the highest frequency where the band just below sits well
        //    above *everything* higher up (encoder low-pass / anti-alias wall
        //    followed by a flat floor, even a noisy one).
        var suffixMax = [Double](repeating: -.infinity, count: bins + 1)
        for i in stride(from: bins - 1, through: 0, by: -1) { suffixMax[i] = max(suffixMax[i + 1], sm[i]) }
        var smPS = [Double](repeating: 0, count: bins + 1)
        for i in 0..<bins { smPS[i + 1] = smPS[i] + sm[i] }
        let gapAbove = max(1, Int(300 / binHz))
        let belowLo = max(1, Int(600 / binHz)), belowHi = max(1, Int(100 / binHz))
        let edgeMin = min(bins - 1, Int(4000 / binHz))
        func contrast(_ b: Int) -> (below: Double, d: Double) {
            let below = (smPS[b - belowHi] - smPS[b - belowLo]) / Double(belowLo - belowHi)
            return (below, below - suffixMax[b + gapAbove])
        }
        var edgeBin: Int? = nil
        var edgeDrop = 0.0
        var steepness = 0.0
        if bins - gapAbove - 1 > edgeMin {
            for b in stride(from: bins - gapAbove - 1, through: edgeMin, by: -1) where contrast(b).d >= 15 {
                // Strongest contrast within the next 1.5 kHz down.
                var best = b, bestC = contrast(b)
                for c in stride(from: b - 1, through: max(edgeMin, b - Int(1500 / binHz)), by: -1) {
                    let cc = contrast(c)
                    if cc.d > bestC.d { best = c; bestC = cc }
                }
                // Edge = where the slope crosses half-way down to the floor.
                let mid = bestC.below - bestC.d / 2
                var e = best
                while e + 1 < bins, sm[e + 1] > mid { e += 1 }
                edgeBin = e
                edgeDrop = bestC.d
                let w = max(1, Int(250 / binHz))
                steepness = sm[max(0, e - w)] - sm[min(bins - 1, e + w)]
                break
            }
        }

        // 2) Otherwise: highest frequency above a level relative to the mid band.
        var cutBin = startBin
        if let e = edgeBin {
            cutBin = e
        } else {
            for b in stride(from: bins - 1, through: startBin, by: -1) where sm[b] > threshold {
                cutBin = b
                break
            }
        }
        let cutoff = min(Double(cutBin + 1) * binHz, nyquist)
        let drop: Double? = edgeBin == nil ? nil : edgeDrop
        let sharp = edgeDrop >= 15 && steepness >= 10
        let nearNyquist = cutoff >= nyquist * 0.94

        let verdict: String
        let level: VerdictLevel
        if !lossless {
            verdict = "Lossy · \(estimate(cutoff)) cutoff"
            level = cutoff < 16_500 ? .warning : .neutral
        } else if sampleRate >= 88_200 && cutoff < 24_500 && sharp {
            verdict = "Likely upsampled (44.1/48k source)"
            level = .warning
        } else if cutoff >= 20_500 || nearNyquist {
            verdict = "Full bandwidth"
            level = .good
        } else if sharp {
            verdict = "Possible \(estimate(cutoff)) transcode"
            level = .warning
        } else {
            verdict = "Soft roll-off"
            level = .neutral
        }
        return SpectrumStats(cutoffHz: cutoff, nyquist: nyquist, dropDB: drop, verdict: verdict, level: level)
    }

    static func estimate(_ cutoff: Double) -> String {
        switch cutoff {
        case ..<11_500: return "≤64 kbps"
        case ..<14_500: return "~96 kbps"
        case ..<16_500: return "~128 kbps"
        case ..<18_500: return "~160–192 kbps"
        case ..<19_800: return "~224–256 kbps"
        case ..<20_800: return "~320 kbps"
        default: return "high-bitrate"
        }
    }
}
