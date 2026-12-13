import SwiftUI
import LungfishCore

/// Browsing a result list never fans out to the linked archives. A lookup
/// starts only when a person opens the selected run's details.
struct SRAArchiveDetailsButton: View {
    let run: String
    let summary: SRARunInfo?
    private static let service = SRAService()
    @State private var presenting = false
    @State private var capture: SRAArchiveCapture?
    @State private var problem: String?

    var body: some View {
        Button("Archive Details…") { presenting = true }
            .accessibilityIdentifier("sra-archive-details")
            .sheet(isPresented: $presenting, onDismiss: { capture = nil; problem = nil }) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(run).font(.headline.monospaced())
                        Spacer()
                        Button("Done") { presenting = false }.keyboardShortcut(.cancelAction)
                    }
                    if let capture, capture.manifest.run == run {
                        Text(capture.manifest.partial ? "Partial records" : "Complete records")
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(capture.manifest.records.indices, id: \.self) { index in
                                    let record = capture.manifest.records[index]
                                    Text("\(record.provider.rawValue.uppercased()) · \(record.kind.rawValue) \(record.encoding.rawValue.uppercased()) · \(record.accession ?? "Unknown") · \(record.status.rawValue)")
                                        .bold()
                                    if let fields = try? capture.fields(for: record) {
                                        ForEach(fields.indices, id: \.self) { i in
                                            Text("Submitted \(fields[i].label) · unverified").font(.caption)
                                            Text(verbatim: fields[i].text).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if let problem {
                        Text(problem)
                    } else {
                        ProgressView("Looking up linked records…")
                    }
                }.padding(20).frame(width: 520, height: 430, alignment: .topLeading)
                .task(id: run) {
                    do {
                        let result = try await Self.service.archiveLoader.capture(run: run, summary: summary)
                        try Task.checkCancellation()
                        capture = result
                    } catch is CancellationError {} catch { problem = error.localizedDescription }
                }
            }
    }
}
