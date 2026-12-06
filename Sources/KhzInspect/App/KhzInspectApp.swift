import AppKit
import SwiftUI

@main
enum Entry {
    static func main() {
        // `KhzInspect --analyze <files…>` prints the analysis without opening a window.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--analyze") {
            CLI.run(paths: Array(args[(i + 1)...]))
            exit(0)
        }
        // `KhzInspect --snapshot <file> <out.png> [log]` renders the detail view offscreen.
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
            MainActor.assumeIsolated {
                CLI.snapshot(file: args[i + 1], out: args[i + 2], log: args.count > i + 3)
            }
            exit(0)
        }
        KhzInspectApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppModel.shared.add(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct KhzInspectApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("KhzInspect", id: "main") {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1240, height: 800)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.openPanel() }
                    .keyboardShortcut("o")
                Divider()
                Button("Export Spectrogram…") { model.exportSelected() }
                    .keyboardShortcut("e")
                    .disabled(model.selectedTrack?.spectrograms == nil)
            }
            CommandGroup(after: .toolbar) {
                Picker("Channel", selection: $model.channel) {
                    Text("Mix").tag(ChannelMode.mix).keyboardShortcut("1")
                    Text("Left").tag(ChannelMode.left).keyboardShortcut("2")
                    Text("Right").tag(ChannelMode.right).keyboardShortcut("3")
                }
                Button(model.scale == .linear ? "Logarithmic Frequency Scale" : "Linear Frequency Scale") {
                    model.scale = model.scale == .linear ? .log : .linear
                }
                .keyboardShortcut("l")
                Divider()
            }
        }
    }
}

enum CLI {
    @MainActor
    static func snapshot(file: String, out: String, log: Bool) {
        let url = URL(fileURLWithPath: file)
        guard let r = try? Analyzer.analyze(url: url, progress: { _ in }) else { print("analysis failed"); return }
        let model = AppModel.shared
        model.scale = log ? .log : .linear
        let track = Track(url: url)
        track.apply(r)
        let view = TrackDetail(track: track)
            .environment(model)
            .environment(\.colorScheme, .dark)
            .frame(width: 1100, height: 720)
            .background(Color(white: 0.12))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: out))
        print("wrote \(out)")
    }

    static func run(paths: [String]) {
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let t0 = Date()
            do {
                let r = try Analyzer.analyze(url: url) { _ in }
                let l = r.loudness, s = r.spectrum
                print("""
                \(url.lastPathComponent)
                  \(r.info.fullSummary.joined(separator: " · "))
                  Integrated \(Fmt.num(l.integrated)) LUFS · LRA \(Fmt.num(l.range)) LU · max M \(Fmt.num(l.maxMomentary)) · max S \(Fmt.num(l.maxShortTerm))
                  True peak \(Fmt.num(l.truePeak, 2, signed: true)) dBTP · sample peak \(Fmt.num(l.samplePeak, 2, signed: true)) dBFS · clipped \(l.clippedSamples)
                  Highest \(Fmt.hz(s.cutoffHz)) (drop \(s.dropDB.map { Fmt.num($0) } ?? "–") dB) · \(s.verdict)
                  analysed in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s
                """)
            } catch {
                print("\(url.lastPathComponent): error – \(error.localizedDescription)")
            }
        }
    }
}
