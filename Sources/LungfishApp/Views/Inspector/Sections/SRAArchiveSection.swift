import AppKit
import SwiftUI
import LungfishCore
import LungfishKit
import LungfishWorkflow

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
    @State private var display = SRAArchivePresentation(rows: [])
    @State private var showingSample = true
    @State private var showingDesign = true
    @State private var showingArchive = false
    @State private var inspectedRecord: SRAArchivePresentation.Row?
    @State private var retry = 0
    @State private var catalogReady = false
    @State private var reviews: [SRAArchiveReview] = []
    @State private var errorMessage: String?
    @State private var refreshing = false
    private let drafts = SRAArchiveReviewDraftStore.shared

    private var snapshot: SRAArchive? { history.first { $0.id == selected } }
    private var savingReview: Bool {
        guard let snapshot else { return false }
        return drafts.saving.contains(.init(bundle: bundle, snapshot: snapshot.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let errorMessage {
                Text(verbatim: errorMessage).foregroundStyle(Color.lungfishDangerFallback).textSelection(.enabled)
                if !catalogReady { Button("Retry") { Task { await reload() } } }
            }
            if !snapshotIssues.isEmpty || !reviewIssues.isEmpty {
                DisclosureGroup("Some archive files could not be read") {
                    Text(verbatim: (snapshotIssues + reviewIssues).joined(separator: "\n")).textSelection(.enabled)
                }.foregroundStyle(.orange)
            }
            if let run = snapshot?.run ?? legacyRun {
                if reviewOnly || legacyRun != run {
                    ArchiveColumns(label: "Run") { Text(verbatim: run).textSelection(.enabled) }
                }
                if let snapshot {
                    selectionContent(snapshot)
                        .id(snapshot.id)
                }
                Divider()
                DisclosureGroup(isExpanded: $showingArchive) {
                    archiveTools(run)
                } label: {
                    HStack {
                        Text("Archive Records").font(LungfishInspectorStyle.sectionTitleFont)
                        if snapshot?.partial == true {
                            Spacer(minLength: 4)
                            Text("Partial").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                .accessibilityIdentifier("sra-archive-records")
            } else if reviewOnly && catalogReady && snapshotIssues.isEmpty {
                Text("No archive snapshot. The submitted description is unknown.")
            }
        }
        .task(id: bundle) {
            history = []
            selected = nil
            catalogReady = false
            await reload()
        }
        .task(id: Selection(id: selected, retry: retry)) { await loadSelection() }
        .sheet(item: $inspectedRecord) { row in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(verbatim: row.owner).font(.headline)
                    Spacer()
                    Button("Done") { inspectedRecord = nil }.keyboardShortcut(.cancelAction)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ArchiveRecordView(row: row, revealOriginal: true)
                    }
                }
            }
            .padding().frame(width: 580, height: 440)
        }
    }

    private struct Selection: Equatable {
        let id: UUID?
        let retry: Int
    }

    @ViewBuilder private func selectionContent(_ snapshot: SRAArchive) -> some View {
        if let caption = ArchiveSelectionState.caption(
            selected: snapshot.id, latest: history.first?.id, retrieved: snapshot.retrieved
        ) {
            Text(caption).foregroundStyle(.orange)
            Text("These earlier records have not been reconfirmed.").font(.caption)
            Button("Show Latest") { selected = history.first?.id }.disabled(savingReview)
        }
        if case let .failed(id, message) = state, id == snapshot.id {
            Text("Could not read the saved records. " + message)
                .foregroundStyle(Color.lungfishDangerFallback).textSelection(.enabled)
            Button("Retry") { retry += 1 }
        } else if state.mayReportAbsence(for: snapshot.id) {
            if !display.unreadable.isEmpty {
                Text("Some saved records could not be read. Check Archive Records for details.")
                    .foregroundStyle(.orange)
                Button("Retry") { retry += 1 }.disabled(savingReview)
            }
            if !display.attributes.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $showingSample) {
                    ArchiveFieldList(groups: display.primary) { inspectedRecord = $0 }
                    if !display.additional.isEmpty {
                        DisclosureGroup("Additional Attributes (\(display.additional.count))") {
                            ArchiveFieldList(groups: display.additional) { inspectedRecord = $0 }
                        }
                    }
                } label: {
                    heading("Sample Details", conflict: !showingSample && display.attributes.contains(where: \.conflict))
                }
                .accessibilityIdentifier("sra-sample-details")
            }
            if !display.descriptions.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $showingDesign) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !reviewOnly {
                            Text("Depositor statements are unverified.").font(.caption).foregroundStyle(.secondary)
                        }
                        ArchiveFieldList(groups: display.descriptions, narrative: true) { inspectedRecord = $0 }
                    }
                } label: {
                    heading("Design & Protocol", conflict: !showingDesign && display.descriptions.contains(where: \.conflict))
                }
                .accessibilityIdentifier("sra-design-protocol")
            } else if display.unreadable.isEmpty {
                if reviewOnly { Text("No submitted description found in this snapshot.") }
                if let earlier {
                    Button("View earlier description from \(earlier.retrieved.formatted())") {
                        selected = earlier.id
                    }.disabled(savingReview)
                    Text("Earlier descriptions are historical and have not been reconfirmed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            reviewView(snapshot)
        } else {
            ProgressView("Reading archive records…")
        }
    }

    private func heading(_ title: String, conflict: Bool) -> some View {
        HStack {
            Text(title).font(LungfishInspectorStyle.sectionTitleFont)
            if conflict {
                Spacer(minLength: 4)
                Text("Different values").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func archiveTools(_ run: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot {
                if snapshot.partial { Text("Some archive records were unavailable.") }
                if history.count > 1 {
                    Picker("Retrieved", selection: $selected) {
                        ForEach(history, id: \.id) { item in
                            Text(item.retrieved.formatted(date: .abbreviated, time: .standard)).tag(Optional(item.id))
                        }
                    }
                    .disabled(savingReview || refreshing)
                } else {
                    Text("Retrieved \(snapshot.retrieved.formatted(date: .abbreviated, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if catalogReady && snapshotIssues.isEmpty && errorMessage == nil && !reviewOnly {
                Text("No saved records. Refresh to retrieve them without downloading reads.")
                if let project = route.projectURL {
                    ArchiveSampleReviewButton(inputs: [bundle], project: project, includeImports: true)
                }
            }
            if !reviewOnly {
                Button("Refresh Archive Metadata") { refresh(run) }.disabled(refreshing || savingReview)
            }
            if let snapshot, state.mayReportAbsence(for: snapshot.id) {
                if display.descriptions.isEmpty && display.unreadable.isEmpty && !reviewOnly {
                    Text("No submitted description found in this snapshot.")
                }
                ArchiveRecordList(display: display).id(snapshot.id)
            }
        }
    }

    private func reviewView(_ snapshot: SRAArchive) -> some View {
        let key = SRAArchiveReviewDraftStore.Key(bundle: bundle, snapshot: snapshot.id)
        let draft = Binding(get: { drafts[key] }, set: { drafts[key] = $0 })
        return DisclosureGroup {
            if !reviewOnly {
                Text("Reviews leave analysis settings unchanged.").font(.caption).foregroundStyle(.secondary)
                if let project = route.projectURL {
                    ArchiveSampleReviewButton(inputs: [bundle], project: project, includeImports: true)
                }
            }
            TextField("Reviewer", text: draft.author)
            TextField("Review notes", text: draft.note, axis: .vertical)
            TextField("Proposed correction", text: draft.correction, axis: .vertical)
            Button("Save Review") {
                Task {
                    var saved: SRAArchiveReview?
                    let success = await drafts.save(key) { pending in
                        let entry = SRAArchiveReview(
                            run: snapshot.run, experiment: snapshot.experimentID, snapshot: snapshot.id,
                            author: pending.author, note: pending.note, correction: pending.correction
                        )
                        try await Task.detached { [bundle] in try entry.save(in: bundle) }.value
                        saved = entry
                    }
                    if success, let saved, selected == snapshot.id, !reviews.contains(where: { $0.id == saved.id }) {
                        reviews.insert(saved, at: 0)
                    }
                }
            }
            .disabled(refreshing || drafts[key].author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      (drafts[key].note + drafts[key].correction).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(reviews) { entry in
                Text("\(entry.author) · \(entry.date.formatted())").font(.caption)
                if entry.snapshot != snapshot.id {
                    Text("Reviewed a different snapshot").font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: entry.note).textSelection(.enabled)
                if !entry.correction.isEmpty {
                    Text("Proposed correction · \(entry.correction)").textSelection(.enabled)
                }
            }
        } label: {
            Text("Reviews (\(reviews.count))").font(LungfishInspectorStyle.sectionTitleFont)
        }
        .disabled(savingReview)
        .accessibilityIdentifier("sra-archive-reviews")
    }

    private func reload() async {
        do {
            let saved = try await Task.detached { [bundle] in try SRAArchive.catalog(in: bundle) }.value
            try Task.checkCancellation()
            catalogReady = true
            errorMessage = nil
            history = saved.entries
            snapshotIssues = saved.unavailable
            selected = saved.entries.first?.id
        } catch is CancellationError {} catch { errorMessage = error.localizedDescription }
    }

    @concurrent private static func readSelection(
        _ snapshot: SRAArchive, history: [SRAArchive], bundle: URL
    ) async throws -> ArchiveLookup {
        try ArchiveLookup.load(snapshot, history: history, in: bundle)
    }

    private func loadSelection() async {
        state = .loading
        earlier = nil
        display = SRAArchivePresentation(rows: [])
        inspectedRecord = nil
        reviews = []
        reviewIssues = []
        guard let snapshot else { return }
        do {
            let result = try await Self.readSelection(snapshot, history: history, bundle: bundle)
            try Task.checkCancellation()
            guard selected == snapshot.id else { return }
            display = result.display
            earlier = result.earlier
            reviews = result.reviews
            reviewIssues = result.issues
            state = .loaded(snapshot.id)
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
