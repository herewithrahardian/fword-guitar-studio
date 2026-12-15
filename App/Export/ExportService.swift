import FWordCore
import SwiftUI
import UIKit

enum ExportFormat: String, CaseIterable, Identifiable {
    case midi, musicXML, pdf, wav
    var id: String { rawValue }
    var title: String {
        switch self {
        case .midi: "MIDI (.mid)"
        case .musicXML: "MusicXML (.musicxml)"
        case .pdf: "PDF (score + TAB)"
        case .wav: "WAV (guitar only)"
        }
    }
    var fileExtension: String {
        switch self {
        case .midi: "mid"
        case .musicXML: "musicxml"
        case .pdf: "pdf"
        case .wav: "wav"
        }
    }
    var systemImage: String {
        switch self {
        case .midi: "pianokeys"
        case .musicXML: "music.note.list"
        case .pdf: "doc.richtext"
        case .wav: "waveform"
        }
    }
}

/// Writes export files for the composition that is currently open. Every format is generated
/// from the same Composition value, so the files match what is on screen.
enum ExportService {
    static func export(_ c: Composition, format: ExportFormat, voice: GuitarVoice) async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "\(safeFileName(c.title)).\(format.fileExtension)")
        switch format {
        case .midi:
            try MIDIExporter.export(c).write(to: url, options: .atomic)
        case .musicXML:
            try Data(MusicXMLExporter.export(c).utf8).write(to: url, options: .atomic)
        case .wav:
            let data = await Task.detached(priority: .userInitiated) { WAVExporter.export(c, voice: voice) }.value
            try data.write(to: url, options: .atomic)
        case .pdf:
            try await MainActor.run { try renderPDF(c, to: url) }
        }
        return url
    }

    static func safeFileName(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = String(s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "F WORD Song" : "F WORD - \(cleaned)"
    }

    /// Vector PDF (US Letter) of the score and TAB, paginated by systems.
    @MainActor
    static func renderPDF(_ c: Composition, to url: URL) throws {
        let page = CGSize(width: 612, height: 792)
        let margin: CGFloat = 40
        let layout = NotationLayout(composition: c, availableWidth: Double(page.width - margin * 2), scale: 1)
        let info = ScoreHeaderInfo(c)
        let firstPageHeader: CGFloat = 56
        let footer: CGFloat = 20
        var pages: [[LayoutSystem]] = []
        var current: [LayoutSystem] = []
        var used: CGFloat = firstPageHeader
        for s in layout.systems {
            let metrics = ScoreMetrics.forSystem(s, zoom: 1)
            if used + metrics.height + 4 > page.height - margin * 2 - footer, !current.isEmpty {
                pages.append(current); current = []; used = 0
            }
            current.append(s)
            used += metrics.height + 4
        }
        if !current.isEmpty { pages.append(current) }

        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: c.title, kCGPDFContextCreator as String: "F WORD"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let subtitle = [
            "\(c.genre.displayName) · \(c.mood.displayName) · \(c.style.displayName)",
            "\(c.key.displayName) (\(c.scale.displayName)) · \(c.tempo) BPM · \(c.timeSignature.displayName) · \(c.barCount) bars",
            "\(c.guitarType.displayName) · \(c.tuning.name)\(c.capo > 0 ? " · Capo \(c.capo)" : "")",
            c.source.label
        ].joined(separator: "   |   ")
        for (i, systems) in pages.enumerated() {
            let view = PrintableScorePage(title: c.title, subtitle: subtitle, systems: systems, info: info, showTitle: i == 0,
                                          pageNumber: i + 1, songEndTick: c.totalTicks, size: page, margin: margin)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(page)
            renderer.render { _, draw in
                ctx.beginPDFPage(nil)
                draw(ctx)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
    }
}

/// UIKit share sheet for exported files.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}
