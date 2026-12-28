// ProvenanceSection.swift - Generic Inspector provenance browser
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishGenotypeUI
import LungfishKit
import SwiftUI

struct ProvenanceSection: View {
    @Bindable var viewModel: ProvenanceInspectorViewModel
    let usesGenotypePresentation: Bool

    @State private var isRunSummaryExpanded = true
    @State private var isWarningsExpanded = true
    @State private var isLineageExpanded = true
    @State private var isFilesExpanded = true
    @State private var isOptionsExpanded = false
    @State private var isRuntimeExpanded = false
    @State private var isRawJSONExpanded = false
    /// The steps whose command a rename moved, built off the main actor for each record the tab shows (R-B2).
    @State private var renamedCommands: [UUID: ProvenanceRenamedCommand] = [:]

    init(
        viewModel: ProvenanceInspectorViewModel,
        usesGenotypePresentation: Bool = false,
        detailsInitiallyExpanded: Bool = false
    ) {
        self.viewModel = viewModel
        self.usesGenotypePresentation = usesGenotypePresentation
        _isOptionsExpanded = State(initialValue: detailsInitiallyExpanded)
        _isRuntimeExpanded = State(initialValue: detailsInitiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.task(id: [viewModel.resolvedSidecarURL?.path, viewModel.lineageRuns.last?.id.uuidString]) {
                let built = await viewModel.renamedCommands()
                if !Task.isCancelled { renamedCommands = built }
            }

            if viewModel.sources.count > 1 {
                Picker("Source", selection: Binding(
                    get: { viewModel.selectedSourceID },
                    set: { viewModel.selectSource(id: $0) }
                )) {
                    ForEach(viewModel.sources) { source in
                        Text(source.name).tag(source.id)
                    }
                }
                .font(LungfishInspectorStyle.controlFont)
                .accessibilityIdentifier("provenance-source-picker")
            }

            // Until the record has been read, the tab says only that it is loading. The cleared summary reads
            // "No provenance required" and "No Provenance", which are false of a record not yet read (WO-8).
            if !viewModel.isLoading {
                if shouldShowSearch {
                    TextField("Filter provenance", text: $viewModel.searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(LungfishInspectorStyle.controlFont)
                        .accessibilityIdentifier("provenance-filter-field")
                }

                DisclosureGroup("Run Summary", isExpanded: $isRunSummaryExpanded) {
                    runSummaryContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-run-summary")

                if !viewModel.warnings.isEmpty {
                    DisclosureGroup("Warnings", isExpanded: $isWarningsExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(viewModel.warnings) { warning in
                                warningRow(warning)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("provenance-warnings")
                }

                DisclosureGroup("Lineage", isExpanded: $isLineageExpanded) {
                    lineageContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-step-list")

                DisclosureGroup("Files & Outputs", isExpanded: $isFilesExpanded) {
                    filesContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-files")

                DisclosureGroup("Invocation & Options", isExpanded: $isOptionsExpanded) {
                    optionsContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-options")

                DisclosureGroup("Runtime", isExpanded: $isRuntimeExpanded) {
                    runtimeContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-runtime")

                DisclosureGroup("Raw JSON", isExpanded: $isRawJSONExpanded) {
                    rawJSONContent
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("provenance-raw-json")
            }
        }
        // A plain container passes an accessibility identifier on to every
        // descendant; `.contain` makes the stack its own element, so the
        // run, step and value rows keep the identifiers they declare.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("provenance-root")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if usesGenotypePresentation {
                Text("Provenance")
                    .font(LungfishInspectorStyle.sectionTitleFont)
                    .fixedSize(horizontal: true, vertical: false)
                headerActions
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Provenance")
                        .font(LungfishInspectorStyle.sectionTitleFont)
                    Spacer()
                    headerActions
                }
            }

            if viewModel.isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading provenance\u{2026}")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("provenance-loading-indicator")
            } else {
                statusLabel
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        let label = Label(viewModel.summary.statusLabel, systemImage: statusSymbol)
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(statusForegroundStyle)
            .statusLineHelp(shows: viewModel.summary.runStatus != nil)
        if usesGenotypePresentation {
            label.fixedSize(horizontal: false, vertical: true)
        } else {
            label
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            Button {
                copyToPasteboard(viewModel.copyableText)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .font(LungfishInspectorStyle.controlFont)
            .help("Copy provenance text")
            .accessibilityLabel("Copy provenance text")
            .accessibilityHint("Copies every displayed provenance record as text.")
            .disabled(viewModel.isLoading || viewModel.copyableText.isEmpty)
            .accessibilityIdentifier("provenance-copy-text")
            Menu {
                ForEach(ProvenanceExportMenuModel.items, id: \.format) { item in
                    Button(item.title) {
                        viewModel.export(format: item.format)
                    }
                    .disabled(viewModel.resolvedEnvelope == nil)
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .labelStyle(.titleAndIcon)
            }
            .menuStyle(.button)
            .font(LungfishInspectorStyle.controlFont)
            .disabled(viewModel.resolvedEnvelope == nil)
            .accessibilityIdentifier("provenance-export-menu")
        }
    }

    private var runSummaryContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            summaryRow("Workflow", value: viewModel.summary.workflowName)
            if !viewModel.summary.workflowVersion.isEmpty {
                summaryRow("Workflow Version", value: viewModel.summary.workflowVersion)
            }
            if !viewModel.summary.toolName.isEmpty {
                summaryRow("Tool", value: viewModel.toolText)
            }
            if let stepTools = viewModel.stepToolsText {
                summaryRow("Step Tools", value: stepTools)
            }
            if let createdAt = viewModel.summary.createdAt {
                summaryRow("Created", value: createdAt.formatted(date: .abbreviated, time: .shortened))
            } else if viewModel.summary.createdAtNotRecorded {
                summaryRow("Created", value: "Not recorded")
            }
            if let runStatus = viewModel.summary.runStatus {
                summaryRow("Run Status", value: runStatus.label)
            }
            if let exitStatus = viewModel.summary.exitStatus {
                summaryRow("Exit Status", value: "\(exitStatus)")
            } else if viewModel.summary.exitStatusNotRecorded {
                summaryRow("Exit Status", value: "Not recorded")
            }
            ForEach(viewModel.summary.timeRows(format: formatDuration)) { summaryRow($0.label, value: $0.value) }
            summaryRow("Steps", value: "\(viewModel.summary.stepCount)")
            summaryRow("Inputs", value: "\(viewModel.summary.inputCount)")
            summaryRow("Outputs", value: "\(viewModel.summary.outputCount)")
            if viewModel.summary.signatureCount > 0 {
                summaryRow("Signatures", value: "\(viewModel.summary.signatureCount)")
            }
            if let sidecarPath = viewModel.summary.sidecarPath {
                summaryRow(
                    "Sidecar",
                    value: viewModel.summary.sidecarDisplayPath ?? sidecarPath,
                    recorded: sidecarPath
                )
                .help(sidecarPath)
            }
        }
    }

    /// A plain VStack, not a LazyVStack. A lazy stack is exposed to the
    /// accessibility API as an opaque group, which hides the run and step
    /// rows from VoiceOver and from AX-driven automation.
    private var lineageContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.lineageRuns.isEmpty {
                emptyMessage("No workflow steps are available.")
            } else {
                ForEach(Array(viewModel.lineageRuns.enumerated()), id: \.element.id) { index, run in
                    if runMatchesSearch(run) {
                        ProvenanceDisclosureRow(
                            identifier: "provenance-run-\(index + 1)",
                            accessibilityName: "Run \(index + 1), \(run.title)"
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(run.steps) { step in
                                    if stepMatchesSearch(step) {
                                        stepDisclosure(step, in: run, runOrdinal: index + 1)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(run.title)
                                    .font(LungfishInspectorStyle.controlFont)
                                lineageSubtitle(run.subtitle)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lineageSubtitle(_ subtitle: String) -> some View {
        let text = Text(subtitle)
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(.secondary)
        if usesGenotypePresentation {
            text.fixedSize(horizontal: false, vertical: true)
        } else {
            text.lineLimit(2)
        }
    }

    private var filesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if filteredFiles.isEmpty {
                emptyMessage("No file descriptors are available.")
            } else {
                ForEach(filteredFiles) { row in
                    fileRow(row)
                }
            }
        }
    }

    private var optionsContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if filteredOptions.isEmpty {
                emptyMessage("No explicit or resolved option values are available.")
            } else {
                ForEach(filteredOptions) { row in
                    summaryRow("\(row.name) (\(row.kind))", value: row.displayValue, recorded: row.value)
                }
            }
        }
    }

    private var runtimeContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if filteredRuntimeRows.isEmpty {
                // A record that holds no runtime facts reads Not recorded. A filter that hides them does not.
                emptyMessage(viewModel.runtimeRows.isEmpty ? "Not recorded" : "No runtime identity fields are available.")
            } else {
                ForEach(filteredRuntimeRows) { row in
                    summaryRow(row.label, value: row.value)
                }
            }
        }
    }

    private var rawJSONContent: some View {
        let display = viewModel.rawJSONDisplay
        return VStack(alignment: .leading, spacing: 8) {
            switch display.content {
            case .noRecord:
                emptyMessage(ProvenanceRawJSONDisplay.noRecordMessage)
            case .notShown(let message):
                emptyMessage(message)
                if display.revealURL != nil {
                    Button {
                        viewModel.revealSidecarInFinder()
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                    .buttonStyle(.borderless)
                    .font(LungfishInspectorStyle.controlFont)
                    .help("Reveal the provenance file in Finder")
                    .accessibilityIdentifier("provenance-raw-json-reveal")
                }
            case .text:
                HStack {
                    Spacer()
                    Button {
                        viewModel.copyRawJSON()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .font(LungfishInspectorStyle.controlFont)
                    .accessibilityIdentifier("provenance-copy-json")
                }

                ForEach(display.captions, id: \.self) { caption in
                    emptyMessage(caption)
                        .accessibilityIdentifier("provenance-raw-json-caption")
                }

                SelectableWrappingText(
                    display.shownText,
                    font: ContentTypographyModel.shared.resolvedNSFont(for: .monospaced),
                    accessibilityIdentifier: "provenance-raw-json-text"
                )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func warningRow(_ warning: ProvenanceWarningRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(warning.title)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.primary)
            Text(warning.message)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func stepDisclosure(_ step: ProvenanceLineageStep, in run: ProvenanceLineageRun, runOrdinal: Int) -> some View {
        ProvenanceDisclosureRow(
            identifier: "provenance-run-\(runOrdinal)-step-\(step.ordinal)",
            accessibilityName: "Step \(step.ordinal), \(step.toolName)",
            copyText: viewModel.stepClipboardText(of: step),
            copyActions: viewModel.stepCopyActions(step, in: run, renamed: renamedCommands[step.id])
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if !step.command.isEmpty {
                    let renamed = step.ranInsideTheApp ? nil : renamedCommands[step.id]
                    summaryRow(
                        "Command",
                        value: renamed?.label ?? step.displayCommand,
                        recorded: step.command,
                        accessibilityIdentifier: "provenance-step-command"
                    )
                    .contextActions(viewModel.stepCopyActions(step, in: run, renamed: renamed))
                    if let renamed {
                        // T4: the note sits beside the row, never in the copied text.
                        Text(renamed.note)
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, usesGenotypePresentation ? 0 : 104)
                            .help(renamed.note)
                            .accessibilityIdentifier("provenance-step-command-rename-note")
                    }
                    appStepNoteRow(of: step)
                }
                stepObservationRow(.environment, of: step)
                stepVersionRow(of: step)
                ForEach(ProvenanceStepStorageDisplay.Line.allCases, id: \.self) { stepStorageRow($0, of: step) }
                if !step.inputPaths.isEmpty {
                    pathList("Inputs", step.inputPathLabels, recorded: step.inputPaths)
                }
                if !step.outputPaths.isEmpty {
                    pathList("Outputs", step.outputPathLabels, recorded: step.outputPaths)
                }
                if let exitStatus = step.exitStatus {
                    summaryRow("Exit Status", value: "\(exitStatus)")
                }
                stepObservationRow(.termination, of: step)
                if let wallTime = step.wallTimeSeconds {
                    summaryRow("Wall Time", value: formatDuration(wallTime))
                }
                stepObservationRow(.output, of: step)
                if let stderr = step.stderr {
                    summaryRow("stderr", value: stderr.isEmpty ? "(empty)" : stderr)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(step.ordinal).")
                    .font(LungfishInspectorStyle.controlFont.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.toolName)
                        .font(LungfishInspectorStyle.controlFont)
                    if !step.toolVersion.isEmpty {
                        Text(step.toolVersion)
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func fileRow(_ row: ProvenanceFileRow) -> some View {
        Group {
            if usesGenotypePresentation {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.role)
                        .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    filePathText(row)
                    Text(fileMetadataSummary(for: row))
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    fileChecksumText(row)
                }
            } else {
                legacyFileRow(row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legacyFileRow(_ row: ProvenanceFileRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.role)
                    .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .trailing)
                filePathText(row)
            }
            Text(fileMetadataSummary(for: row))
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(.tertiary)
            .padding(.leading, 68)

            fileChecksumText(row)
                .padding(.leading, 68)
        }
    }

    private func filePathText(_ row: ProvenanceFileRow) -> some View {
        Text(row.displayPath)
            .font(LungfishInspectorStyle.controlFont)
            .lineLimit(usesGenotypePresentation ? nil : 2)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: usesGenotypePresentation)
            .textSelection(.enabled)
            .accessibilityIdentifier("provenance-file-path")
            .accessibilityValue(row.accessibilityValue)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(row.helpText)
    }

    @ViewBuilder
    private func fileChecksumText(_ row: ProvenanceFileRow) -> some View {
        if let checksum = row.checksumSHA256, !checksum.isEmpty {
            Text("sha256 \(checksum)")
                .font(LungfishInspectorStyle.controlFont.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(usesGenotypePresentation ? nil : 1)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: usesGenotypePresentation)
                .textSelection(.enabled)
                .accessibilityIdentifier("provenance-file-checksum")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fileMetadataSummary(for row: ProvenanceFileRow) -> String {
        var parts = [row.fileSizeLabel]
        if let format = row.format, !format.isEmpty {
            parts.append("Format: \(format)")
        }
        if let detail = row.detail, let first = detail.first {
            parts.append("\(first.uppercased())\(detail.dropFirst())")
        }
        return parts.joined(separator: " | ")
    }

    /// Step paths as labels, with the recorded paths in the tooltip and the
    /// accessibility value. A step whose labels were not built (a row made
    /// by hand) shows the recorded paths.
    private func pathList(_ label: String, _ labels: [String], recorded: [String]) -> some View {
        let shown = labels.count == recorded.count ? labels : recorded
        return summaryRow(
            label,
            value: shown.joined(separator: "\n"),
            recorded: recorded.joined(separator: "\n"),
            accessibilityIdentifier: "provenance-path-list-value"
        )
    }

    /// A label and value. When `recorded` differs from `value` (a path shown
    /// project-relative, a command with its paths shortened), the value's
    /// tooltip and accessibility value carry the recorded text whole.
    func summaryRow(
        _ label: String,
        value: String,
        recorded: String? = nil,
        accessibilityIdentifier: String = "provenance-summary-value"
    ) -> some View {
        let recordedText = (recorded == value) ? nil : recorded
        return Group {
            if usesGenotypePresentation {
                InspectorKeyValueRow(
                    label,
                    value: value,
                    font: LungfishInspectorStyle.controlFont,
                    valueAccessibilityIdentifier: accessibilityIdentifier
                )
                .help(ifPresent: recordedText)
                .accessibilityValue(recordedText ?? value)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Text(label)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    summaryValueText(value, recorded: recordedText, accessibilityIdentifier: accessibilityIdentifier)
                }
            }
        }
    }

    private func summaryValueText(
        _ value: String,
        recorded: String?,
        accessibilityIdentifier: String
    ) -> some View {
        Text(value)
            .font(LungfishInspectorStyle.controlFont)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityIdentifier(accessibilityIdentifier)
            .accessibilityValue(recorded ?? value)
            .help(ifPresent: recorded)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyMessage(_ text: String) -> some View {
        Text(text)
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shouldShowSearch: Bool {
        viewModel.summary.stepCount > 6
            || viewModel.fileRows.count > 8
            || viewModel.optionRows.count > 8
    }

    private var normalizedSearch: String {
        viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredFiles: [ProvenanceFileRow] {
        guard !normalizedSearch.isEmpty else { return viewModel.fileRows }
        return viewModel.fileRows.filter {
            matchesSearch($0.role)
                || matchesSearch($0.path)
                || matchesSearch($0.format ?? "")
                || matchesSearch($0.checksumSHA256 ?? "")
                || matchesSearch($0.searchText)
        }
    }

    private var filteredOptions: [ProvenanceOptionRow] {
        guard !normalizedSearch.isEmpty else { return viewModel.optionRows }
        return viewModel.optionRows.filter {
            matchesSearch($0.kind) || matchesSearch($0.name) || matchesSearch($0.value) || matchesSearch($0.displayValue)
        }
    }

    private var filteredRuntimeRows: [ProvenanceRuntimeRow] {
        guard !normalizedSearch.isEmpty else { return viewModel.runtimeRows }
        return viewModel.runtimeRows.filter {
            matchesSearch($0.label) || matchesSearch($0.value)
        }
    }

    private var statusSymbol: String {
        switch viewModel.audit.status {
        case .present:
            return "checkmark.seal"
        case .missing, .invalid, .incomplete, .stale, .unverified:
            return "exclamationmark.triangle"
        case .legacy:
            return "clock.arrow.circlepath"
        case .notRequired:
            return "info.circle"
        }
    }

    private var statusForegroundStyle: HierarchicalShapeStyle {
        viewModel.audit.isBlocking ? .primary : .secondary
    }

    private func runMatchesSearch(_ run: ProvenanceLineageRun) -> Bool {
        guard !normalizedSearch.isEmpty else { return true }
        return matchesSearch(run.title)
            || matchesSearch(run.subtitle)
            || run.steps.contains(where: stepMatchesSearch)
    }

    private func stepMatchesSearch(_ step: ProvenanceLineageStep) -> Bool {
        guard !normalizedSearch.isEmpty else { return true }
        return matchesSearch(step.toolName)
            || matchesSearch(step.toolVersion)
            || matchesSearch(step.command)
            || matchesSearch(step.displayCommand)
            || step.inputPaths.contains(where: matchesSearch)
            || step.outputPaths.contains(where: matchesSearch)
            || matchesSearch(step.stderr ?? "")
            || matchesSearch(step.observation?.searchText ?? "")
            || matchesSearch(step.versionAndBuild ?? "")
    }

    private func matchesSearch(_ value: String) -> Bool {
        guard !normalizedSearch.isEmpty else { return true }
        return value.localizedCaseInsensitiveContains(normalizedSearch)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        LungfishFormatters.formatDuration(seconds)
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension View {
    /// A tooltip only when there is text for one.
    @ViewBuilder
    func help(ifPresent text: String?) -> some View {
        if let text {
            help(text)
        } else {
            self
        }
    }
}

// MARK: - Keyboard and accessibility disclosure

/// Decides what a key press does to a disclosure row.
///
/// Right Arrow expands, Left Arrow collapses, and Return toggles. Any other
/// key, or an arrow that would not change the state, returns nil so the
/// press falls through to the surrounding view.
enum ProvenanceDisclosureKeyCommand {
    static func expansion(after key: KeyEquivalent, isExpanded: Bool) -> Bool? {
        switch key {
        case .rightArrow:
            return isExpanded ? nil : true
        case .leftArrow:
            return isExpanded ? false : nil
        case .return:
            return !isExpanded
        default:
            return nil
        }
    }
}

/// A disclosure row whose label is a real button.
///
/// SwiftUI's `DisclosureGroup` toggles only from its chevron, which VoiceOver
/// and AX-driven automation cannot always reach and which the keyboard cannot
/// reach at all. Here the label is a plain button that toggles the group, so
/// the row answers AXPress, Space and Return, expands on Right Arrow and
/// collapses on Left Arrow, and reports its state as an accessibility value.
struct ProvenanceDisclosureRow<Label: View, Content: View>: View {
    let identifier: String
    let accessibilityName: String
    /// A Lineage step's Copy Step text, which Command-C copies while the label has focus, and its copy commands.
    var copyText: String? = nil
    var copyActions: [ContextAction] = []
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Label

    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            content()
        } label: {
            Button {
                isExpanded.toggle()
            } label: {
                label()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()
            .onKeyPress(keys: [.rightArrow, .leftArrow, .return]) { press in
                guard let next = ProvenanceDisclosureKeyCommand.expansion(
                    after: press.key,
                    isExpanded: isExpanded
                ) else { return .ignored }
                isExpanded = next
                return .handled
            }
            .accessibilityLabel(accessibilityName)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows or hides the details for this row.")
            .accessibilityIdentifier(identifier)
            .accessibilityAction(named: isExpanded ? "Collapse" : "Expand") {
                isExpanded.toggle()
            }
            .lineageStepCopy(text: copyText, actions: copyActions)
        }
    }
}

private extension View {
    /// The tooltip of the status line, which SwiftUI also gives to VoiceOver as the line's help, only while a Run
    /// Status row sits below the line (Phase 2.10 lane U35, row 273 of Phase 2.8). The help tells the line from that
    /// row, so a line that names no record, such as Missing provenance, has nothing to be told from.
    @ViewBuilder
    func statusLineHelp(shows: Bool) -> some View {
        if shows { help(ProvenanceAuditStatus.statusLineHelp) } else { self }
    }
}
