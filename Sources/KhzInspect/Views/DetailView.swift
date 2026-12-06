import SwiftUI

struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let track = model.selectedTrack {
                TrackDetail(track: track)
            } else {
                EmptyStateView()
            }
        }
        .modifier(DetailToolbarModifier())
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Toolbar controls, right-aligned. On macOS 26 each control gets its own glass
/// group; older systems keep the window title and get separate, padded items.
struct DetailToolbarModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .toolbar { GlassToolbar() }
                .toolbar(removing: .title)
        } else {
            content.toolbar { ClassicToolbar() }
        }
    }
}

@available(macOS 26.0, *)
private struct GlassToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarSpacer(.flexible, placement: .automatic) // keep controls on the trailing edge
        ToolbarItem(placement: .automatic) { ChannelPicker() }
        ToolbarSpacer(.fixed, placement: .automatic)
        ToolbarItem(placement: .automatic) { ScalePicker().padding(.leading, 10) }
        ToolbarSpacer(.fixed, placement: .automatic)
        ToolbarItem(placement: .automatic) { DisplayMenu().padding(.leading, 6) }
        ToolbarItem(placement: .automatic) { ExportButton() }
    }
}

private struct ClassicToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .automatic) { ChannelPicker().padding(.trailing, 10) }
        ToolbarItem(placement: .automatic) { ScalePicker().padding(.trailing, 10) }
        ToolbarItem(placement: .automatic) { DisplayMenu() }
        ToolbarItem(placement: .automatic) { ExportButton() }
    }
}

private struct ChannelPicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Picker("Channel", selection: $model.channel) {
            ForEach(ChannelMode.allCases) { Text($0.rawValue).frame(minWidth: 24).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(model.selectedTrack?.spectrograms?[.left] == nil)
        .help("Channel: mix, left or right (⌘1 / ⌘2 / ⌘3)")
    }
}

private struct ScalePicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Picker("Scale", selection: $model.scale) {
            ForEach(FreqScale.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Frequency scale (⌘L)")
    }
}

private struct DisplayMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Palette", selection: $model.palette) {
                ForEach(Palette.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Range", selection: $model.floorDB) {
                ForEach([-90.0, -100, -120, -140], id: \.self) { Text("\(Int($0)) dB").tag($0) }
            }
        } label: {
            Label("Display", systemImage: "paintpalette")
        }
        .help("Palette and dynamic range")
    }
}

private struct ExportButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.exportSelected() } label: {
            Label("Export PNG", systemImage: "square.and.arrow.up")
        }
        .disabled(model.selectedTrack?.spectrograms == nil)
        .help("Export spectrogram as PNG (⌘E)")
    }
}

struct TrackDetail: View {
    @Environment(AppModel.self) private var model
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            spectrogramCard
            StatsGrid(track: track)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 18)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(track.name)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if let info = track.info {
                HStack(spacing: 6) {
                    ForEach(Array(info.fullSummary.enumerated()), id: \.offset) { i, item in
                        Text(item)
                            .font(.system(size: 11, weight: i == 0 ? .semibold : .medium).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(i == 0 ? 0.14 : 0.07), in: Capsule())
                            .foregroundStyle(i == 0 ? .primary : .secondary)
                    }
                }
            } else {
                Text(track.url.path)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
    }

    private var spectrogramCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black)
            if let spec = track.spectrogram(for: model.channel),
               let img = track.image(channel: model.channel, scale: model.scale, palette: model.palette, floorDB: model.floorDB) {
                SpectrogramPanel(spec: spec, image: img, scale: model.scale, palette: model.palette, floorDB: model.floorDB, interactive: true,
                                 cutoffHz: track.spectrum?.cutoffHz, cutoffColor: track.spectrum?.level.color ?? .white)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
                    .padding(.horizontal, 6)
            } else {
                switch track.state {
                case .failed(let msg):
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28, weight: .light))
                        Text("Couldn't read this file").font(.headline)
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.secondary)
                default:
                    VStack(spacing: 12) {
                        ProgressView(value: track.progress)
                            .progressViewStyle(.linear)
                            .frame(width: 220)
                        Text(track.state == .queued ? "Waiting…" : "Analysing… \(Int(track.progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08))
        )
        .frame(minHeight: 280)
    }
}

struct EmptyStateView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                    .frame(width: 120, height: 120)
                Image(systemName: "waveform")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(
                        LinearGradient(colors: [Color(red: 1, green: 0.8, blue: 0.3), Color(red: 0.9, green: 0.2, blue: 0.4), Color(red: 0.45, green: 0.15, blue: 0.7)],
                                       startPoint: .bottom, endPoint: .top)
                    )
            }
            VStack(spacing: 6) {
                Text("Drop audio to inspect")
                    .font(.system(size: 18, weight: .semibold))
                Text("WAV · FLAC · AIFF · ALAC · MP3 · AAC — files or whole folders")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Open Files…") { model.openPanel() }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
