import FWordCore
import SwiftUI
import UniformTypeIdentifiers

/// Opening sheet music (MusicXML, .mxl, MIDI) from Files as an editable song: pick a file,
/// choose the part when there are several, and the song opens in the Studio with notes about
/// anything that differs from the file.
struct SheetImportFlow: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var model
    @State private var choosing: PendingSheet?
    @State private var errorMessage: String?
    @State private var working = false

    struct PendingSheet: Identifiable {
        let id = UUID()
        let data: Data
        let fileName: String
        let document: SheetDocument
    }

    /// Larger files are not sheet music; refuse them before reading.
    private static let maxBytes = 20 * 1024 * 1024

    func body(content: Content) -> some View {
        content
            // Any file can be picked: unsupported ones (Guitar Pro, PDF, photos) get an explanation.
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { read(url) }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .confirmationDialog("Which part should open?", isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                                titleVisibility: .visible, presenting: choosing) { pending in
                ForEach(pending.document.parts.filter { $0.noteCount > 0 }) { part in
                    Button(partLabel(part, recommended: part.id == pending.document.recommendedPartID)) {
                        finish(pending.data, fileName: pending.fileName, partID: part.id)
                    }
                }
            } message: { pending in
                Text("“\(pending.document.title ?? pending.fileName)” has several parts. F WORD edits one guitar line.")
            }
            .alert("Import sheet", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .overlay {
                if working {
                    ProgressView("Reading sheet…")
                        .padding(20)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                }
            }
    }

    private func partLabel(_ part: SheetPart, recommended: Bool) -> String {
        var text = "\(part.name) · \(part.noteCount) notes"
        if part.hasTab { text += " · TAB" }
        if recommended { text += " (suggested)" }
        return text
    }

    private func read(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maxBytes else {
                errorMessage = "“\(name)” is \(size / 1_048_576) MB. Sheet files are much smaller; is it an audio or video file?"
                return
            }
            let data = try Data(contentsOf: url)
            working = true
            Task {
                do {
                    let doc = try await Task.detached(priority: .userInitiated) { try SheetImporter.inspect(data, fileName: name) }.value
                    working = false
                    if doc.parts.filter({ $0.noteCount > 0 }).count > 1 {
                        choosing = PendingSheet(data: data, fileName: name, document: doc)
                    } else {
                        finish(data, fileName: name, partID: nil)
                    }
                } catch {
                    working = false
                    errorMessage = describeError(error)
                }
            }
        } catch {
            errorMessage = "“\(name)” could not be read: \(error.localizedDescription)"
        }
    }

    private func finish(_ data: Data, fileName: String, partID: String?) {
        working = true
        Task {
            defer { working = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try SheetImporter.importSheet(data, fileName: fileName, partID: partID)
                }.value
                var composition = result.composition
                composition.sourceDetail = "Imported from \(fileName) (\(result.format.displayName), part “\(result.partName)”)."
                model.open(composition, recordID: nil, warnings: result.warnings, unsaved: true)
            } catch {
                errorMessage = describeError(error)
            }
        }
    }
}

extension View {
    func sheetImporter(isPresented: Binding<Bool>) -> some View {
        modifier(SheetImportFlow(isPresented: isPresented))
    }
}
