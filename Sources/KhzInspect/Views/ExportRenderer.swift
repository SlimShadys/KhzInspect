import AppKit
import SwiftUI

@MainActor
enum ExportRenderer {
    static func png(track: Track, model: AppModel) -> Data? {
        guard let spec = track.spectrogram(for: model.channel),
              let img = track.image(channel: model.channel, scale: model.scale, palette: model.palette, floorDB: model.floorDB)
        else { return nil }

        let view = ExportView(track: track, spec: spec, image: img, model: model)
            .frame(width: 1600, height: 1000)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}

private struct ExportView: View {
    let track: Track
    let spec: Spectrogram
    let image: CGImage
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(track.name).font(.system(size: 22, weight: .semibold))
                Spacer()
                Text("KhzInspect").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
            }
            Text(([track.info?.fullSummary.joined(separator: " · ")] + [model.channel == .mix ? "Mix" : "Channel \(model.channel.rawValue)"])
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
            SpectrogramPanel(spec: spec, image: image, scale: model.scale, palette: model.palette, floorDB: model.floorDB, interactive: false,
                             cutoffHz: track.spectrum?.cutoffHz, cutoffColor: track.spectrum?.level.color ?? .white)
            if let l = track.loudness, let s = track.spectrum {
                Text("Highest \(Fmt.hz(s.cutoffHz)) (\(s.verdict))   ·   \(Fmt.num(l.integrated)) LUFS   ·   \(Fmt.num(l.truePeak, 1, signed: true)) dBTP   ·   LRA \(Fmt.num(l.range)) LU")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(28)
        .background(Color.black)
        .foregroundStyle(.white)
    }
}
