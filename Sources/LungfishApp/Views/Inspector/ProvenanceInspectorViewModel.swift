// ProvenanceInspectorViewModel.swift - Generic Inspector provenance presentation model
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

enum ProvenanceRequirement: Equatable {
    case notRequired
    case required(String)

    var isNotRequired: Bool {
        if case .notRequired = self { return true }
        return false
    }
}

enum ProvenanceAuditStatus: String, Equatable {
    case notRequired
    case present
    case missing
    case invalid
    case incomplete
    case stale
    case legacy
}

struct ProvenanceAuditResult: Equatable {
    var status: ProvenanceAuditStatus
    var requirement: ProvenanceRequirement
    var sidecarURL: URL?
    var messages: [String]
    /// Whether the record is a bare run or primitive record, the Older record format, whatever its status.
    var isOlderRecordFormat = false

    var isBlocking: Bool {
        switch status {
        case .missing, .invalid, .incomplete, .stale:
            return !requirement.isNotRequired
        case .notRequired, .present, .legacy:
            return false
        }
    }

    static let notRequired = ProvenanceAuditResult(
        status: .notRequired,
        requirement: .notRequired,
        sidecarURL: nil,
        messages: []
    )
}

struct ProvenanceCoverageMonitor {
    private let scientificExtensions: Set<String> = [
        "lungfishref",
        "lungfishfastq",
        "lungfishmsa",
        "lungfishtree",
        "lungfishprimers",
        "bam",
        "cram",
        "vcf",
        "bcf",
        "fasta",
        "fa",
        "fastq",
        "fq",
    ]

    func requirement(for item: ProvenanceInspectableItem) -> ProvenanceRequirement {
        if let sidebarType = item.sidebarType, requiresProvenance(sidebarType) {
            return .required("Scientific sidebar item")
        }

        if let url = item.url, requiresProvenance(url: url) {
            return .required("Scientific file or bundle")
        }

        if item.url != nil && requiresProvenance(contentMode: item.contentMode) {
            return .required("Scientific Inspector content")
        }

        return .notRequired
    }

    /// Reads the record that applies to `item` and reports whether it is there and complete.
    ///
    /// The audit only reads. A result with no record is Missing, and nothing is written to fill the gap.
    func audit(_ item: ProvenanceInspectableItem) -> ProvenanceAuditResult {
        audit(item, resolved: item.url.flatMap { ProvenanceRecorder.findProvenanceReading(for: $0) })
    }

    /// The audit of a record the caller already found, with the shape it decoded as, so one walk of the
    /// folders serves the audit and the lookup. A bare run or primitive record can read as the Older
    /// record format, and never an envelope or a typed record.
    func audit(
        _ item: ProvenanceInspectableItem,
        resolved: (sidecarURL: URL, reading: ProvenanceEnvelopeReader.Reading)?
    ) -> ProvenanceAuditResult {
        let requirement = requirement(for: item)
        guard let url = item.url else {
            guard !requirement.isNotRequired else { return .notRequired }
            return ProvenanceAuditResult(
                status: .missing,
                requirement: requirement,
                sidecarURL: nil,
                messages: ["No selected file or bundle URL is available for provenance lookup."]
            )
        }

        guard let resolved else {
            guard !requirement.isNotRequired else { return .notRequired }
            return ProvenanceAuditResult(
                status: .missing,
                requirement: requirement,
                sidecarURL: nil,
                messages: ["No provenance sidecar was found for \(url.lastPathComponent)."]
            )
        }

        return recordAudit(resolved, requirement: requirement)
    }

    private func requiresProvenance(_ type: SidebarItemType) -> Bool {
        switch type {
        case .sequence,
             .annotation,
             .alignment,
             .coverage,
             .referenceBundle,
             .mhcReferenceBundle,
             .multipleSequenceAlignmentBundle,
             .phylogeneticTreeBundle,
             .fastqBundle,
             .primerAnalysisBundle,
             .primerSchemeBundle,
             .genotypeResultBundle,
             .twelveSAmpliconResultBundle,
             .classificationResult,
             .esvirituResult,
             .taxTriageResult,
             .naoMgsResult,
             .nvdResult,
             .czIdResult,
             .analysisResult, .registeredBundle:
            return true
        case .group,
             .folder,
             .project,
             .document,
             .image,
             .unknown,
             .batchGroup:
            return false
        }
    }

    private func requiresProvenance(url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        if filename.hasSuffix(".fastq.gz") || filename.hasSuffix(".fq.gz") {
            return true
        }
        if filename.hasSuffix(".fasta.gz")
            || filename.hasSuffix(".fa.gz")
            || filename.hasSuffix(".vcf.gz") {
            return true
        }
        let pathExtension = url.pathExtension.lowercased()
        return scientificExtensions.contains(pathExtension)
    }

    private func requiresProvenance(contentMode: ViewportContentMode) -> Bool {
        switch contentMode {
        case .genomics, .mapping, .assembly, .fastq, .metagenomics, .genotype:
            return true
        case .empty, .preview:
            return false
        }
    }
}

struct ProvenanceWarningRow: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
}

struct ProvenanceLineageRun: Identifiable, Equatable {
    var id: UUID
    var title: String
    var subtitle: String
    var steps: [ProvenanceLineageStep]
}

struct ProvenanceLineageStep: Identifiable, Equatable {
    var id: UUID
    var ordinal: Int
    var toolName: String
    var toolVersion: String
    /// The recorded command, kept whole for the copy text, help and accessibility.
    var command: String
    /// The command as the Inspector shows it: each path argument
    /// project-relative or by name, per ProvenanceCommandPresentation.
    var commandLabel: String? = nil
    /// Recorded paths, for the copy text, help and accessibility.
    var inputPaths: [String]
    var outputPaths: [String]
    /// The same paths as the Inspector shows them: project-relative, a file
    /// name for a file outside the project, with a note on a vanished
    /// intermediate. Equal in count to `inputPaths` and `outputPaths`.
    var inputPathLabels: [String] = []
    var outputPathLabels: [String] = []
    var exitStatus: Int?
    var wallTimeSeconds: TimeInterval?
    var stderr: String?
    var dependsOn: [UUID]
    /// The lines the step's observation adds (Phase 2.10 U37), a storage step's lines on how its gzip was written
    /// (C4-10) and a node step's "Version and build" (C4-13), each nil when the record holds none of its fields.
    var observation: ProvenanceStepTerminationDisplay? = nil
    var storage: ProvenanceStepStorageDisplay? = nil, versionAndBuild: String? = nil

    var displayCommand: String { commandLabel ?? command }
}

struct ProvenanceFileRow: Identifiable, Equatable {
    var id: String { "\(role)|\(path)" }
    var role: String
    /// The recorded path, kept whole for the copy text, help and accessibility.
    var path: String
    /// The path as shown: project-relative inside the project, the file name outside it.
    var displayPath: String
    var checksumSHA256: String?
    var fileSize: UInt64?
    var fileSizeLabel: String
    var format: String?
    var originPath: String?
    var sourceProvenancePath: String?
    var searchText: String = ""
    var isCollapsedGroup: Bool = false
    /// Where the file is when that is not simply "in this project":
    /// `intermediate file, not kept`, `outside the project`.
    var detail: String? = nil

    /// The tooltip and accessibility value: the note, then the recorded path.
    var helpText: String {
        guard let detail, let first = detail.first else { return path }
        return "\(first.uppercased())\(detail.dropFirst()). \(path)"
    }

    var accessibilityValue: String { helpText }
}

struct ProvenanceOptionRow: Identifiable, Equatable {
    var id: String { "\(kind)|\(name)" }
    var kind: String
    var name: String
    /// The recorded value, kept whole for the copy text, help and accessibility.
    var value: String
    /// The value as the Inspector shows it, with paths project-relative.
    var valueLabel: String? = nil

    var displayValue: String { valueLabel ?? value }
}

struct ProvenanceRuntimeRow: Identifiable, Equatable {
    var id: String { label }
    var label: String
    var value: String
}

struct ProvenanceSource: Identifiable {
    var id: String
    var name: String
    var item: ProvenanceInspectableItem
    /// Already validated by an immutable native bundle loader; never run legacy discovery.
    var verifiedRecord: VerifiedProvenanceRecord? = nil
}

struct VerifiedProvenanceRecord {
    let envelope: ProvenanceEnvelope
    let sidecarURL: URL
    /// Whether the record stated how its run ended, as its loader read it. Nil counts as stated (`statesItsStatus`).
    var statusWasRecorded: Bool? = nil
}

@Observable
@MainActor
final class ProvenanceInspectorViewModel {
    nonisolated static let maximumDisplayedFileRows = 500
    nonisolated static let maximumDisplayedStepPaths = 200

    var currentItem: ProvenanceInspectableItem?
    /// The scope of the project window that shows this Inspector. The Inspector hands it over with its own, and the
    /// notice of an affected result carries it so that only the viewers of that window take the rows.
    var windowStateScope: WindowStateScope?
    private(set) var sources: [ProvenanceSource] = []
    private(set) var selectedSourceID = ""

    /// The manifest supplies the final stored payload paths, so track lookup and export
    /// continue to use the same audited provenance resolver as sidebar selections.
    ///
    /// - Parameters:
    ///   - alignments: The bundle's alignment tracks, offered after `tracks` by the same
    ///     route (``trackSources(variants:alignments:root:contentMode:)``), so a trimmed
    ///     BAM shows the Affected rows of its primer trim record (AFFECTED-ALIGNMENT-TRACK-NO-ROUTE).
    ///   - trackRootURL: The bundle whose manifest lists `tracks`. Defaults to the
    ///     selected item itself; a mapping result passes its embedded viewer bundle.
    ///   - bundleSourceName: The picker label for the selected item's own record.
    func configureVariantSources(
        bundleItem: ProvenanceInspectableItem,
        tracks: [VariantTrackInfo],
        alignments: [AlignmentTrackInfo] = [],
        trackRootURL: URL? = nil,
        bundleSourceName: String = "Bundle"
    ) {
        guard let bundleURL = bundleItem.url else { return }
        let itemID = bundleURL.standardizedFileURL.path
        let root = (trackRootURL ?? bundleURL).standardizedFileURL
        let trackSources = Self.trackSources(
            variants: tracks, alignments: alignments, root: root, contentMode: bundleItem.contentMode
        )
        guard !trackSources.isEmpty else { return }
        sources = [ProvenanceSource(id: itemID, name: bundleSourceName, item: bundleItem)] + trackSources
        selectedSourceID = itemID
    }

    /// Restores a Source picker captured before the current item was reloaded.
    ///
    /// Re-resolving the same item (for example after a viewport content-mode
    /// change) goes through `load(item:)`, which clears the picker. When the
    /// reloaded item is one of the captured sources, the picker comes back with
    /// every source re-targeted to the current content mode and the reloaded
    /// item still selected. Otherwise the captured picker is discarded.
    func restoreSources(_ captured: [ProvenanceSource]) {
        guard captured.count > 1,
              let current = currentItem,
              let currentURL = current.url?.standardizedFileURL,
              let match = captured.first(where: {
                  $0.item.url?.standardizedFileURL == currentURL
              }) else { return }
        sources = captured.map { source in
            var source = source
            source.item.contentMode = current.contentMode
            return source
        }
        selectedSourceID = match.id
    }

    func selectSource(id: String) {
        guard let source = sources.first(where: { $0.id == id }) else { return }
        let availableSources = sources
        if let record = source.verifiedRecord {
            presentVerified(item: source.item, record: record)
        } else {
            load(item: source.item)
        }
        sources = availableSources
        selectedSourceID = id
    }

    /// Presents native bundle provenance using the same Inspector UI and export actions,
    /// without searching for, repairing, or rewriting scientific data on disk.
    func configureVerifiedSources(_ records: [ProvenanceSource]) {
        guard let source = records.first, let record = source.verifiedRecord else { return }
        presentVerified(item: source.item, record: record)
        sources = records
        selectedSourceID = source.id
    }

    private func presentVerified(item: ProvenanceInspectableItem, record: VerifiedProvenanceRecord) {
        clear()
        currentItem = item
        apply(LookupOutcome(
            audit: .init(status: .present, requirement: .required("Verified scientific bundle"),
                         sidecarURL: record.sidecarURL, messages: []),
            resolvedEnvelope: record.envelope, resolvedSidecarURL: record.sidecarURL, upstreamRuns: [],
            statusWasRecorded: record.statesItsStatus, toolRoot: PortablePath.defaultManagedRoots.toolRoot), item: item)
    }

    func presentUnavailableVerifiedRecord(item: ProvenanceInspectableItem, message: String) {
        clear()
        currentItem = item
        audit = .init(status: .invalid, requirement: .required("Scientific bundle"),
                      sidecarURL: nil, messages: [message])
        buildMissingState(item: item)
    }
    var audit: ProvenanceAuditResult = .notRequired
    var summary = ProvenanceRunSummary()
    var warnings: [ProvenanceWarningRow] = []
    var lineageRuns: [ProvenanceLineageRun] = []
    var fileRows: [ProvenanceFileRow] = []
    var optionRows: [ProvenanceOptionRow] = []
    var runtimeRows: [ProvenanceRuntimeRow] = []
    /// The Raw JSON pane's text, and what its Copy button copies. It is the sidecar file's own text
    /// when the lookup could read it, and the record encoded again when it could not. It is empty
    /// for a record past the display caps.
    var rawJSON: String = ""
    /// Where `rawJSON` came from, which the pane says when it is not the file's own text.
    var rawJSONSource: ProvenanceRawJSONSource = .none
    var copyableText: String = ""
    var resolvedEnvelope: ProvenanceEnvelope?
    var resolvedSidecarURL: URL?
    var searchText: String = ""
    var isLoading: Bool = false
    var onExportRequested: ((ProvenanceExportFormat) -> Void)?

    /// The pasteboard the Raw JSON Copy button writes. Tests substitute a private one.
    @ObservationIgnored var pasteboard: NSPasteboard = .general
    /// What the Raw JSON Reveal in Finder button does with the sidecar. Tests substitute their own.
    @ObservationIgnored var revealer: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    private let monitor: ProvenanceCoverageMonitor

    /// Bumped on every `load(item:)`/`clear()` call. A lookup's result is applied only if the
    /// generation it captured still matches, so a superseded lookup never overwrites a newer
    /// selection. Idiom: `SequenceViewerView.fastaOperationFetchGeneration`.
    private var loadGeneration: Int = 0
    private let lineageResolver: ProvenanceLineageResolver
    /// The lookup of `currentItem`, running or finished, with the sidecar index's change count when
    /// it started. A newer load or a clear cancels its detached task, which inherits no cancellation.
    @ObservationIgnored private var lookup: (item: ProvenanceInspectableItem, sidecarChanges: Int, task: Task<LookupOutcome?, Never>)?
    /// The detached task of the current lookup. Tests await it to see a cancelled walk end.
    var lookupTask: Task<LookupOutcome?, Never>? { lookup?.task }
    /// Called once when a lookup ends with a record and its lineage, never for a superseded one.
    /// The Inspector says "Lineage ready" to VoiceOver from it while the Provenance tab shows.
    @ObservationIgnored var onLineageReady: (() -> Void)?
    /// The item the last ready call was for, so one open of an item makes one call.
    @ObservationIgnored private var lineageReadyPath: String?
    /// Whether the clear and lookup of the current item tell the viewer's affected-results strip. A load of part of
    /// the result the viewer shows, such as a classifier detection's alignment evidence, does not, so the strip of
    /// that result stays while the Inspector shows the part.
    @ObservationIgnored var speaksForViewer = true

    init(
        monitor: ProvenanceCoverageMonitor = ProvenanceCoverageMonitor(),
        lineageResolver: ProvenanceLineageResolver = ProvenanceLineageResolver()
    ) {
        self.monitor = monitor
        self.lineageResolver = lineageResolver
    }

    var shouldShowTab: Bool {
        audit.status != .notRequired
    }

    /// Empties the record and tells the viewer's strip that no row matches, so a strip never outlives the item it
    /// spoke for. A load clears first, and its lookup tells the strip again when it ends. A clear for part of the
    /// shown result passes `speaksForViewer: false` and leaves the strip.
    func clear(speaksForViewer: Bool = true) {
        loadGeneration += 1
        lookup?.task.cancel()
        lookup = nil
        isLoading = false
        currentItem = nil
        sources = []
        selectedSourceID = ""
        audit = .notRequired
        summary = ProvenanceRunSummary()
        warnings = []
        lineageRuns = []
        fileRows = []
        optionRows = []
        runtimeRows = []
        rawJSON = ""
        rawJSONSource = .none
        copyableText = ""
        resolvedEnvelope = nil
        resolvedSidecarURL = nil
        searchText = ""
        self.speaksForViewer = speaksForViewer
        if speaksForViewer { postAffectedResults([]) }
    }

    /// Updates the inspected item and resolves its provenance off the main actor.
    ///
    /// `currentItem` and `isLoading` update at once. The sidecar lookup and the lineage walk run in
    /// `Task.detached`, because a nonisolated async function with no suspension point would run on
    /// the caller's thread. One open asks for the same item two to four times, so a load of the
    /// item whose lookup is running, or finished with no sidecar changed since, returns at once.
    /// Any other load cancels the running lookup, whose result the generation check then drops
    /// without a word, as UX ruling Q-S1 sets for a lookup a selection change replaced.
    func load(item: ProvenanceInspectableItem, clearWhenUnavailable: Bool = false, speaksForViewer: Bool = true) {
        if let lookup, lookup.item == item, currentItem == item,
           lookup.sidecarChanges == lineageResolver.sidecarIndex.changeCount {
            return
        }
        // Clear the previous record before publishing the new target. Copy, raw JSON,
        // and visible lineage must all agree with the currently selected source.
        clear(speaksForViewer: speaksForViewer)
        let thisGeneration = loadGeneration
        currentItem = item
        isLoading = true
        if item.url?.standardizedFileURL.path != lineageReadyPath { lineageReadyPath = nil }

        let monitor = self.monitor
        let resolver = self.lineageResolver
        let task = Task.detached(priority: .userInitiated) {
            await Self.performLookup(item: item, monitor: monitor, resolver: resolver)
        }
        lookup = (item, resolver.sidecarIndex.changeCount, task)
        Task { @MainActor [weak self] in
            let outcome = await task.value
            guard let self, thisGeneration == self.loadGeneration, let outcome else { return }
            self.isLoading = false
            if clearWhenUnavailable, outcome.resolvedEnvelope == nil {
                self.clear(speaksForViewer: speaksForViewer)
            } else {
                self.apply(outcome, item: item)
                // The floor's line a demultiplexing run printed, which its record keeps, so a reopen, move or copy still
                // shows it under Warnings and Copy carries it (DEMUX-FLOOR-DECOY-MAX).
                if let line = outcome.resolvedEnvelope.flatMap({ DemultiplexChanceWords.recordedLine(in: $0.options.explicit) }) {
                    self.warnings.append(ProvenanceWarningRow(title: DemultiplexChanceWords.recordedLineTitle, message: line))
                    self.copyableText = self.buildCopyableText()
                }
                self.callLineageReady(for: item, found: outcome.resolvedEnvelope != nil)
            }
            self.applyAffectedResults(kind: outcome.affectedResultKind, rows: outcome.affectedRows)
        }
    }

    /// One ready call per opened item, and only for a lookup that found a record.
    private func callLineageReady(for item: ProvenanceInspectableItem, found: Bool) {
        guard found, let path = item.url?.standardizedFileURL.path, path != lineageReadyPath else { return }
        lineageReadyPath = path
        onLineageReady?()
    }

    /// The off-main part of `load(item:)`: the read-only coverage audit, the sidecar lookup, the lineage walk and the
    /// one read of the managed tool root that the shown commands take (M875). Pure with respect to `self`, so it is
    /// safe to run detached. Nil when the lookup was cancelled, which only a newer load or a clear does.
    nonisolated private static func performLookup(
        item: ProvenanceInspectableItem,
        monitor: ProvenanceCoverageMonitor,
        resolver: ProvenanceLineageResolver
    ) async -> LookupOutcome? {
        #if DEBUG
        loadThreadingProbe?()
        await loadFetchGate?()
        #endif
        guard !Task.isCancelled else { return nil }
        // One walk finds the record with the shape it decoded as, and the audit and the lookup share it. A genotyping result
        // reads its run's record first, which names the build that made the calls, before the record a sample metadata
        // import wrote beside it (GENOTYPE-IMPORT-HIDES-TTL-ROW, `FullLengthONTMHCGenotypingRunRequest.provenanceURL`).
        let runRecord = item.sidebarType == .genotypeResultBundle
            ? item.url?.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename) : nil
        let resolved = runRecord.flatMap { url in
            ((try? ProvenanceEnvelopeReader.read(fromSidecar: url)) ?? nil).map { (sidecarURL: url, reading: $0) }
        } ?? item.url.flatMap { ProvenanceRecorder.findProvenanceReading(for: $0) }
        let audit = monitor.audit(item, resolved: resolved)
        guard let url = item.url, let resolved else {
            return LookupOutcome(audit: audit, resolvedEnvelope: nil, resolvedSidecarURL: nil, upstreamRuns: [])
        }
        let envelope = resolved.reading.envelope
        // The records that fed this one, upstream first, so the lineage
        // starts at the reads rather than at the selected result.
        let upstream = resolver
            .resolve(envelope: envelope, sidecarURL: resolved.sidecarURL, sourceRootURL: url)
            .dropLast()
        // A walk that stopped part way holds part of a lineage, and nobody waits for it.
        guard !Task.isCancelled else { return nil }
        // A moved demultiplexing result reads the definition its run kept beside the record (DEMUX-SATURATED-KIT-ROW-NEEDS-
        // DEFINITION-FILE), or in a folder above it, as a sample of a FASTA run does (``keptDefinitionFolder(of:from:)``).
        var recordFolder = resolved.sidecarURL.deletingLastPathComponent()
        var kind = affectedResultKind(for: item, envelope: envelope)
        if kind == .fastqDemultiplex {
            recordFolder = keptDefinitionFolder(of: envelope, from: recordFolder)
            kind = AffectedResults.kind(of: envelope, recordFolder: recordFolder)
        }
        return LookupOutcome(
            audit: audit,
            resolvedEnvelope: envelope,
            resolvedSidecarURL: resolved.sidecarURL,
            upstreamRuns: upstream.map { ProvenanceUpstreamRun(envelope: $0.envelope, sidecarURL: $0.sidecarURL) },
            sidecarText: sidecarText(at: resolved.sidecarURL, for: envelope),
            reading: resolved.reading, toolRoot: PortablePath.defaultManagedRoots.toolRoot,
            affectedResultKind: kind,
            affectedRows: affectedRows(for: item, envelope: envelope, kind: kind, recordFolder: recordFolder)
        )
    }

    /// The folder that holds the definition a demultiplexing run kept: `recordFolder`, or the nearest folder above it, up to
    /// the project root, that holds a file of the kept copy's name. A FASTA run writes a record in each sample bundle, one
    /// folder below the run folder that keeps the copy (`FastqCommand.swift:392,557-573`). The copy is a `kit` or
    /// `customBarcodeKit` path in the recorded `output` folder, as `AffectedResults.keptCopy(of:_:in:)` reads it. With no such
    /// path, no project or no copy found, it is `recordFolder` (AFFECTED-MOVED-FASTA-RUN-SAMPLE-NO-KEPT-COPY).
    nonisolated private static func keptDefinitionFolder(of envelope: ProvenanceEnvelope, from recordFolder: URL) -> URL {
        let options = envelope.options.explicit
        func recorded(_ key: String) -> URL? {
            switch options[key] {
            case .file(let url)?: return url
            case .string(let path)?: return URL(fileURLWithPath: path)
            default: return nil
            }
        }
        guard let output = recorded("output")?.standardizedFileURL.path else { return recordFolder }
        let names = ["kit", "customBarcodeKit"].compactMap(recorded)
            .filter { $0.deletingLastPathComponent().standardizedFileURL.path == output }
            .map(\.lastPathComponent)
        guard !names.isEmpty, let project = ProjectTempDirectory.findProjectRoot(recordFolder)?.standardizedFileURL.path
        else { return recordFolder }
        var folder = recordFolder.standardizedFileURL
        while true {
            if names.contains(where: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) {
                return folder
            }
            if folder.path == project || folder.pathComponents.count <= 1 { return recordFolder }
            folder = folder.deletingLastPathComponent()
        }
    }

    struct ProvenanceUpstreamRun: Sendable {
        var envelope: ProvenanceEnvelope
        var sidecarURL: URL?
    }

    struct LookupOutcome: Sendable {
        var audit: ProvenanceAuditResult
        var resolvedEnvelope: ProvenanceEnvelope?
        var resolvedSidecarURL: URL?
        var upstreamRuns: [ProvenanceUpstreamRun]
        /// The sidecar file's text for Raw JSON. Nil when the pane shows the encoded record.
        var sidecarText: String? = nil
        /// What the reader made of the record: the shape that decoded it and whether it invented the date.
        var reading: ProvenanceEnvelopeReader.Reading? = nil
        var statusWasRecorded: Bool? = nil
        var toolRoot: URL? = nil
        /// The kind of affected result the item is and the rows it shows, which a TaxTriage result's database can narrow,
        /// worked out here so that the main actor reads no file for them (``ProvenanceInspectorViewModel/applyAffectedResults(kind:rows:)``).
        var affectedResultKind: AffectedResultKind? = nil
        var affectedRows: [AffectedResultRow]? = nil
    }

    /// Applies a completed off-main lookup's result to published state. Must only be called
    /// after the caller has confirmed `loadGeneration` still matches.
    private func apply(_ outcome: LookupOutcome, item: ProvenanceInspectableItem) {
        audit = outcome.audit
        guard let envelope = outcome.resolvedEnvelope, let sidecarURL = outcome.resolvedSidecarURL else {
            resolvedEnvelope = nil
            resolvedSidecarURL = nil
            buildMissingState(item: item)
            return
        }

        resolvedEnvelope = envelope
        resolvedSidecarURL = sidecarURL
        buildPresentState(
            envelope: envelope,
            sidecarURL: sidecarURL,
            upstreamRuns: outcome.upstreamRuns,
            sidecarText: outcome.sidecarText,
            reading: outcome.reading,
            statusWasRecorded: outcome.statusWasRecorded, toolRoot: outcome.toolRoot
        )
    }

    #if DEBUG
    /// Test-only probe called once at the start of `performLookup`, inside the detached task, so a
    /// test can see the lookup run off the main thread and count lookups. Idiom:
    /// `ReferenceBundleAnnotationImportService.threadingProbe`. Not compiled into release builds.
    nonisolated(unsafe) static var loadThreadingProbe: (@Sendable () -> Void)?

    /// Test seam awaited right after `loadThreadingProbe` and before the sidecar lookup, so a test
    /// can hold one lookup while a newer load supersedes it. Idiom: `SequenceViewerView.fastaOperationFetchGate`.
    nonisolated(unsafe) static var loadFetchGate: (@Sendable () async -> Void)?
    #endif

    func export(format: ProvenanceExportFormat) {
        onExportRequested?(format)
    }

    /// Puts the Raw JSON text, as the pane shows it, on `pasteboard`.
    func copyRawJSON() {
        guard !rawJSON.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(rawJSON, forType: .string)
    }

    private func buildMissingState(item: ProvenanceInspectableItem) {
        let title = item.displayName ?? item.url?.lastPathComponent ?? "Selection"
        summary = ProvenanceRunSummary(
            workflowName: title,
            statusLabel: audit.status.displayName
        )
        warnings = warningRows(for: audit)
        if warnings.isEmpty && audit.status == .missing {
            warnings = [
                ProvenanceWarningRow(
                    title: "Missing provenance",
                    message: "This scientific bundle/result is required to have a complete provenance sidecar."
                )
            ]
        }
        lineageRuns = []
        fileRows = []
        optionRows = []
        runtimeRows = []
        rawJSON = ""
        copyableText = warnings.map { "\($0.title)\n\($0.message)" }.joined(separator: "\n\n")
    }

    private func buildPresentState(
        envelope: ProvenanceEnvelope,
        sidecarURL: URL,
        upstreamRuns: [ProvenanceUpstreamRun] = [],
        sidecarText: String? = nil,
        reading: ProvenanceEnvelopeReader.Reading? = nil,
        statusWasRecorded: Bool? = nil, toolRoot: URL? = nil
    ) {
        // Paths are shown relative to the project the sidecar lies in; the
        // recorded path stays in the copy text, the tooltip and accessibility.
        let projectURL = PortablePath.anchors(for: sidecarURL).project
        let deduplicatedDescriptors = Self.deduplicatedFileDescriptors(Self.allFileDescriptors(in: envelope))
        let fastqPresentation = ProvenanceFASTQBundlePresentation(
            envelope: envelope,
            descriptors: deduplicatedDescriptors
        )
        let completeFileRows = buildFileRows(
            deduplicatedDescriptors,
            fastqPresentation: fastqPresentation,
            projectURL: projectURL
        )
        let presentationWarnings = largeRecordWarningRows(
            fileRowCount: deduplicatedDescriptors.count,
            envelope: envelope
        )
        let toolIdentity = ProvenanceToolIdentityText.parse(toolName: envelope.toolName, toolVersion: envelope.toolVersion)
        summary = ProvenanceRunSummary(
            workflowName: envelope.workflowName,
            workflowVersion: envelope.workflowVersion.map {
                $0.isBlankOrUnknown ? $0 : ProvenanceToolIdentityText.appVersionLabel($0)
            } ?? "Not recorded",
            toolName: envelope.toolName,
            toolVersion: envelope.toolVersion.isBlankOrUnknown ? "" : toolIdentity.displayVersion,
            createdAt: envelope.createdAt,
            schemaVersion: envelope.schemaVersion,
            runID: envelope.id,
            sidecarPath: sidecarURL.path,
            sidecarDisplayPath: ProvenancePathPresentation.present(sidecarURL.path, projectURL: projectURL).label,
            statusLabel: audit.status.displayName,
            exitStatus: envelope.exitStatus,
            wallTimeSeconds: envelope.wallTimeSeconds,
            stepCount: envelope.steps.count,
            inputCount: inputDescriptors(in: envelope).count,
            outputCount: outputDescriptors(in: envelope).count,
            signatureCount: envelope.signatures.count
        )
        applyReading(reading, to: envelope)
        applyRunStatus(reading, to: envelope)
        applyVerifiedRunStatus(statusWasRecorded, to: envelope)
        warnings = warningRows(for: audit)
            + stepWarningRows(for: envelope)
            + fastqPresentation.warningRows()
            + presentationWarnings
        lineageRuns = upstreamRuns.map { lineageRun(for: $0.envelope, fastqPresentation: nil, projectURL: projectURL, toolRoot: toolRoot) }
            + [lineageRun(for: envelope, fastqPresentation: fastqPresentation, projectURL: projectURL, toolRoot: toolRoot)]
        fileRows = Array(completeFileRows.prefix(Self.maximumDisplayedFileRows))
        optionRows = buildOptionRows(envelope.options, projectURL: projectURL, toolRoot: toolRoot)
        runtimeRows = Self.withoutUnrecordedProcessID(buildRuntimeRows(envelope.runtimeIdentity), in: envelope, reading: reading)
        applyRawJSON(for: envelope, fileRowCount: deduplicatedDescriptors.count, sidecarText: sidecarText)
        copyableText = buildCopyableText()
    }

    /// One lineage entry for a record: its steps in order, with the version
    /// spelt as a reader should see it (`bcftools v1.24`, never `vLungfish dev (0)`).
    private func lineageRun(
        for envelope: ProvenanceEnvelope,
        fastqPresentation: ProvenanceFASTQBundlePresentation?,
        projectURL: URL?, toolRoot: URL?
    ) -> ProvenanceLineageRun {
        let identity = ProvenanceToolIdentityText.parse(toolName: envelope.toolName, toolVersion: envelope.toolVersion)
        return ProvenanceLineageRun(
            id: envelope.id,
            title: envelope.workflowName,
            subtitle: identity.displayLabel,
            steps: envelope.steps.enumerated().map { index, step in
                let stepIdentity = ProvenanceToolIdentityText.parse(toolName: step.toolName, toolVersion: step.toolVersion)
                let inputs = fastqPresentation.map {
                    cappedPresentationPathList(step.inputs, fastqPresentation: $0)
                } ?? cappedPathList(step.inputs.map(\.path))
                let outputs = cappedPathList(step.outputs.map(\.path))
                return ProvenanceLineageStep(
                    id: step.id,
                    ordinal: index + 1,
                    toolName: ProvenanceNodeRuntimeDisplay.title(of: step) ?? step.toolName,
                    toolVersion: stepIdentity.displayVersion,
                    command: ProvenanceCommandPresentation.quotingProjectPath(step.reproducibleCommand, projectURL: projectURL),
                    commandLabel: ProvenanceCommandPresentation
                        .display(step.reproducibleCommand, projectURL: projectURL, toolRoot: toolRoot),
                    inputPaths: inputs, outputPaths: outputs,
                    inputPathLabels: inputs.map { pathLabel($0, projectURL: projectURL) },
                    outputPathLabels: outputs.map { pathLabel($0, projectURL: projectURL) },
                    exitStatus: step.exitStatus, wallTimeSeconds: step.wallTimeSeconds,
                    stderr: step.stderr?.strippingANSIEscapeSequences(), dependsOn: step.dependsOn,
                    observation: ProvenanceStepTerminationDisplay(step.observation),
                    storage: ProvenanceStepStorageDisplay(step, in: envelope), versionAndBuild: ProvenanceNodeRuntimeDisplay.versionAndBuild(of: step)
                )
            }
        )
    }

    private func warningRows(for audit: ProvenanceAuditResult) -> [ProvenanceWarningRow] {
        audit.messages.map {
            ProvenanceWarningRow(title: warningTitle(for: audit.status, message: $0), message: $0)
        }
    }

    private func warningTitle(for status: ProvenanceAuditStatus, message: String) -> String {
        if message.hasPrefix("Missing checksum or size") {
            return "File metadata incomplete"
        }
        if message == ProvenanceRecordShapeRule.olderRecordFormatMessage {
            return ProvenanceRecordShapeRule.olderRecordFormatTitle
        }
        switch status {
        case .notRequired, .present:
            return "Provenance"
        case .missing, .invalid, .incomplete, .stale, .legacy:
            return status.displayName
        }
    }

    private func stepWarningRows(for envelope: ProvenanceEnvelope) -> [ProvenanceWarningRow] {
        envelope.steps.compactMap { step in
            guard let exitStatus = step.exitStatus, exitStatus != 0 else { return nil }
            let stepName = step.toolName.isBlankOrUnknown ? "Workflow step" : step.toolName
            return ProvenanceWarningRow(
                title: "Step exited non-zero",
                message: "\(stepName) exited with status \(exitStatus); see stderr in Lineage for details."
            )
        }
    }

    private func inputDescriptors(in envelope: ProvenanceEnvelope) -> [ProvenanceFileDescriptor] {
        Self.deduplicatedFileDescriptors(
            Self.allFileDescriptors(in: envelope).filter {
                $0.role == .input || $0.role == .reference || $0.role == .index
            }
        )
    }

    private func outputDescriptors(in envelope: ProvenanceEnvelope) -> [ProvenanceFileDescriptor] {
        Self.deduplicatedFileDescriptors(
            Self.allFileDescriptors(in: envelope).filter {
                $0.role == .output || $0.role == .report || $0.role == .log
            }
        )
    }

    nonisolated static func allFileDescriptors(in envelope: ProvenanceEnvelope) -> [ProvenanceFileDescriptor] {
        envelope.files
            + (envelope.output.map { [$0] } ?? [])
            + envelope.outputs
            + envelope.steps.flatMap { $0.inputs + $0.outputs }
    }

    nonisolated static func deduplicatedFileDescriptors(_ descriptors: [ProvenanceFileDescriptor]) -> [ProvenanceFileDescriptor] {
        var seen = Set<String>()
        return descriptors.filter { descriptor in
            let key = "\(descriptor.role.rawValue)|\(descriptor.path)"
            return seen.insert(key).inserted
        }
    }

    /// A step path list entry as the Inspector shows it. A collapsed FASTQ
    /// bundle label and the "... more paths omitted" note are not paths and
    /// pass through.
    private func pathLabel(_ entry: String, projectURL: URL?) -> String {
        guard entry.hasPrefix("/") || entry.hasPrefix("pipe:") || entry.hasPrefix("<") else { return entry }
        return ProvenancePathPresentation.present(entry, projectURL: projectURL).listLabel
    }

    private func buildFileRows(
        _ descriptors: [ProvenanceFileDescriptor],
        fastqPresentation: ProvenanceFASTQBundlePresentation,
        projectURL: URL?
    ) -> [ProvenanceFileRow] {
        var rows: [ProvenanceFileRow] = []
        var emittedFASTQBundles = Set<String>()

        for descriptor in descriptors {
            if let group = fastqPresentation.group(for: descriptor) {
                guard emittedFASTQBundles.insert(group.bundlePath).inserted else { continue }
                let presentation = ProvenancePathPresentation.present(group.bundlePath, projectURL: projectURL)
                rows.append(
                    ProvenanceFileRow(
                        role: descriptor.role.displayName,
                        path: group.bundlePath,
                        displayPath: presentation.location == .external ? group.bundleName : presentation.label.middleTruncatedPath(),
                        checksumSHA256: nil,
                        fileSize: group.totalBytes,
                        fileSizeLabel: group.fileSizeLabel,
                        format: "FASTQ bundle",
                        originPath: nil,
                        sourceProvenancePath: nil,
                        searchText: group.searchText,
                        isCollapsedGroup: true,
                        detail: presentation.detail
                    )
                )
                continue
            }

            let presentation = ProvenancePathPresentation.present(descriptor.path, projectURL: projectURL)
            let format = descriptor.resolvedFormat
            rows.append(
                ProvenanceFileRow(
                    role: descriptor.role.displayName,
                    path: descriptor.path,
                    displayPath: presentation.label.middleTruncatedPath(),
                    checksumSHA256: descriptor.checksumSHA256,
                    fileSize: descriptor.fileSize,
                    fileSizeLabel: descriptor.fileSize.map(LungfishFormatters.formatBytes) ?? "Size not recorded",
                    format: format == .unknown ? nil : format.displayName,
                    originPath: descriptor.originPath,
                    sourceProvenancePath: descriptor.sourceProvenancePath,
                    detail: presentation.detail
                )
            )
        }

        return rows.sorted { lhs, rhs in
            if lhs.role == rhs.role {
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            }
            return lhs.role < rhs.role
        }
    }

    private func cappedPresentationPathList(
        _ descriptors: [ProvenanceFileDescriptor],
        fastqPresentation: ProvenanceFASTQBundlePresentation
    ) -> [String] {
        var paths: [String] = []
        var emittedFASTQBundles = Set<String>()
        var emittedPaths = Set<String>()

        for descriptor in descriptors {
            if let group = fastqPresentation.group(for: descriptor) {
                guard emittedFASTQBundles.insert(group.bundlePath).inserted else { continue }
                paths.append(group.pathListLabel)
                continue
            }

            guard emittedPaths.insert(descriptor.path).inserted else { continue }
            paths.append(descriptor.path)
        }

        return cappedPathList(paths)
    }

    private func cappedPathList(_ paths: [String]) -> [String] {
        guard paths.count > Self.maximumDisplayedStepPaths else {
            return paths
        }
        let remaining = paths.count - Self.maximumDisplayedStepPaths
        return Array(paths.prefix(Self.maximumDisplayedStepPaths)) + [
            "... \(remaining) more paths omitted from Inspector display; use Export for the complete provenance JSON.",
        ]
    }

    private func largeRecordWarningRows(
        fileRowCount: Int,
        envelope: ProvenanceEnvelope
    ) -> [ProvenanceWarningRow] {
        let hasLargePathList = envelope.steps.contains {
            $0.inputs.count > Self.maximumDisplayedStepPaths
                || $0.outputs.count > Self.maximumDisplayedStepPaths
        }
        guard fileRowCount > Self.maximumDisplayedFileRows || hasLargePathList else {
            return []
        }
        return [
            ProvenanceWarningRow(
                title: "Large provenance record",
                message: "Inspector display is capped at \(Self.maximumDisplayedFileRows) file rows and \(Self.maximumDisplayedStepPaths) paths per step; use Export for the complete provenance JSON."
            ),
        ]
    }

    private func buildOptionRows(_ options: ProvenanceOptions, projectURL: URL?, toolRoot: URL?) -> [ProvenanceOptionRow] {
        rows(from: options.explicit, kind: "Explicit", projectURL: projectURL, toolRoot: toolRoot)
            + rows(from: options.defaults, kind: "Default", projectURL: projectURL, toolRoot: toolRoot)
            + rows(from: options.resolvedDefaults, kind: "Resolved Default", projectURL: projectURL, toolRoot: toolRoot)
    }

    private func rows(from values: [String: ParameterValue], kind: String, projectURL: URL?, toolRoot: URL?) -> [ProvenanceOptionRow] {
        values.keys.sorted().map { key in
            let value = values[key]
            return ProvenanceOptionRow(
                kind: kind, name: key, value: value?.displayValue ?? "",
                valueLabel: value.map { Self.presentedOptionValue($0, projectURL: projectURL, toolRoot: toolRoot) }
            )
        }
    }

    /// An option value as the Inspector shows it. A file is shown the way a
    /// path list shows it, and a string is treated as a command so any path
    /// argument inside it is shown the same way.
    private static func presentedOptionValue(_ value: ParameterValue, projectURL: URL?, toolRoot: URL?) -> String {
        switch value {
        case .string(let string):
            return ProvenanceCommandPresentation.display(string, projectURL: projectURL, toolRoot: toolRoot)
        case .file(let url):
            return ProvenanceCommandPresentation.displayPath(url.path, projectURL: projectURL)
        case .array(let values):
            return values.map { presentedOptionValue($0, projectURL: projectURL, toolRoot: toolRoot) }.joined(separator: ", ")
        case .dictionary(let values):
            return values.keys.sorted()
                .map { "\($0): \(values[$0].map { presentedOptionValue($0, projectURL: projectURL, toolRoot: toolRoot) } ?? "")" }
                .joined(separator: ", ")
        case .integer, .number, .boolean, .null:
            return value.displayValue
        }
    }

    private func buildRuntimeRows(_ runtime: ProvenanceRuntimeIdentity) -> [ProvenanceRuntimeRow] {
        var rows: [ProvenanceRuntimeRow] = [
            ProvenanceRuntimeRow(label: "App Version", value: runtime.appVersion ?? "Not recorded"),
            ProvenanceRuntimeRow(label: "Executable", value: runtime.executablePath ?? "Not recorded"),
            ProvenanceRuntimeRow(label: "Process ID", value: runtime.processIdentifier.map(String.init) ?? "Not recorded"),
            ProvenanceRuntimeRow(label: "OS", value: runtime.operatingSystemVersion ?? "Not recorded"),
            ProvenanceRuntimeRow(label: "Architecture", value: runtime.architecture ?? "Not recorded"),
        ]
        appendOptional("Git Revision", runtime.gitRevision, to: &rows)
        appendOptional("User", runtime.user, to: &rows)
        appendOptional("Conda Environment", runtime.condaEnvironment, to: &rows)
        appendOptional("Conda Prefix", runtime.condaPrefix, to: &rows)
        appendOptional("Plugin Pack", runtime.pluginPack, to: &rows)
        appendOptional("Container Image", runtime.containerImage, to: &rows)
        appendOptional("Container Digest", runtime.containerDigest, to: &rows)
        rows.append(ProvenanceRuntimeRow(label: "Dependency Set", value: runtime.dependencySet.flatMap { $0.isEmpty ? nil : $0 } ?? "Not recorded"))
        return rows + ProvenanceNodeRuntimeDisplay.runtimeRows(runtime)
    }

    private func appendOptional(_ label: String, _ value: String?, to rows: inout [ProvenanceRuntimeRow]) {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        rows.append(ProvenanceRuntimeRow(label: label, value: value))
    }

    /// The record encoded again, for the Raw JSON pane when the file's own text cannot be shown. The
    /// provenance-writers ratchet exempts this file, which encodes only to show.
    static func encodedJSON(_ envelope: ProvenanceEnvelope) -> String {
        guard let data = try? ProvenanceJSON.encoder.encode(envelope) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func buildCopyableText() -> String {
        var sections: [String] = []

        sections.append(labeledLines(title: "Run Summary", rows: runSummaryCopyRows))

        if !warnings.isEmpty {
            sections.append(
                "Warnings\n" + warnings.map { "\($0.title): \($0.message)" }.joined(separator: "\n")
            )
        }

        if !lineageRuns.isEmpty {
            var lines = ["Lineage"]
            for run in lineageRuns {
                lines.append("\(run.title) - \(run.subtitle)")
                for step in run.steps {
                    lines.append(stepCopyText(of: step))
                }
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if !fileRows.isEmpty {
            var lines = ["Files & Outputs"]
            for row in fileRows {
                lines.append("\(row.role): \(row.path)")
                lines.append("  \(fileMetadataSummary(for: row))")
                appendIfPresent("  sha256", row.checksumSHA256 ?? "", to: &lines)
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if !optionRows.isEmpty {
            sections.append(
                labeledLines(
                    title: "Invocation & Options",
                    rows: optionRows.map { ("\($0.name) (\($0.kind))", $0.value) }
                )
            )
        }

        if !runtimeRows.isEmpty {
            sections.append(labeledLines(title: "Runtime", rows: runtimeRows.map { ($0.label, $0.value) }))
        }

        return sections
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    private func labeledLines(title: String, rows: [(String, String)]) -> String {
        var lines = [title]
        for row in rows {
            appendIfPresent(row.0, row.1, to: &lines)
        }
        return lines.joined(separator: "\n")
    }

    func appendList(_ label: String, _ values: [String], to lines: inout [String]) {
        guard !values.isEmpty else { return }
        lines.append("\(label):")
        lines.append(contentsOf: values.map { "  \($0)" })
    }

    func appendIfPresent(_ label: String, _ value: String, to lines: inout [String]) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lines.append("\(label): \(value)")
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

}

private struct ProvenanceFASTQBundlePresentation {
    struct Group: Equatable {
        var bundlePath: String
        var bundleName: String
        var chunkDescriptorCount: Int
        var totalBytes: UInt64?
        var searchText: String

        var fileSizeLabel: String {
            let chunkLabel = "\(chunkDescriptorCount) FASTQ \(chunkDescriptorCount == 1 ? "chunk" : "chunks")"
            guard let totalBytes else { return chunkLabel }
            return "\(chunkLabel) | \(LungfishFormatters.formatBytes(totalBytes))"
        }

        var pathListLabel: String {
            let chunkLabel = "\(chunkDescriptorCount) FASTQ \(chunkDescriptorCount == 1 ? "chunk" : "chunks")"
            guard let totalBytes else { return "\(bundleName) - \(chunkLabel)" }
            return "\(bundleName) - \(chunkLabel) (\(LungfishFormatters.formatBytes(totalBytes)))"
        }
    }

    private struct Accumulator {
        var bundlePath: String
        var paths: [String] = []
        var totalBytes: UInt64 = 0
        var hasKnownSize = false

        mutating func add(_ descriptor: ProvenanceFileDescriptor) {
            paths.append(descriptor.path)
            if let fileSize = descriptor.fileSize {
                totalBytes += fileSize
                hasKnownSize = true
            }
        }

        func group() -> Group {
            Group(
                bundlePath: bundlePath,
                bundleName: URL(fileURLWithPath: bundlePath).lastPathComponent,
                chunkDescriptorCount: paths.count,
                totalBytes: hasKnownSize ? totalBytes : nil,
                searchText: ([bundlePath] + paths).joined(separator: "\n")
            )
        }
    }

    private var bundlePathByDescriptorPath: [String: String] = [:]
    private var groupsByBundlePath: [String: Group] = [:]

    init(envelope: ProvenanceEnvelope, descriptors: [ProvenanceFileDescriptor]) {
        var bundleCandidates = Self.bundleCandidatePaths(from: envelope)
        for descriptor in descriptors where Self.isFASTQInput(descriptor) {
            if let bundlePath = Self.enclosingFASTQBundlePath(for: descriptor.path) {
                bundleCandidates.insert(bundlePath)
            }
        }

        var manifestBundlePathByDescriptorPath: [String: String] = [:]
        for bundlePath in bundleCandidates {
            Self.addManifestMapping(
                bundlePath: bundlePath,
                to: &manifestBundlePathByDescriptorPath
            )
        }

        var accumulators: [String: Accumulator] = [:]
        var seenDescriptorKeys = Set<String>()
        for descriptor in descriptors where Self.isFASTQInput(descriptor) {
            guard let bundlePath = manifestBundlePathByDescriptorPath[Self.standardizedPath(descriptor.path)]
                    ?? Self.enclosingFASTQBundlePath(for: descriptor.path) else {
                continue
            }
            let descriptorPath = Self.standardizedPath(descriptor.path)
            let key = "\(bundlePath)\u{0}\(descriptorPath)"
            guard seenDescriptorKeys.insert(key).inserted else { continue }

            bundlePathByDescriptorPath[descriptorPath] = bundlePath
            accumulators[bundlePath, default: Accumulator(bundlePath: bundlePath)].add(descriptor)
        }

        groupsByBundlePath = accumulators.mapValues { $0.group() }
    }

    func group(for descriptor: ProvenanceFileDescriptor) -> Group? {
        guard Self.isFASTQInput(descriptor),
              let bundlePath = bundlePathByDescriptorPath[Self.standardizedPath(descriptor.path)] else {
            return nil
        }
        return groupsByBundlePath[bundlePath]
    }

    func warningRows() -> [ProvenanceWarningRow] {
        let groups = groupsByBundlePath.values
            .filter { $0.chunkDescriptorCount > 1 }
            .sorted { $0.bundlePath.localizedStandardCompare($1.bundlePath) == .orderedAscending }
        guard !groups.isEmpty else { return [] }

        let chunkCount = groups.reduce(0) { $0 + $1.chunkDescriptorCount }
        let bundleList = groups
            .map { "\($0.bundleName) (\($0.chunkDescriptorCount) \(($0.chunkDescriptorCount == 1 ? "chunk" : "chunks")))" }
            .joined(separator: ", ")
        return [
            ProvenanceWarningRow(
                title: "FASTQ chunks collapsed",
                message: "Inspector grouped \(chunkCount) FASTQ chunk descriptors into \(bundleList). The complete provenance JSON still contains every per-chunk path, size, and checksum for export and replay."
            ),
        ]
    }

    private static func bundleCandidatePaths(from envelope: ProvenanceEnvelope) -> Set<String> {
        var candidates = Set<String>()
        let optionValues = Array(envelope.options.explicit.values)
            + Array(envelope.options.defaults.values)
            + Array(envelope.options.resolvedDefaults.values)
        for value in optionValues {
            for path in pathStrings(from: value) {
                if let bundlePath = enclosingFASTQBundlePath(for: path) {
                    candidates.insert(bundlePath)
                }
            }
        }
        for argument in envelope.argv {
            if let bundlePath = enclosingFASTQBundlePath(for: argument) {
                candidates.insert(bundlePath)
            }
        }
        return candidates
    }

    private static func pathStrings(from value: ParameterValue) -> [String] {
        switch value {
        case .string(let string):
            return [string]
        case .file(let url):
            return [url.path]
        case .array(let values):
            return values.flatMap(pathStrings)
        case .dictionary(let values):
            return values.values.flatMap(pathStrings)
        case .integer, .number, .boolean, .null:
            return []
        }
    }

    private static func addManifestMapping(
        bundlePath: String,
        to mapping: inout [String: String]
    ) {
        let bundleURL = URL(fileURLWithPath: bundlePath)
        mapping[standardizedPath(bundlePath)] = bundlePath
        guard let manifest = try? FASTQSourceFileManifest.load(from: bundleURL) else { return }
        for entry in manifest.files {
            if let bundledURL = try? FASTQBundle.validatedBundleMemberURL(
                for: entry.filename,
                in: bundleURL,
                field: "source-files[].filename",
                allowExistingSymlinkEscape: true
            ) {
                mapping[standardizedPath(bundledURL.path)] = bundlePath
            }
            if !entry.originalPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                mapping[standardizedPath(entry.originalPath)] = bundlePath
            }
        }
    }

    private static func isFASTQInput(_ descriptor: ProvenanceFileDescriptor) -> Bool {
        guard descriptor.role == .input else { return false }
        if descriptor.format == .fastq { return true }
        let filename = URL(fileURLWithPath: descriptor.path).lastPathComponent.lowercased()
        return filename.hasSuffix(".fastq")
            || filename.hasSuffix(".fq")
            || filename.hasSuffix(".fastq.gz")
            || filename.hasSuffix(".fq.gz")
    }

    private static func enclosingFASTQBundlePath(for path: String) -> String? {
        let components = URL(fileURLWithPath: path).pathComponents
        guard let index = components.firstIndex(where: { $0.hasSuffix(".lungfishfastq") }) else {
            return nil
        }
        let bundleComponents = Array(components.prefix(index + 1))
        let bundlePath = NSString.path(withComponents: bundleComponents)
        return standardizedPath(bundlePath)
    }

    private static func standardizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
}

private extension String {
    var isBlankOrUnknown: Bool {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || normalized == "unknown"
    }

    func middleTruncatedPath(maxLength: Int = 64) -> String {
        guard count > maxLength, maxLength > 12 else { return self }
        let headCount = max(4, maxLength / 2 - 2)
        let tailCount = max(4, maxLength - headCount - 1)
        return "\(prefix(headCount))...\(suffix(tailCount))"
    }

    func strippingANSIEscapeSequences() -> String {
        let escape = "\u{001B}"
        let bell = "\u{0007}"
        let pattern = "\(escape)(?:\\[[0-?]*[ -/]*[@-~]|\\][^\(bell)\(escape)]*(?:\(bell)|\(escape)\\\\)|[@-Z\\\\-_])"
        return replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }
}

private extension FileRole {
    var displayName: String {
        switch self {
        case .input: return "Input"
        case .output: return "Output"
        case .reference: return "Reference"
        case .index: return "Index"
        case .log: return "Log"
        default: return self == .report ? "Report" : rawValue
        }
    }
}

private extension ParameterValue {
    var displayValue: String {
        switch self {
        case .string(let value):
            return value
        case .integer(let value):
            return "\(value)"
        case .number(let value):
            return "\(value)"
        case .boolean(let value):
            return value ? "true" : "false"
        case .file(let value):
            return value.path
        case .array(let values):
            return values.map(\.displayValue).joined(separator: ", ")
        case .dictionary(let values):
            return values.keys.sorted().map { "\($0): \(values[$0]?.displayValue ?? "")" }.joined(separator: ", ")
        case .null:
            return "null"
        }
    }
}
