import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Track: Identifiable {
    enum State: Equatable { case queued, analyzing, done, failed(String) }

    let id = UUID()
    let url: URL
    let name: String
    var state: State = .queued
    var progress: Double = 0
    var info: AudioInfo?
    var loudness: LoudnessStats?
    var spectrum: SpectrumStats?
    var spectrograms: [ChannelMode: Spectrogram]?

    @ObservationIgnored var lastUsed = Date.distantPast
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored private var cachedImage: (key: String, image: CGImage)?

    init(url: URL) {
        self.url = url
        self.name = url.deletingPathExtension().lastPathComponent
    }

    func apply(_ r: AnalysisResult) {
        info = r.info
        loudness = r.loudness
        spectrum = r.spectrum
        spectrograms = r.spectrograms
        cachedImage = nil
        state = .done
    }

    func dropSpectrograms() {
        spectrograms = nil
        cachedImage = nil
    }

    func spectrogram(for channel: ChannelMode) -> Spectrogram? {
        spectrograms?[channel] ?? spectrograms?[.mix]
    }

    func image(channel: ChannelMode, scale: FreqScale, palette: Palette, floorDB: Double) -> CGImage? {
        guard let spec = spectrogram(for: channel) else { return nil }
        let key = "\(ObjectIdentifier(spec).hashValue)-\(scale)-\(palette)-\(floorDB)"
        if let c = cachedImage, c.key == key { return c.image }
        guard let img = SpectrogramRenderer.image(spec, scale: scale, palette: palette, floorDB: floorDB) else { return nil }
        cachedImage = (key, img)
        return img
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var tracks: [Track] = []
    var selection: Track.ID?
    var channel: ChannelMode = .mix
    var scale: FreqScale = .linear
    var palette: Palette = .classic
    var floorDB: Double = -120

    @ObservationIgnored private var running = 0
    private let maxConcurrent = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    private let keepSpectrograms = 10

    var selectedTrack: Track? { tracks.first { $0.id == selection } }

    // MARK: Adding / removing

    func add(_ urls: [URL]) {
        var files: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                var found: [URL] = []
                while let f = e?.nextObject() as? URL { if Self.isAudio(f) { found.append(f) } }
                files += found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else if Self.isAudio(url) {
                files.append(url)
            }
        }
        var known = Set(tracks.map { $0.url.standardizedFileURL })
        let new = files.filter { known.insert($0.standardizedFileURL).inserted }.map(Track.init)
        guard !new.isEmpty else {
            // Re-dropping a known file just selects it.
            if let f = files.first, let t = tracks.first(where: { $0.url.standardizedFileURL == f.standardizedFileURL }) {
                select(t.id)
            }
            return
        }
        tracks += new
        select(new[0].id)
        schedule()
    }

    static func isAudio(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .audio)
    }

    func remove(_ ids: Set<Track.ID>) {
        guard !ids.isEmpty else { return }
        let idx = tracks.firstIndex { ids.contains($0.id) } ?? 0
        for t in tracks where ids.contains(t.id) { t.task?.cancel() }
        tracks.removeAll { ids.contains($0.id) }
        if let s = selection, ids.contains(s) {
            selection = tracks.isEmpty ? nil : tracks[min(idx, tracks.count - 1)].id
            selectionChanged()
        }
    }

    func removeAll() { remove(Set(tracks.map(\.id))) }

    func select(_ id: Track.ID) {
        selection = id
        selectionChanged()
    }

    func selectionChanged() {
        guard let t = selectedTrack else { return }
        t.lastUsed = Date()
        if t.state == .done && t.spectrograms == nil {
            t.state = .queued
        }
        schedule()
    }

    func reanalyze(_ t: Track) {
        guard t.state != .analyzing else { return }
        t.state = .queued
        schedule()
    }

    // MARK: Analysis queue

    private func schedule() {
        while running < maxConcurrent {
            let sel = selectedTrack
            guard let next = (sel?.state == .queued ? sel : nil) ?? tracks.first(where: { $0.state == .queued }) else { return }
            start(next)
        }
    }

    private func start(_ t: Track) {
        running += 1
        t.state = .analyzing
        t.progress = 0
        let url = t.url
        t.task = Task.detached(priority: .userInitiated) { [weak self] in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let result: Result<AnalysisResult, Error>
            do {
                result = .success(try Analyzer.analyze(url: url) { p in
                    Task { @MainActor in t.progress = p }
                })
            } catch {
                result = .failure(error)
            }
            await self?.finish(t, result)
        }
    }

    private func finish(_ t: Track, _ result: Result<AnalysisResult, Error>) {
        running -= 1
        t.task = nil
        if tracks.contains(where: { $0 === t }) {
            switch result {
            case .success(let r):
                t.apply(r)
                if t.id != selection { t.lastUsed = Date() }
            case .failure(let e):
                t.state = e is CancellationError ? .queued : .failed(e.localizedDescription)
            }
            evictIfNeeded()
        }
        schedule()
    }

    /// Keeps memory bounded: only the most recently used spectrograms stay resident.
    private func evictIfNeeded() {
        var holders = tracks.filter { $0.spectrograms != nil && $0.id != selection }
        let limit = keepSpectrograms - (selectedTrack?.spectrograms != nil ? 1 : 0)
        guard holders.count > limit else { return }
        holders.sort { $0.lastUsed < $1.lastUsed }
        for t in holders.prefix(holders.count - limit) { t.dropSpectrograms() }
    }

    // MARK: Panels

    func openPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowedContentTypes = [.audio, .folder]
        p.message = "Choose audio files or folders to inspect"
        if p.runModal() == .OK { add(p.urls) }
    }

    func exportSelected() {
        guard let t = selectedTrack, t.spectrograms != nil,
              let png = ExportRenderer.png(track: t, model: self) else { NSSound.beep(); return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.png]
        p.nameFieldStringValue = "\(t.name) – spectrum.png"
        if p.runModal() == .OK, let url = p.url {
            try? png.write(to: url)
        }
    }
}
