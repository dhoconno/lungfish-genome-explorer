// DocumentSection.swift - Bundle metadata display for Inspector Document tab
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishKit
import LungfishAssemblyUI
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishGenotypeUI

// MARK: - DocumentSectionViewModel

/// View model for the document section of the inspector.
///
/// Displays bundle-level metadata including source information, genome summary,
/// extended metadata groups, and chromosome details when a chromosome is selected.
@Observable
@MainActor
public final class DocumentSectionViewModel {
    /// Bundle alignment tracks shown in the bundle inspector.
    var alignmentTrackRows: [AlignmentTrackInventoryRow] = []

    /// Track-derived action readiness for the currently loaded reference bundle.
    var referenceTrackCapabilities: ReferenceBundleTrackCapabilities?

    /// Currently isolated alignment track for viewing. `nil` means all alignments.
    var visibleAlignmentTrackID: String?

    /// Most recently created derived alignment track.
    var recentlyCreatedAlignmentTrackID: String?

    /// Callback to switch the active visible alignment track.
    var selectVisibleAlignmentTrack: ((String?) -> Void)?

    /// Callback to remove a derived alignment track from the bundle.
    var removeDerivedAlignmentTrack: ((String) -> Void)?

    /// Mapping-result document state shown when a mapping viewport is active.
    var mappingDocument: MappingDocumentState?

    /// Assembly-result document state shown when an assembly viewport is active.
    var assemblyDocument: AssemblyDocumentState?

    /// MSA bundle document state shown when a multiple sequence alignment viewport is active.
    var multipleSequenceAlignmentDocument: MultipleSequenceAlignmentDocumentState?

    /// Pairwise identity table for the active MSA bundle; nil when no writable MSA bundle is shown.
    var msaPairwiseDistance: MSAPairwiseDistanceInspectorModel?

    /// Discriminating-sites picker and tables for the active MSA bundle; nil when no writable MSA bundle is shown.
    var msaDiscriminatingSites: MSADiscriminatingSitesInspectorModel?

    /// Tree bundle document state shown when a phylogenetic tree viewport is active.
    var phylogeneticTreeDocument: PhylogeneticTreeDocumentState?

    /// Genotype result document state shown when a lungfishgenotype viewport is active.
    var genotypeResultDocument: GenotypeResultDocumentState?

    /// Viral Recon output catalogue shown when a Viral Recon analysis is open.
    ///
    /// Deliberately not cleared by `update(manifest:bundleURL:)`: a Viral Recon
    /// analysis displays the reference bundle it aligned against, so the bundle
    /// manifest arrives immediately after this catalogue is set. Every other
    /// document mode still clears it, because those replace the viewport.
    var viralReconDocument: ViralReconDocumentState?

    /// MHC amplicon reference bundle document state shown when a `.lungfishmhcref`
    /// bundle is selected. This metadata-only document has no viewport.
    var mhcReferenceBundleDocument: MHCReferenceBundleDocumentState?

    /// Primer scheme bundle shown when a `.lungfishprimers` bundle is selected.
    /// Like the MHC reference bundle this is metadata only: the viewport stays
    /// empty and the Inspector carries the scheme's details.
    var primerSchemeDocument: PrimerSchemeBundle?

    /// The open RNA-seq result's facts and its cell map's lines (`DocumentSection+RNASeq.swift`).
    var rnaseqResultDocument: RNASeqResultDocumentState?

    /// Callback for project-backed source data rows to navigate in the sidebar.
    var navigateToSourceData: ((URL) -> Void)?

    /// The currently loaded bundle manifest, if any.
    var manifest: BundleManifest?

    /// The bundle URL for display.
    var bundleURL: URL?

    /// Currently selected chromosome info (for chromosome-level metadata).
    var selectedChromosome: ChromosomeInfo?

    /// Updates the view model with a new bundle manifest.
    ///
    /// - Parameters:
    ///   - manifest: The bundle manifest to display, or nil to clear
    ///   - bundleURL: The URL of the loaded bundle
    func update(manifest: BundleManifest?, bundleURL: URL?) {
        // viralReconDocument is deliberately preserved: a Viral Recon analysis
        // displays the reference bundle it aligned against, so this method runs
        // immediately after the catalogue is installed.
        clearDocumentStates(keepingViralRecon: true)
        navigateToSourceData = nil
        self.manifest = manifest
        self.bundleURL = bundleURL
        self.selectedChromosome = nil
        self.referenceTrackCapabilities = nil
        clearAlignmentTrackInventory()
    }

    /// Updates the selected chromosome for detail display.
    ///
    /// - Parameter chromosome: The chromosome to display details for, or nil to clear
    func selectChromosome(_ chromosome: ChromosomeInfo?) {
        self.selectedChromosome = chromosome
    }

    // MARK: - FASTQ Statistics

    /// FASTQ dataset statistics (shown when a FASTQ file is loaded).
    var fastqStatistics: FASTQDatasetStatistics?

    var archiveTarget: (bundle: URL, route: OperationRouteContext)?
    var sraRunInfo: SRARunInfo?

    var enaReadRecord: ENAReadRecord?

    /// Ingestion pipeline metadata (clumpify/compress/index status).
    var ingestionMetadata: IngestionMetadata?

    /// The read roles a bundle records, which the Pairing row reads.
    var ingestionReadRoles: ReadClassification?

    /// FASTQ derivative lineage metadata, when this dataset is pointer-based.
    var fastqDerivativeManifest: FASTQDerivedBundleManifest?

    /// Whether the reads are still asked whether they carry placeholder scores, so the quality lines read "Checking…"
    /// (lane X10-8R). The post that shows a dataset from kept figures sets it, and the statistics update clears it.
    var fastqQualityCheckPending = false

    /// The words of a quality line (Mean Q, Q20, Q30): "Checking…" while the reads are asked, else the line's figure.
    func fastqQualityLine(_ text: (FASTQDatasetStatistics) -> String) -> String? {
        fastqStatistics.map { fastqQualityCheckPending ? FASTQDatasetViewController.qualityCheckWords : text($0) }
    }

    /// Updates the view model with FASTQ dataset statistics.
    func updateFASTQStatistics(_ stats: FASTQDatasetStatistics, qualityCheckPending: Bool = false) {
        clearDocumentStates()
        navigateToSourceData = nil
        self.fastqStatistics = stats
        self.fastqQualityCheckPending = qualityCheckPending
        archiveTarget = nil
        self.manifest = nil
        self.bundleURL = nil
        self.selectedChromosome = nil
        self.referenceTrackCapabilities = nil
        clearAlignmentTrackInventory()
    }

    /// Updates the view model with SRA/ENA metadata.
    func updateSRAMetadata(sra: SRARunInfo?, ena: ENAReadRecord?) {
        self.sraRunInfo = sra
        self.enaReadRecord = ena
    }

    /// Updates FASTQ derivative metadata.
    func updateFASTQDerivativeMetadata(_ manifest: FASTQDerivedBundleManifest?) {
        self.fastqDerivativeManifest = manifest
    }

    // MARK: - Result Blocks (NAO-MGS, NVD, Operation Details)

    /// NAO-MGS manifest when displaying a surveillance result. Set through ``showResultBlock(_:)``.
    private(set) var naoMgsManifest: NaoMgsManifest?

    /// NVD manifest when displaying an NVD result bundle. Set through ``showResultBlock(_:)``.
    private(set) var nvdManifest: NvdManifest?

    /// Shows a NAO-MGS result's block, which replaces any document mode and any other result's block.
    func updateNaoMgsManifest(_ manifest: NaoMgsManifest?) { showResultDocument(manifest.map { .naoMgs($0) }) }

    /// Shows an NVD result's block, which replaces any document mode and any other result's block.
    func updateNvdManifest(_ manifest: NvdManifest?) { showResultDocument(manifest.map { .nvd($0) }) }

    private func showResultDocument(_ block: InspectorResultBlock?) {
        clearDocumentStates()
        clearReferenceBundle()
        showResultBlock(block)
        referenceTrackCapabilities = nil
        clearAlignmentTrackInventory()
    }

    /// Takes the reference bundle's own rows (Organism and Assembly) out of the Summary. A result route calls this as it
    /// starts, so a result never shows the bundle opened before it. `showResultBlock` does not, because the leave closure
    /// of a result's viewer runs it as the next bundle opens and would wipe that bundle's rows (UX-NVD-INSPECTOR-STALE).
    func clearReferenceBundle() {
        manifest = nil
        bundleURL = nil
        selectedChromosome = nil
    }

    /// Holds `block` as the Summary's one result block, or none. A block belongs to the result on screen, so a route
    /// that shows a result names its block here, or nil when the result has none, and no block outlives its result.
    func showResultBlock(_ block: InspectorResultBlock?) {
        naoMgsManifest = block?.naoMgsManifest
        nvdManifest = block?.nvdManifest
        batchOperationTool = block?.operationDetails?.tool
        batchOperationParameters = block?.operationDetails?.parameters ?? [:]
        batchOperationTimestamp = block?.operationDetails?.timestamp
        batchSourceSampleURLs = block?.operationDetails?.sourceSamples ?? []
    }

    /// Updates the view model with mapping-document data and clears other document modes.
    func updateMappingDocument(_ state: MappingDocumentState?) {
        guard let state else {
            mappingDocument = nil
            return
        }
        clearForDocumentMode(clearingTracks: false)
        mappingDocument = state
    }

    /// Updates the view model with assembly-document data and clears other document modes.
    func updateAssemblyDocument(_ state: AssemblyDocumentState?) {
        guard let state else {
            assemblyDocument = nil
            return
        }
        clearForDocumentMode(clearingTracks: false)
        assemblyDocument = state
    }

    /// Updates the view model with MSA-document data and clears other document modes.
    func updateMultipleSequenceAlignmentDocument(_ state: MultipleSequenceAlignmentDocumentState?) {
        guard let state else {
            multipleSequenceAlignmentDocument = nil
            msaPairwiseDistance = nil
            msaDiscriminatingSites = nil
            return
        }
        clearForDocumentMode()
        multipleSequenceAlignmentDocument = state
    }

    /// Updates the view model with tree-document data and clears other document modes.
    func updatePhylogeneticTreeDocument(_ state: PhylogeneticTreeDocumentState?) {
        guard let state else {
            phylogeneticTreeDocument = nil
            return
        }
        clearForDocumentMode()
        phylogeneticTreeDocument = state
    }

    /// Updates the view model with genotype-result data and clears other document modes.
    func updateGenotypeResultDocument(_ state: GenotypeResultDocumentState?) {
        guard let state else {
            genotypeResultDocument = nil
            return
        }
        clearForDocumentMode()
        genotypeResultDocument = state
    }

    /// Updates the view model with MHC reference bundle data and clears other document modes.
    func updateMHCReferenceBundleDocument(_ state: MHCReferenceBundleDocumentState?) {
        guard let state else {
            mhcReferenceBundleDocument = nil
            return
        }
        clearForDocumentMode()
        mhcReferenceBundleDocument = state
    }

    /// Sets every document mode to nil, the Viral Recon catalogue too unless `keepingViralRecon`.
    private func clearDocumentStates(keepingViralRecon: Bool = false) {
        mappingDocument = nil
        assemblyDocument = nil
        multipleSequenceAlignmentDocument = nil
        phylogeneticTreeDocument = nil
        genotypeResultDocument = nil
        mhcReferenceBundleDocument = nil
        primerSchemeDocument = nil
        rnaseqResultDocument = nil
        if !keepingViralRecon { viralReconDocument = nil }
    }

    /// Clears what a document mode replaces before it sets its own state: every document mode, the bundle, the FASTQ
    /// metadata, the result blocks and the analyses list. Mapping and assembly keep the alignment track inventory.
    func clearForDocumentMode(clearingTracks: Bool = true) {
        clearDocumentStates()
        manifest = nil
        bundleURL = nil
        selectedChromosome = nil
        referenceTrackCapabilities = nil
        fastqStatistics = nil
        sraRunInfo = nil
        enaReadRecord = nil
        ingestionMetadata = nil
        fastqDerivativeManifest = nil
        naoMgsManifest = nil
        nvdManifest = nil
        analysisManifestEntries = []
        if clearingTracks { clearAlignmentTrackInventory() }
    }

    /// Updates the view model with a primer scheme bundle and clears other document modes.
    func updatePrimerSchemeDocument(_ bundle: PrimerSchemeBundle?) {
        update(manifest: nil, bundleURL: nil)
        primerSchemeDocument = bundle
        guard bundle != nil else { return }

        viralReconDocument = nil
        fastqStatistics = nil
        sraRunInfo = nil
        enaReadRecord = nil
        ingestionMetadata = nil
        fastqDerivativeManifest = nil
        naoMgsManifest = nil
        nvdManifest = nil
        analysisManifestEntries = []
    }

    /// Updates the view model with the Viral Recon output catalogue.
    ///
    /// Unlike its siblings this clears no bundle state. The catalogue is shown
    /// alongside the reference bundle the run aligned against, not instead of
    /// it, so wiping `manifest` here would hide the run's own alignment and
    /// variant tracks.
    func updateViralReconDocument(_ state: ViralReconDocumentState?) {
        viralReconDocument = state
        guard state != nil else { return }

        clearDocumentStates(keepingViralRecon: true)
        fastqStatistics = nil
        naoMgsManifest = nil
        nvdManifest = nil
    }

    func updateAlignmentTrackInventory(
        from bundle: ReferenceBundle,
        visibleTrackID: String?
    ) {
        alignmentTrackRows = bundle.manifest.alignments.map { track in
            AlignmentTrackInventoryRow(
                id: track.id,
                name: track.name,
                summary: alignmentTrackSummary(for: track, in: bundle),
                isDerived: Self.isDerivedAlignmentTrack(track),
                isRemovable: track.sourcePath.hasPrefix("alignments/filtered/")
            )
        }

        if let visibleTrackID,
           alignmentTrackRows.contains(where: { $0.id == visibleTrackID }) {
            self.visibleAlignmentTrackID = visibleTrackID
        } else {
            self.visibleAlignmentTrackID = nil
        }

        if let recentlyCreatedAlignmentTrackID,
           alignmentTrackRows.contains(where: { $0.id == recentlyCreatedAlignmentTrackID }) == false {
            self.recentlyCreatedAlignmentTrackID = nil
        }
    }

    func markRecentlyCreatedAlignmentTrack(_ trackID: String?) {
        recentlyCreatedAlignmentTrackID = trackID
    }

    private func clearAlignmentTrackInventory() {
        alignmentTrackRows = []
        visibleAlignmentTrackID = nil
        recentlyCreatedAlignmentTrackID = nil
        selectVisibleAlignmentTrack = nil
        removeDerivedAlignmentTrack = nil
    }

    /// Bundle directories that only ever hold tracks made from another track in
    /// the same bundle (filter, primer trim, duplicate marking or removal).
    static let derivedAlignmentDirectories = [
        "alignments/filtered/",
        "alignments/primer-trimmed/",
        "alignments/marked/",
        "alignments/deduplicated/",
    ]

    static func isDerivedAlignmentTrack(_ track: AlignmentTrackInfo) -> Bool {
        derivedAlignmentDirectories.contains { track.sourcePath.hasPrefix($0) }
    }

    private func alignmentTrackSummary(for track: AlignmentTrackInfo, in bundle: ReferenceBundle) -> String {
        if track.sourcePath.hasPrefix("alignments/primer-trimmed/") {
            return primerTrimmedAlignmentTrackSummary(for: track, in: bundle)
        }
        if Self.isDerivedAlignmentTrack(track) {
            return derivedAlignmentTrackSummary(for: track, in: bundle)
        }

        if track.sourcePath.hasPrefix("alignments/") {
            return "Source alignment in this bundle"
        }

        return "Imported alignment"
    }

    /// Primer trim records its source BAM and scheme in a sidecar beside the
    /// trimmed BAM rather than in the track's metadata database.
    private func primerTrimmedAlignmentTrackSummary(
        for track: AlignmentTrackInfo,
        in bundle: ReferenceBundle
    ) -> String {
        let fallback = "Primer-trimmed alignment derived from another track in this bundle. "
            + "Use View > Alignment to inspect it alone."
        guard let bamURL = try? bundle.memberURL(for: track.sourcePath, field: "alignments[\(track.id)].sourcePath"),
              let provenance = PrimerTrimProvenanceLoader.load(forBAMAt: bamURL) else {
            return fallback
        }
        let sourceFile = (provenance.sourceBAMRelativePath as NSString).lastPathComponent
        let sourceName = bundle.manifest.alignments.first {
            $0.id != track.id && ($0.sourcePath as NSString).lastPathComponent == sourceFile
        }?.name ?? sourceFile
        return "Primer-trimmed from \(sourceName) using \(provenance.primerScheme.bundleName). "
            + "Use View > Alignment to inspect it alone."
    }

    private func derivedAlignmentTrackSummary(for track: AlignmentTrackInfo, in bundle: ReferenceBundle) -> String {
        guard let metadataDBPath = track.metadataDBPath,
              let metadataDBURL = try? bundle.memberURL(
                for: metadataDBPath,
                field: "alignments[\(track.id)].metadataDBPath"
              ),
              let metadataDB = try? AlignmentMetadataDatabase(url: metadataDBURL) else {
            return "Derived alignment stored in this bundle. Use View > Alignment to inspect it alone."
        }

        let defaultName = metadataDB.getFileInfo("derivation_default_track_name") ?? track.name
        let sourceName = metadataDB.getFileInfo("derivation_source_track_name") ?? "source alignment"
        let filterSummary = metadataDB.getFileInfo("derivation_filter_summary")

        var summary = "\(defaultName) derived from \(sourceName)."
        if let filterSummary, !filterSummary.isEmpty, filterSummary != defaultName {
            summary += " Filters: \(filterSummary)."
        }
        summary += " Use View > Alignment to inspect it alone."
        return summary
    }

    // MARK: - Layout Preferences
    /// Persisted metagenomics layout preference, migrated from the legacy bool.
    var metagenomicsPanelLayout: MetagenomicsPanelLayout = .current()

    /// Persisted assembly layout preference.
    var assemblyPanelLayout: AssemblyPanelLayout = .current()

    /// Persisted mapping layout preference.
    var mappingPanelLayout: MappingPanelLayout = .current()

    /// Persisted reference-bundle horizontal scroll direction preference.
    var bundleHorizontalScrollDirection: ScrollDirectionPreference = ReferenceBundleScrollDirectionPreference.current()

    // MARK: - Unified Classifier Sample Picker
    /// Shared classifier sample picker state for Inspector-embedded sample selector.
    var classifierPickerState: ClassifierSamplePickerState?
    /// Classifier sample entries for the picker view.
    var classifierSampleEntries: [any ClassifierSampleEntry] = []
    /// Common prefix stripped from classifier sample display names.
    var classifierStrippedPrefix: String = ""

    /// Sample metadata store for the current classifier bundle.
    var sampleMetadataStore: SampleMetadataStore?
    /// Result-owned metadata state shared with the active classifier viewport.
    var sampleMetadataPresentationContext: SampleMetadataPresentationContext?
    /// Bundle attachment store for the current classifier bundle.
    var bundleAttachmentStore: BundleAttachmentStore?

    /// Whether any content is available for display (bundle, FASTQ, SRA, NAO-MGS, or NVD metadata).
    var hasAnyContent: Bool {
        mappingDocument != nil ||
            assemblyDocument != nil ||
            multipleSequenceAlignmentDocument != nil ||
            phylogeneticTreeDocument != nil ||
            genotypeResultDocument != nil ||
            mhcReferenceBundleDocument != nil ||
            primerSchemeDocument != nil ||
            rnaseqResultDocument != nil ||
            viralReconDocument != nil ||
            manifest != nil ||
            fastqStatistics != nil ||
            sraRunInfo != nil ||
            enaReadRecord != nil ||
            naoMgsManifest != nil ||
            nvdManifest != nil
    }

    /// Whether the metagenomics summary should ask the user to pick a result.
    ///
    /// A batch classifier result such as TaxTriage fills only the operation
    /// details and the sample filter, not a document or manifest, so
    /// `hasAnyContent` alone would keep the prompt on screen above them.
    var showsMetagenomicsSelectionPrompt: Bool {
        !hasAnyContent && batchOperationTool == nil && classifierSampleEntries.isEmpty
    }

    // MARK: - Analyses History

    /// Analysis manifest entries for the currently selected FASTQ bundle, sorted newest-first.
    var analysisManifestEntries: [AnalysisManifestEntry] = []

    /// Callback invoked when the user taps an analysis entry to navigate to it.
    var navigateToAnalysis: ((AnalysisManifestEntry) -> Void)?

    /// Loads the analysis manifest for the given bundle and project, pruning stale entries.
    ///
    /// - Parameters:
    ///   - bundleURL: The FASTQ bundle URL, or nil to clear.
    ///   - projectURL: The enclosing project folder URL, or nil to clear.
    func updateAnalysisManifest(bundleURL: URL?, projectURL: URL?) {
        guard let bundleURL, let projectURL else {
            analysisManifestEntries = []
            return
        }
        let manifest = AnalysisManifestStore.load(bundleURL: bundleURL, projectURL: projectURL)
        analysisManifestEntries = manifest.analyses.sorted { $0.timestamp > $1.timestamp }
    }

    // MARK: - Batch Operation Details (one result block, set through ``showResultBlock(_:)``)

    /// The tool name for a batch operation (e.g. "Kraken2", "EsViritu"), or nil when not in batch context.
    private(set) var batchOperationTool: String?

    /// Key-value parameters from the batch manifest (e.g. database name, confidence threshold).
    private(set) var batchOperationParameters: [String: String] = [:]

    /// Timestamp from the batch manifest header indicating when the batch was created.
    private(set) var batchOperationTimestamp: Date?

    /// Source sample entries for the batch, each pairing a sample ID with its originating bundle URL (if resolvable).
    private(set) var batchSourceSampleURLs: [(sampleId: String, bundleURL: URL?)] = []

    // MARK: - Cross-Project Copy

    /// The copy receipt of the selected item when it was copied in from
    /// another project, so the Inspector can list source data that is not
    /// available here. Nil for items made in this project.
    var projectCopyRecord: ProjectItemCopyRecord?

    /// Reads the copy receipt for the selected item, if it has one.
    func updateProjectCopyRecord(for url: URL?) {
        guard let url else {
            projectCopyRecord = nil
            return
        }
        let record = ProjectItemCopyRecord.load(from: url)
        projectCopyRecord = record?.hasMissingSources == true ? record : nil
    }

    // MARK: - Batch Manifest Cache Status

    /// Represents the caching state of the aggregated batch manifest file.
    enum BatchManifestStatus: String {
        /// No manifest has been built yet (first load or manifest absent).
        case notCached = "Not cached"
        /// The manifest is currently being built from per-sample files.
        case building = "Building..."
        /// A manifest file exists and was loaded (or has just been saved).
        case cached = "Cached"
    }

    /// The current manifest cache status for the displayed batch result.
    var batchManifestStatus: BatchManifestStatus = .notCached
}

// MARK: - DocumentSection

/// SwiftUI view displaying bundle-level metadata in the Inspector Document tab.
///
enum RecipeDeduplicationPresentation: Equatable {
    case combinedPass
    case standaloneReadDelta(String)

    static func presentation(for info: RecipeAppliedInfo) -> Self? {
        if info.deduplicationPerformedInCombinedPass {
            return .combinedPass
        }
        guard let summary = info.deduplicationSummary else { return nil }
        let removed = LungfishFormatters.formatGroupedCount(summary.readsRemoved)
        return .standaloneReadDelta(
            "\(removed) removed (\(String(format: "%.1f", summary.percentRemoved))%)"
        )
    }

    var value: String {
        switch self {
        case .combinedPass:
            return "Performed in combined fastp pass; an exact dedup-only removed count is unavailable."
        case .standaloneReadDelta(let value):
            return value
        }
    }
}

/// Shows source information, genome summary, extended metadata groups from the
/// manifest, and chromosome details when a chromosome is selected. Each section
/// uses a collapsible `DisclosureGroup` for a compact, Keynote-style layout.
public struct DocumentSection: View {
    var viewModel: DocumentSectionViewModel

    @State private var isSourceExpanded = true
    @State private var isGenomeExpanded = true
    @State private var isChromosomeExpanded = true
    @State private var isFASTQStatsExpanded = true
    @State private var isSRAMetadataExpanded = true
    @State private var isENAMetadataExpanded = true
    @State private var isFASTQDerivativeExpanded = true
    @State private var isAnalysesExpanded = true
    @State private var isAlignmentTracksExpanded = true
    @State private var expandedMetadataGroups: Set<String> = []
    @State private var trackedManifestIdentifier: String?

    /// The Affected result sentences of the primer scheme on show, from its record (AFF6-ROUTE).
    var primerSchemeAffectedWords: [String] = []
    /// The Affected result sentences of the folder on show, from its record (AFF4-ROUTE).
    var folderAffectedWords: [String] = []

    public init(
        viewModel: DocumentSectionViewModel, primerSchemeAffectedWords: [String] = [], folderAffectedWords: [String] = []
    ) {
        self.viewModel = viewModel
        self.primerSchemeAffectedWords = primerSchemeAffectedWords
        self.folderAffectedWords = folderAffectedWords
    }

    public var body: some View {
        if viewModel.mappingDocument != nil {
            MappingDocumentSection(viewModel: viewModel)
        } else if viewModel.assemblyDocument != nil {
            AssemblyDocumentSection(viewModel: viewModel)
        } else if let genotypeResultDocument = viewModel.genotypeResultDocument {
            GenotypeResultDocumentSection(
                state: genotypeResultDocument,
                onViewModeChange: { newMode in
                    NotificationCenter.default.post(
                        name: .genotypeResultViewModeChanged,
                        object: nil,
                        userInfo: ScopedEventFilter.scopedUserInfo(["mode": newMode.rawValue], scope: genotypeResultDocument.windowStateScope)
                    )
                },
                onShowsAncillaryLociChange: { newValue in
                    NotificationCenter.default.post(
                        name: .genotypeResultShowsAncillaryLociChanged,
                        object: nil,
                        userInfo: ScopedEventFilter.scopedUserInfo(["showsAncillaryLoci": newValue], scope: genotypeResultDocument.windowStateScope)
                    )
                },
                onIncludedLociChange: { loci in
                    var userInfo: [AnyHashable: Any] = ["includedLoci": Array(loci).sorted()]
                    if let scope = genotypeResultDocument.windowStateScope {
                        userInfo[NotificationUserInfoKey.windowStateScope] = scope
                    }
                    NotificationCenter.default.post(
                        name: .genotypeResultIncludedLociChanged,
                        object: nil,
                        userInfo: userInfo
                    )
                },
                onSmartCohortSelected: { cohort in
                    guard let data = try? JSONEncoder().encode(cohort) else { return }
                    var userInfo: [AnyHashable: Any] = ["cohort": data]
                    if let scope = genotypeResultDocument.windowStateScope {
                        userInfo[NotificationUserInfoKey.windowStateScope] = scope
                    }
                    NotificationCenter.default.post(
                        name: .genotypeResultSmartCohortApplied,
                        object: nil,
                        userInfo: userInfo
                    )
                },
                onSmartCohortDeleted: { cohort in
                    guard let data = try? JSONEncoder().encode(cohort) else { return }
                    var userInfo: [AnyHashable: Any] = ["cohort": data]
                    if let scope = genotypeResultDocument.windowStateScope {
                        userInfo[NotificationUserInfoKey.windowStateScope] = scope
                    }
                    NotificationCenter.default.post(
                        name: .genotypeResultSmartCohortDeleteRequested,
                        object: nil,
                        userInfo: userInfo
                    )
                },
                onSmartCohortAddRequested: {
                    var userInfo: [AnyHashable: Any] = [:]
                    if let scope = genotypeResultDocument.windowStateScope {
                        userInfo[NotificationUserInfoKey.windowStateScope] = scope
                    }
                    NotificationCenter.default.post(
                        name: .genotypeResultSmartCohortSaveRequested,
                        object: nil,
                        userInfo: userInfo
                    )
                },
                onExcelExportRequested: {
                    var userInfo: [AnyHashable: Any] = [:]
                    if let scope = genotypeResultDocument.windowStateScope {
                        userInfo[NotificationUserInfoKey.windowStateScope] = scope
                    }
                    NotificationCenter.default.post(
                        name: .genotypeResultExcelExportRequested,
                        object: nil,
                        userInfo: userInfo
                    )
                }
            )
        } else if let phylogeneticTreeDocument = viewModel.phylogeneticTreeDocument {
            PhylogeneticTreeDocumentSection(state: phylogeneticTreeDocument)
        } else if let multipleSequenceAlignmentDocument = viewModel.multipleSequenceAlignmentDocument {
            MultipleSequenceAlignmentDocumentSection(
                state: multipleSequenceAlignmentDocument,
                pairwiseDistance: viewModel.msaPairwiseDistance,
                discriminatingSites: viewModel.msaDiscriminatingSites
            )
        } else if let mhcReferenceBundleDocument = viewModel.mhcReferenceBundleDocument {
            MHCReferenceBundleDocumentSection(state: mhcReferenceBundleDocument)
        } else if let primerSchemeDocument = viewModel.primerSchemeDocument {
            PrimerSchemeInspectorView(bundle: primerSchemeDocument, affectedWords: primerSchemeAffectedWords)
        } else if let viralReconDocument = viewModel.viralReconDocument {
            VStack(alignment: .leading, spacing: 16) {
                ViralReconDocumentSection(state: viralReconDocument)
                if let manifest = viewModel.manifest {
                    Divider()
                    bundleContent(manifest)
                }
            }
        } else if let rnaseqResultDocument = viewModel.rnaseqResultDocument {
            RNASeqResultDocumentSection(state: rnaseqResultDocument)
        } else if let manifest = viewModel.manifest {
            bundleContent(manifest)
                .onChange(of: manifest.modifiedDate) { _, _ in
                    expandAllSections(manifest: manifest)
                    trackedManifestIdentifier = manifest.identifier
                }
                .onAppear {
                    if trackedManifestIdentifier != manifest.identifier {
                        expandAllSections(manifest: manifest)
                        trackedManifestIdentifier = manifest.identifier
                    }
                }
        } else if let stats = viewModel.fastqStatistics {
            fastqContent(stats)
        } else if !folderAffectedWords.isEmpty {
            // A folder, such as an RNA-seq export, has no bundle, so its record's rows stand in its place (AFF4-ROUTE).
            VStack(alignment: .leading, spacing: 12) {
                ForEach(folderAffectedWords, id: \.self) { words in
                    folderAffectedRow(words)
                }
            }
        } else {
            noDocumentView
        }
    }

    private func folderAffectedRow(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(ProvenanceInspectorViewModel.affectedResultsWarningTitle, systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text(words)
                .font(.caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("folder-affected-result")
    }

    private func expandAllSections(manifest: BundleManifest) {
        isSourceExpanded = true
        isGenomeExpanded = true
        isChromosomeExpanded = true
        if let groups = manifest.metadata {
            expandedMetadataGroups = Set(groups.map(\.name))
        }
    }

    // MARK: - Bundle Content

    @ViewBuilder
    private func bundleContent(_ manifest: BundleManifest) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            bundleHeader(manifest)
            ReferenceBundleWarningsSection(warnings: manifest.warnings)

            Divider()

            // Source info
            sourceSection(manifest.source)

            Divider()

            // Genome summary
            if let genome = manifest.genome {
                genomeSection(genome, annotations: manifest.annotations, variants: manifest.variants)
            }

            if !viewModel.alignmentTrackRows.isEmpty {
                Divider()
                AlignmentTrackInventorySection(viewModel: viewModel, isExpanded: $isAlignmentTracksExpanded)
            }

            // Extended metadata groups
            if let groups = manifest.metadata, !groups.isEmpty {
                ForEach(groups) { group in
                    Divider()
                    metadataGroupSection(group)
                }
            }

            // Chromosome detail
            if let chromosome = viewModel.selectedChromosome {
                Divider()
                chromosomeSection(chromosome)
            }
        }
    }

    // MARK: - Bundle Header

    @ViewBuilder
    private func bundleHeader(_ manifest: BundleManifest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(manifest.name)
                .font(LungfishInspectorStyle.sectionTitleFont)
                .lineLimit(2)

            if !manifest.source.organism.isEmpty {
                Text(manifest.source.organism)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .italic()
            }

            if let commonName = manifest.source.commonName, !commonName.isEmpty {
                Text(commonName)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.tertiary)
            }

            if let desc = manifest.description, !desc.isEmpty {
                Text(desc)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    // MARK: - Source Section

    @ViewBuilder
    private func sourceSection(_ source: SourceInfo) -> some View {
        DisclosureGroup(isExpanded: $isSourceExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Organism", value: source.organism)

                if let commonName = source.commonName {
                    metadataRow(label: "Common Name", value: commonName)
                }

                metadataRow(label: "Assembly", value: source.assembly)

                if let accession = source.assemblyAccession {
                    metadataRow(label: "Accession", value: accession)
                }

                if let database = source.database {
                    metadataRow(label: "Database", value: database)
                }

                if let taxonomyId = source.taxonomyId {
                    metadataRow(label: "Taxonomy ID", value: "\(taxonomyId)")
                }

                if let downloadDate = source.downloadDate {
                    metadataRow(label: "Downloaded", value: formatDate(downloadDate))
                }

                if let notes = source.notes, !notes.isEmpty {
                    metadataRow(label: "Notes", value: notes)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Source")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    // MARK: - Genome Section

    @ViewBuilder
    private func genomeSection(_ genome: GenomeInfo, annotations: [AnnotationTrackInfo], variants: [VariantTrackInfo]) -> some View {
        DisclosureGroup(isExpanded: $isGenomeExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Total Length", value: formatBases(genome.totalLength))
                metadataRow(label: "Chromosomes", value: "\(genome.chromosomes.count)")

                if !annotations.isEmpty {
                    let totalFeatures = annotations.compactMap(\.featureCount).reduce(0, +)
                    let featureSuffix = totalFeatures > 0 ? " (\(formatCount(totalFeatures)) features)" : ""
                    metadataRow(label: "Annotations", value: "\(annotations.count) track\(annotations.count == 1 ? "" : "s")\(featureSuffix)")
                } else {
                    metadataRow(label: "Annotations", value: "None")
                }

                if !variants.isEmpty {
                    let totalVariants = variants.compactMap(\.variantCount).reduce(0, +)
                    let variantSuffix = totalVariants > 0 ? " (\(formatCount(totalVariants)) variants)" : ""
                    metadataRow(label: "Variants", value: "\(variants.count) track\(variants.count == 1 ? "" : "s")\(variantSuffix)")
                } else {
                    metadataRow(label: "Variants", value: "None")
                }

                if let md5 = genome.md5Checksum {
                    metadataRow(label: "MD5", value: md5)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Genome")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    // MARK: - Metadata Group Section

    @ViewBuilder
    private func metadataGroupSection(_ group: MetadataGroup) -> some View {
        DisclosureGroup(isExpanded: metadataGroupBinding(for: group.name)) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.items) { item in
                    metadataRow(label: item.label, value: item.value, url: item.url)
                }
            }
            .padding(.top, 4)
        } label: {
            Text(group.name)
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    private func metadataGroupBinding(for name: String) -> Binding<Bool> {
        Binding(
            get: { expandedMetadataGroups.contains(name) },
            set: { newValue in
                if newValue {
                    expandedMetadataGroups.insert(name)
                } else {
                    expandedMetadataGroups.remove(name)
                }
            }
        )
    }

    // MARK: - Chromosome Section

    @ViewBuilder
    private func chromosomeSection(_ chromosome: ChromosomeInfo) -> some View {
        DisclosureGroup(isExpanded: $isChromosomeExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Name", value: chromosome.name)
                metadataRow(label: "Length", value: formatBases(chromosome.length))

                if let desc = chromosome.fastaDescription, !desc.isEmpty {
                    metadataRow(label: "Description", value: desc)
                }

                if chromosome.isPrimary {
                    metadataRow(label: "Status", value: "Primary assembly")
                }

                if chromosome.isMitochondrial {
                    metadataRow(label: "Type", value: "Mitochondrial")
                }

                if !chromosome.aliases.isEmpty {
                    metadataRow(label: "Aliases", value: chromosome.aliases.joined(separator: ", "))
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Chromosome")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    // MARK: - FASTQ Content

    @ViewBuilder
    private func fastqContent(_ stats: FASTQDatasetStatistics) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            VStack(alignment: .leading, spacing: 4) {
                Text("FASTQ Dataset")
                    .font(LungfishInspectorStyle.sectionTitleFont)
                Text("\(formatCount(stats.readCount)) reads")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Statistics
            fastqStatisticsSection(stats)

            if let sra = viewModel.sraRunInfo {
                Divider()
                sraMetadataSection(sra)
            }

            if let ena = viewModel.enaReadRecord {
                Divider()
                enaMetadataSection(ena)
            }
            if let target = viewModel.archiveTarget {
                SRAArchiveSection(bundle: target.bundle, legacyRun: viewModel.sraRunInfo?.accession ?? viewModel.enaReadRecord?.runAccession,
                                  route: target.route).id(target.bundle)
            }

            if let ingestion = viewModel.ingestionMetadata {
                Divider()
                ingestionMetadataSection(ingestion)
            }

            if let derivative = viewModel.fastqDerivativeManifest {
                Divider()
                fastqDerivativeSection(derivative)
            }

            // Analysis history
            if !viewModel.analysisManifestEntries.isEmpty || viewModel.fastqStatistics != nil {
                Divider()
                DisclosureGroup(isExpanded: $isAnalysesExpanded) {
                    AnalysesSection(
                        analyses: viewModel.analysisManifestEntries,
                        onNavigate: { entry in viewModel.navigateToAnalysis?(entry) }
                    )
                } label: {
                    HStack {
                        Text("Analyses")
                            .font(LungfishInspectorStyle.sectionTitleFont)
                        if !viewModel.analysisManifestEntries.isEmpty {
                            Text("(\(viewModel.analysisManifestEntries.count))")
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fastqStatisticsSection(_ stats: FASTQDatasetStatistics) -> some View {
        DisclosureGroup(isExpanded: $isFASTQStatsExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Read Count", value: formatCount(stats.readCount))
                metadataRow(label: "Base Count", value: formatBases(stats.baseCount))
                metadataRow(label: "Mean Length", value: String(format: "%.1f bp", stats.meanReadLength))
                metadataRow(label: "Min Length", value: "\(stats.minReadLength) bp")
                metadataRow(label: "Max Length", value: "\(stats.maxReadLength) bp")
                metadataRow(label: "Median Length", value: "\(stats.medianReadLength) bp")
                metadataRow(label: "N50", value: "\(stats.n50ReadLength) bp")
                metadataRow(
                    label: "Quality Report",
                    value: hasCachedQualityReport(stats) ? "Cached" : "Not Computed"
                )

                Divider()

                metadataRow(label: FASTQStatisticsDisplayRules.meanQualityLabel, value: viewModel.fastqQualityLine(FASTQStatisticsDisplayRules.meanQualityText) ?? FASTQStatisticsDisplayRules.meanQualityText(stats)).help(FASTQStatisticsDisplayRules.meanQualityHelp)
                metadataRow(label: "Q20 Bases", value: viewModel.fastqQualityLine(FASTQStatisticsDisplayRules.q20Text) ?? FASTQStatisticsDisplayRules.q20Text(stats))
                metadataRow(label: "Q30 Bases", value: viewModel.fastqQualityLine(FASTQStatisticsDisplayRules.q30Text) ?? FASTQStatisticsDisplayRules.q30Text(stats))
                metadataRow(label: "GC Content", value: String(format: "%.1f%%", stats.gcContent * 100))
            }
            .padding(.top, 4)
        } label: {
            Text("Dataset Statistics")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    private func hasCachedQualityReport(_ stats: FASTQDatasetStatistics) -> Bool {
        FASTQStatisticsDisplayRules.hasQualityReport(stats)
    }

    @ViewBuilder
    private func sraMetadataSection(_ sra: SRARunInfo) -> some View {
        DisclosureGroup(isExpanded: $isSRAMetadataExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Run", value: sra.accession)
                if let exp = sra.experiment, !exp.isEmpty {
                    metadataRow(label: "Experiment", value: exp)
                }
                if let sample = sra.sample, !sample.isEmpty {
                    metadataRow(label: "Sample", value: sample)
                }
                if let study = sra.study, !study.isEmpty {
                    metadataRow(label: "Study", value: study)
                }
                if let bp = sra.bioproject, !bp.isEmpty {
                    metadataRow(label: "BioProject", value: bp, url: SRAArchivePresentation.recordURL("BioProject", bp)?.absoluteString)
                }
                if let bs = sra.biosample, !bs.isEmpty {
                    metadataRow(label: "BioSample", value: bs, url: SRAArchivePresentation.recordURL("BioSample", bs)?.absoluteString)
                }

                Divider()

                if let org = sra.organism, !org.isEmpty {
                    metadataRow(label: "Organism", value: org)
                }
                if let platform = sra.platform, !platform.isEmpty {
                    metadataRow(label: "Platform", value: platform)
                }
                if let strategy = sra.libraryStrategy, !strategy.isEmpty {
                    metadataRow(label: "Strategy", value: strategy)
                }
                if let source = sra.librarySource, !source.isEmpty {
                    metadataRow(label: "Library Source", value: source)
                }
                if let layout = sra.libraryLayout, !layout.isEmpty {
                    metadataRow(label: "Layout", value: layout)
                }

                Divider()

                if let spots = sra.spots {
                    metadataRow(label: "Spots", value: formatCount(spots))
                }
                if let bases = sra.bases {
                    metadataRow(label: "Bases", value: formatBases(Int64(bases)))
                }
                if let avgLen = sra.avgLength {
                    metadataRow(label: "Avg Length", value: "\(avgLen) bp")
                }
                if let size = sra.size, size > 0 {
                    metadataRow(label: "File Size", value: sra.sizeString)
                }
                if let date = sra.releaseDate {
                    metadataRow(label: "Released", value: formatDate(date))
                }
            }
            .padding(.top, 4)
        } label: {
            Text("SRA Metadata")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    @ViewBuilder
    private func enaMetadataSection(_ ena: ENAReadRecord) -> some View {
        DisclosureGroup(isExpanded: $isENAMetadataExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Run", value: ena.runAccession)
                if let exp = ena.experimentAccession, !exp.isEmpty {
                    metadataRow(label: "Experiment", value: exp)
                }
                if let sample = ena.sampleAccession, !sample.isEmpty {
                    metadataRow(label: "Sample", value: sample)
                }
                if let study = ena.studyAccession, !study.isEmpty {
                    metadataRow(label: "Study", value: study)
                }
                if let title = ena.experimentTitle, !title.isEmpty {
                    metadataRow(label: "Title", value: title)
                }

                Divider()

                if let layout = ena.libraryLayout, !layout.isEmpty {
                    metadataRow(label: "Layout", value: layout)
                }
                if let source = ena.librarySource, !source.isEmpty {
                    metadataRow(label: "Library Source", value: source)
                }
                if let strategy = ena.libraryStrategy, !strategy.isEmpty {
                    metadataRow(label: "Strategy", value: strategy)
                }
                if let platform = ena.instrumentPlatform, !platform.isEmpty {
                    metadataRow(label: "Platform", value: platform)
                }

                Divider()

                if let count = ena.readCount, count > 0 {
                    metadataRow(label: "Read Count", value: formatCount(count))
                }
                if let bases = ena.baseCount, bases > 0 {
                    metadataRow(label: "Base Count", value: formatBases(Int64(bases)))
                }
                if let date = ena.firstPublic {
                    metadataRow(label: "Published", value: formatDate(date))
                }
            }
            .padding(.top, 4)
        } label: {
            Text("ENA Metadata")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    // MARK: - Ingestion Metadata

    @ViewBuilder
    private func ingestionMetadataSection(_ ingestion: IngestionMetadata) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                metadataRow(label: "Clumpified", value: ingestion.isClumpified ? "Yes" : "No")
                metadataRow(label: "Compressed", value: ingestion.isCompressed ? "Yes" : "No")
                metadataRow(label: "Pairing", value: DocumentSectionViewModel.pairingRowText(ingestion.pairingMode, roles: viewModel.ingestionPairingRoles))
                if let binning = ingestion.qualityBinning, binning != "none" {
                    metadataRow(label: "Quality Binning", value: QualityBinningScheme.displayName(forRawValue: binning))
                }

                if !ingestion.originalFilenames.isEmpty {
                    Divider()
                    Text("Original Files")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(ingestion.originalFilenames, id: \.self) { name in
                        Text(name)
                            .font(LungfishInspectorStyle.controlFont.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let size = ingestion.originalSizeBytes {
                    metadataRow(label: "Original Size", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }

                if let size = ingestion.storageInputSizeBytes,
                   size != ingestion.originalSizeBytes || ingestion.recipeApplied != nil {
                    let label = ingestion.isClumpified ? "Before Clumpify" : "Storage Input"
                    metadataRow(label: label, value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }

                if let size = ingestion.storageOutputSizeBytes {
                    let label = ingestion.isClumpified ? "After Clumpify" : "Stored Size"
                    metadataRow(label: label, value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }

                if let date = ingestion.ingestionDate {
                    metadataRow(label: "Processed", value: formatDate(date))
                }

                if let recipe = ingestion.recipeApplied {
                    Divider()
                    recipeAppliedSubsection(recipe)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Ingestion")
                .font(LungfishInspectorStyle.sectionTitleFont)
        }
    }

    @ViewBuilder
    private func recipeAppliedSubsection(_ info: RecipeAppliedInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "wand.and.sparkles")
                    .foregroundStyle(.secondary)
                Text(info.recipeName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                Text(formatDate(info.appliedDate))
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.tertiary)
            }

            ForEach(RecipeAppliedPresentation.rows(for: info), id: \.label) { row in
                metadataRow(label: row.label, value: row.value)
            }

            if let netRemoved = RecipeAppliedPresentation.netReadsRemoved(for: info) {
                metadataRow(label: "Net reads removed", value: netRemoved)
            }

            if let deduplication = RecipeDeduplicationPresentation.presentation(for: info) {
                metadataRow(label: "Deduplication", value: deduplication.value)
            }

            if let humanScrubSummary = info.humanScrubSummary {
                metadataRow(label: "Human scrub", value: readDeltaDisplay(humanScrubSummary))
            }

            if !info.stepResults.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(info.stepResults.indices, id: \.self) { idx in
                        let step = info.stepResults[idx]
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(idx + 1).")
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.tertiary)
                                .frame(width: 16, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.stepName)
                                    .font(LungfishInspectorStyle.controlFont)
                                    .lineLimit(2)
                                if let notRun = RecipeAppliedPresentation.notRunLine(for: step) {
                                    Text(notRun)
                                        .font(LungfishInspectorStyle.controlFont)
                                        .foregroundStyle(.secondary)
                                }
                                if let inCount = step.inputReadCount, let outCount = step.outputReadCount {
                                    let delta = inCount - outCount
                                    let isScrubStep = step.tool.contains("scrubber") || step.tool.contains("scrub")
                                    if delta > 0 {
                                        let verb = isScrubStep ? "masked" : "removed"
                                        let pct = inCount > 0 ? String(format: " (%.1f%%)", Double(delta) / Double(inCount) * 100) : ""
                                        Text("\(formatCount(inCount)) reads, \(formatCount(delta)) \(verb)\(pct)")
                                            .font(LungfishInspectorStyle.controlFont)
                                            .foregroundStyle(.secondary)
                                    } else if delta < 0 {
                                        Text("\(formatCount(inCount)) → \(formatCount(outCount)) (+\(formatCount(-delta)))")
                                            .font(LungfishInspectorStyle.controlFont)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("\(formatCount(outCount)) reads, none \(isScrubStep ? "masked" : "removed")")
                                            .font(LungfishInspectorStyle.controlFont)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let toolText = RecipeAppliedPresentation.toolText(for: step) {
                                    Text(toolText)
                                        .font(LungfishInspectorStyle.controlFont)
                                        .foregroundStyle(.tertiary)
                                }
                                if let commandLine = step.commandLine,
                                   !commandLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(commandLine)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                        .accessibilityIdentifier("document-step-command")
                                        .contextActions([
                                            .command("Copy Command") {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(commandLine, forType: .string)
                                            },
                                        ])
                                        .help(commandLine)
                                }
                            }
                            Spacer()
                            if let durationText = RecipeAppliedPresentation.durationText(for: step) {
                                Text(durationText)
                                    .font(LungfishInspectorStyle.controlFont)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor))
                .cornerRadius(6)

                // Copy All as Script button
                let commands = info.stepResults.compactMap(\.commandLine)
                if !commands.isEmpty {
                    Button {
                        let script = buildReproducibilityScript(info: info)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(script, forType: .string)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy Pipeline as Script")
                        }
                        .font(LungfishInspectorStyle.controlFont)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func readDeltaDisplay(_ summary: RecipeAppliedInfo.ReadDeltaSummary) -> String {
        "\(formatCount(summary.readsRemoved)) removed (\(String(format: "%.1f", summary.percentRemoved))%)"
    }

    /// Builds a shell script that reproduces the pipeline steps.
    private func buildReproducibilityScript(info: RecipeAppliedInfo) -> String {
        RecipeAppliedPresentation.reproducibilityScript(for: info, appliedDate: formatDate(info.appliedDate))
    }

    private func formatDuration(_ seconds: Double) -> String {
        LungfishFormatters.formatDuration(seconds)
    }

    private func fastqDerivativeSection(_ manifest: FASTQDerivedBundleManifest) -> some View {
        DisclosureGroup(isExpanded: $isFASTQDerivativeExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                // Operation card
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: sfSymbolForOperation(manifest.operation))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manifest.operation.displaySummary)
                            .font(LungfishInspectorStyle.controlFont)
                            .fontWeight(.semibold)
                        if let tool = manifest.operation.toolUsed {
                            Text(tool)
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.secondary)
                        }
                        Text(formatDate(manifest.createdAt))
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .cornerRadius(6)

                // Payload type
                switch manifest.payload {
                case .subset:
                    metadataRow(label: "Storage", value: "Pointer (read IDs)")
                case .trim:
                    metadataRow(label: "Storage", value: "Pointer (trim positions)")
                case .full:
                    metadataRow(label: "Storage", value: "Materialized FASTQ")
                case .fullPaired:
                    metadataRow(label: "Storage", value: "Materialized R1/R2")
                case .fullMixed(let classification):
                    metadataRow(label: "Storage", value: "Materialized (\(classification.compositionLabel))")
                case .demuxedVirtual(let barcodeID, _, _, let trimFile, _):
                    metadataRow(label: "Storage", value: "Virtual demuxed barcode (\(barcodeID))\(trimFile != nil ? " + trim positions" : "")")
                case .demuxGroup(let count):
                    metadataRow(label: "Storage", value: "Demux group (\(count) barcodes)")
                case .fullFASTA:
                    metadataRow(label: "Storage", value: "Materialized FASTA")
                case .orientMap:
                    metadataRow(label: "Storage", value: "Orientation map (materialized on demand)")
                }
                // Reads per amplicon, Amplicons and Seed of a Downsample per Amplicon child.
                AmpliconDownsampleInspectorRowsView(operation: manifest.operation)
                // Reads stored here, or Uses reads from <sample>.
                FASTQStorageInspectorRowsView(manifest: manifest)

                // Command block (scrollable monospace with copy button)
                if let cmd = manifest.operation.toolCommand {
                    Divider()
                    ZStack(alignment: .topTrailing) {
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(cmd)
                                .font(LungfishInspectorStyle.controlFont.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                        .frame(maxHeight: 60)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                        )
                        .cornerRadius(6)

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(LungfishInspectorStyle.controlFont)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy command to clipboard")
                        .padding(4)
                    }
                }

                // Vertical timeline lineage
                if manifest.lineage.count > 1 {
                    Divider()
                    Text("Lineage")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(manifest.lineage.enumerated()), id: \.offset) { index, op in
                            let isLast = index == manifest.lineage.count - 1
                            let isFirst = index == 0

                            HStack(alignment: .top, spacing: 8) {
                                // Step circle + connecting line
                                VStack(spacing: 0) {
                                    ZStack {
                                        Circle()
                                            .fill(isLast ? Color.accentColor : Color(nsColor: .quaternarySystemFill))
                                            .frame(width: 20, height: 20)
                                        Text("\(index + 1)")
                                            .font(LungfishInspectorStyle.controlFont)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(isLast ? .white : .secondary)
                                    }
                                    if !isLast {
                                        Rectangle()
                                            .fill(Color(nsColor: .separatorColor))
                                            .frame(width: 1, height: 16)
                                    }
                                }
                                .frame(width: 20)

                                // Step content
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(isFirst ? "Root FASTQ" : op.displaySummary)
                                        .font(LungfishInspectorStyle.controlFont)
                                        .foregroundStyle(isLast ? .primary : .secondary)
                                    if isFirst {
                                        Text(manifest.rootFASTQFilename)
                                            .font(LungfishInspectorStyle.controlFont)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else if let tool = op.toolUsed {
                                        Text(tool)
                                            .font(LungfishInspectorStyle.controlFont)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.bottom, isLast ? 0 : 4)
                            }
                        }
                    }
                } else {
                    // Simple source reference
                    Divider()
                    metadataRow(label: "Root FASTQ", value: manifest.rootFASTQFilename)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                    .font(LungfishInspectorStyle.controlFont)
                Text("Provenance")
                    .font(LungfishInspectorStyle.sectionTitleFont)
            }
        }
    }

    // MARK: - No Document View

    @ViewBuilder
    private var noDocumentView: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text("No Bundle Loaded")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Text("Open a reference bundle to view its metadata")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    // MARK: - Metadata Row

    private func metadataRow(label: String, value: String, url: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .trailing)

            if let urlString = url, let linkURL = URL(string: urlString) {
                Link(value, destination: linkURL)
                    .font(LungfishInspectorStyle.controlFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("\(label) \(value)")
                    .accessibilityIdentifier("document-link-\(label)")
                    .contextActions([
                        .command("Copy Value") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string) },
                        .command("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(urlString, forType: .string) },
                    ])
            } else {
                Text(value)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Formatting Helpers

    /// Formats a base-pair count with appropriate unit suffix.
    private func formatBases(_ bases: Int64) -> String {
        if bases >= 1_000_000_000 {
            let gb = Double(bases) / 1_000_000_000.0
            return String(format: "%.2f Gb", gb)
        } else if bases >= 1_000_000 {
            let mb = Double(bases) / 1_000_000.0
            return String(format: "%.1f Mb", mb)
        } else if bases >= 1_000 {
            let kb = Double(bases) / 1_000.0
            return String(format: "%.1f Kb", kb)
        } else {
            return "\(bases) bp"
        }
    }

    /// Formats a count with comma separators.
    private func formatCount(_ count: Int) -> String {
        LungfishFormatters.formatGroupedCount(count)
    }

    /// Formats a date for display.
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Maps a FASTQ derivative operation to an appropriate SF Symbol name.
    private func sfSymbolForOperation(_ op: FASTQDerivativeOperation) -> String {
        let summary = op.displaySummary.lowercased()
        if summary.contains("subsample") { return "dice" }
        if summary.contains("length filter") { return "ruler" }
        if summary.contains("search") || summary.contains("find") || summary.contains("motif") { return "magnifyingglass" }
        if summary.contains("dedup") { return "minus.circle" }
        if summary.contains("quality trim") || summary.contains("qtrim") { return "scissors" }
        if summary.contains("adapter") { return "minus.circle" }
        if summary.contains("fixed trim") { return "crop" }
        if summary.contains("contaminant") { return "xmark.shield" }
        if summary.contains("merge") { return "arrow.triangle.merge" }
        if summary.contains("repair") { return "wrench" }
        if summary.contains("primer") { return "eraser" }
        if summary.contains("error corr") { return "checkmark.circle" }
        if summary.contains("interleave") { return "arrow.left.arrow.right" }
        return "gearshape"
    }
}

struct AlignmentTrackInventorySection: View {
    var viewModel: DocumentSectionViewModel
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup("Alignment Tracks", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                trackButton(
                    title: "All Alignments",
                    subtitle: "Show reads from every alignment track in this bundle.",
                    isCurrent: viewModel.visibleAlignmentTrackID == nil,
                    isRecent: false,
                    isDerived: false,
                    action: { viewModel.selectVisibleAlignmentTrack?(nil) }
                )

                ForEach(viewModel.alignmentTrackRows) { row in
                    trackButton(
                        title: row.name,
                        subtitle: row.summary,
                        isCurrent: viewModel.visibleAlignmentTrackID == row.id,
                        isRecent: viewModel.recentlyCreatedAlignmentTrackID == row.id,
                        isDerived: row.isDerived,
                        removeAction: row.isRemovable ? { viewModel.removeDerivedAlignmentTrack?(row.id) } : nil,
                        action: { viewModel.selectVisibleAlignmentTrack?(row.id) }
                    )
                }
            }
            .padding(.top, 4)
        }
        .font(LungfishInspectorStyle.sectionTitleFont)
    }

    @ViewBuilder
    private func trackButton(
        title: String,
        subtitle: String,
        isCurrent: Bool,
        isRecent: Bool,
        isDerived: Bool,
        removeAction: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        if isCurrent {
                            badge("Current")
                        }
                        if isRecent {
                            badge("New")
                        }
                        if isDerived {
                            badge("Derived")
                        }
                    }

                    Text(subtitle)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if let removeAction {
                Button("Remove Derived Alignment\u{2026}") {
                    removeAction()
                }
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(Color.lungfishDangerFallback)
                .buttonStyle(.borderless)
            }
        }
        // A plain context menu: the visible Remove button already carries the
        // command for VoiceOver, so publishing it as an action on the whole
        // row would repeat it on every child.
        .contextMenu {
            if let removeAction {
                Button("Remove Derived Alignment\u{2026}") { removeAction() }
            }
        }
    }

    @ViewBuilder
    private func badge(_ text: String) -> some View {
        Text(text)
            .font(LungfishInspectorStyle.sectionTitleFont)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.gray.opacity(0.12))
            .clipShape(Capsule())
    }
}

// MARK: - Preview

#if DEBUG
struct DocumentSection_Previews: PreviewProvider {
    static var previews: some View {
        ScrollView {
            VStack(spacing: 16) {
                // With manifest
                DocumentSection(viewModel: {
                    let vm = DocumentSectionViewModel()
                    vm.update(
                        manifest: BundleManifest(
                            name: "Macaca mulatta T2T-MMU8v2.0",
                            identifier: "org.lungfish.macaque",
                            description: "Rhesus macaque telomere-to-telomere assembly",
                            source: SourceInfo(
                                organism: "Macaca mulatta",
                                commonName: "Rhesus macaque",
                                taxonomyId: 9544,
                                assembly: "T2T-MMU8v2.0",
                                assemblyAccession: "GCF_049350105.2",
                                database: "NCBI",
                                downloadDate: Date()
                            ),
                            genome: GenomeInfo(
                                path: "genome/sequence.fa.gz",
                                indexPath: "genome/sequence.fa.gz.fai",
                                totalLength: 2_936_875_000,
                                chromosomes: [
                                    ChromosomeInfo(
                                        name: "NC_041754.1",
                                        length: 227_556_264,
                                        offset: 0,
                                        lineBases: 80,
                                        lineWidth: 81,
                                        isPrimary: true,
                                        fastaDescription: "Macaca mulatta chromosome 1"
                                    )
                                ]
                            ),
                            annotations: [
                                AnnotationTrackInfo(
                                    id: "genes",
                                    name: "NCBI Genes",
                                    path: "annotations/genes.bb",
                                    featureCount: 159_000
                                )
                            ],
                            metadata: [
                                MetadataGroup(
                                    name: "Assembly",
                                    items: [
                                        MetadataItem(label: "Assembly Level", value: "Chromosome"),
                                        MetadataItem(label: "Coverage", value: "30x"),
                                        MetadataItem(label: "Contig N50", value: "56,413,054 bp")
                                    ]
                                )
                            ]
                        ),
                        bundleURL: URL(fileURLWithPath: "/tmp/test.lungfishref")
                    )
                    return vm
                }())

                Divider()

                // Without manifest
                DocumentSection(viewModel: DocumentSectionViewModel())
            }
            .padding()
        }
        .frame(width: 280, height: 800)
    }
}
#endif
