import AppKit
import SwiftUI
import LungfishCore
import LungfishKit
import LungfishWorkflow

enum ArchiveSelectionState: Equatable {
    case loading
    case failed(UUID, String)
    case loaded(UUID)

    func mayReportAbsence(for id: UUID) -> Bool { self == .loaded(id) }

    static func caption(selected: UUID, latest: UUID?, retrieved: Date) -> String? {
        selected == latest ? nil : "Earlier lookup from \(retrieved.formatted())"
    }
}

struct SRAArchiveSection: View {
    let bundle: URL
    let legacyRun: String?
    let route: OperationRouteContext
    var reviewOnly = false

    @State private var snapshotIssues: [String] = []
    @State private var reviewIssues: [String] = []
    @State private var history: [SRAArchive] = []
    @State private var selected: UUID?
    @State private var earlier: SRAArchive?
    @State private var state = ArchiveSelectionState.loading
    private var loaded: UUID? {
        if case let .loaded(id) = state { return id }
        return nil
    }
    @State private var query = ""
    @State private var rows: [Row] = []
    @State private var reviews: [SRAArchiveReview] = []
    @State private var note = ""
    @State private var correction = ""
    @State private var author = NSFullUserName()
    @State private var errorMessage: String?
    @State private var refreshing = false
    @State private var savingReview = false
    @State private var drafts: [UUID: Draft] = [:]

    private struct Draft {
        let note: String
        let correction: String
    }

    private struct Row: Identifiable, Sendable {
        let record: SRAArchive.Record
        let raw: String
        let fields: [SRAArchive.Field]
        var id: String { record.provider.rawValue + record.kind.rawValue + record.encoding.rawValue }
        var title: String {
            let source = record.provider == .ncbi ? "NCBI" : "ENA"
            return "\(source) \(record.encoding.rawValue.uppercased()) · \(record.accession ?? "Unknown") · \(record.status.rawValue)"
        }
    }

    private var snapshot: SRAArchive? { history.first { $0.id == selected } ?? history.first }
    private var experiment: String? {
        snapshot?.experimentID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !snapshotIssues.isEmpty || !reviewIssues.isEmpty {
                DisclosureGroup("Some archive files could not be read") {
                    Text((snapshotIssues + reviewIssues).joined(separator: "\n")).textSelection(.enabled)
                }.foregroundStyle(.orange)
            }
            if let run = snapshot?.run ?? legacyRun {
                Divider()
                Text("Archive metadata").font(.headline)
                Text(run).textSelection(.enabled)
                if !reviewOnly {
                    Button("Refresh Archive Metadata") { refresh(run) }.disabled(refreshing || savingReview)
                    if let project = route.projectURL {
                        ArchiveSampleReviewButton(inputs: [bundle], project: project, includeImports: true)
                    }
                }
                if let snapshot {
                    Text(snapshot.partial ? "Partial records" : "Complete records")
                    Picker("Retrieved", selection: $selected) {
                        ForEach(history, id: \.id) { item in
                            Text(item.retrieved.formatted(date: .abbreviated, time: .standard)).tag(Optional(item.id))
                        }
                    }
                    .disabled(savingReview)
                    TextField("Search archive records", text: $query)
                    let descriptions = rows.flatMap(\.fields).filter { !$0.text.isEmpty }
                    if let caption = ArchiveSelectionState.caption(
                        selected: snapshot.id, latest: history.first?.id, retrieved: snapshot.retrieved
                    ) {
                        Text(caption).foregroundStyle(.orange)
                    }
                    if case let .failed(id, message) = state, id == snapshot.id {
                        Text("Could not read the saved records. " + message).foregroundStyle(.red).textSelection(.enabled)
                    } else if !state.mayReportAbsence(for: snapshot.id) {
                        ProgressView("Reading archive records…")
                    } else if descriptions.isEmpty {
                        Text("No submitted description found in this snapshot.")
                        if let earlier {
                            Button("View earlier description from \(earlier.retrieved.formatted())") {
                                selected = earlier.id
                            }
                            Text("Earlier descriptions are historical and have not been reconfirmed.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if !SRAArchive.Field.conflicts(descriptions).isEmpty {
                        Text("Different values for \(SRAArchive.Field.conflicts(descriptions).sorted().joined(separator: ", ")). Review each source.").foregroundStyle(.orange)
                    }
                    Text("Depositor statements are unverified. Review does not change analysis settings.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(SRAArchive.Kind.allCases, id: \.rawValue) { kind in
                        let matches = rows.filter {
                            $0.record.kind == kind && (query.isEmpty ||
                                ($0.title + kind.rawValue + $0.raw).localizedCaseInsensitiveContains(query))
                        }
                        if !matches.isEmpty {
                            Text(kind.rawValue.prefix(1).uppercased() + String(kind.rawValue.dropFirst())).bold()
                            ForEach(matches) { row in recordView(row) }
                        }
                    }
                    if loaded == snapshot.id { reviewView(snapshot) }
                } else if snapshotIssues.isEmpty && errorMessage == nil {
                    Text("No archived documents yet. Refresh to retrieve them without downloading reads.")
                }
            }
            if snapshot == nil && legacyRun == nil && reviewOnly && snapshotIssues.isEmpty && errorMessage == nil {
                Text("No archive snapshot. The submitted description is unknown.")
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).textSelection(.enabled) }
        }
        .task(id: bundle) {
            history = []
            selected = nil
            errorMessage = nil
            query = ""
            await reload()
        }
        .task(id: selected) { await loadSelection() }
    }

    @ViewBuilder private func recordView(_ row: Row) -> some View {
        Text(row.title).font(.caption).textSelection(.enabled)
        if let url = row.record.source, url.scheme == "https",
           ["www.ebi.ac.uk", "eutils.ncbi.nlm.nih.gov"].contains(url.host ?? "") {
            Link("Source", destination: url)
        }
        ForEach(row.fields.indices, id: \.self) { index in
            DisclosureGroup(row.fields[index].label) { copyable(row.fields[index].text) }
        }
        if !row.raw.isEmpty {
            DisclosureGroup("Original \(row.record.encoding.rawValue.uppercased())") { copyable(row.raw) }
        }
    }

    private func copyable(_ text: String) -> some View {
        VStack(alignment: .leading) {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            Text(verbatim: text).lineLimit(nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private func reviewView(_ snapshot: SRAArchive) -> some View {
        DisclosureGroup("Human review (\(reviews.count))") {
            TextField("Reviewer", text: $author)
            TextField("Review notes", text: $note, axis: .vertical)
            TextField("Proposed correction", text: $correction, axis: .vertical)
            Button("Save Review") {
                let entry = SRAArchiveReview(run: snapshot.run, experiment: experiment, snapshot: snapshot.id,
                                             author: author, note: note, correction: correction)
                savingReview = true
                Task {
                    defer { savingReview = false }
                    do {
                        try await Task.detached { [bundle] in try entry.save(in: bundle) }.value
                        drafts[snapshot.id] = nil
                        if selected == snapshot.id {
                            reviews.insert(entry, at: 0)
                            note = ""
                            correction = ""
                        }
                    } catch { errorMessage = error.localizedDescription }
                }
            }
            .disabled(refreshing || author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      (note + correction).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(reviews) { entry in
                Text("\(entry.author) · \(entry.date.formatted())").font(.caption)
                if entry.snapshot != snapshot.id {
                    Text("Reviewed a different snapshot").font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: entry.note).textSelection(.enabled)
                if !entry.correction.isEmpty {
                    Text("Proposed correction — \(entry.correction)").textSelection(.enabled)
                }
            }
        }
        .disabled(savingReview)
    }

    private func reload() async {
        do {
            let saved = try await Task.detached { [bundle] in try SRAArchive.catalog(in: bundle) }.value
            try Task.checkCancellation()
            history = saved.entries
            snapshotIssues = saved.unavailable
            selected = saved.entries.first?.id
        } catch is CancellationError {} catch { errorMessage = error.localizedDescription }
    }

    private func loadSelection() async {
        if let loaded {
            drafts[loaded] = Draft(note: note, correction: correction)
        }
        state = .loading
        earlier = nil
        rows = []
        reviews = []
        reviewIssues = []
        guard let snapshot else { return }
        note = drafts[snapshot.id]?.note ?? ""
        correction = drafts[snapshot.id]?.correction ?? ""
        do {
            errorMessage = nil
            let result = try await Task.detached { [bundle, experiment, history] in
                let rows = try snapshot.records.map { record -> Row in
                    let raw = record.path == nil ? "" : String(decoding: try record.original(in: bundle), as: UTF8.self)
                    return Row(record: record, raw: raw, fields: try record.fields(in: bundle))
                }
                let hasText = rows.contains { row in row.fields.contains { !$0.text.isEmpty } }
                let previous = hasText ? nil : try snapshot.earlierDescriptions(in: history, bundle: bundle)
                return (rows, try SRAArchiveReview.catalog(in: bundle, run: snapshot.run, experiment: experiment), previous)
            }.value
            try Task.checkCancellation()
            guard selected == snapshot.id else { return }
            state = .loaded(snapshot.id)
            earlier = result.2
            rows = result.0
            reviews = result.1.entries
            reviewIssues = result.1.unavailable
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, selected == snapshot.id else { return }
            state = .failed(snapshot.id, error.localizedDescription)
        }
    }

    static func refresh(requestFor run: String, bundle: URL) -> (arguments: [String], command: String) {
        let args = [run, "--refresh-metadata", bundle.path, "--format", "json"]
        return (args, OperationCenter.buildCLICommand(subcommand: "fetch sra download", args: args))
    }

    private func refresh(_ run: String) {
        let (args, command) = Self.refresh(requestFor: run, bundle: bundle)
        let transport = CLISubprocessTransport()
        switch OperationCenter.shared.begin(
            title: "Refresh Archive Metadata", detail: run, operationType: .download, targetBundleURL: bundle,
            cliCommand: command,
            routeContext: route, onCancel: { transport.cancel() }
        ) {
        case .refused:
            return
        case .started(let id):
            refreshing = true
            errorMessage = nil
            Task {
                defer { refreshing = false }
                do {
                    let result = try await transport.run(
                        arguments: ["fetch", "sra", "download"] + args,
                        terminationGracePeriod: CLIProcessLauncher.operationGrace,
                        drainGracePeriod: CLIProcessLauncher.operationDrain, completionOutlivesCancel: true,
                        isCancelled: { await OperationCenterCLIBridge.isOperationCancelled(id) },
                        onEvent: OperationCenterCLIBridge.onEvent(operationID: id)
                    )
                    OperationCenterCLIBridge.completeOperation(
                        id, detail: "Archive metadata saved",
                        outputURLs: result.outputs.map { URL(fileURLWithPath: $0) }, committed: true
                    )
                    await reload()
                } catch is CancellationError {
                    OperationCenterCLIBridge.acknowledgeCancellation(id)
                } catch {
                    errorMessage = error.localizedDescription
                    OperationCenterCLIBridge.failOperation(id, detail: errorMessage, fallbackMessage: "Refresh failed")
                }
            }
        }
    }
}
