import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 280, max: 420)
        } detail: {
            DetailView()
        }
        .navigationTitle(model.selectedTrack?.name ?? "KhzInspect")
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(6)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                trackRows
            } header: {
                if !model.tracks.isEmpty {
                    Text("Songs")
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: model.selection) { model.selectionChanged() }
        .onDeleteCommand { if let s = model.selection { model.remove([s]) } }
        .overlay {
            if model.tracks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 26, weight: .light))
                    Text("Drop files or folders")
                        .font(.callout)
                }
                .foregroundStyle(.tertiary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                Button { model.openPanel() } label: { Image(systemName: "plus") }
                    .help("Add files (⌘O)")
                Button { if let s = model.selection { model.remove([s]) } } label: { Image(systemName: "minus") }
                    .disabled(model.selection == nil)
                    .help("Remove selected (⌫)")
                Spacer()
                if !model.tracks.isEmpty {
                    Text("\(model.tracks.count) file\(model.tracks.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Menu {
                        Button("Remove All", role: .destructive) { model.removeAll() }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var trackRows: some View {
        ForEach(model.tracks) { track in
            TrackRow(track: track)
                .tag(track.id)
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) }
                    Button("Analyse Again") { model.reanalyze(track) }
                    Divider()
                    Button("Remove", role: .destructive) { model.remove([track.id]) }
                }
        }
    }
}

struct TrackRow: View {
    let track: Track

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(track.info?.shortSummary ?? track.url.pathExtension.uppercased())
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            badge
        }
        .padding(.vertical, 3)
        .help(track.url.path)
    }

    @ViewBuilder private var badge: some View {
        switch track.state {
        case .analyzing:
            ProgressView(value: track.progress)
                .progressViewStyle(.circular)
                .controlSize(.mini)
        case .queued where track.spectrum == nil:
            Image(systemName: "clock")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        case .failed(let msg):
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .help(msg)
        default:
            if let s = track.spectrum {
                Text(String(format: "%.1fk", s.cutoffHz / 1000))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(s.level.color)
                    .background(s.level.color.opacity(0.16), in: Capsule())
                    .help(s.verdict)
            }
        }
    }
}

extension VerdictLevel {
    var color: Color {
        switch self {
        case .good: return Color(red: 0.35, green: 0.85, blue: 0.55)
        case .warning: return Color(red: 1.0, green: 0.62, blue: 0.25)
        case .neutral: return Color(white: 0.75)
        }
    }
}
