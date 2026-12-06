import SwiftUI

struct StatsGrid: View {
    let track: Track

    var body: some View {
        let items = tiles
        // One row when there is room, otherwise two rows of three.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.title) { i, m in
                    MetricTile(metric: m)
                        .frame(minWidth: i == 0 ? 240 : 168)
                        .layoutPriority(i == 0 ? 1 : 0)
                }
            }
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow { ForEach(items.prefix(3), id: \.title) { MetricTile(metric: $0) } }
                GridRow { ForEach(items.suffix(from: 3), id: \.title) { MetricTile(metric: $0) } }
            }
        }
        .animation(.easeOut(duration: 0.2), value: track.loudness == nil)
    }

    private var clipCaption: String? {
        guard let l = track.loudness else { return nil }
        if track.info?.isLossless == false { return "Decoder clamps at 0 dBFS" }
        return l.clippedSamples == 0 ? "None at 0 dBFS" : "Samples at 0 dBFS"
    }

    private var tiles: [Metric] {
        let l = track.loudness, s = track.spectrum
        let tpTint: Color? = l.map { $0.truePeak > 0 ? .red : $0.truePeak > -1 ? .orange : nil } ?? nil
        return [
            Metric(title: "Highest freq", icon: "waveform.path.ecg",
                   value: s.map { String(format: "%.1f", $0.cutoffHz / 1000) }, unit: "kHz",
                   caption: s?.verdict, tint: s?.level.color, captionTint: s?.level.color,
                   help: s.map { "Real content stops at \(Fmt.hz($0.cutoffHz)). The scale goes up to \(Fmt.hz($0.nyquist)), the most a \(track.info?.sampleRateText ?? "") file can hold (half the sample rate). Above the marker there is only noise or silence." }),
            Metric(title: "Integrated", icon: "speaker.wave.2",
                   value: l.map { Fmt.num($0.integrated) }, unit: "LUFS",
                   caption: l.map { "Short-term max \(Fmt.num($0.maxShortTerm)) LUFS" }),
            Metric(title: "True peak", icon: "chart.line.uptrend.xyaxis",
                   value: l.map { Fmt.num($0.truePeak, 1, signed: true) }, unit: "dBTP",
                   caption: l.map { "Sample \(Fmt.num($0.samplePeak, 1, signed: true)) dBFS" }, tint: tpTint),
            Metric(title: "Loudness range", icon: "arrow.up.and.down",
                   value: l.map { Fmt.num($0.range) }, unit: "LU",
                   caption: l.map { "Momentary max \(Fmt.num($0.maxMomentary)) LUFS" }),
            Metric(title: "PLR", icon: "dial.medium",
                   value: l?.plr.map { Fmt.num($0) }, unit: "dB",
                   caption: "Peak-to-loudness ratio"),
            Metric(title: "Clipping", icon: "exclamationmark.triangle",
                   value: l.map { "\($0.clippedSamples)" }, unit: "samples",
                   caption: clipCaption,
                   tint: (l?.clippedSamples ?? 0) > 0 ? .orange : nil),
        ]
    }
}

struct Metric {
    var title: String
    var icon: String
    var value: String?
    var unit: String
    var caption: String?
    var tint: Color? = nil
    var captionTint: Color? = nil
    var help: String? = nil
}

struct MetricTile: View {
    let metric: Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(metric.title.uppercased(), systemImage: metric.icon)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
                .labelStyle(TightLabel())
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(metric.value ?? "––")
                    .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(metric.tint ?? .primary)
                    .redacted(reason: metric.value == nil ? .placeholder : [])
                    .contentTransition(.numericText())
                Text(metric.unit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(metric.caption ?? " ")
                .font(.system(size: 10.5))
                .foregroundStyle(metric.captionTint ?? Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(metric.help ?? metric.caption ?? "")
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}
