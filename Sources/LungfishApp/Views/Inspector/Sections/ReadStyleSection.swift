// ReadStyleSection.swift - Mapped reads style and statistics inspector section
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

// MARK: - ReadStyleSectionViewModel

/// View model for the mapped reads inspector section.
///
/// Provides both display controls (height, colors, toggles) and summary statistics
/// loaded from the AlignmentMetadataDatabase at bundle open time.
@Observable
@MainActor
public final class ReadStyleSectionViewModel {

    // MARK: - Display Settings

    /// Maximum number of read rows to display before overflow.
    public var maxReadRows: Double = 75

    /// Whether to enforce `maxReadRows`; off means all rows are retained.
    public var limitReadRows: Bool = false

    /// Maximum displayed read depth per fetch window. Regions deeper than this
    /// are subsampled to about this depth and every other region shows every
    /// read. Distinct from `maxReadRows`, which caps rows.
    public var maxDisplayedDepth: Double = Double(ReadViewportPolicy.defaultMaxDisplayedDepth)

    /// Whether to render read rows in compact vertical mode.
    public var verticallyCompressContig: Bool = true

    /// When true, matches are shown as dots and mismatches as colored letters (default).
    /// When false, all bases are shown as letters (matches in gray, mismatches in color).
    /// Mismatches (SNPs) are always displayed regardless of this setting.
    public var showMismatches: Bool = true

    /// Current base-tier zoom scale (pixels per base) from the active viewer, when known.
    /// Used only to compute `matchDotsToggleLabel`'s discoverability hint; `nil` means the
    /// viewer hasn't reported a scale yet (e.g. no bundle loaded), in which case no hint shows.
    public var currentPixelsPerBase: Double?

    /// Label for the "Show matching bases as dots" toggle. Appends a discoverability hint when
    /// the auto ≥4 px/base letters-at-high-zoom threshold (`ReadTrackRenderer.shouldRenderMatchAsDot`)
    /// is currently overriding the toggle — i.e. the toggle is on, but letters are showing anyway
    /// because the user is zoomed in far enough that dots would be illegible.
    public var matchDotsToggleLabel: String {
        let base = "Show matching bases as dots"
        guard showMismatches, let pixelsPerBase = currentPixelsPerBase else { return base }
        let dotsWouldRender = ReadTrackRenderer.shouldRenderMatchAsDot(
            showMismatches: showMismatches,
            pixelsPerBase: pixelsPerBase
        )
        return dotsWouldRender ? base : "\(base) (letters at max zoom)"
    }

    /// Whether to show soft-clipped regions at reduced opacity.
    public var showSoftClips: Bool = true

    /// Whether to show insertion/deletion markers.
    public var showIndels: Bool = true

    /// Whether to apply consensus-style masking for sites with mostly gaps.
    public var consensusMaskingEnabled: Bool = false

    /// Hide columns where gaps exceed this percentage among spanning reads.
    public var consensusGapThresholdPercent: Double = 90

    /// Minimum depth required before a consensus base is emitted.
    public var coverageScaleMode: CoverageScaleMode = .default
    public var consensusMinDepth: Double = 8

    /// Minimum spanning depth required before high-gap masking is applied.
    public var consensusMaskingMinDepth: Double = 8

    /// Minimum mapping quality used by consensus/depth calculations.
    public var consensusMinMapQ: Double = 0

    /// Minimum base quality used by consensus/depth calculations.
    public var consensusMinBaseQ: Double = 0

    /// Whether to show consensus sequence beneath the coverage graph.
    public var showConsensusTrack: Bool = true

    /// Consensus caller mode.
    public var consensusMode: AlignmentConsensusMode = .bayesian

    /// Whether to emit IUPAC ambiguity codes in consensus output.
    public var consensusUseAmbiguity: Bool = false

    /// Minimum mapping quality filter (reads below this are hidden).
    public var minMapQ: Double = 0
    @ObservationIgnored var confidenceBundleURL: URL? // The bundle the depth filters and the consensus settings were last loaded for (+BundleConfidence.swift).

    /// Whether to show duplicate reads (SAM flag 0x400).
    public var showDuplicates: Bool = false

    /// Whether to show secondary alignments (SAM flag 0x100).
    public var showSecondary: Bool = false

    /// Whether to show supplementary alignments (SAM flag 0x800).
    public var showSupplementary: Bool = false

    /// Selected read group IDs to display (empty = show all).
    public var selectedReadGroups: Set<String> = []

    /// How many times the person changed the read group list. An embedded viewer takes the block's list only when this
    /// has moved since the last settings it took, so a mapping row keeps its own groups through any other change of the
    /// block, a restore and Reset View, which write the list without sending it (READ-GROUPS-BLOCK-ECHO-CLEARS-ROW).
    @ObservationIgnored private(set) var readGroupPicks = 0

    /// The read group list calls this once the person checks or unchecks a group.
    func personChangedReadGroups() {
        readGroupPicks += 1
        onSettingsChanged?()
    }

    /// Whether reads are currently visible in the viewer.
    public var showReads: Bool = true

    /// Whether to tint read backgrounds by strand (forward=blue, reverse=pink).
    /// When off, all reads share a neutral gray background.
    public var showStrandColors: Bool = true

    /// Forward strand display color.
    public var forwardReadColor: Color = Color(red: 0.69, green: 0.77, blue: 0.87)

    /// Reverse strand display color.
    public var reverseReadColor: Color = Color(red: 0.87, green: 0.69, blue: 0.69)

    /// How reads are ordered before packing into rows.
    public var readSortMode: ReadSortMode = .position

    /// Reference position (0-based) `readSortMode == .baseAtPosition` sorts by, set
    /// from the read track's "Sort Reads by Base Here". When nil, the viewer
    /// sorts at the centre of the visible range.
    public var readSortPosition: Int?

    /// How reads are colored.
    public var readColorMode: ReadColorMode = .strand

    /// Whether the active viewport is a native multiple sequence alignment bundle.
    var hasMultipleSequenceAlignmentBundle: Bool = false

    /// Coordinate numbering mode for native multiple sequence alignment bundle viewports.
    var msaNumberingMode: MSAAlignmentNumberingMode = .both

    /// Low-support threshold below which the native MSA consensus row emits N/X.
    var msaConsensusLowSupportThresholdPercent: Double = 50

    /// High-gap threshold at or above which the native MSA consensus row emits N/X.
    var msaConsensusHighGapThresholdPercent: Double = 50

    /// Symbol policy for masked native MSA consensus positions.
    var msaConsensusMaskSymbolMode: MSAConsensusMaskSymbolMode = .automatic

    /// Sequence rows available as native MSA reference baselines.
    var msaReferenceRowOptions: [MSAReferenceRowOption] = []

    /// Selected native MSA reference row ID used for difference display.
    var selectedMSAReferenceRowID: String?

    /// Native MSA residue rendering policy for identity dots.
    var msaResidueIdentityDisplayMode: MSAResidueIdentityDisplayMode = .letters

    // MARK: - Alignment Statistics

    /// Whether alignment tracks are present in the current bundle.
    public var hasAlignmentTracks: Bool = false

    /// Whether the current bundle includes at least one BAM track eligible for variant calling.
    public var hasVariantCallableAlignmentTracks: Bool = false

    /// Total mapped reads across all chromosomes.
    public var totalMappedReads: Int64 = 0

    /// Total unmapped reads.
    public var totalUnmappedReads: Int64 = 0
    /// The totals by kind of count, reads or alignment records (`ReadTotalsByKind`).
    var totalsByKind = ReadTotalsByKind()

    /// Per-chromosome read statistics.
    public var chromosomeStats: [ChromosomeReadStat] = []
    @ObservationIgnored var meanDepthTask: Task<Void, Never>? // The run that measures the mean depth of a one-sequence bundle (+MeanDepth.swift).

    /// Flag statistics from samtools flagstat.
    public var flagStats: [FlagStatEntry] = []

    /// Read group records from BAM header.
    public var readGroups: [ReadGroupEntry] = []

    /// File-level metadata key-value pairs.
    public var fileInfo: [(key: String, value: String)] = []

    /// Program records from @PG header lines.
    public var programRecords: [ProgramRecordEntry] = []

    /// Provenance history from import.
    public var provenanceRecords: [ProvenanceEntry] = []

    /// Alignment track names.
    public var trackNames: [String] = []

    // MARK: - BAM Filter Inspector State

    /// Alignment tracks available as BAM-filter sources.
    public var alignmentFilterTrackOptions: [AlignmentFilterTrackOption] = []

    /// Alignment tracks available for isolated viewing.
    public var visibleAlignmentTrackOptions: [AlignmentFilterTrackOption] = []

    /// Currently isolated alignment track for rendering. `nil` means show all alignments.
    public var selectedVisibleAlignmentTrackID: String? = nil

    /// Primer-trim provenance for the currently displayed/selected alignment track.
    public internal(set) var primerTrimProvenance: BAMPrimerTrimProvenance?
    var createCoverage: ((URL, SavedCoverageReport?) -> Void)?
    var openCoverage: ((URL, SavedCoverageReport.Entry) -> Void)?
    public var selectedAlignmentFilterSourceTrackID: String? = nil {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// BAM-filter toggle for mapped reads only.
    public var alignmentFilterMappedOnly: Bool = true {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// BAM-filter toggle for primary alignments only.
    public var alignmentFilterPrimaryOnly: Bool = true {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// Minimum MAPQ threshold for BAM filtering.
    public var alignmentFilterMinimumMAPQ: Int = 0 {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// BAM-filter duplicate handling choice shown in Inspector UI.
    public var alignmentFilterDuplicateMode: AlignmentFilterInspectorDuplicateChoice = .keepAll {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// Whether BAM filtering should require exact matches only.
    public var alignmentFilterExactMatchOnly: Bool = false {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// Minimum percent identity text entered in the Inspector.
    public var alignmentFilterMinimumPercentIdentityText: String = "" {
        didSet {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }
    }

    /// Output alignment track name for the derived BAM.
    public var alignmentFilterOutputTrackName: String = ""

    /// Whether the BAM-filter workflow is currently running.
    public var isAlignmentFilterWorkflowRunning: Bool = false

    /// Most recent user-facing derived-alignment outcome message.
    public var latestDerivedAlignmentMessage: String? = nil

    /// Called to derive a filtered BAM track from the selected source track.
    public var onCreateFilteredAlignmentRequested: ((AlignmentFilterInspectorLaunchRequest) -> Void)?

    private var lastAutoGeneratedAlignmentFilterOutputTrackName: String = ""

    // MARK: - Mapped-Read Annotation Inspector State

    /// Currently selected source alignment for mapped-read annotation conversion.
    public var selectedMappedReadsAnnotationSourceTrackID: String? = nil {
        didSet {
            refreshMappedReadsAnnotationOutputTrackNameIfNeeded()
        }
    }

    /// Output annotation track name for mapped-read conversion.
    public var mappedReadsAnnotationOutputTrackName: String = ""

    /// Output annotation track ID for mapped-read conversion.
    public var mappedReadsAnnotationOutputTrackID: String = ""

    /// Whether to skip secondary and supplementary alignments during conversion.
    public var mappedReadsAnnotationPrimaryOnly: Bool = false

    /// Whether to include SAM SEQ in generated annotation attributes.
    public var mappedReadsAnnotationIncludeSequence: Bool = false

    /// Whether to include SAM QUAL in generated annotation attributes.
    public var mappedReadsAnnotationIncludeQualities: Bool = false

    /// Whether to replace an existing annotation track with the same generated ID or name.
    public var mappedReadsAnnotationReplaceExisting: Bool = false

    /// Whether the mapped-read annotation workflow is currently running.
    public var isMappedReadsAnnotationWorkflowRunning: Bool = false

    /// Most recent mapped-read annotation outcome message.
    public var latestMappedReadsAnnotationMessage: String? = nil

    /// Called to convert mapped reads from the selected alignment into annotations.
    public var onConvertMappedReadsToAnnotationsRequested: ((MappedReadsAnnotationInspectorLaunchRequest) -> Void)?

    private var lastAutoGeneratedMappedReadsAnnotationOutputTrackName: String = ""
    private var lastAutoGeneratedMappedReadsAnnotationOutputTrackID: String = ""

    // MARK: - Computed Filters

    /// Computes the samtools exclude flags bitmask from the toggle settings.
    ///
    /// Default excludes: unmapped (0x4) + secondary (0x100) + dup (0x400) + supplementary (0x800)
    /// = 0x904 when showSecondary/showDuplicates/showSupplementary are all off.
    public var computedExcludeFlags: UInt16 {
        var flags: UInt16 = 0x4  // Always exclude unmapped
        if !showSecondary { flags |= 0x100 }
        if !showDuplicates { flags |= 0x400 }
        if !showSupplementary { flags |= 0x800 }
        return flags
    }

    // MARK: - Selected Read Detail

    /// The currently selected read (set via notification from viewer).
    public var selectedRead: AlignedRead?

    /// Whether a read is currently selected.
    public var hasSelectedRead: Bool { selectedRead != nil }

    // MARK: - Callbacks

    /// Called when display settings change; viewer should redraw.
    public var onSettingsChanged: (() -> Void)?

    /// Called to run duplicate marking workflow for loaded alignment tracks.
    public var onMarkDuplicatesRequested: (() -> Void)?

    /// Called to build a separate deduplicated bundle.
    public var onCreateDeduplicatedBundleRequested: (() -> Void)?

    /// Called to launch the BAM-backed variant calling workflow for the loaded bundle.
    public var onCallVariantsRequested: (() -> Void)?

    /// Called to launch the BAM primer-trim workflow for the loaded bundle.
    public var onPrimerTrimRequested: (() -> Void)?

    /// Whether mapping mode should expose biological consensus export.
    public var supportsConsensusExtraction: Bool = false

    /// Display mirror of the active full viewer's persistent preference. The
    /// viewer is authoritative; hosts write user changes through the callback.
    var consensusScope: AlignmentConsensusScope = .wholeContig

    /// Non-nil when the active scope cannot yet resolve to a scientific range.
    public var consensusExtractionAvailabilityMessage: String?

    /// Non-nil only while the Inspector is presenting explicit detached
    /// classifier evidence rather than a mutable reference bundle.
    var classifierEvidenceCapabilities: ClassifierAlignmentInspectorCapabilities?

    var supportsReferenceReadRendering: Bool { classifierEvidenceCapabilities?.referenceValidation.isValidated ?? true }

    /// Called to export biological consensus from the active mapping viewer.
    public var onExtractConsensusRequested: (() -> Void)?

    /// Writes Inspector scope changes back to the active full viewer.
    var onConsensusScopeChanged: ((AlignmentConsensusScope) -> Void)?

    /// Whether duplicate workflow is currently running.
    public var isDuplicateWorkflowRunning: Bool = false

    // MARK: - Methods

    /// A user target choice updates the comparison mode as one change. Direct
    /// model updates during document loading retain their chosen display mode.
    func selectMSAComparisonTarget(rowID: String?) {
        selectedMSAReferenceRowID = rowID
        msaResidueIdentityDisplayMode = rowID == nil ? .dotsToConsensus : .dotsToReference
        onSettingsChanged?()
    }

    /// The words under the read group list while a group is unchecked. The viewer, and the consensus with it, keep only
    /// the reads of the checked groups, so the reads that carry no read group are hidden as well and cannot be shown
    /// alone (READGROUP-UNCHECK-HIDES-UNTAGGED). Nil while every group is checked, and for a file with no read groups.
    var untaggedReadsNote: String? {
        guard !readGroups.isEmpty, !selectedReadGroups.isEmpty else { return nil }
        return "Reads with no read group are hidden while any group is unchecked."
    }

    /// Why a one-sequence bundle shows no Mean Depth figure, "measuring" while the run goes and "not measured (reason)"
    /// after it. Nil where a figure shows and for a bundle of more than one sequence (DEPTH-ABSENT-NO-WORDS).
    var meanDepthStatus: String?

    /// The alignment track of the row the person focused in the mapping table. The viewer shows that row's track while the
    /// picker still reads All Alignments, so the viewport tells the model (MAPPING-INSPECTOR-SAYS-ALL-WHILE-ROW-FOCUSED).
    /// Nil where no row is focused and once the person names a track in the Inspector.
    var focusedRowTrackID: String?

    /// The line under the Visible Alignment picker. A track the person picked comes first, then the track of the focused
    /// row, then every track.
    var visibleAlignmentSummary: String {
        func name(of trackID: String) -> String {
            visibleAlignmentTrackOptions.first(where: { $0.id == trackID })?.name ?? trackID
        }
        if let trackID = selectedVisibleAlignmentTrackID {
            return "Showing only \(name(of: trackID)). Choose All Alignments to return to the aggregate view."
        }
        if let trackID = focusedRowTrackID {
            return "Showing only \(name(of: trackID)), the track of the selected row. Choose All Alignments to return to the aggregate view."
        }
        return "Showing reads from every alignment track in this bundle."
    }

    /// The line under the read group list while a mapping row is focused. The list still shows every group checked, but the
    /// viewer shows only the row's groups (MAPPING-ROW-FOCUS-READ-GROUPS-ALL-CHECKED). Nil while no row is focused.
    var focusedRowReadGroupsNote: String? {
        guard let trackID = focusedRowTrackID else { return nil }
        let name = visibleAlignmentTrackOptions.first(where: { $0.id == trackID })?.name ?? trackID
        return "The viewer shows only the read groups of \(name), the track of the selected row. Choose All Alignments to show every group."
    }

    /// The Visible Alignment picker's tag for every track.
    static let allAlignmentsSelectionID = "__all_alignments__"

    /// How many times the person chose in the Visible Alignment picker. An embedded viewer takes the track when this has
    /// moved, even when the track is the one last sent, since a focused row changed the viewer's track behind it.
    @ObservationIgnored private(set) var visibleAlignmentPicks = 0

    /// The Visible Alignment picker's value: a track the person picked, then the focused row's track where the picker lists
    /// it, then All Alignments. Choosing All Alignments while a row is focused is therefore a change, and it ends the focus
    /// (MAPPING-ROW-FOCUS-PICKER-READS-ALL).
    var visibleAlignmentPickerSelection: String {
        get {
            if let trackID = selectedVisibleAlignmentTrackID { return trackID }
            if let trackID = focusedRowTrackID, visibleAlignmentTrackOptions.contains(where: { $0.id == trackID }) {
                return trackID
            }
            return Self.allAlignmentsSelectionID
        }
        set {
            selectedVisibleAlignmentTrackID = newValue == Self.allAlignmentsSelectionID ? nil : newValue
            // The person's pick stands for the viewer now, so no focused row does.
            focusedRowTrackID = nil
            visibleAlignmentPicks += 1
            onSettingsChanged?()
        }
    }

    /// Clears all statistics (called when bundle is unloaded).
    public func clear() {
        meanDepthStatus = nil
        focusedRowTrackID = nil
        hasMultipleSequenceAlignmentBundle = false
        msaNumberingMode = .both
        msaConsensusLowSupportThresholdPercent = 50
        msaConsensusHighGapThresholdPercent = 50
        msaConsensusMaskSymbolMode = .automatic
        msaReferenceRowOptions = []
        selectedMSAReferenceRowID = nil
        msaResidueIdentityDisplayMode = .letters
        coverageScaleMode = .default
        hasAlignmentTracks = false
        hasVariantCallableAlignmentTracks = false
        (totalMappedReads, totalUnmappedReads, totalsByKind) = (0, 0, ReadTotalsByKind())
        chromosomeStats = []
        flagStats = []
        readGroups = []
        fileInfo = []
        programRecords = []
        provenanceRecords = []
        trackNames = []
        visibleAlignmentTrackOptions = []
        selectedVisibleAlignmentTrackID = nil
        latestDerivedAlignmentMessage = nil
        latestMappedReadsAnnotationMessage = nil
        selectedRead = nil
        onSettingsChanged = nil
        resetAlignmentFilterState()
        resetMappedReadsAnnotationState()
        primerTrimProvenance = nil
        classifierEvidenceCapabilities = nil
        consensusScope = .wholeContig
        consensusExtractionAvailabilityMessage = nil
        onConsensusScopeChanged = nil
    }

    /// Configures the existing read controls for a single, detached classifier BAM. Classifier evidence is deliberately not a source for output workflows.
    func configureClassifierEvidence(_ capabilities: ClassifierAlignmentInspectorCapabilities) {
        clear()
        resetConfidenceForClassifierEvidence()
        hasAlignmentTracks = true
        hasVariantCallableAlignmentTracks = false
        trackNames = [capabilities.selectedTrack.name]
        configureVisibleAlignmentTracks([
            .init(id: capabilities.selectedTrack.id, name: capabilities.selectedTrack.name),
        ])
        selectedVisibleAlignmentTrackID = capabilities.selectedTrack.id
        readGroups = capabilities.readGroups.map {
            .init(id: $0.id, sample: $0.sample, library: nil, platform: nil)
        }
        showDuplicates = false
        showSecondary = false
        showSupplementary = false
        selectedReadGroups = []
        onMarkDuplicatesRequested = nil
        onCreateDeduplicatedBundleRequested = nil
        onCreateFilteredAlignmentRequested = nil
        onConvertMappedReadsToAnnotationsRequested = nil
        onPrimerTrimRequested = nil
        onCallVariantsRequested = nil
        onExtractConsensusRequested = nil
        // A validated reference may render consensus evidence, but detached classifier evidence has no output-producing consensus export target.
        supportsConsensusExtraction = false
        classifierEvidenceCapabilities = capabilities
    }

    func refreshClassifierEvidence(_ capabilities: ClassifierAlignmentInspectorCapabilities) {
        readGroups = capabilities.readGroups.map {
            .init(id: $0.id, sample: $0.sample, library: nil, platform: nil)
        }
        switch capabilities.status {
        case .stale, .unavailable:
            selectedRead = nil
        case .idle, .loading, .available:
            break
        }
        classifierEvidenceCapabilities = capabilities
    }

    /// Loads alignment statistics from bundle's metadata databases.
    public func loadStatistics(from bundle: ReferenceBundle) {
        resetConfidenceUnlessSameBundle(at: bundle.url)
        let trackIds = bundle.alignmentTrackIds
        guard !trackIds.isEmpty else {
            clear()
            return
        }

        hasAlignmentTracks = true
        hasVariantCallableAlignmentTracks = !BAMVariantCallingEligibility
            .eligibleAlignmentTracks(in: bundle)
            .isEmpty
        trackNames = trackIds.compactMap { bundle.alignmentTrack(id: $0)?.name }
        configureAlignmentFilterTracks(
            trackIds.map { trackID in
                AlignmentFilterTrackOption(
                    id: trackID,
                    name: bundle.alignmentTrack(id: trackID)?.name ?? trackID
                )
            }
        )
        configureVisibleAlignmentTracks(
            trackIds.map { trackID in
                AlignmentFilterTrackOption(
                    id: trackID,
                    name: bundle.alignmentTrack(id: trackID)?.name ?? trackID
                )
            }
        )

        var kinds = ReadTotalsByKind()
        var chromStatsList: [ChromosomeReadStat] = []
        var flagStatsList: [FlagStatEntry] = []
        var readGroupList: [ReadGroupEntry] = []
        var infoList: [(key: String, value: String)] = []
        var programList: [ProgramRecordEntry] = []
        var provenanceList: [ProvenanceEntry] = []

        var databases: [(trackID: String, db: AlignmentMetadataDatabase)] = []
        for trackId in trackIds {
            guard let trackInfo = bundle.alignmentTrack(id: trackId),
                  let dbRelPath = trackInfo.metadataDBPath else { continue }
            let dbURL = bundle.url.appendingPathComponent(dbRelPath)
            guard let db = try? AlignmentMetadataDatabase(url: dbURL) else { continue }
            databases.append((trackId, db))
        }
        // A [dup-marked], deduplicated, filtered or primer-trimmed track holds
        // the same reads as the track it was derived from. Counting both
        // doubled the summary (Mapped 182.0K for 91,148 reads after Mark
        // Duplicates; 336.1K for 170,398 reads with a primer-trimmed copy).
        let derivation = Self.alignmentDerivation(
            in: bundle,
            trackIDs: databases.map(\.trackID),
            recordedSourceByTrackID: Dictionary(
                databases.compactMap { entry in
                    entry.db.getFileInfo("derivation_source_track_id").map { (entry.trackID, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            )
        )
        let countedTrackIDs = Set(Self.distinctDataTrackIDs(
            trackIDs: databases.map(\.trackID),
            derivationSourceByTrackID: derivation.sourceByTrackID,
            derivedTrackIDsWithUnknownSource: derivation.unknownSourceTrackIDs
        ))
        var seenReadGroupIDs: Set<String> = []

        for (trackId, db) in databases {
            let countsTowardTotals = countedTrackIDs.contains(trackId)

            // Chromosome stats. A track whose flagstat has the primary lines adds reads to the totals. Its per-sequence rows
            // count each supplementary alignment again, so a database without them adds its alignment records, apart (`alignmentRecordCounts`).
            let reads = countsTowardTotals ? db.primaryReadCounts() : nil
            let chromosomes = countsTowardTotals ? db.chromosomeStats() : []
            if countsTowardTotals { kinds.add(reads: reads, alignments: reads == nil ? Self.alignmentRecordCounts(of: db) : []) }
            for stat in chromosomes {
                chromStatsList.append(ChromosomeReadStat(
                    chromosome: stat.chromosome, length: stat.length, mappedReads: stat.mappedReads, unmappedReads: stat.unmappedReads
                ))
            }

            // Flag stats
            for fs in db.flagStats() where countsTowardTotals {
                flagStatsList.append(FlagStatEntry(
                    category: fs.category,
                    qcPass: fs.qcPass,
                    qcFail: fs.qcFail
                ))
            }

            // Read groups
            for rg in db.readGroups() where seenReadGroupIDs.insert(rg.id).inserted {
                readGroupList.append(ReadGroupEntry(
                    id: rg.id,
                    sample: rg.sample,
                    library: rg.library,
                    platform: rg.platform
                ))
            }

            // File info
            for (key, value) in db.allFileInfo().sorted(by: { $0.key < $1.key }) {
                infoList.append((key: key, value: value))
            }

            // Program records
            for pg in db.programRecords() {
                programList.append(ProgramRecordEntry(
                    id: pg.id,
                    name: pg.name,
                    version: pg.version,
                    commandLine: pg.commandLine
                ))
            }

            // Provenance
            for prov in db.provenanceHistory() {
                provenanceList.append(ProvenanceEntry(
                    stepOrder: prov.stepOrder,
                    tool: prov.tool,
                    subcommand: prov.subcommand,
                    version: prov.version,
                    command: prov.command,
                    timestamp: prov.timestamp,
                    duration: prov.duration
                ))
            }
        }

        (totalMappedReads, totalUnmappedReads, totalsByKind) = (kinds.shownMapped, kinds.shownUnmapped, kinds)
        startMeanDepthMeasurement(for: &chromStatsList, databases: databases, countedTrackIDs: countedTrackIDs, in: bundle)
        chromosomeStats = chromStatsList
        flagStats = flagStatsList
        readGroups = readGroupList
        fileInfo = infoList
        programRecords = programList
        provenanceRecords = provenanceList

        let probedTrackID = selectedVisibleAlignmentTrackID ?? trackIds.first
        if let trackID = probedTrackID,
           let track = bundle.alignmentTrack(id: trackID),
           let bamPath = try? bundle.resolveAlignmentPath(track) {
            primerTrimProvenance = PrimerTrimProvenanceLoader.load(forBAMAt: URL(fileURLWithPath: bamPath))
        } else {
            primerTrimProvenance = nil
        }
    }

    /// Works out which alignment tracks were made from another track, by the
    /// same rules the Alignment Tracks inventory uses to badge a track
    /// "Derived" (`DocumentSectionViewModel.isDerivedAlignmentTrack`):
    ///
    /// - Mark Duplicates, deduplication and filtering record
    ///   `derivation_source_track_id` in the track's metadata database.
    /// - Primer trim records its source BAM in the
    ///   `<bam>.primer-trim-provenance.json` sidecar instead, which is matched
    ///   to the bundle track with that BAM file name.
    /// - Any other track stored under a derived-track directory is derived
    ///   from a source this bundle cannot name.
    static func alignmentDerivation(
        in bundle: ReferenceBundle,
        trackIDs: [String],
        recordedSourceByTrackID: [String: String]
    ) -> (sourceByTrackID: [String: String], unknownSourceTrackIDs: Set<String>) {
        var sourceByTrackID = recordedSourceByTrackID
        var unknown: Set<String> = []
        for trackID in trackIDs where sourceByTrackID[trackID] == nil {
            guard let track = bundle.alignmentTrack(id: trackID) else { continue }
            if let bamURL = try? bundle.memberURL(
                for: track.sourcePath,
                field: "alignments[\(track.id)].sourcePath"
            ), let provenance = PrimerTrimProvenanceLoader.load(forBAMAt: bamURL) {
                let sourceFile = (provenance.sourceBAMRelativePath as NSString).lastPathComponent
                if let source = bundle.manifest.alignments.first(where: {
                    $0.id != track.id && ($0.sourcePath as NSString).lastPathComponent == sourceFile
                }) {
                    sourceByTrackID[trackID] = source.id
                } else {
                    unknown.insert(trackID)
                }
            } else if DocumentSectionViewModel.isDerivedAlignmentTrack(track) {
                unknown.insert(trackID)
            }
        }
        return (sourceByTrackID, unknown)
    }

    /// The tracks whose reads the Alignment Summary counts: every source
    /// track, that is, every track not derived (by Mark Duplicates,
    /// deduplication, filtering or primer trim) from another track in the same
    /// bundle. A derived track whose recorded source is no longer in the
    /// bundle counts, since it is then the only copy. A track known to be
    /// derived from an unnamed source is left out whenever a source track is
    /// present. If nothing else remains, every track counts.
    nonisolated static func distinctDataTrackIDs(
        trackIDs: [String],
        derivationSourceByTrackID: [String: String],
        derivedTrackIDsWithUnknownSource: Set<String> = []
    ) -> [String] {
        let present = Set(trackIDs)
        let roots = trackIDs.filter { trackID in
            if derivedTrackIDsWithUnknownSource.contains(trackID) { return false }
            guard let source = derivationSourceByTrackID[trackID], source != trackID else { return true }
            return !present.contains(source)
        }
        return roots.isEmpty ? trackIDs : roots
    }

    /// Seeds the BAM-filter source track choices and default selection/output name.
    public func configureAlignmentFilterTracks(_ options: [AlignmentFilterTrackOption]) {
        alignmentFilterTrackOptions = options
        let hadValidSelection = selectedAlignmentFilterSourceTrackID.flatMap { current in
            options.first(where: { $0.id == current })
        } != nil
        let hadValidMappedReadsSelection = selectedMappedReadsAnnotationSourceTrackID.flatMap { current in
            options.first(where: { $0.id == current })
        } != nil

        if let current = selectedAlignmentFilterSourceTrackID,
           options.contains(where: { $0.id == current }) == false {
            selectedAlignmentFilterSourceTrackID = nil
        }
        if let current = selectedMappedReadsAnnotationSourceTrackID,
           options.contains(where: { $0.id == current }) == false {
            selectedMappedReadsAnnotationSourceTrackID = nil
        }

        if selectedAlignmentFilterSourceTrackID == nil {
            selectedAlignmentFilterSourceTrackID = options.first?.id
        } else if hadValidSelection {
            refreshAlignmentFilterOutputTrackNameIfNeeded()
        }

        if selectedMappedReadsAnnotationSourceTrackID == nil {
            selectedMappedReadsAnnotationSourceTrackID = options.first?.id
        } else if hadValidMappedReadsSelection {
            refreshMappedReadsAnnotationOutputTrackNameIfNeeded()
        }
    }

    /// Seeds or validates the isolated-view alignment choices.
    public func configureVisibleAlignmentTracks(_ options: [AlignmentFilterTrackOption]) {
        visibleAlignmentTrackOptions = options

        if let current = selectedVisibleAlignmentTrackID,
           options.contains(where: { $0.id == current }) == false {
            selectedVisibleAlignmentTrackID = nil
        }
    }

    /// Builds a validated Inspector-local launch request for BAM derivation.
    public func makeAlignmentFilterLaunchRequest() throws -> AlignmentFilterInspectorLaunchRequest {
        guard let sourceTrackID = selectedAlignmentFilterSourceTrackID,
              alignmentFilterTrackOptions.contains(where: { $0.id == sourceTrackID }) else {
            throw AlignmentFilterInspectorValidationError.missingSourceTrackSelection
        }

        let trimmedOutputName = alignmentFilterOutputTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputName.isEmpty else {
            throw AlignmentFilterInspectorValidationError.missingOutputTrackName
        }

        let trimmedIdentityText = alignmentFilterMinimumPercentIdentityText
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if alignmentFilterExactMatchOnly && !trimmedIdentityText.isEmpty {
            throw AlignmentFilterInspectorValidationError.conflictingIdentityFilters
        }

        let identityFilter: LungfishWorkflow.AlignmentFilterIdentityFilter?
        if alignmentFilterExactMatchOnly {
            identityFilter = .exactMatch
        } else if trimmedIdentityText.isEmpty {
            identityFilter = nil
        } else if let threshold = Double(trimmedIdentityText) {
            guard (0...100).contains(threshold) else {
                throw AlignmentFilterInspectorValidationError
                    .outOfRangeMinimumPercentIdentity(alignmentFilterMinimumPercentIdentityText)
            }
            identityFilter = .minimumPercentIdentity(threshold)
        } else {
            throw AlignmentFilterInspectorValidationError
                .invalidMinimumPercentIdentityText(alignmentFilterMinimumPercentIdentityText)
        }

        let minimumMAPQ = alignmentFilterMinimumMAPQ > 0 ? alignmentFilterMinimumMAPQ : nil

        return AlignmentFilterInspectorLaunchRequest(
            sourceTrackID: sourceTrackID,
            outputTrackName: trimmedOutputName,
            filterRequest: LungfishWorkflow.AlignmentFilterRequest(
                mappedOnly: alignmentFilterMappedOnly,
                primaryOnly: alignmentFilterPrimaryOnly,
                minimumMAPQ: minimumMAPQ,
                duplicateMode: alignmentFilterDuplicateMode.serviceValue,
                identityFilter: identityFilter,
                region: nil
            )
        )
    }

    /// Builds a validated Inspector-local launch request for mapped-read annotation conversion.
    public func makeMappedReadsAnnotationLaunchRequest() throws -> MappedReadsAnnotationInspectorLaunchRequest {
        guard let sourceTrackID = selectedMappedReadsAnnotationSourceTrackID,
              alignmentFilterTrackOptions.contains(where: { $0.id == sourceTrackID }) else {
            throw MappedReadsAnnotationInspectorValidationError.missingSourceTrackSelection
        }

        let trimmedOutputName = mappedReadsAnnotationOutputTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputName.isEmpty else {
            throw MappedReadsAnnotationInspectorValidationError.missingOutputTrackName
        }

        let trimmedOutputTrackID = mappedReadsAnnotationOutputTrackID.trimmingCharacters(in: .whitespacesAndNewlines)
        let outputTrackID = trimmedOutputTrackID.isEmpty ? nil : trimmedOutputTrackID
        if let outputTrackID, !Self.isPortableAnnotationTrackID(outputTrackID) {
            throw MappedReadsAnnotationInspectorValidationError.invalidOutputTrackID(outputTrackID)
        }

        return MappedReadsAnnotationInspectorLaunchRequest(
            sourceTrackID: sourceTrackID,
            outputTrackName: trimmedOutputName,
            outputTrackID: outputTrackID,
            primaryOnly: mappedReadsAnnotationPrimaryOnly,
            includeSequence: mappedReadsAnnotationIncludeSequence,
            includeQualities: mappedReadsAnnotationIncludeQualities,
            replaceExisting: mappedReadsAnnotationReplaceExisting
        )
    }

    private func resetAlignmentFilterState() {
        alignmentFilterTrackOptions = []
        selectedAlignmentFilterSourceTrackID = nil
        alignmentFilterMappedOnly = true
        alignmentFilterPrimaryOnly = true
        alignmentFilterMinimumMAPQ = 0
        alignmentFilterDuplicateMode = .keepAll
        alignmentFilterExactMatchOnly = false
        alignmentFilterMinimumPercentIdentityText = ""
        alignmentFilterOutputTrackName = ""
        isAlignmentFilterWorkflowRunning = false
        lastAutoGeneratedAlignmentFilterOutputTrackName = ""
    }

    private func resetMappedReadsAnnotationState() {
        selectedMappedReadsAnnotationSourceTrackID = nil
        mappedReadsAnnotationOutputTrackName = ""
        mappedReadsAnnotationOutputTrackID = ""
        mappedReadsAnnotationPrimaryOnly = false
        mappedReadsAnnotationIncludeSequence = false
        mappedReadsAnnotationIncludeQualities = false
        mappedReadsAnnotationReplaceExisting = false
        isMappedReadsAnnotationWorkflowRunning = false
        lastAutoGeneratedMappedReadsAnnotationOutputTrackName = ""
        lastAutoGeneratedMappedReadsAnnotationOutputTrackID = ""
    }

    /// Stores a plain-language outcome message for the most recently created derived alignment.
    public func noteDerivedAlignmentCreation(createdTrackName: String, sourceTrackName: String) {
        latestDerivedAlignmentMessage =
            "Created a new filtered alignment from \(sourceTrackName). The source alignment was not changed. Now viewing \(createdTrackName). Use Bundle > Alignment Tracks or View > Alignment to switch between them."
    }

    /// Stores a plain-language outcome message for mapped-read annotation conversion.
    public func noteMappedReadsAnnotationCreation(createdTrackName: String, sourceTrackName: String) {
        latestMappedReadsAnnotationMessage =
            "Created annotation track \(createdTrackName) from mapped reads in \(sourceTrackName)."
    }

    private func refreshAlignmentFilterOutputTrackNameIfNeeded(force: Bool = false) {
        let suggestedName = defaultAlignmentFilterOutputTrackName()
        guard !suggestedName.isEmpty else { return }

        let currentName = alignmentFilterOutputTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        if force || currentName.isEmpty || currentName == lastAutoGeneratedAlignmentFilterOutputTrackName {
            alignmentFilterOutputTrackName = suggestedName
        }
        lastAutoGeneratedAlignmentFilterOutputTrackName = suggestedName
    }

    private func defaultAlignmentFilterOutputTrackName() -> String {
        guard let sourceTrackID = selectedAlignmentFilterSourceTrackID,
              alignmentFilterTrackOptions.contains(where: { $0.id == sourceTrackID }) else {
            return ""
        }

        return currentAlignmentFilterRequestForNaming().derivedAlignmentDefaultName
    }

    private func currentAlignmentFilterRequestForNaming() -> LungfishWorkflow.AlignmentFilterRequest {
        let trimmedIdentityText = alignmentFilterMinimumPercentIdentityText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let identityFilter: LungfishWorkflow.AlignmentFilterIdentityFilter?
        if alignmentFilterExactMatchOnly {
            identityFilter = .exactMatch
        } else if let threshold = Double(trimmedIdentityText),
                  (0...100).contains(threshold) {
            identityFilter = .minimumPercentIdentity(threshold)
        } else {
            identityFilter = nil
        }

        return LungfishWorkflow.AlignmentFilterRequest(
            mappedOnly: alignmentFilterMappedOnly,
            primaryOnly: alignmentFilterPrimaryOnly,
            minimumMAPQ: alignmentFilterMinimumMAPQ > 0 ? alignmentFilterMinimumMAPQ : nil,
            duplicateMode: alignmentFilterDuplicateMode.serviceValue,
            identityFilter: identityFilter,
            region: nil
        )
    }

    private func refreshMappedReadsAnnotationOutputTrackNameIfNeeded(force: Bool = false) {
        let suggestedName = defaultMappedReadsAnnotationOutputTrackName()
        guard !suggestedName.isEmpty else { return }
        let suggestedTrackID = Self.defaultAnnotationTrackID(from: suggestedName)

        let currentName = mappedReadsAnnotationOutputTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        if force || currentName.isEmpty || currentName == lastAutoGeneratedMappedReadsAnnotationOutputTrackName {
            mappedReadsAnnotationOutputTrackName = suggestedName
        }
        lastAutoGeneratedMappedReadsAnnotationOutputTrackName = suggestedName

        let currentTrackID = mappedReadsAnnotationOutputTrackID.trimmingCharacters(in: .whitespacesAndNewlines)
        if force || currentTrackID.isEmpty || currentTrackID == lastAutoGeneratedMappedReadsAnnotationOutputTrackID {
            mappedReadsAnnotationOutputTrackID = suggestedTrackID
        }
        lastAutoGeneratedMappedReadsAnnotationOutputTrackID = suggestedTrackID
    }

    private func defaultMappedReadsAnnotationOutputTrackName() -> String {
        guard let sourceTrackID = selectedMappedReadsAnnotationSourceTrackID,
              let option = alignmentFilterTrackOptions.first(where: { $0.id == sourceTrackID }) else {
            return ""
        }
        return "\(option.name) mapped reads"
    }

    private static func defaultAnnotationTrackID(from name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let lowercased = name.lowercased()
        let normalizedScalars = lowercased.unicodeScalars.map { scalar -> UnicodeScalar in
            allowed.contains(scalar) ? scalar : "_"
        }
        let collapsed = String(String.UnicodeScalarView(normalizedScalars))
            .split(separator: "_")
            .joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return collapsed.isEmpty ? "annotations" : collapsed
    }

    private static func isPortableAnnotationTrackID(_ value: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return !value.isEmpty && value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

// MARK: - Supporting Types

public struct AlignmentFilterTrackOption: Identifiable, Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum AlignmentFilterInspectorDuplicateChoice: String, CaseIterable, Identifiable {
    case keepAll
    case excludeMarked
    case removeDuplicates

    public var id: String { rawValue }

    var serviceValue: LungfishWorkflow.AlignmentFilterDuplicateMode? {
        switch self {
        case .keepAll:
            return nil
        case .excludeMarked:
            return .exclude
        case .removeDuplicates:
            return .remove
        }
    }

    var title: String {
        switch self {
        case .keepAll:
            return "Keep all reads"
        case .excludeMarked:
            return "Hide duplicate-marked reads"
        case .removeDuplicates:
            return "Remove duplicate reads"
        }
    }
}

public struct AlignmentFilterInspectorLaunchRequest: Equatable {
    public let sourceTrackID: String
    public let outputTrackName: String
    public let filterRequest: LungfishWorkflow.AlignmentFilterRequest
}

public enum AlignmentFilterInspectorValidationError: Error, LocalizedError, Equatable {
    case missingSourceTrackSelection
    case missingOutputTrackName
    case conflictingIdentityFilters
    case invalidMinimumPercentIdentityText(String)
    case outOfRangeMinimumPercentIdentity(String)

    public var errorDescription: String? {
        switch self {
        case .missingSourceTrackSelection:
            return "Choose a starting alignment before creating a filtered alignment."
        case .missingOutputTrackName:
            return "Enter a name for the new filtered alignment."
        case .conflictingIdentityFilters:
            return "Exact-match filtering cannot be combined with a minimum percent identity threshold."
        case .invalidMinimumPercentIdentityText(let value):
            return "Enter a numeric minimum percent identity value. Received '\(value)'."
        case .outOfRangeMinimumPercentIdentity(let value):
            return "Minimum percent identity must be between 0 and 100. Received '\(value)'."
        }
    }
}

public struct MappedReadsAnnotationInspectorLaunchRequest: Equatable {
    public let sourceTrackID: String
    public let outputTrackName: String
    public let outputTrackID: String?
    public let primaryOnly: Bool
    public let includeSequence: Bool
    public let includeQualities: Bool
    public let replaceExisting: Bool

    public func workflowRequest(bundleURL: URL) -> LungfishWorkflow.MappedReadsAnnotationRequest {
        LungfishWorkflow.MappedReadsAnnotationRequest(
            bundleURL: bundleURL,
            sourceTrackID: sourceTrackID,
            outputTrackName: outputTrackName,
            outputTrackID: outputTrackID,
            primaryOnly: primaryOnly,
            includeSequence: includeSequence,
            includeQualities: includeQualities,
            replaceExisting: replaceExisting
        )
    }
}

public enum MappedReadsAnnotationInspectorValidationError: Error, LocalizedError, Equatable {
    case missingSourceTrackSelection
    case missingOutputTrackName
    case invalidOutputTrackID(String)

    public var errorDescription: String? {
        switch self {
        case .missingSourceTrackSelection:
            return "Choose a source alignment before converting mapped reads."
        case .missingOutputTrackName:
            return "Enter a name for the annotation track."
        case .invalidOutputTrackID(let id):
            return "Annotation track ID '\(id)' can only contain letters, numbers, underscores, and hyphens."
        }
    }
}

/// Flag statistics entry for display.
public struct FlagStatEntry: Identifiable {
    public var id: String { category }
    public let category: String
    public let qcPass: Int64
    public let qcFail: Int64
}

/// Read group entry for display.
public struct ReadGroupEntry: Identifiable {
    public var id: String { rgId }
    let rgId: String
    public let sample: String?
    public let library: String?
    public let platform: String?

    init(id: String, sample: String?, library: String?, platform: String?) {
        self.rgId = id
        self.sample = sample
        self.library = library
        self.platform = platform
    }
}

/// Program record entry for display (from @PG header).
public struct ProgramRecordEntry: Identifiable {
    public var id: String { pgId }
    let pgId: String
    public let name: String?
    public let version: String?
    public let commandLine: String?

    init(id: String, name: String?, version: String?, commandLine: String?) {
        self.pgId = id
        self.name = name
        self.version = version
        self.commandLine = commandLine
    }
}

/// Provenance entry for display.
public struct ProvenanceEntry: Identifiable {
    public var id: Int { stepOrder }
    public let stepOrder: Int
    public let tool: String
    public let subcommand: String?
    public let version: String?
    public let command: String
    public let timestamp: String?
    public let duration: TimeInterval?
}

public enum ReadStyleViewSubsection: String, CaseIterable, Identifiable {
    case alignment
    case annotations
    case reads

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .alignment:
            return "Alignment"
        case .annotations:
            return "Annotations"
        case .reads:
            return "Reads"
        }
    }
}

public enum AnalysisWorkflowSubsection: String, CaseIterable, Identifiable {
    case filtering
    case annotations
    case consensus
    case primerTrim
    case variantCalling
    case export

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .filtering:
            return "Filtering"
        case .annotations:
            return "Annotations"
        case .consensus:
            return "Consensus"
        case .primerTrim:
            return "Primer Trim"
        case .variantCalling:
            return "Variant Calling"
        case .export:
            return "Export"
        }
    }
}

// MARK: - Bundle Alignment Section

/// Bundle-scoped alignment summary and provenance shown in the Bundle tab.
public struct AlignmentBundleSection: View {
    @Bindable var viewModel: ReadStyleSectionViewModel
    @State private var isStatsExpanded = true
    @State private var isReadGroupsExpanded = false
    @State private var isFlagStatsExpanded = false
    @State private var isChromStatsExpanded = false
    @State private var isProgramRecordsExpanded = false
    @State private var isDerivedMetadataExpanded = false
    @State private var isProvenanceExpanded = false
    @State private var isPrimerTrimDerivationExpanded = false
    @State private var expandedProgramCommandIDs = Set<String>()
    @State private var expandedProvenanceCommandIDs = Set<Int>()

    public init(viewModel: ReadStyleSectionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        if viewModel.hasAlignmentTracks {
            DisclosureGroup("Alignment Summary", isExpanded: $isStatsExpanded) {
                alignmentSummary
                    .padding(.top, 4)
            }
            .font(LungfishInspectorStyle.sectionTitleFont)

            if let provenance = viewModel.primerTrimProvenance {
                Divider()
                DisclosureGroup("Primer-trim Derivation", isExpanded: $isPrimerTrimDerivationExpanded) {
                    primerTrimDerivationSection(provenance: provenance)
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if !viewModel.readGroups.isEmpty {
                Divider()
                DisclosureGroup("Read Groups (\(viewModel.readGroups.count))", isExpanded: $isReadGroupsExpanded) {
                    readGroupsSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if !viewModel.flagStats.isEmpty {
                Divider()
                DisclosureGroup("Flag Statistics", isExpanded: $isFlagStatsExpanded) {
                    flagStatsSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if viewModel.chromosomeStats.count > 1 {
                Divider()
                DisclosureGroup("Per-Chromosome (\(viewModel.chromosomeStats.count))", isExpanded: $isChromStatsExpanded) {
                    chromosomeStatsSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if !viewModel.programRecords.isEmpty {
                Divider()
                DisclosureGroup("Processing Pipeline (\(viewModel.programRecords.count))", isExpanded: $isProgramRecordsExpanded) {
                    programRecordsSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if !derivedMetadataEntries.isEmpty {
                Divider()
                DisclosureGroup("Derived Track Metadata", isExpanded: $isDerivedMetadataExpanded) {
                    derivedMetadataSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }

            if !viewModel.provenanceRecords.isEmpty {
                Divider()
                DisclosureGroup("Import Provenance", isExpanded: $isProvenanceExpanded) {
                    provenanceSection
                        .padding(.top, 4)
                }
                .font(LungfishInspectorStyle.sectionTitleFont)
            }
        }
    }

    @ViewBuilder
    private var alignmentSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.trackNames.isEmpty {
                ForEach(viewModel.trackNames, id: \.self) { name in
                    HStack(alignment: .top, spacing: 6) {
                        Text("Track")
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                        Text(name)
                            .font(LungfishInspectorStyle.controlFont)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            Divider()

            statRow(viewModel.totalMappedLabel, value: viewModel.totalsAreUnmeasured ? "Not recorded" : formatCount(viewModel.totalMappedReads))
            statRow(viewModel.totalUnmappedLabel, value: viewModel.totalsAreUnmeasured ? "Not recorded" : formatCount(viewModel.totalUnmappedReads))
            ForEach(viewModel.alignmentOnlyRows) { statRow($0.label, value: formatCount($0.value)) }
            if let note = viewModel.alignmentCountsNote {
                Text(note).font(LungfishInspectorStyle.controlFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if let pct = viewModel.mappedPercent {
                statRow(viewModel.mappedPercentLabel, value: String(format: "%.1f%%", pct))

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.gray.opacity(0.2))
                            .frame(height: 6)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                        Rectangle()
                            .fill(Color.green)
                            .frame(width: geometry.size.width * CGFloat(pct / 100), height: 6)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                .frame(height: 6)
            }

            statRow("Chromosomes", value: "\(viewModel.chromosomeStats.count)")

            if viewModel.chromosomeStats.count == 1 {
                if let depth = viewModel.chromosomeStats.first?.estimatedCoverage {
                    statRow("Mean Depth", value: String(format: "%.1fx", depth))
                } else if let status = viewModel.meanDepthStatus {
                    statRow("Mean Depth", value: status)
                }
            }
        }
    }

    @ViewBuilder
    private var readGroupsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(viewModel.readGroups) { rg in
                VStack(alignment: .leading, spacing: 2) {
                    Text(rg.rgId)
                        .font(.system(.caption, design: .monospaced).bold())
                    if let sample = rg.sample {
                        inlineField("Sample", value: sample)
                    }
                    if let library = rg.library {
                        inlineField("Library", value: library)
                    }
                    if let platform = rg.platform {
                        inlineField("Platform", value: platform)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var flagStatsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(viewModel.flagStats) { stat in
                HStack {
                    Text(stat.category)
                        .font(LungfishInspectorStyle.controlFont)
                        .lineLimit(1)
                    Spacer()
                    Text(formatCount(stat.qcPass))
                        .font(LungfishInspectorStyle.controlFont.monospaced())
                        .foregroundStyle(.primary)
                    if stat.qcFail > 0 {
                        Text("(\(formatCount(stat.qcFail)) fail)")
                            .font(LungfishInspectorStyle.controlFont.monospaced())
                            .foregroundStyle(Color.lungfishOrangeFallback)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var chromosomeStatsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(viewModel.chromosomeStats) { stat in
                HStack {
                    Text(stat.chromosome)
                        .font(LungfishInspectorStyle.controlFont.monospaced())
                        .lineLimit(1)
                        .frame(width: 80, alignment: .leading)
                    Spacer()
                    Text(formatCount(stat.mappedReads))
                        .font(LungfishInspectorStyle.controlFont.monospaced())
                        .frame(width: 60, alignment: .trailing)
                    Text("alignments")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var programRecordsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Commands are collapsed by default. Click \"Show command\" to view the full invocation.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)

            ForEach(Array(viewModel.programRecords.enumerated()), id: \.element.id) { index, pg in
                let step = index + 1
                let prov = provenanceForStep(step)
                let isExpanded = expandedProgramCommandIDs.contains(pg.id)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("Step \(step)")
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                        Divider()
                            .frame(height: 10)
                        Text(pg.pgId)
                            .font(.system(.caption, design: .monospaced).bold())
                        if let name = pg.name {
                            Text("(\(name))")
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let version = pg.version {
                        inlineField("Version", value: version)
                    }
                    if let timestamp = prov?.timestamp, !timestamp.isEmpty {
                        inlineField("When", value: formattedTimestamp(timestamp))
                    }
                    if let dur = prov?.duration {
                        inlineField("Duration", value: String(format: "%.1fs", dur))
                    }
                    if let cmdLine = pg.commandLine, !cmdLine.isEmpty {
                        Button(isExpanded ? "Hide command" : "Show command") {
                            if isExpanded {
                                expandedProgramCommandIDs.remove(pg.id)
                            } else {
                                expandedProgramCommandIDs.insert(pg.id)
                            }
                        }
                        .buttonStyle(.link)
                        .font(LungfishInspectorStyle.controlFont)

                        if isExpanded {
                            Text(cmdLine)
                                .font(LungfishInspectorStyle.controlFont.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.bottom, 2)
            }
        }
    }

    @ViewBuilder
    private var provenanceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(viewModel.provenanceRecords) { prov in
                let isExpanded = expandedProvenanceCommandIDs.contains(prov.stepOrder)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("Step \(prov.stepOrder)")
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                        Divider()
                            .frame(height: 10)
                        Text(prov.tool)
                            .font(.system(.caption, design: .monospaced).bold())
                        if let sub = prov.subcommand {
                            Text(sub)
                                .font(LungfishInspectorStyle.controlFont.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if let ver = prov.version {
                            Text("v\(ver)")
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if let ts = prov.timestamp {
                        Text(ts)
                            .font(LungfishInspectorStyle.controlFont)
                            .foregroundStyle(.secondary)
                    }
                    if let dur = prov.duration {
                        inlineField("Duration", value: String(format: "%.1fs", dur))
                    }
                    if !prov.command.isEmpty {
                        Button(isExpanded ? "Hide command" : "Show command") {
                            if isExpanded {
                                expandedProvenanceCommandIDs.remove(prov.stepOrder)
                            } else {
                                expandedProvenanceCommandIDs.insert(prov.stepOrder)
                            }
                        }
                        .buttonStyle(.link)
                        .font(LungfishInspectorStyle.controlFont)

                        if isExpanded {
                            Text(prov.command)
                                .font(LungfishInspectorStyle.controlFont.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var derivedMetadataSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(derivedMetadataEntries.enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.key)
                        .font(.system(.caption, design: .monospaced).bold())
                    Text(entry.value)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func statRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(LungfishInspectorStyle.controlFont.monospaced())
        }
    }

    @ViewBuilder
    private func inlineField(_ label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text("\(label):")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Text(value)
                .font(LungfishInspectorStyle.controlFont)
                .textSelection(.enabled)
        }
    }

    private func formatCount(_ count: Int64) -> String {
        LungfishFormatters.formatAbbreviatedCount(count)
    }

    private func provenanceForStep(_ step: Int) -> ProvenanceEntry? {
        if let exact = viewModel.provenanceRecords.first(where: { $0.stepOrder == step }) {
            return exact
        }
        let sorted = viewModel.provenanceRecords.sorted { $0.stepOrder < $1.stepOrder }
        guard step > 0, step <= sorted.count else { return nil }
        return sorted[step - 1]
    }

    private func formattedTimestamp(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .medium
            return formatter.string(from: date)
        }
        return raw
    }

    @ViewBuilder
    private func primerTrimDerivationSection(provenance: BAMPrimerTrimProvenance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            primerTrimCaptionLine(
                "Primer scheme",
                "\(provenance.primerScheme.bundleName)" +
                    (provenance.primerScheme.bundleVersion.map { " (v\($0))" } ?? "")
            )
            primerTrimCaptionLine("Source", provenance.primerScheme.bundleSource)
            primerTrimCaptionLine("Canonical accession", provenance.primerScheme.canonicalAccession)
            primerTrimCaptionLine("Source BAM", provenance.sourceBAMRelativePath)
            primerTrimCaptionLine("iVar version", provenance.ivarVersion)
            primerTrimCaptionLine("iVar trim args", provenance.ivarTrimArgs.joined(separator: " "))
            primerTrimCaptionLine("Timestamp", formattedPrimerTrimDate(provenance.timestamp))
        }
    }

    private func primerTrimCaptionLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .trailing)
            Text(value)
                .font(LungfishInspectorStyle.controlFont)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    private func formattedPrimerTrimDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private var derivedMetadataEntries: [(key: String, value: String)] {
        let hasDerivationInfo = viewModel.fileInfo.contains { $0.key.hasPrefix("derivation_") }
        guard hasDerivationInfo else { return [] }

        return viewModel.fileInfo.filter { entry in
            entry.key == "file_name" || entry.key.hasPrefix("derivation_")
        }
    }
}

// MARK: - Selected Read Section

/// Selected-read detail shown inside the Selected Item tab.
public struct ReadSelectionSection: View {
    @Bindable var viewModel: ReadStyleSectionViewModel
    @State private var isExpanded = true

    public init(viewModel: ReadStyleSectionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        DisclosureGroup("Selected Read", isExpanded: $isExpanded) {
            if let read = viewModel.selectedRead {
                selectedReadDetail(read)
                    .padding(.top, 4)
            } else {
                Text("Select a read in the viewer to inspect it here.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .font(LungfishInspectorStyle.sectionTitleFont)
    }

    @ViewBuilder
    private func selectedReadDetail(_ read: AlignedRead) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(read.name)
                .font(.system(.caption, design: .monospaced).bold())
                .textSelection(.enabled)
                .lineLimit(2)

            Divider()

            statRow("Position", value: "\(read.chromosome):\(read.position + 1)-\(read.alignmentEnd)")
            statRow("Strand", value: read.isReverse ? "Reverse (-)" : "Forward (+)")
            statRow("Length", value: "\(read.referenceLength) bp")
            statRow("MAPQ", value: "\(read.mapq)")

            let cigar = read.cigarString
            statRow("CIGAR", value: String(cigar.prefix(50)) + (cigar.count > 50 ? "..." : ""))

            Divider()

            HStack(spacing: 4) {
                flagBadge("Paired", active: read.isPaired)
                flagBadge("Proper", active: read.isProperPair)
                flagBadge("Rev", active: read.isReverse)
                flagBadge("Dup", active: read.isDuplicate)
            }

            HStack(spacing: 4) {
                flagBadge("1st", active: read.isFirstInPair)
                flagBadge("2nd", active: read.isSecondInPair)
                flagBadge("Sec", active: read.isSecondary)
                flagBadge("Sup", active: read.isSupplementary)
            }

            if read.isPaired {
                Divider()
                if let mateChr = read.mateChromosome, let matePos = read.matePosition {
                    statRow("Mate", value: "\(mateChr):\(matePos + 1)")
                } else {
                    statRow("Mate", value: "Unmapped")
                }
                if read.insertSize != 0 {
                    statRow("Insert Size", value: "\(read.insertSize)")
                }
            }

            if let rg = read.readGroup {
                statRow("Read Group", value: rg)
            }

            if !read.qualities.isEmpty {
                let meanQ = Double(read.qualities.reduce(0, { $0 + Int($1) })) / Double(read.qualities.count)
                let minQ = read.qualities.min() ?? 0
                let maxQ = read.qualities.max() ?? 0
                Divider()
                Text("Base Quality")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                statRow("Mean Phred score", value: String(format: "%.1f", meanQ))
                statRow("Range", value: "Q\(minQ)-Q\(maxQ)")
                let q20Count = read.qualities.filter { $0 >= 20 }.count
                let q20Pct = Double(q20Count) / Double(read.qualities.count) * 100
                statRow(">= Q20", value: String(format: "%.1f%%", q20Pct))
            }

            let insertions = read.insertions
            if !insertions.isEmpty {
                Divider()
                Text("Insertions (\(insertions.count))")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                ForEach(Array(insertions.prefix(5).enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text("pos \(item.position + 1)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(item.bases.prefix(20) + (item.bases.count > 20 ? "..." : ""))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.purple)
                    }
                }
                if insertions.count > 5 {
                    Text("... and \(insertions.count - 5) more")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func flagBadge(_ label: String, active: Bool) -> some View {
        Text(label)
            .font(LungfishInspectorStyle.controlFont)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(active ? Color.accentColor.opacity(0.2) : Color.gray.opacity(0.1))
            .foregroundStyle(active ? .primary : .tertiary)
            .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    @ViewBuilder
    private func statRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(LungfishInspectorStyle.controlFont.monospaced())
        }
    }
}

// MARK: - AlignmentViewSection
/// Alignment-specific visibility controls shown in the View tab.
public struct AlignmentViewSection: View {
    @Bindable var viewModel: ReadStyleSectionViewModel
    private let allAlignmentsSelectionID = ReadStyleSectionViewModel.allAlignmentsSelectionID

    public init(viewModel: ReadStyleSectionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        if viewModel.hasMultipleSequenceAlignmentBundle {
            multipleSequenceAlignmentControls
        } else if viewModel.hasAlignmentTracks {
            VStack(alignment: .leading, spacing: 8) {
                if let capabilities = viewModel.classifierEvidenceCapabilities {
                    Text("Current alignment: \(capabilities.selectedTrack.name)")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                } else {
                Text("Choose whether the viewer shows every alignment track together or just one alignment track at a time.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                }

                if viewModel.classifierEvidenceCapabilities == nil {
                Text("Visible Alignment")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                Picker("Visible Alignment", selection: visibleAlignmentSelection) {
                    Text("All Alignments").tag(allAlignmentsSelectionID)
                    ForEach(viewModel.visibleAlignmentTrackOptions) { option in
                        Text(option.name).tag(option.id)
                    }
                }
                .labelsHidden()
                .disabled(viewModel.visibleAlignmentTrackOptions.isEmpty)

                Text(viewModel.visibleAlignmentSummary)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                Toggle("Show reads", isOn: $viewModel.showReads)
                    .onChange(of: viewModel.showReads) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                NumericSliderField(
                    "Minimum alignment confidence",
                    value: $viewModel.minMapQ,
                    in: 0...60
                )
                    .onChange(of: viewModel.minMapQ) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                CoverageRegionControls(model: viewModel)
                Text("Coverage scale")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                Picker("Coverage scale", selection: $viewModel.coverageScaleMode) {
                    ForEach(CoverageScaleMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: viewModel.coverageScaleMode) { _, _ in
                    viewModel.onSettingsChanged?()
                }
                .help("Compresses the coverage axis so low-coverage regions stay visible next to high-coverage peaks. Display only; depth values are unchanged.")

                Text("Read Inclusion")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)

                Toggle("Include duplicate-marked reads", isOn: $viewModel.showDuplicates)
                    .onChange(of: viewModel.showDuplicates) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                Toggle("Include secondary alignments", isOn: $viewModel.showSecondary)
                    .onChange(of: viewModel.showSecondary) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                Toggle("Include supplementary alignments", isOn: $viewModel.showSupplementary)
                    .onChange(of: viewModel.showSupplementary) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                if viewModel.readGroups.count > 1 {
                    Divider()
                    readGroupControls
                }
            }
        } else {
            inspectorEmptyState(
                title: "No alignment tracks loaded.",
                detail: "Import a BAM or CRAM file via File > Import Center."
            )
        }
    }

    @ViewBuilder
    private var multipleSequenceAlignmentControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Coordinate Numbering")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)

            Picker("Numbering", selection: $viewModel.msaNumberingMode) {
                ForEach(MSAAlignmentNumberingMode.allCases) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .labelsHidden()
            .onChange(of: viewModel.msaNumberingMode) { _, _ in
                viewModel.onSettingsChanged?()
            }

            Text(viewModel.msaNumberingMode.detailText)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Consensus")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)

            NumericSliderField(
                "Low support (of non-gap residues)",
                value: $viewModel.msaConsensusLowSupportThresholdPercent,
                in: 0...100,
                step: 5,
                suffix: "%"
            )
            .onChange(of: viewModel.msaConsensusLowSupportThresholdPercent) { _, _ in
                viewModel.onSettingsChanged?()
            }

            NumericSliderField(
                "High gap",
                value: $viewModel.msaConsensusHighGapThresholdPercent,
                in: 0...100,
                step: 5,
                suffix: "%"
            )
            .onChange(of: viewModel.msaConsensusHighGapThresholdPercent) { _, _ in
                viewModel.onSettingsChanged?()
            }

            Picker("Mask", selection: $viewModel.msaConsensusMaskSymbolMode) {
                ForEach(MSAConsensusMaskSymbolMode.allCases) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .onChange(of: viewModel.msaConsensusMaskSymbolMode) { _, _ in
                viewModel.onSettingsChanged?()
            }

            Divider()

            Text("Reference Differences")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)

            Picker("Reference", selection: Binding(
                get: { viewModel.selectedMSAReferenceRowID },
                set: { viewModel.selectMSAComparisonTarget(rowID: $0) }
            )) {
                Text("Consensus").tag(Optional<String>.none)
                ForEach(viewModel.msaReferenceRowOptions) { row in
                    Text(row.name).tag(Optional(row.id))
                }
            }
            .disabled(viewModel.msaReferenceRowOptions.isEmpty)

            Picker("Display", selection: $viewModel.msaResidueIdentityDisplayMode) {
                ForEach(MSAResidueIdentityDisplayMode.allCases) { mode in
                    Text(mode.displayTitle).tag(mode)
                        .disabled(mode == .dotsToReference && viewModel.selectedMSAReferenceRowID == nil)
                }
            }
            .onChange(of: viewModel.msaResidueIdentityDisplayMode) { _, _ in
                viewModel.onSettingsChanged?()
            }

            Text(viewModel.msaResidueIdentityDisplayMode.detailText)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var readGroupControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Read Groups")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)

            ForEach(viewModel.readGroups) { rg in
                Toggle(isOn: Binding(
                    get: {
                        viewModel.selectedReadGroups.isEmpty || viewModel.selectedReadGroups.contains(rg.rgId)
                    },
                    set: { isOn in
                        if viewModel.selectedReadGroups.isEmpty {
                            var all = Set(viewModel.readGroups.map(\.rgId))
                            if !isOn { all.remove(rg.rgId) }
                            viewModel.selectedReadGroups = all
                        } else if isOn {
                            viewModel.selectedReadGroups.insert(rg.rgId)
                            if viewModel.selectedReadGroups.count == viewModel.readGroups.count {
                                viewModel.selectedReadGroups = []
                            }
                        } else {
                            viewModel.selectedReadGroups.remove(rg.rgId)
                        }
                        viewModel.personChangedReadGroups()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(rg.rgId)
                            .font(LungfishInspectorStyle.controlFont.monospaced())
                        if let sample = rg.sample {
                            Text(sample)
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let note = viewModel.untaggedReadsNote {
                Text(note)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note = viewModel.focusedRowReadGroupsNote {
                Text(note)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var visibleAlignmentSelection: Binding<String> {
        $viewModel.visibleAlignmentPickerSelection
    }
}

// MARK: - ReadStyleSection View

/// Read rendering controls shown in the View tab.
public struct ReadStyleSection: View {
    @Bindable var viewModel: ReadStyleSectionViewModel

    public init(viewModel: ReadStyleSectionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        if viewModel.hasAlignmentTracks {
            VStack(alignment: .leading, spacing: 12) {
                Text("Control how reads are packed, labeled, and colored in the active alignment view.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                NumericSliderField(
                    "Maximum rows",
                    value: $viewModel.maxReadRows,
                    in: 10...2000,
                    step: 10
                )
                .opacity(viewModel.limitReadRows ? 1.0 : 0.5)
                    .disabled(!viewModel.limitReadRows)
                    .onChange(of: viewModel.maxReadRows) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                Toggle("Limit visible rows", isOn: $viewModel.limitReadRows)
                    .onChange(of: viewModel.limitReadRows) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                    .help("Off keeps all mapped reads in the active view and enables stable vertical scrolling.")

                NumericSliderField(
                    "Maximum displayed depth",
                    value: $viewModel.maxDisplayedDepth,
                    in: Double(ReadViewportPolicy.maxDisplayedDepthRange.lowerBound)...Double(ReadViewportPolicy.maxDisplayedDepthRange.upperBound),
                    step: Double(ReadViewportPolicy.maxDisplayedDepthStep),
                    suffix: "x",
                    format: { Int($0).formatted() }
                )
                    .onChange(of: viewModel.maxDisplayedDepth) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                    .help("Regions deeper than this are sampled down to about this depth. All other regions show every read. Depth, coverage and consensus always use every read.")

                Toggle("Use compact row height", isOn: $viewModel.verticallyCompressContig)
                    .onChange(of: viewModel.verticallyCompressContig) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                    .help("Compact mode uses smaller row heights to fit more reads on screen.")

                Divider()

                if viewModel.supportsReferenceReadRendering {
                Toggle("Show matching bases as dots", isOn: $viewModel.showMismatches)
                    .onChange(of: viewModel.showMismatches) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                    .help("When on, matching bases are shown as dots and mismatches as colored letters. When off, all bases are shown as letters. Mismatches remain highlighted.")
                } else if let reason = viewModel.classifierEvidenceCapabilities?.referenceMismatchExplanation {
                    Text("Reference mismatch display is unavailable: \(reason)")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("classifier-reference-mismatch-unavailable")
                }

                Toggle("Show soft-clipped sequence", isOn: $viewModel.showSoftClips)
                    .onChange(of: viewModel.showSoftClips) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                Toggle("Show insertion and deletion markers", isOn: $viewModel.showIndels)
                    .onChange(of: viewModel.showIndels) { _, _ in
                        viewModel.onSettingsChanged?()
                    }

                Divider()

                Toggle("Color reads by strand", isOn: $viewModel.showStrandColors)
                    .onChange(of: viewModel.showStrandColors) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                    .help("When on, forward reads are blue-tinted and reverse reads are pink-tinted. When off, all reads have a neutral gray background.")

                // ReadTrackRenderer implements every ReadSortMode and
                // ReadColorMode, but until now there was no UI control that
                // reached them — every production call site hard-coded
                // .position/.strand. These two pickers are that control.
                HStack {
                    Text("Sort reads by")
                    Spacer()
                    Picker("", selection: $viewModel.readSortMode) {
                        ForEach(ReadSortMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                    .onChange(of: viewModel.readSortMode) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                }
                .accessibilityIdentifier("read-sort-mode-picker")
                .help("Position matches samtools order. Base at Position groups reads by the base they carry at one column, rarest base first. Right-click a column and choose Sort Reads by Base Here to pick it, or choose Base at Position here to sort at the centre of the view.")

                HStack {
                    Text("Color reads by")
                    Spacer()
                    Picker("", selection: $viewModel.readColorMode) {
                        ForEach(ReadColorMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                    .onChange(of: viewModel.readColorMode) { _, _ in
                        viewModel.onSettingsChanged?()
                    }
                }
                .accessibilityIdentifier("read-color-mode-picker")
                .disabled(!viewModel.showStrandColors)
                .help(viewModel.showStrandColors
                    ? "Insert Size, Mapping Quality, Read Group, First/Second in Pair and Base Quality are alternatives to strand coloring."
                    : "Enable \"Color reads by strand\" above to choose a color mode.")

                HStack {
                    Text("Forward strand color")
                    Spacer()
                    ColorPicker("", selection: $viewModel.forwardReadColor, supportsOpacity: false)
                        .labelsHidden()
                        .onChange(of: viewModel.forwardReadColor) { _, _ in
                            viewModel.onSettingsChanged?()
                        }
                }

                HStack {
                    Text("Reverse strand color")
                    Spacer()
                    ColorPicker("", selection: $viewModel.reverseReadColor, supportsOpacity: false)
                        .labelsHidden()
                        .onChange(of: viewModel.reverseReadColor) { _, _ in
                            viewModel.onSettingsChanged?()
                        }
                }
            }
        } else {
            inspectorEmptyState(
                title: "No alignment tracks loaded.",
                detail: "Import a BAM or CRAM file via File > Import Center."
            )
        }
    }

}

// MARK: - AnalysisSection

/// Durable alignment workflows shown in the Analysis tab.
public struct AnalysisSection: View {
    @Bindable var viewModel: ReadStyleSectionViewModel
    @State private var selectedSubsection: AnalysisWorkflowSubsection = .filtering
    @State private var alignmentFilterValidationMessage: String?
    @State private var mappedReadsAnnotationValidationMessage: String?

    public init(viewModel: ReadStyleSectionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        if let capabilities = viewModel.classifierEvidenceCapabilities {
            classifierEvidenceSection(capabilities)
        } else if viewModel.hasAlignmentTracks {
            VStack(alignment: .leading, spacing: 12) {
                Text("Run alignment analysis workflows, create derived outputs, and export bundle-ready results.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                AnalysisSubsectionGrid(selection: $selectedSubsection)

                Group {
                    switch selectedSubsection {
                    case .filtering:
                        filteringSection
                    case .annotations:
                        mappedReadsAnnotationSection
                    case .consensus:
                        consensusSection
                    case .primerTrim:
                        primerTrimSection
                    case .variantCalling:
                        variantCallingSection
                    case .export:
                        exportSection
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("No alignment tracks loaded.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                Text("Import a BAM or CRAM file before creating derived alignments or running BAM-based workflows.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private func classifierEvidenceSection(_ capabilities: ClassifierAlignmentInspectorCapabilities) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Classifier alignment evidence")
                .font(LungfishInspectorStyle.sectionTitleFont)
            Text(capabilities.coveragePolicy)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            switch capabilities.availability(of: .consensus) {
            case .available:
                consensusSection
            case .disabled(let reason), .hidden(let reason):
                Text(reason)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var filteringSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Creates new outputs in this bundle. The original alignment stays unchanged.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("After creating a filtered alignment, find it under Bundle > Alignment Tracks and compare it separately under View > Alignment.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let latestDerivedAlignmentMessage = viewModel.latestDerivedAlignmentMessage,
               !latestDerivedAlignmentMessage.isEmpty {
                Text(latestDerivedAlignmentMessage)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.primary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.08))
                    )
            }

            Button("Mark Duplicates in Bundle Tracks") {
                viewModel.onMarkDuplicatesRequested?()
            }
            .disabled(viewModel.isDuplicateWorkflowRunning || !viewModel.hasAlignmentTracks)

            if viewModel.isDuplicateWorkflowRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Running duplicate workflow...")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Text("Build a new alignment track from an existing BAM without changing the source track.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker(
                "Starting Alignment",
                selection: Binding(
                    get: { viewModel.selectedAlignmentFilterSourceTrackID ?? "" },
                    set: { newValue in
                        alignmentFilterValidationMessage = nil
                        viewModel.selectedAlignmentFilterSourceTrackID = newValue.isEmpty ? nil : newValue
                    }
                )
            ) {
                if viewModel.alignmentFilterTrackOptions.isEmpty {
                    Text("No alignment tracks").tag("")
                } else {
                    ForEach(viewModel.alignmentFilterTrackOptions) { option in
                        Text(option.name).tag(option.id)
                    }
                }
            }
            .disabled(viewModel.alignmentFilterTrackOptions.isEmpty)

            Toggle("Keep mapped reads only", isOn: Binding(
                get: { viewModel.alignmentFilterMappedOnly },
                set: { newValue in
                    alignmentFilterValidationMessage = nil
                    viewModel.alignmentFilterMappedOnly = newValue
                }
            ))

            Toggle("Keep one primary alignment per read", isOn: Binding(
                get: { viewModel.alignmentFilterPrimaryOnly },
                set: { newValue in
                    alignmentFilterValidationMessage = nil
                    viewModel.alignmentFilterPrimaryOnly = newValue
                }
            ))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Minimum alignment confidence")
                    Spacer()
                    Text("MAPQ \(viewModel.alignmentFilterMinimumMAPQ)")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 56, alignment: .trailing)
                    Stepper(
                        "",
                        value: Binding(
                            get: { viewModel.alignmentFilterMinimumMAPQ },
                            set: { newValue in
                                alignmentFilterValidationMessage = nil
                                viewModel.alignmentFilterMinimumMAPQ = newValue
                            }
                        ),
                        in: 0...255
                    )
                    .labelsHidden()
                }
                Text("Uses SAM MAPQ. Set to 0 to keep every alignment confidence level.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
            }

            Picker("Duplicate handling", selection: Binding(
                get: { viewModel.alignmentFilterDuplicateMode },
                set: { newValue in
                    alignmentFilterValidationMessage = nil
                    viewModel.alignmentFilterDuplicateMode = newValue
                }
            )) {
                ForEach(AlignmentFilterInspectorDuplicateChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }

            Toggle("Keep reads with zero mismatches to reference", isOn: Binding(
                get: { viewModel.alignmentFilterExactMatchOnly },
                set: { newValue in
                    alignmentFilterValidationMessage = nil
                    viewModel.alignmentFilterExactMatchOnly = newValue
                }
            ))

            VStack(alignment: .leading, spacing: 4) {
                Text("Minimum identity to reference (%)")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                TextField(
                    viewModel.alignmentFilterExactMatchOnly ? "Disabled while exact-match filtering is on" : "Leave blank to keep all",
                    text: Binding(
                        get: { viewModel.alignmentFilterMinimumPercentIdentityText },
                        set: { newValue in
                            alignmentFilterValidationMessage = nil
                            viewModel.alignmentFilterMinimumPercentIdentityText = newValue
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .disabled(viewModel.alignmentFilterExactMatchOnly)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Name for New Alignment")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                TextField(
                    "Filtered alignment name",
                    text: Binding(
                        get: { viewModel.alignmentFilterOutputTrackName },
                        set: { newValue in
                            alignmentFilterValidationMessage = nil
                            viewModel.alignmentFilterOutputTrackName = newValue
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            Button("Create Filtered Alignment") {
                do {
                    let request = try viewModel.makeAlignmentFilterLaunchRequest()
                    alignmentFilterValidationMessage = nil
                    viewModel.onCreateFilteredAlignmentRequested?(request)
                } catch {
                    alignmentFilterValidationMessage = error.localizedDescription
                }
            }
            .disabled(
                viewModel.isAlignmentFilterWorkflowRunning ||
                !viewModel.hasAlignmentTracks
            )

            if viewModel.isAlignmentFilterWorkflowRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Running BAM filter workflow...")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }

            if let alignmentFilterValidationMessage, !alignmentFilterValidationMessage.isEmpty {
                Text(alignmentFilterValidationMessage)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(Color.lungfishDangerFallback)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var mappedReadsAnnotationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Create an annotation track from mapped BAM reads so read fields can be sorted and filtered in the annotation table.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let latestMappedReadsAnnotationMessage = viewModel.latestMappedReadsAnnotationMessage,
               !latestMappedReadsAnnotationMessage.isEmpty {
                Text(latestMappedReadsAnnotationMessage)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.primary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.08))
                    )
            }

            Picker(
                "Source Alignment",
                selection: Binding(
                    get: { viewModel.selectedMappedReadsAnnotationSourceTrackID ?? "" },
                    set: { newValue in
                        mappedReadsAnnotationValidationMessage = nil
                        viewModel.selectedMappedReadsAnnotationSourceTrackID = newValue.isEmpty ? nil : newValue
                    }
                )
            ) {
                if viewModel.alignmentFilterTrackOptions.isEmpty {
                    Text("No alignment tracks").tag("")
                } else {
                    ForEach(viewModel.alignmentFilterTrackOptions) { option in
                        Text(option.name).tag(option.id)
                    }
                }
            }
            .disabled(viewModel.alignmentFilterTrackOptions.isEmpty)

            Toggle("Use primary alignments only", isOn: Binding(
                get: { viewModel.mappedReadsAnnotationPrimaryOnly },
                set: { newValue in
                    mappedReadsAnnotationValidationMessage = nil
                    viewModel.mappedReadsAnnotationPrimaryOnly = newValue
                }
            ))

            Toggle("Include read sequence", isOn: Binding(
                get: { viewModel.mappedReadsAnnotationIncludeSequence },
                set: { newValue in
                    mappedReadsAnnotationValidationMessage = nil
                    viewModel.mappedReadsAnnotationIncludeSequence = newValue
                }
            ))

            Toggle("Include read qualities", isOn: Binding(
                get: { viewModel.mappedReadsAnnotationIncludeQualities },
                set: { newValue in
                    mappedReadsAnnotationValidationMessage = nil
                    viewModel.mappedReadsAnnotationIncludeQualities = newValue
                }
            ))

            Toggle("Replace existing track", isOn: Binding(
                get: { viewModel.mappedReadsAnnotationReplaceExisting },
                set: { newValue in
                    mappedReadsAnnotationValidationMessage = nil
                    viewModel.mappedReadsAnnotationReplaceExisting = newValue
                }
            ))

            VStack(alignment: .leading, spacing: 4) {
                Text("Name for Annotation Track")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                TextField(
                    "Annotation track name",
                    text: Binding(
                        get: { viewModel.mappedReadsAnnotationOutputTrackName },
                        set: { newValue in
                            mappedReadsAnnotationValidationMessage = nil
                            viewModel.mappedReadsAnnotationOutputTrackName = newValue
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Annotation Track ID")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                TextField(
                    "annotation_track_id",
                    text: Binding(
                        get: { viewModel.mappedReadsAnnotationOutputTrackID },
                        set: { newValue in
                            mappedReadsAnnotationValidationMessage = nil
                            viewModel.mappedReadsAnnotationOutputTrackID = newValue
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            Button("Convert Mapped Reads to Annotations") {
                do {
                    let request = try viewModel.makeMappedReadsAnnotationLaunchRequest()
                    mappedReadsAnnotationValidationMessage = nil
                    viewModel.onConvertMappedReadsToAnnotationsRequested?(request)
                } catch {
                    mappedReadsAnnotationValidationMessage = error.localizedDescription
                }
            }
            .disabled(
                viewModel.isMappedReadsAnnotationWorkflowRunning ||
                !viewModel.hasAlignmentTracks
            )

            if viewModel.isMappedReadsAnnotationWorkflowRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Converting mapped reads...")
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }

            if let mappedReadsAnnotationValidationMessage, !mappedReadsAnnotationValidationMessage.isEmpty {
                Text(mappedReadsAnnotationValidationMessage)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(Color.lungfishDangerFallback)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var consensusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Adjust consensus evidence settings here. Consensus controls are intentionally separate from View so display settings stay lighter.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Show consensus track in viewer", isOn: $viewModel.showConsensusTrack)
                .onChange(of: viewModel.showConsensusTrack) { _, _ in
                    viewModel.onSettingsChanged?()
                }

            // A segmented picker draws its label inline, beside the segments.
            // At the default Inspector width the segments leave the label so
            // little room that AppKit hyphenated "Consensus scope" mid-word,
            // so each label is a caption above its segments instead, the same
            // way "Coverage scale" is laid out.
            Text("Consensus Mode")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Picker("Consensus Mode", selection: $viewModel.consensusMode) {
                Text("Bayesian").tag(AlignmentConsensusMode.bayesian)
                Text("Simple").tag(AlignmentConsensusMode.simple)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: viewModel.consensusMode) { _, _ in
                viewModel.onSettingsChanged?()
            }

            Text("Consensus scope")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
            Picker("Consensus scope", selection: $viewModel.consensusScope) {
                Text("Whole contig").tag(AlignmentConsensusScope.wholeContig)
                Text("Selected region").tag(AlignmentConsensusScope.selectedRegion)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: viewModel.consensusScope) { _, scope in
                viewModel.onConsensusScopeChanged?(scope)
            }

            Toggle("Use IUPAC ambiguity codes", isOn: $viewModel.consensusUseAmbiguity)
                .onChange(of: viewModel.consensusUseAmbiguity) { _, _ in
                    viewModel.onSettingsChanged?()
                }

            Toggle("Hide high-gap sites", isOn: $viewModel.consensusMaskingEnabled)
                .onChange(of: viewModel.consensusMaskingEnabled) { _, _ in
                    viewModel.onSettingsChanged?()
                }
                .help("When enabled, columns where most spanning reads are gaps are masked in packed or base views.")

            NumericSliderField(
                "Consensus minimum depth",
                value: $viewModel.consensusMinDepth,
                in: 1...50
            )
            .onChange(of: viewModel.consensusMinDepth) { _, _ in
                viewModel.onSettingsChanged?()
            }

            if viewModel.consensusMaskingEnabled {
                NumericSliderField(
                    "Gap threshold",
                    value: $viewModel.consensusGapThresholdPercent,
                    in: 50...99,
                    suffix: "%"
                )
                .onChange(of: viewModel.consensusGapThresholdPercent) { _, _ in
                    viewModel.onSettingsChanged?()
                }

                NumericSliderField(
                    "Masking minimum depth",
                    value: $viewModel.consensusMaskingMinDepth,
                    in: 1...50
                )
                .onChange(of: viewModel.consensusMaskingMinDepth) { _, _ in
                    viewModel.onSettingsChanged?()
                }
            }

            NumericSliderField(
                "Consensus minimum MAPQ",
                value: $viewModel.consensusMinMapQ,
                in: 0...60
            )
            .onChange(of: viewModel.consensusMinMapQ) { _, _ in
                viewModel.onSettingsChanged?()
            }

            NumericSliderField(
                "Consensus minimum base quality",
                value: $viewModel.consensusMinBaseQ,
                in: 0...60
            )
            .onChange(of: viewModel.consensusMinBaseQ) { _, _ in
                viewModel.onSettingsChanged?()
            }

            if viewModel.supportsConsensusExtraction {
                Divider()

                Button("Extract Consensus…") {
                    viewModel.onExtractConsensusRequested?()
                }
                .disabled(!viewModel.hasAlignmentTracks || viewModel.consensusExtractionAvailabilityMessage != nil)
                .help("Generates consensus for the explicit scope selected above.")

                if let message = viewModel.consensusExtractionAvailabilityMessage {
                    Text(message)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var primerTrimSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Trim amplicon primers from the alignment before variant calling.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.hasVariantCallableAlignmentTracks {
                Text("Required for iVar variant calling on amplicon-sequenced BAMs; recommended for any amplicon panel.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Primer trim is unavailable until this bundle includes an eligible alignment track.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Primer-trim BAM…") {
                viewModel.onPrimerTrimRequested?()
            }
            .disabled(!viewModel.hasVariantCallableAlignmentTracks)
        }
    }

    @ViewBuilder
    private var variantCallingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Call variants from the currently loaded alignment evidence.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.hasVariantCallableAlignmentTracks {
                Text("Use this when you want site-by-site differences summarized as variant calls rather than read-level evidence.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Variant calling is unavailable until this bundle includes an eligible alignment track.")
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Call Variants…") {
                viewModel.onCallVariantsRequested?()
            }
            .disabled(!viewModel.hasVariantCallableAlignmentTracks)
        }
    }

    @ViewBuilder
    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Create bundle-level outputs that preserve the original source alignment.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Use export when you want a separate deliverable, not just another visible alignment inside the current bundle.")
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Create Deduplicated Bundle") {
                viewModel.onCreateDeduplicatedBundleRequested?()
            }
            .disabled(viewModel.isDuplicateWorkflowRunning || !viewModel.hasAlignmentTracks)
        }
    }
}

private struct AnalysisSubsectionGrid: View {
    @Binding var selection: AnalysisWorkflowSubsection

    var body: some View {
        LungfishInspectorSegmentedButtonGrid(
            options: AnalysisWorkflowSubsection.allCases,
            selection: $selection,
            accessibilityLabel: "Analysis Section",
            label: \.displayTitle
        )
    }
}

@MainActor
@ViewBuilder
private func inspectorEmptyState(title: String, detail: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title)
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(.secondary)
        Text(detail)
            .font(LungfishInspectorStyle.controlFont)
            .foregroundStyle(.tertiary)
    }
}
