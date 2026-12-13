import AppKit
import Quartz
import SwiftUI
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// A stable source index is meaningful only for the exact file that was loaded.
struct ReportPreview: View {
    let url: URL
    var expectedDigest: String? = nil
    var link: ReportIntervalLink? = nil
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source?
    @State private var problem: String?
    @State private var original = false
    @State private var exported: URL?
    @State private var showingExport = false

    private struct Source: Sendable {
        let table: ReportTable
        let digest: String
        let memory: ReportTableMemory
    }

    private var isTable: Bool { ["csv", "tsv"].contains(url.pathExtension.lowercased()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                ReportCollectionButton(source: url) { file in ReportPreview(url: file) }
                if let exported {
                    Button("Preview Saved Report") { showingExport = true }
                        .sheet(isPresented: $showingExport) { ReportPreview(url: exported) }
                }
                if source != nil { Toggle("Original file", isOn: $original).toggleStyle(.button) }
                Button("Done") { if let close { close() } else { dismiss() } }.keyboardShortcut(.cancelAction)
            }
            if let problem { Text(problem).foregroundStyle(.secondary).textSelection(.enabled) }
            if !isTable || problem != nil {
                OriginalReportView(url: url)
            } else if let source {
                ZStack {
                    NativeReportTable(url: url, table: source.table, digest: source.digest, memory: source.memory,
                                      exported: $exported, link: link)
                        .opacity(original ? 0 : 1).allowsHitTesting(!original).accessibilityHidden(original)
                    if original { OriginalReportView(url: url) }
                }
            } else {
                ProgressView("Reading table…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .frame(minWidth: 680, idealWidth: 910, minHeight: 420, idealHeight: 570)
        .task(id: url) {
            guard isTable else { return }
            do {
                let loaded = try await Self.load(url)
                guard expectedDigest == nil || expectedDigest == loaded.digest else {
                    problem = "The table differs from its saved record. Navigation and table export are disabled."
                    return
                }
                source = loaded
            }
            catch is CancellationError {}
            catch { problem = error.localizedDescription }
        }
    }

    @concurrent private static func load(_ url: URL) async throws -> Source {
        let digest = try ProvenanceFileHasher.sha256(of: url, cancellationCheck: { try Task.checkCancellation() })
        let table = try ReportTable(contentsOf: url)
        guard try ProvenanceFileHasher.sha256(of: url) == digest else { throw ReportTableError.invalidRow }
        return Source(table: table, digest: digest, memory: ReportTableMemory(url: url))
    }
}

private struct OriginalReportView: NSViewControllerRepresentable {
    let url: URL

    func makeNSViewController(context: Context) -> QuickLookPreviewController {
        let controller = QuickLookPreviewController(url: url)
        controller.view.frame = NSRect(x: 0, y: 0, width: 800, height: 480)
        controller.endContent(at: controller.view.bottomAnchor)
        controller.view.layoutSubtreeIfNeeded()
        do {
            try controller.readFile()
            switch controller.content {
            case .text(let text): controller.showText(text)
            case .pdf(let pdf): controller.showPDF(pdf)
            case .quickLook: try controller.showQuickLookView { QLPreviewView(frame: $0, style: .normal) }
            case nil: throw QuickLookPreviewError.notDrawable(url.lastPathComponent)
            }
        } catch {
            let label = NSTextField(wrappingLabelWithString: error.localizedDescription)
            label.frame = controller.view.bounds
            label.autoresizingMask = [.width, .height]
            controller.view.addSubview(label)
        }
        return controller
    }

    func updateNSViewController(_ controller: QuickLookPreviewController, context: Context) {}
    static func dismantleNSViewController(_ controller: QuickLookPreviewController, coordinator: ()) {
        controller.closePreview()
    }
}
