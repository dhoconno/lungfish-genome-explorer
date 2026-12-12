import Foundation
import Observation
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishWorkflow

@MainActor
@Observable
final class FASTQOperationDialogState {
    var selectedCategory: FASTQOperationCategoryID {
        didSet {
            if selectedToolID.categoryID != selectedCategory {
                selectedToolID = preferredToolID(for: selectedCategory)
                return
            }

            normalizeSelectionState()
        }
    }

    var selectedToolID: FASTQOperationToolID {
        didSet {
            if !assemblyPickIsChangingTool { assemblySheetGeneration += 1 }
            if selectedToolID == .savont {
                savontRuntimeReadiness = .checking
            }
            if selectedCategory != selectedToolID.categoryID {
                selectedCategory = selectedToolID.categoryID
                return
            }

            normalizeSelectionState()
        }
    }

    /// Counts the changes of tool that did not come from the Assembly sheet's own picker. The pane keys the embedded
    /// sheet on it, so a click in the left list rebuilds the sheet and a pick in the sheet does not (`assemblyToolPicked`).
    private(set) var assemblySheetGeneration = 0
    @ObservationIgnored private var assemblyPickIsChangingTool = false

    var selectedInputURLs: [URL]
    var auxiliaryInputs: [FASTQOperationInputKind: URL]
    var outputMode: FASTQOperationOutputMode {
        didSet {
            normalizeOutputMode()
        }
    }
    var embeddedRunTrigger: Int
    var projectURL: URL?
    var outputDirectoryURL: URL?
    var projectBarcodeDefinitionCandidates: [URL]
    var pendingLaunchRequest: FASTQOperationLaunchRequest?
    var pendingMappingRequest: MappingRunPlan?
    var pendingMSAAlignmentRequest: MSAAlignmentRunRequest?
    var pendingAssemblyRequest: AssemblyRunRequest?
    var pendingClassificationConfigs: [ClassificationConfig]
    var pendingEsVirituConfigs: [EsVirituConfig]
    var pendingTaxTriageConfig: TaxTriageConfig?
    var pendingViralReconRequest: ViralReconRunRequest?
    /// The quantify row's settings, and the request its Run captured for `lungfish-cli rnaseq quant`.
    let rnaSeqQuant = RNASeqQuantDialogModel()
    var pendingRNASeqQuantRequest: RNASeqQuantRunRequest?
    /// Set fresh by each Kraken2, EsViritu or TaxTriage capture, the dialog's run trigger for those panes.
    private(set) var embeddedClassifierCapture: UUID?

    // Honest derivative-tool state surfaced by the modal.
    var qualityTrimThreshold: Int
    var qualityTrimWindowSize: Int
    var qualityTrimMode: FASTQQualityTrimMode
    var qualityTrimExtraArguments: String

    var adapterRemovalMode: FASTQAdapterMode
    var adapterRemovalSequence: String

    var primerTrimmingSource: FASTQPrimerSource
    var primerTrimmingLiteralSequence: String
    var primerTrimmingReferencePath: String
    var primerTrimmingKmerSize: Int
    var primerTrimmingMinKmer: Int
    var primerTrimmingHammingDistance: Int

    var trimFixedBasesFrom5Prime: Int
    var trimFixedBasesFrom3Prime: Int

    var filterByReadLengthMin: Int?
    var filterByReadLengthMax: Int?

    /// The managed database used by "Remove Human Reads", chosen
    /// from `DatabaseRegistry`'s managed ids (not a file the user picks —
    /// `scrub-human` only ever resolves a registry id, so a chosen path was
    /// silently discarded). Defaults to the panhuman Deacon index.
    var removeHumanReadsDatabaseID: String = DeaconPanhumanDatabaseInstaller.databaseID

    var removeContaminantsMode: FASTQContaminantFilterMode
    var removeContaminantsKmerSize: Int
    var removeContaminantsHammingDistance: Int
    /// Shannon entropy threshold for the low-complexity filter (0.3-0.9, step 0.05).
    var removeLowComplexityEntropy: Double
    /// Advanced: sliding window size in bases.
    var removeLowComplexityWindow: Int
    /// Advanced: k-mer length used for entropy estimation.
    var removeLowComplexityKmer: Int
    var riboDetectorRetention: FASTQRiboDetectorRetention

    var removeDuplicatesPreset: FASTQDeduplicatePreset
    var removeDuplicatesSubstitutions: Int
    var removeDuplicatesOptical: Bool
    var removeDuplicatesOpticalDistance: Int

    var mergeOverlappingPairsStrictness: FASTQMergeStrictness
    var mergeOverlappingPairsMinOverlap: Int

    var correctSequencingErrorsKmerSize: Int

    var orientWordLength: Int
    var orientDbMask: String
    var orientExtraArguments: String

    var subsampleByProportionValue: Double?
    var subsampleByCountValue: Int?

    var extractReadsByIDQuery: String
    var extractReadsByIDField: FASTQSearchField
    var extractReadsByIDRegex: Bool

    var extractReadsByMotifPattern: String
    var extractReadsByMotifRegex: Bool

    var selectReadsBySequenceValue: String
    var selectReadsBySequenceSearchEnd: FASTQAdapterSearchEnd
    var selectReadsBySequenceMinOverlap: Int
    var selectReadsBySequenceErrorRate: Double
    var selectReadsBySequenceKeepMatched: Bool
    var selectReadsBySequenceSearchReverseComplement: Bool

    var demultiplexBarcodeSource: FASTQDemultiplexBarcodeSource {
        didSet { normalizeDemultiplexSelectionForCurrentEngine() }
    }
    var demultiplexKitID: String
    var demultiplexCustomCSVPath: String
    var demultiplexLocation: String
    var demultiplexMaxDistanceFrom5Prime: Int
    var demultiplexMaxDistanceFrom3Prime: Int
    var demultiplexErrorRate: Double
    var demultiplexEngine: DemultiplexEngine {
        didSet { normalizeDemultiplexSelectionForCurrentEngine() }
    }
    var demultiplexTrimBarcodes: Bool
    /// The Demux tab's Min Overlap and Allow indels, which Demultiplex… sets from the plan step and the request carries
    /// to `--overlap` and `--no-indels` (ruling BIO-DEMUX item 8, DEMUXPLAN K2). The dialog opened without a plan holds
    /// nil and true, which write neither, so its argv is unchanged.
    var demultiplexMinimumOverlap: Int? = nil
    var demultiplexAllowIndels = true
    var demultiplexChanceCheck = FASTQDemultiplexChanceCheck()

    var mafftAdvancedOptionsExpanded: Bool
    var mafftStrategy: MAFFTAlignmentStrategy
    var mafftOutputOrder: MSAAlignmentOutputOrder
    var mafftSequenceType: MSASequenceType
    var mafftDirectionAdjustment: MAFFTDirectionAdjustment
    var mafftSymbolPolicy: MSASymbolPolicy
    var mafftDeterministicThreads: Bool
    var mafftThreads: Int?
    var mafftExtraOptionsText: String
    var mafftAllowFASTQAssemblyInputs: Bool
    /// Whether the run covers every sequence in the source file or only the
    /// sequences selected in the viewport.
    var mafftSequenceScope: MSASequenceScope
    /// Total records in the source file, when known. Zero means the dialog
    /// could not determine it, so no scope choice is offered.
    var mafftAllSequenceCount: Int
    /// Names of the sequences selected in the viewport, if any.
    var mafftSelectedSequenceNames: [String]

    var pbaaOutputName: String
    var pbaaThreads: Int
    var pbaaSeed: Int
    var pbaaExtraArguments: String
    var savontSingleInputOutputName: String?
    var savontThreads: Int
    var savontQualityValueCutoff: Int
    var savontMinimumClusterSize: Int
    var savontMinimumReadLength: Int?
    var savontMaximumReadLength: Int?
    var savontSingleStrand: Bool
    var ontGenotypingOutputName: String
    var ontGenotypingAnalysisName: String
    var ontGenotypingThreads: Int
    var ontGenotypingMinSupport: Int
    var ontGenotypingHaplotypeDropoutSamplePercent: Double
    var ontGenotypingHaplotypeDropoutLocusPercent: Double
    var ontGenotypingHaplotypeDropoutLocusOverridePercents: [String: Double]
    var ontGenotypingExtraArguments: String

    private let availableToolIDsOverride: [FASTQOperationToolID]?
    private let workflowLibrary: any WorkflowLibraryEnabling
    private let savontRuntimeStatusProvider: any PluginPackStatusProviding
    private var embeddedToolReady: Bool
    private(set) var embeddedToolReadinessDetail: String?
    private var savontRuntimeReadiness: SavontRuntimeReadiness
    private var savontRuntimeCheckGeneration: UInt = 0
    private var barcodeDefinitionScanGeneration: UInt = 0

    init(
        initialCategory: FASTQOperationCategoryID,
        selectedInputURLs: [URL],
        projectURL: URL? = nil,
        availableToolIDs: [FASTQOperationToolID]? = nil,
        workflowLibrary: any WorkflowLibraryEnabling = WorkflowLibraryEnablementStore.shared,
        savontRuntimeStatusProvider: any PluginPackStatusProviding = PluginPackStatusService.shared
    ) {
        let availableToolIDsOverride = availableToolIDs.map(Self.uniquedToolIDs(_:))
        let defaultToolID =
            availableToolIDsOverride?.first(where: { $0.categoryID == initialCategory })
            ?? availableToolIDsOverride?.first
            ?? initialCategory.defaultToolID
        self.availableToolIDsOverride = availableToolIDsOverride
        self.workflowLibrary = workflowLibrary
        self.savontRuntimeStatusProvider = savontRuntimeStatusProvider
        self.selectedCategory = defaultToolID.categoryID
        self.selectedToolID = defaultToolID
        self.selectedInputURLs = selectedInputURLs
        self.auxiliaryInputs = [:]
        self.outputMode = defaultToolID.defaultOutputMode
        self.embeddedRunTrigger = 0
        self.projectURL = projectURL
        self.outputDirectoryURL = Self.defaultOutputDirectory(
            projectURL: projectURL,
            selectedInputURLs: selectedInputURLs
        )
        // The recursive project directory scan behind `projectBarcodeDefinitionCandidates(in:)`
        // used to run synchronously here, on the main actor, every time the dialog was
        // constructed (F8). It now starts empty and is populated asynchronously by
        // `refreshProjectBarcodeDefinitionCandidates()`, called once the dialog view appears
        // (see `FASTQOperationDialog`'s `.task`), so dialog construction never blocks on
        // filesystem enumeration.
        self.projectBarcodeDefinitionCandidates = []
        self.pendingLaunchRequest = nil
        self.pendingMappingRequest = nil
        self.pendingMSAAlignmentRequest = nil
        self.pendingAssemblyRequest = nil
        self.pendingClassificationConfigs = []
        self.pendingEsVirituConfigs = []
        self.pendingTaxTriageConfig = nil
        self.pendingViralReconRequest = nil
        self.qualityTrimThreshold = 20
        self.qualityTrimWindowSize = 4
        self.qualityTrimMode = .cutRight
        self.qualityTrimExtraArguments = ""
        self.adapterRemovalMode = .autoDetect
        self.adapterRemovalSequence = ""
        self.primerTrimmingSource = .literal
        self.primerTrimmingLiteralSequence = ""
        self.primerTrimmingReferencePath = ""
        self.primerTrimmingKmerSize = 15
        self.primerTrimmingMinKmer = 11
        self.primerTrimmingHammingDistance = 1
        self.trimFixedBasesFrom5Prime = 0
        self.trimFixedBasesFrom3Prime = 0
        self.filterByReadLengthMin = nil
        self.filterByReadLengthMax = nil
        self.removeContaminantsMode = .phix
        self.removeContaminantsKmerSize = 31
        self.removeContaminantsHammingDistance = 1
        self.removeLowComplexityEntropy = FASTQEntropyFilterDefaults.entropy
        self.removeLowComplexityWindow = FASTQEntropyFilterDefaults.window
        self.removeLowComplexityKmer = FASTQEntropyFilterDefaults.kmer
        self.riboDetectorRetention = .nonRRNA
        self.removeDuplicatesPreset = .exactPCR
        self.removeDuplicatesSubstitutions = 0
        self.removeDuplicatesOptical = false
        self.removeDuplicatesOpticalDistance = 40
        self.mergeOverlappingPairsStrictness = .normal
        self.mergeOverlappingPairsMinOverlap = 12
        self.correctSequencingErrorsKmerSize = 50
        self.orientWordLength = 12
        self.orientDbMask = "dust"
        self.orientExtraArguments = ""
        self.subsampleByProportionValue = nil
        self.subsampleByCountValue = nil
        self.extractReadsByIDQuery = ""
        self.extractReadsByIDField = .id
        self.extractReadsByIDRegex = false
        self.extractReadsByMotifPattern = ""
        self.extractReadsByMotifRegex = false
        self.selectReadsBySequenceValue = ""
        self.selectReadsBySequenceSearchEnd = .fivePrime
        self.selectReadsBySequenceMinOverlap = 16
        self.selectReadsBySequenceErrorRate = 0.15
        self.selectReadsBySequenceKeepMatched = true
        self.selectReadsBySequenceSearchReverseComplement = false
        self.demultiplexBarcodeSource = .builtinKit
        self.demultiplexKitID = Self.defaultDemultiplexKitID(
            detectedReadTypes: selectedInputURLs.compactMap(AssemblyReadType.detect(fromInputURL:))
        )
        self.demultiplexCustomCSVPath = ""
        self.demultiplexLocation = "bothends"
        self.demultiplexMaxDistanceFrom5Prime = 0
        self.demultiplexMaxDistanceFrom3Prime = 0
        self.demultiplexErrorRate = 0.15
        self.demultiplexEngine = .cutadapt
        self.demultiplexTrimBarcodes = true
        self.mafftAdvancedOptionsExpanded = false
        self.mafftStrategy = .auto
        self.mafftOutputOrder = .input
        self.mafftSequenceType = .auto
        self.mafftDirectionAdjustment = .off
        self.mafftSymbolPolicy = .strict
        self.mafftDeterministicThreads = true
        self.mafftThreads = nil
        self.mafftExtraOptionsText = ""
        self.mafftAllowFASTQAssemblyInputs = false
        self.mafftSequenceScope = .all
        self.mafftAllSequenceCount = 0
        self.mafftSelectedSequenceNames = []
        self.pbaaOutputName = selectedInputURLs.first?.deletingPathExtension().lastPathComponent.appending("-pbaa")
            ?? "pbaa-clusters"
        self.pbaaThreads = max(1, ProcessInfo.processInfo.activeProcessorCount)
        self.pbaaSeed = 1984
        self.pbaaExtraArguments = ""
        self.savontSingleInputOutputName = selectedInputURLs.count == 1
            ? selectedInputURLs.first.map(FASTQSavontClusteringRequest.defaultOutputBaseName(for:))
            : nil
        self.savontThreads = max(1, ProcessInfo.processInfo.activeProcessorCount)
        self.savontQualityValueCutoff = 90
        self.savontMinimumClusterSize = 3
        self.savontMinimumReadLength = nil
        self.savontMaximumReadLength = nil
        self.savontSingleStrand = false
        self.ontGenotypingOutputName = Self.defaultONTGenotypingOutputName(for: selectedInputURLs)
        self.ontGenotypingAnalysisName = Self.defaultONTGenotypingAnalysisName(for: selectedInputURLs)
        self.ontGenotypingThreads = max(1, ProcessInfo.processInfo.activeProcessorCount)
        self.ontGenotypingMinSupport = ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(
            for: Self.ontGenotypingInputsArePreparedSamples(selectedInputURLs) ? .ontSampleBundles : .ontBarcodeDemux
        )
        self.ontGenotypingHaplotypeDropoutSamplePercent = 0.0
        self.ontGenotypingHaplotypeDropoutLocusPercent = 1.0
        self.ontGenotypingHaplotypeDropoutLocusOverridePercents = [:]
        self.ontGenotypingExtraArguments = ""
        self.embeddedToolReady = defaultToolID.defaultEmbeddedReadiness
        self.savontRuntimeReadiness = .checking

        if self.selectedCategory == .assembly {
            self.selectedToolID = Self.defaultAssemblyTool(for: self.detectedAssemblyReadType)
        }

        normalizeSelectionState()
    }

    func selectCategory(_ category: FASTQOperationCategoryID) {
        selectedCategory = category
        selectedToolID = preferredToolID(for: category)
        normalizeSelectionState()
    }

    func selectTool(_ toolID: FASTQOperationToolID) {
        guard selectedToolID != toolID else { return }
        selectedCategory = toolID.categoryID
        selectedToolID = toolID
        normalizeSelectionState()
    }

    /// The Assembly sheet's own picker chose `tool`. The list follows it, and the sheet keeps what was typed in it.
    func assemblyToolPicked(_ tool: AssemblyTool) {
        guard let toolID = FASTQOperationToolID(rawValue: tool.rawValue), toolID != selectedToolID else { return }
        assemblyPickIsChangingTool = true
        selectTool(toolID)
        assemblyPickIsChangingTool = false
    }

    func setAuxiliaryInput(_ url: URL, for kind: FASTQOperationInputKind) {
        auxiliaryInputs[kind] = url.standardizedFileURL
    }

    func removeAuxiliaryInput(for kind: FASTQOperationInputKind) {
        auxiliaryInputs.removeValue(forKey: kind)
    }

    func auxiliaryInputURL(for kind: FASTQOperationInputKind) -> URL? {
        auxiliaryInputs[kind]
    }

    func isAuxiliaryInputValid(for kind: FASTQOperationInputKind) -> Bool {
        guard let url = auxiliaryInputs[kind] else { return false }
        return kind.accepts(url: url)
    }

    func updateEmbeddedReadiness(_ ready: Bool) {
        updateEmbeddedReadiness(ready, for: selectedToolID)
    }

    func updateEmbeddedReadiness(_ ready: Bool, for toolID: FASTQOperationToolID) {
        guard selectedToolID == toolID else { return }
        embeddedToolReady = ready
    }

    /// Publishes the selected embedded wizard's footer line, shown in place of the generic readiness text.
    func updateEmbeddedReadinessDetail(_ detail: String?, for toolID: FASTQOperationToolID) {
        if selectedToolID == toolID { embeddedToolReadinessDetail = detail }
    }

    /// The footer is orange while Run is off, and while an embedded wizard's line shows with Run on (UX-SHELL-WIZARDS item 2).
    var readinessNeedsAttention: Bool {
        !isRunEnabled || (embeddedToolReadinessDetail != nil && readinessText == embeddedToolReadinessDetail)
    }

    func refreshSavontRuntimeReadiness() async {
        guard selectedToolID == .savont else { return }

        savontRuntimeCheckGeneration &+= 1
        let generation = savontRuntimeCheckGeneration
        savontRuntimeReadiness = .checking
        let readiness = await SavontRuntimePreflight.readiness(using: savontRuntimeStatusProvider)

        guard selectedToolID == .savont,
              generation == savontRuntimeCheckGeneration,
              !Task.isCancelled else { return }
        savontRuntimeReadiness = readiness
    }

    /// Performs the recursive project directory scan for barcode-definition candidates
    /// off the main actor and applies the result if this is still the most recent request.
    ///
    /// `projectBarcodeDefinitionCandidates(in:)` uses `FileManager.enumerator` to walk the
    /// entire project directory tree, so it must never run inline on `@MainActor` during
    /// dialog construction (F8). The scan takes a `Sendable` snapshot of `projectURL` and
    /// runs inside `Task.detached`, which unconditionally hops to the cooperative thread
    /// pool regardless of the caller's actor -- mirroring
    /// `ReferenceBundleAnnotationImportService.attachAnnotationTrack`'s structural hop, since
    /// `projectBarcodeDefinitionCandidates(in:)` itself has no internal `await` and would
    /// otherwise simply inherit this (`@MainActor`) caller's thread. A monotonically
    /// increasing generation counter discards stale results the same way
    /// `refreshSavontRuntimeReadiness` already does above, so a dialog reconfigured (or
    /// dismissed and reopened) while a scan is in flight never has an older scan clobber a
    /// newer one.
    func refreshProjectBarcodeDefinitionCandidates() async {
        barcodeDefinitionScanGeneration &+= 1
        let generation = barcodeDefinitionScanGeneration
        let scanProjectURL = projectURL

        let candidates = await Task.detached(priority: .userInitiated) {
            #if DEBUG
            FASTQOperationDialogState.barcodeDefinitionScanThreadingProbe?()
            #endif
            return Self.projectBarcodeDefinitionCandidates(in: scanProjectURL)
        }.value

        guard generation == barcodeDefinitionScanGeneration, !Task.isCancelled else { return }
        projectBarcodeDefinitionCandidates = candidates
    }

    #if DEBUG
    /// Test-only threading probe. Fires once inside the `Task.detached` body of
    /// `refreshProjectBarcodeDefinitionCandidates()`, after the executor hop, so tests can
    /// assert `!Thread.isMainThread` from the real call path. Not compiled into release
    /// builds.
    nonisolated(unsafe) static var barcodeDefinitionScanThreadingProbe: (@Sendable () -> Void)?
    #endif

    func prepareForRun() {
        if selectedToolID.usesEmbeddedConfiguration {
            pendingLaunchRequest = nil
            embeddedClassifierCapture = nil
            pendingViralReconRequest = nil
            embeddedRunTrigger += 1
            return
        }

        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        pendingRNASeqQuantRequest = nil
        if selectedToolID == .rnaSeqQuant {
            pendingRNASeqQuantRequest = rnaSeqQuant.makeRequest(inputs: selectedInputURLs, projectURL: projectURL)
            pendingLaunchRequest = nil
            return
        }
        if selectedToolID == .mafft {
            guard selectedToolConfigurationIsReady else {
                pendingLaunchRequest = nil
                return
            }
            pendingMSAAlignmentRequest = makeMSAAlignmentRequest()
            pendingLaunchRequest = nil
            return
        }
        pendingLaunchRequest = launchRequestForSelectedTool()
    }

    private func launchRequestForSelectedTool() -> FASTQOperationLaunchRequest? {
        switch selectedToolID {
        case .refreshQCSummary:
            return .refreshQCSummary(inputURLs: selectedInputURLs)

        case .demultiplexBarcodes:
            let customCSVPath = selectedBarcodeDefinitionPath
            let kitID = demultiplexBarcodeSource == .customDefinition
                ? customCSVPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                : trimmedNonEmpty(demultiplexKitID)
            guard let kitID else { return nil }
            return .derivative(
                request: .demultiplex(
                    kitID: kitID,
                    customCSVPath: demultiplexBarcodeSource == .customDefinition ? customCSVPath : nil,
                    location: demultiplexLocation,
                    symmetryMode: nil,
                    maxDistanceFrom5Prime: demultiplexMaxDistanceFrom5Prime,
                    maxDistanceFrom3Prime: demultiplexMaxDistanceFrom3Prime,
                    errorRate: demultiplexErrorRate,
                    engine: demultiplexEngine,
                    trimBarcodes: demultiplexEngine == .exactBareBarcode ? false : demultiplexTrimBarcodes,
                    minimumOverlap: demultiplexMinimumOverlap,
                    allowIndels: demultiplexAllowIndels ? nil : false,
                    sampleAssignments: nil,
                    kitOverride: nil, keepUncheckedSamples: demultiplexKeepUncheckedSamplesForRun
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .ontFluidigmSampleSplit:
            guard selectedInputURLs.count == 1,
                  let inputFASTQURL = selectedInputURLs.first,
                  let barcodeDefinitionsURL = auxiliaryInputURL(for: .barcodeDefinition) else {
                return nil
            }
            return .ontFluidigmSampleSplit(
                inputFASTQURL: inputFASTQURL,
                barcodeDefinitionsURL: barcodeDefinitionsURL,
                threads: max(1, ProcessInfo.processInfo.activeProcessorCount)
            )

        case .fastpTrim:
            let sequence = trimmedNonEmpty(adapterRemovalSequence)
            if adapterRemovalMode == .specified, sequence == nil {
                return nil
            }
            guard qualityTrimThreshold > 0, qualityTrimWindowSize > 0 else { return nil }
            return .derivative(
                request: .fastpTrim(
                    threshold: qualityTrimThreshold,
                    windowSize: qualityTrimWindowSize,
                    mode: qualityTrimMode,
                    adapterMode: adapterRemovalMode,
                    adapterSequence: adapterRemovalMode == .specified ? sequence : nil
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .qualityTrim:
            guard qualityTrimThreshold > 0, qualityTrimWindowSize > 0 else { return nil }
            guard let extraArguments = try? AdvancedCommandLineOptions.parse(qualityTrimExtraArguments) else { return nil }
            return .derivative(
                request: .qualityTrim(
                    threshold: qualityTrimThreshold,
                    windowSize: qualityTrimWindowSize,
                    mode: qualityTrimMode,
                    extraArguments: extraArguments
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .adapterRemoval:
            let sequence = trimmedNonEmpty(adapterRemovalSequence)
            if adapterRemovalMode == .specified, sequence == nil {
                return nil
            }
            return .derivative(
                request: .adapterTrim(
                    mode: adapterRemovalMode,
                    sequence: adapterRemovalMode == .specified ? sequence : nil,
                    sequenceR2: nil,
                    fastaFilename: nil
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .primerTrimming:
            let literalSequence = trimmedNonEmpty(primerTrimmingLiteralSequence)
            let referencePath = selectedPrimerReferencePath
            switch primerTrimmingSource {
            case .literal where literalSequence == nil:
                return nil
            case .reference where referencePath == nil:
                return nil
            default:
                break
            }
            let configuration: FASTQPrimerTrimConfiguration
            switch primerTrimmingSource {
            case .literal:
                configuration = FASTQPrimerTrimConfiguration(
                    source: .literal,
                    forwardSequence: literalSequence,
                    tool: .bbduk,
                    kmerSize: primerTrimmingKmerSize,
                    minKmer: primerTrimmingMinKmer,
                    hammingDistance: primerTrimmingHammingDistance
                )
            case .reference:
                configuration = FASTQPrimerTrimConfiguration(
                    source: .reference,
                    mode: .linked,
                    referenceFasta: referencePath,
                    tool: .cutadapt
                )
            }
            return .derivative(
                request: .primerRemoval(configuration: configuration),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .trimFixedBases:
            guard trimFixedBasesFrom5Prime > 0 || trimFixedBasesFrom3Prime > 0 else { return nil }
            return .derivative(
                request: .fixedTrim(
                    from5Prime: trimFixedBasesFrom5Prime,
                    from3Prime: trimFixedBasesFrom3Prime
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .filterByReadLength:
            guard filterByReadLengthMin != nil || filterByReadLengthMax != nil else { return nil }
            if let min = filterByReadLengthMin, let max = filterByReadLengthMax, min > max {
                return nil
            }
            return .derivative(
                request: .lengthFilter(min: filterByReadLengthMin, max: filterByReadLengthMax),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .removeHumanReads:
            // `removeHumanReadsDatabaseID` is the actual chosen
            // database (a registry id), not a derived file-stem guess that
            // discarded whatever the user had picked.
            return .derivative(
                request: .humanReadScrub(
                    databaseID: removeHumanReadsDatabaseID,
                    removeReads: true
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .removeContaminants:
            return .derivative(
                request: .contaminantFilter(
                    mode: removeContaminantsMode,
                    referenceFasta: removeContaminantsMode == .custom ? auxiliaryInputURL(for: .contaminantReference)?.path : nil,
                    kmerSize: removeContaminantsKmerSize,
                    hammingDistance: removeContaminantsHammingDistance
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .removeLowComplexityReads:
            return .derivative(
                request: .lowComplexityFilter(
                    entropy: removeLowComplexityEntropy,
                    window: removeLowComplexityWindow,
                    kmer: removeLowComplexityKmer
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .removeRibosomalRNA:
            return .derivative(
                request: .ribosomalRNAFilter(retention: riboDetectorRetention, ensure: .rrna),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .removeDuplicates:
            let deduplicateParameters = resolvedDeduplicateParameters()
            return .derivative(
                request: .deduplicate(
                    preset: removeDuplicatesPreset,
                    substitutions: deduplicateParameters.substitutions,
                    optical: deduplicateParameters.optical,
                    opticalDistance: deduplicateParameters.opticalDistance
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .mergeOverlappingPairs:
            return .derivative(
                request: .pairedEndMerge(
                    strictness: mergeOverlappingPairsStrictness,
                    minOverlap: mergeOverlappingPairsMinOverlap
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .repairPairedEndFiles:
            return .derivative(
                request: .pairedEndRepair,
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .reverseComplement:
            return .derivative(
                request: .reverseComplement,
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .translate:
            return .derivative(
                request: .translate(frameOffset: 0),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .orientReads:
            guard let referenceURL = auxiliaryInputURL(for: .referenceSequence) else { return nil }
            guard let extraArguments = try? AdvancedCommandLineOptions.parse(orientExtraArguments) else { return nil }
            return .derivative(
                request: .orient(
                    referenceURL: referenceURL,
                    wordLength: orientWordLength,
                    dbMask: orientDbMask,
                    saveUnoriented: false,
                    extraArguments: extraArguments
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .pbaa:
            guard selectedInputURLs.count == 1,
                  let inputURL = selectedInputURLs.first,
                  let guideURL = auxiliaryInputURL(for: .referenceSequence),
                  let outputDirectoryURL else { return nil }
            guard let request = try? PBAAClusteringRunRequest(
                inputFASTQURL: inputURL,
                guideSourceURL: guideURL,
                outputDirectory: outputDirectoryURL,
                outputName: pbaaOutputName,
                threads: pbaaThreads,
                seed: pbaaSeed,
                extraArgumentsText: pbaaExtraArguments
            ) else { return nil }
            return .pbaa(request: request)

        case .savont:
            guard savontRuntimeReadiness.allowsRun,
                  !selectedInputURLs.isEmpty,
                  let outputDirectoryURL else { return nil }
            let singleInputOutputName: String?
            if selectedInputURLs.count == 1 {
                guard let safeName = FASTQSavontClusteringRequest.safeSingleInputOutputName(
                    savontSingleInputOutputName,
                    outputDirectoryURL: outputDirectoryURL
                ) else { return nil }
                singleInputOutputName = safeName
            } else {
                singleInputOutputName = nil
            }
            return .savont(request: FASTQSavontClusteringRequest(
                inputURLs: selectedInputURLs,
                outputDirectoryURL: outputDirectoryURL,
                singleInputOutputName: singleInputOutputName,
                threads: savontThreads,
                qualityValueCutoff: savontQualityValueCutoff,
                minimumClusterSize: savontMinimumClusterSize,
                minimumReadLength: savontMinimumReadLength,
                maximumReadLength: savontMaximumReadLength,
                singleStrand: savontSingleStrand
            ))

        case .correctSequencingErrors:
            return .derivative(
                request: .errorCorrection(kmerSize: correctSequencingErrorsKmerSize),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .subsampleByProportion:
            guard let subsampleByProportionValue, subsampleByProportionValue > 0, subsampleByProportionValue <= 1 else {
                return nil
            }
            return .derivative(
                request: .subsampleProportion(subsampleByProportionValue),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .subsampleByCount:
            guard let subsampleByCountValue, subsampleByCountValue > 0 else {
                return nil
            }
            return .derivative(
                request: .subsampleCount(subsampleByCountValue),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .extractReadsByID:
            let query = trimmedNonEmpty(extractReadsByIDQuery)
            guard let query else { return nil }
            return .derivative(
                request: .searchText(query: query, field: extractReadsByIDField, regex: extractReadsByIDRegex),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .extractReadsByMotif:
            let pattern = trimmedNonEmpty(extractReadsByMotifPattern)
            guard let pattern else { return nil }
            return .derivative(
                request: .searchMotif(pattern: pattern, regex: extractReadsByMotifRegex),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .selectReadsBySequence:
            let sequence = trimmedNonEmpty(selectReadsBySequenceValue)
            guard let sequence else { return nil }
            let fastaPath = isPathLikeSequenceFilterValue(sequence) ? sequence : nil
            return .derivative(
                request: .sequencePresenceFilter(
                    sequence: fastaPath == nil ? sequence : nil,
                    fastaPath: fastaPath,
                    searchEnd: selectReadsBySequenceSearchEnd,
                    minOverlap: selectReadsBySequenceMinOverlap,
                    errorRate: selectReadsBySequenceErrorRate,
                    keepMatched: selectReadsBySequenceKeepMatched,
                    searchReverseComplement: selectReadsBySequenceSearchReverseComplement
                ),
                inputURLs: selectedInputURLs,
                outputMode: outputMode
            )

        case .ontGenotyping:
            guard let referenceURL = auxiliaryInputURL(for: .referenceSequence),
                  let outputDirectoryURL,
                  let request = try? ONTBarcodeDemuxGenotypingRunRequest(
                    inputFASTQURLs: selectedInputURLs,
                    referenceSourceURL: referenceURL,
                    barcodeDefinitionsURL: ontGenotypingUsesPreparedSampleInputs
                        ? nil
                        : auxiliaryInputURL(for: .barcodeDefinition),
                    outputDirectory: outputDirectoryURL,
                    outputName: ontGenotypingOutputName,
                    analysisName: ontGenotypingAnalysisName,
                    projectURL: projectURL,
                    threads: ontGenotypingThreads,
                    minSupport: ontGenotypingMinSupport,
                    haplotypeDropoutSampleFraction: nil,
                    haplotypeDropoutLocusFraction: nil,
                    haplotypeDropoutLocusFractionOverrides: [:],
                    extraArguments: AdvancedCommandLineOptions.parse(ontGenotypingExtraArguments),
                    mode: ontGenotypingUsesPreparedSampleInputs ? .ontSampleBundles : .ontBarcodeDemux,
                    readType: .ont
                  ) else {
                return nil
            }
            return .ontGenotyping(request: request)

        case .mafft, .minimap2, .bwaMem2, .bowtie2, .bbmap, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage,
             .rnaSeqQuant:
            return nil
        }
    }

    /// Default output bundle name for a MAFFT run, reflecting all N inputs
    /// rather than just the first (MB-3). A single input keeps the plain
    /// stem name; N>1 inputs read "<first>+<n-1> more aligned" so the
    /// project files/history view doesn't misrepresent the run's scope.
    static func mafftDefaultSourceName(for inputURLs: [URL]) -> String {
        guard let first = inputURLs.first else { return "MAFFT Alignment" }
        let firstStem = first.deletingPathExtension().lastPathComponent
        let remaining = inputURLs.count - 1
        guard remaining > 0 else { return firstStem }
        return "\(firstStem)+\(remaining) more aligned"
    }

    private func makeMSAAlignmentRequest() -> MSAAlignmentRunRequest? {
        guard let projectURL else { return nil }
        guard let extraArguments = try? AdvancedCommandLineOptions.parse(mafftExtraOptionsText) else {
            return nil
        }
        let sourceName = Self.mafftDefaultSourceName(for: selectedInputURLs)
        let outputURL = MSAAlignmentRunRequest.uniqueDefaultOutputBundleURL(projectURL: projectURL, name: sourceName)
        let name = outputURL.deletingPathExtension().lastPathComponent
        return MSAAlignmentRunRequest(
            tool: .mafft,
            inputSequenceURLs: selectedInputURLs,
            projectURL: projectURL,
            outputBundleURL: outputURL,
            name: name,
            threads: mafftThreads,
            strategy: mafftStrategy,
            outputOrder: mafftOutputOrder,
            sequenceType: mafftSequenceType,
            directionAdjustment: mafftDirectionAdjustment,
            symbolPolicy: mafftSymbolPolicy,
            deterministicThreads: mafftDeterministicThreads,
            extraArguments: extraArguments,
            allowFASTQAssemblyInputs: mafftAllowFASTQAssemblyInputs,
            includedSequenceNames: (mafftSequenceScope == .selected && !mafftSelectedSequenceNames.isEmpty)
                ? mafftSelectedSequenceNames
                : nil
        )
    }

    func captureMappingRequest(_ plan: MappingRunPlan) {
        guard let firstRequest = plan.requests.first else { return }
        setAuxiliaryInput(firstRequest.referenceFASTAURL, for: .referenceSequence)
        pendingMappingRequest = plan
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        pendingLaunchRequest = .map(
            inputURLs: plan.requests.flatMap(\.inputFASTQURLs), referenceURL: firstRequest.referenceFASTAURL, outputMode: outputMode)
        embeddedToolReady = true
    }

    /// Captures the assembly request built by `AssemblyWizardSheet`, along
    /// with the multi-bundle run mode the user selected. `runMode` maps onto
    /// the existing `.perInput`/`.groupedResult` output-mode vocabulary that
    /// already drives every other operation's split-vs-pool behavior:
    /// `.perBundle` -> `.perInput` (FASTQOperationPlanner splits the pooled
    /// request back into one per-bundle request), `.combined` ->
    /// `.groupedResult` (single pooled request, no split). This is an
    /// explicit user choice, not an inference from `request.pairedEnd`.
    func captureAssemblyRequest(_ request: AssemblyRunRequest, runMode: MultiBundleRunMode = .perBundle) {
        outputDirectoryURL = request.outputDirectory
        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = request
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        let assemblyOutputMode: FASTQOperationOutputMode = runMode == .combined ? .groupedResult : .perInput
        pendingLaunchRequest = .assemble(request: request, outputMode: assemblyOutputMode)
        embeddedToolReady = true
    }

    func captureAssemblyWizardConfig(_ config: SPAdesAssemblyConfig) {
        guard let request = assemblyRequest(from: config) else { return }
        captureAssemblyRequest(request)
    }

    func captureClassificationConfigs(_ configs: [ClassificationConfig]) {
        guard let first = configs.first else { return }
        setAuxiliaryInput(first.databasePath, for: .database)
        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = configs
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        pendingLaunchRequest = nil
        embeddedClassifierCapture = UUID()
        embeddedToolReady = true
    }

    func captureEsVirituConfigs(_ configs: [EsVirituConfig]) {
        guard let first = configs.first else { return }
        setAuxiliaryInput(first.databasePath, for: .database)
        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = configs
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        pendingLaunchRequest = nil
        embeddedClassifierCapture = UUID()
        embeddedToolReady = true
    }

    func captureTaxTriageConfig(_ config: TaxTriageConfig) {
        if let databasePath = config.kraken2DatabasePath {
            setAuxiliaryInput(databasePath, for: .database)
        }
        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = config
        pendingViralReconRequest = nil
        pendingLaunchRequest = nil
        embeddedClassifierCapture = UUID()
        embeddedToolReady = true
    }

    func captureViralReconRequest(_ request: ViralReconRunRequest) {
        pendingLaunchRequest = nil
        pendingMappingRequest = nil
        pendingMSAAlignmentRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = request
        updateEmbeddedReadiness(true, for: .viralRecon)
    }

    var visibleSections: [DatasetOperationSection] {
        var sections: [DatasetOperationSection] = [.inputs] + (selectedToolID.hasPrimarySettingsControls ? [.primarySettings] : []) + (selectedToolID.hasAdvancedSettingsControls ? [.advancedSettings] : [])
        if showsOutputStrategyPicker {
            sections.append(.output)
        }
        return sections
    }

    var inputSectionTitle: String {
        DatasetOperationSection.inputs.title
    }

    var outputSectionTitle: String {
        DatasetOperationSection.output.title
    }

    var readinessText: String {
        if selectedInputURLs.isEmpty {
            return "Select at least one \(inputDatasetDisplayName) dataset."
        }

        if selectedToolID == .ontFluidigmSampleSplit,
           auxiliaryInputURL(for: .barcodeDefinition) == nil {
            return "Select a Fluidigm sample barcode CSV or TSV."
        }

        if let missingKind = missingRequiredAuxiliaryInputKinds.first {
            return missingKind.missingSelectionText
        }

        if let configurationMessage = selectedToolConfigurationReadinessText {
            return configurationMessage
        }

        if selectedToolID == .savont,
           let runtimeMessage = savontRuntimeReadiness.blockingMessage {
            return runtimeMessage
        }

        // An embedded wizard's line shows whenever it is set, so a build error or a read-class warning shows with Run on.
        if let embeddedToolReadinessDetail {
            return embeddedToolReadinessDetail
        }

        if !embeddedToolReady {
            return selectedToolID.embeddedReadinessText
        }

        if showsOutputStrategyPicker {
            return "Ready to configure output."
        }

        return "Output is fixed for this tool."
    }

    var outputStrategyOptions: [FASTQOperationOutputMode] {
        showsOutputStrategyPicker ? [.perInput, .groupedResult] : [selectedToolID.defaultOutputMode]
    }

    var showsOutputStrategyPicker: Bool {
        selectedToolID.supportsConfigurableOutput
    }

    var requiredInputKinds: [FASTQOperationInputKind] {
        switch selectedToolID {
        case .primerTrimming:
            return primerTrimmingSource == .reference
                ? [.fastqDataset, .primerSource]
                : [.fastqDataset]
        case .removeContaminants:
            return removeContaminantsMode == .custom
                ? [.fastqDataset, .contaminantReference]
                : [.fastqDataset]
        case .demultiplexBarcodes:
            return demultiplexBarcodeSource == .customDefinition
                ? [.fastqDataset, .barcodeDefinition]
                : [.fastqDataset]
        case .ontGenotyping:
            return ontGenotypingUsesPreparedSampleInputs
                ? [.fastqDataset, .referenceSequence]
                : [.fastqDataset, .referenceSequence, .barcodeDefinition]
        case .refreshQCSummary, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim, .adapterRemoval, .trimFixedBases,
             .filterByReadLength, .removeHumanReads, .removeRibosomalRNA, .removeLowComplexityReads,
             .removeDuplicates, .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate,
             .orientReads, .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .mafft, .minimap2, .bwaMem2, .bowtie2,
             .bbmap, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage, .rnaSeqQuant:
            return selectedToolID.requiredInputKinds
        }
    }

    /// The built-in kit the Demultiplex tool starts on, matched to the reads'
    /// platform. It used to be the first kit in the registry, TruSeq Single
    /// Index Set A, even for an ONT bundle. ONT reads start on native
    /// barcoding NBD104/NBD114 (24), which covers the common SQK-NBD114.24
    /// kit; PacBio and Illumina reads start on their platform's first kit.
    /// Mixed or undetected inputs keep the registry's first kit.
    static func defaultDemultiplexKitID(
        detectedReadTypes: [AssemblyReadType],
        kits: [BarcodeKitDefinition] = BarcodeKitRegistry.builtinKits()
    ) -> String {
        let fallback = kits.first?.id ?? ""
        let platforms = Set(detectedReadTypes.map { readType -> LungfishIO.SequencingPlatform in
            switch readType {
            case .illuminaShortReads: return .illumina
            case .ontReads: return .oxfordNanopore
            case .pacBioHiFi: return .pacbio
            }
        })
        guard platforms.count == 1, let platform = platforms.first else { return fallback }
        let platformKits = kits.filter { $0.platform == platform }
        if platform == .oxfordNanopore,
           let nativeBarcoding = platformKits.first(where: { $0.id == BarcodeKitRegistry.ontNativeBarcoding24.id }) {
            return nativeBarcoding.id
        }
        return platformKits.first?.id ?? fallback
    }

    var demultiplexBuiltInKitOptions: [BarcodeKitDefinition] {
        let kits = BarcodeKitRegistry.builtinKits()
        guard demultiplexEngine == .exactBareBarcode else { return kits }
        return kits.filter(Self.isExactBareBarcodeCompatible(_:))
    }

    /// Caption shown in place of the Location and Distance controls for kits
    /// where `demultiplexKitUsesPlatformConstruct` is true.
    static let demultiplexPlatformConstructCaption =
        "If the kit puts barcodes at both ends, both must carry the same barcode. Otherwise, one barcode at either end is enough. Location and distance settings do not apply."

    var detectedAssemblyReadType: AssemblyReadType? {
        assemblyCompatibilityEvaluation.resolvedReadType
    }

    var assemblyReadClassMismatchMessage: String? {
        assemblyCompatibilityEvaluation.blockingMessage
    }

    var isRunEnabled: Bool {
        !selectedInputURLs.isEmpty
        && missingRequiredAuxiliaryInputKinds.isEmpty
        && selectedToolConfigurationIsReady
        && embeddedToolReady
        && (selectedToolID != .savont || savontRuntimeReadiness.allowsRun)
    }

    var datasetLabel: String {
        let datasetLabel = inputDatasetDisplayName.uppercased()
        switch selectedInputURLs.count {
        case 0:
            return "No \(datasetLabel) selected"
        case 1:
            return Self.displayPath(for: selectedInputURLs[0], relativeTo: projectURL)
        default:
            return "\(selectedInputURLs.count) \(datasetLabel) datasets"
        }
    }

    nonisolated static func displayPath(for url: URL, relativeTo projectURL: URL?) -> String {
        let standardizedTarget = url.standardizedFileURL.path
        guard let projectURL else { return standardizedTarget }

        let projectPath = projectURL.standardizedFileURL.path
        let normalizedProjectPath = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
        guard standardizedTarget.hasPrefix(normalizedProjectPath) else {
            return standardizedTarget
        }

        return String(standardizedTarget.dropFirst(normalizedProjectPath.count))
    }

    var sidebarItems: [DatasetOperationToolSidebarItem] {
        visibleToolIDs(for: selectedCategory).map { toolID in
            toolID.sidebarItem(availability: availability(for: toolID), help: Self.toolSummary(for: toolID))
        }
    }

    var visibleToolIDs: [FASTQOperationToolID] {
        visibleToolIDs(for: selectedCategory)
    }

    var selectedToolSummary: String { Self.toolSummary(for: selectedToolID) }

    static func toolSummary(for toolID: FASTQOperationToolID) -> String {
        switch toolID {
        case .rnaSeqQuant:
            return "Count bulk RNA-seq reads with salmon using the reference set index and treat each FASTQ bundle as one sample."
        case .refreshQCSummary:
            return "Recompute the QC summary for the selected FASTQ datasets."
        case .demultiplexBarcodes:
            return "Split pooled reads into sample-specific outputs using a barcode definition."
        case .ontFluidigmSampleSplit:
            return "Split one bulk ONT Fluidigm amplicon bundle by selected sample-barcode definition into one counted CS1-CS2 insert FASTQ bundle per sample."
        case .fastpTrim:
            return "Run fastp adapter detection/removal and quality trimming in one pass."
        case .qualityTrim:
            return "Trim low-quality bases from read ends."
        case .adapterRemoval:
            return "Remove adapter sequences from reads, with manual trimming limited to a single literal sequence."
        case .primerTrimming:
            return "Trim PCR primer sequences using a literal or reference-backed source."
        case .trimFixedBases:
            return "Remove a fixed number of bases from either end of each read."
        case .filterByReadLength:
            return "Keep reads in the requested length range."
        case .removeHumanReads:
            return "Filter reads that match the configured human database using the managed Deacon pan-human index."
        case .removeRibosomalRNA:
            return "Use Deacon and the managed ribokmers database to keep the selected read classes."
        case .removeContaminants:
            return "Filter reads that match a contaminant reference, using the reference FASTA in Inputs for custom contaminants."
        case .removeLowComplexityReads:
            return "Discard low-complexity reads below the entropy threshold."
        case .removeDuplicates:
            return "Collapse duplicate reads from the selected datasets."
        case .mergeOverlappingPairs:
            return "Merge overlapping paired-end reads into single reads. Pairs that do not overlap stay as pairs."
        case .repairPairedEndFiles:
            return "Repair synchronization issues between paired-end mates."
        case .reverseComplement:
            return "Reverse-complement nucleotide sequences while preserving FASTQ qualities when present."
        case .translate:
            return "Translate frame 1 to protein FASTA, appending .1 (mate 1) and .2 (mate 2) only to interleaved mates’ shared IDs."
        case .orientReads:
            return "Set read orientation using the selected reference sequence, which is required, without saving a separate unoriented bundle."
        case .correctSequencingErrors:
            return "Correct likely sequencing errors before downstream analysis."
        case .subsampleByProportion:
            return "Keep a user-defined fraction of reads."
        case .subsampleByCount:
            return "Keep a fixed number of reads."
        case .extractReadsByID:
            return "Extract reads whose identifiers match the requested values."
        case .extractReadsByMotif:
            return "Extract reads containing the requested motif."
        case .selectReadsBySequence:
            return "Keep reads matching a target sequence."
        case .pbaa:
            return "Save consensus sequences that pass PacBio HiFi amplicon clustering as a reference bundle."
        case .savont:
            return "Use Savont to cluster each FASTQ dataset separately and save counted consensus sequences as FASTA."
        case .ontGenotyping:
            return "Keep full-amplicon matches allowing only indels, from one barcoded FASTQ or prepared samples, and report genotypes in Excel."
        case .mafft:
            return "Align selected FASTA records with MAFFT into a native MSA bundle."
        case .minimap2:
            return "Configure minimap2 mapping against a reference sequence."
        case .bwaMem2:
            return "Configure BWA-MEM2 short-read mapping against a reference sequence."
        case .bowtie2:
            return "Configure Bowtie2 short-read mapping against a reference sequence."
        case .bbmap:
            return "Configure BBMap reference-guided mapping against a reference sequence."
        case .viralRecon:
            return "Configure SARS-CoV-2 viral consensus and variant analysis."
        case .spades:
            return "Configure a SPAdes assembly run."
        case .megahit:
            return "Configure a MEGAHIT assembly run."
        case .skesa:
            return "Configure a SKESA assembly run."
        case .flye:
            return "Configure a Flye assembly run."
        case .hifiasm:
            return "Configure a Hifiasm assembly run."
        case .kraken2:
            return "Configure Kraken2 classification."
        case .esViritu:
            return "Configure EsViritu viral detection."
        case .taxTriage:
            return "Configure TaxTriage pathogen triage."
        }
    }

    var isFASTAInputMode: Bool {
        guard !selectedInputURLs.isEmpty else { return false }
        return selectedInputURLs.allSatisfy {
            FASTAOperationCatalog.inputSequenceFormat(for: $0) == .fasta
        }
    }

    var dialogTitle: String {
        "FASTQ/FASTA Operations"
    }

    var inputDatasetDisplayName: String {
        isFASTAInputMode ? "FASTA" : "FASTQ"
    }

    static func toolIDs(for category: FASTQOperationCategoryID) -> [FASTQOperationToolID] {
        switch category {
        case .qcReporting:
            return [.refreshQCSummary]
        case .demultiplexing:
            return [.demultiplexBarcodes, .ontFluidigmSampleSplit]
        case .trimmingFiltering:
            return [.fastpTrim, .qualityTrim, .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeLowComplexityReads, .removeDuplicates]
        case .decontamination:
            return [.removeHumanReads, .removeRibosomalRNA, .removeContaminants]
        case .readProcessing:
            return [.mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads, .correctSequencingErrors]
        case .searchSubsetting:
            return [.subsampleByProportion, .subsampleByCount, .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence]
        case .alignment:
            return [.mafft]
        case .mapping:
            return [.minimap2, .bwaMem2, .bowtie2, .bbmap]
        case .variantCalling:
            return [.viralRecon]
        case .assembly:
            return [.spades, .megahit, .skesa, .flye, .hifiasm]
        case .clustering:
            return [.savont, .pbaa]
        case .classification:
            return [.kraken2, .esViritu, .taxTriage]
        case .genotyping:
            return [.ontGenotyping]
        case .rnaSeq:
            return [.rnaSeqQuant]
        }
    }

    private static func uniquedToolIDs(_ toolIDs: [FASTQOperationToolID]) -> [FASTQOperationToolID] {
        var seen = Set<FASTQOperationToolID>()
        return toolIDs.filter { seen.insert($0).inserted }
    }

    private var missingRequiredAuxiliaryInputKinds: [FASTQOperationInputKind] {
        guard !selectedToolID.usesEmbeddedConfiguration else {
            return []
        }

        return requiredInputKinds.filter { kind in
            kind != .fastqDataset && !isAuxiliaryInputValid(for: kind)
        }
    }

    private var selectedToolConfigurationIsReady: Bool {
        selectedToolConfigurationReadinessText == nil
    }

    private var selectedToolConfigurationReadinessText: String? {
        switch selectedToolID {
        case .rnaSeqQuant:
            return rnaSeqQuant.blockingMessage(inputs: selectedInputURLs, projectURL: projectURL)
        case .fastpTrim:
            guard qualityTrimThreshold > 0, qualityTrimWindowSize > 0 else {
                return "Enter a positive quality threshold and window size."
            }
            if adapterRemovalMode == .specified, trimmedNonEmpty(adapterRemovalSequence) == nil {
                return "Enter an adapter sequence or switch to auto-detect."
            }
            return nil

        case .qualityTrim:
            guard qualityTrimThreshold > 0, qualityTrimWindowSize > 0 else {
                return "Enter a positive quality threshold and window size."
            }
            return nil

        case .adapterRemoval:
            if adapterRemovalMode == .specified, trimmedNonEmpty(adapterRemovalSequence) == nil {
                return "Enter an adapter sequence for manual adapter removal."
            }
            return nil

        case .primerTrimming:
            switch primerTrimmingSource {
            case .literal:
                return trimmedNonEmpty(primerTrimmingLiteralSequence) == nil
                    ? "Enter a literal primer sequence or switch to reference mode."
                    : nil
            case .reference:
                return nil
            }

        case .trimFixedBases:
            return (trimFixedBasesFrom5Prime > 0 || trimFixedBasesFrom3Prime > 0)
                ? nil
                : "Enter at least one fixed trim amount."

        case .filterByReadLength:
            if filterByReadLengthMin == nil, filterByReadLengthMax == nil {
                return "Enter a minimum, a maximum, or both."
            }
            if let min = filterByReadLengthMin, let max = filterByReadLengthMax, min > max {
                return "Minimum read length cannot exceed maximum read length."
            }
            return nil

        case .removeContaminants:
            return nil

        case .removeLowComplexityReads:
            if !FASTQEntropyFilterDefaults.isValidEntropy(removeLowComplexityEntropy) {
                return "Entropy threshold must be between 0.3 and 0.9."
            }
            if removeLowComplexityWindow <= 0 {
                return "Entropy window must be greater than zero."
            }
            if removeLowComplexityKmer <= 0 {
                return "Entropy k-mer length must be greater than zero."
            }
            return nil

        case .removeRibosomalRNA:
            return nil

        case .removeDuplicates:
            return nil

        case .mergeOverlappingPairs:
            return mergeOverlappingPairsMinOverlap > 0
                ? nil
                : "Enter a positive minimum overlap."

        case .repairPairedEndFiles, .reverseComplement, .translate:
            return nil

        case .orientReads:
            guard auxiliaryInputURL(for: .referenceSequence) != nil else {
                return "Select a reference sequence to continue."
            }
            // Malformed extra arguments must not silently no-op —
            // surface the parse failure so Run is disabled with a reason
            // instead of doing nothing when clicked.
            do {
                _ = try AdvancedCommandLineOptions.parse(orientExtraArguments)
                return nil
            } catch {
                return error.localizedDescription
            }

        case .ontFluidigmSampleSplit:
            if selectedInputURLs.count != 1 {
                return "Select one bulk ONT FASTQ dataset."
            }
            if auxiliaryInputURL(for: .barcodeDefinition) == nil {
                return "Select a Fluidigm sample barcode CSV or TSV."
            }
            return nil

        case .pbaa:
            if selectedInputURLs.count != 1 {
                return "pbAA clustering runs one demultiplexed HiFi FASTQ dataset at a time."
            }
            if auxiliaryInputURL(for: .referenceSequence) == nil {
                return "Select a guide sequence to continue."
            }
            if pbaaThreads <= 0 {
                return "Enter a positive thread count."
            }
            do {
                _ = try AdvancedCommandLineOptions.parse(pbaaExtraArguments)
                return nil
            } catch {
                return "Advanced options are not valid: \(error.localizedDescription)"
            }

        case .savont:
            guard selectedInputURLs.allSatisfy(Self.isSavontFASTQInput) else {
                return "Savont requires .fastq, .fastq.gz, or .lungfishfastq inputs."
            }
            if selectedInputURLs.count == 1 {
                guard let outputDirectoryURL,
                      FASTQSavontClusteringRequest.safeSingleInputOutputName(
                        savontSingleInputOutputName,
                        outputDirectoryURL: outputDirectoryURL
                      ) != nil else {
                    return "Enter an output name containing only a file name, without folders or traversal."
                }
            }
            if savontThreads <= 0 {
                return "Enter a positive thread count."
            }
            if !(0...100).contains(savontQualityValueCutoff) {
                return "Quality-value cutoff must be between 0 and 100."
            }
            if savontMinimumClusterSize <= 0 {
                return "Enter a positive minimum cluster size."
            }
            if let savontMinimumReadLength, savontMinimumReadLength <= 0 {
                return "Minimum read length must be positive when set."
            }
            if let savontMaximumReadLength, savontMaximumReadLength <= 0 {
                return "Maximum read length must be positive when set."
            }
            if let savontMinimumReadLength,
               let savontMaximumReadLength,
               savontMinimumReadLength > savontMaximumReadLength {
                return "Minimum read length cannot exceed maximum read length."
            }
            return nil

        case .ontGenotyping:
            if selectedInputURLs.isEmpty {
                return "Select at least one FASTQ dataset."
            }
            if selectedInputURLs.count != 1 && !ontGenotypingUsesPreparedSampleInputs {
                return "Select one barcoded FASTQ dataset, or prepared sample datasets."
            }
            if auxiliaryInputURL(for: .referenceSequence) == nil {
                return "Select a reference sequence to continue."
            }
            if !ontGenotypingUsesPreparedSampleInputs,
               auxiliaryInputURL(for: .barcodeDefinition) == nil {
                return "Select a barcode definition to continue."
            }
            if ontGenotypingThreads <= 0 {
                return "Enter a positive thread count."
            }
            if ontGenotypingMinSupport <= 0 {
                return "Enter a positive minimum read threshold."
            }
            do {
                _ = try AdvancedCommandLineOptions.parse(ontGenotypingExtraArguments)
                return nil
            } catch {
                return "Advanced options are not valid: \(error.localizedDescription)"
            }

        case .correctSequencingErrors:
            return correctSequencingErrorsKmerSize > 0
                ? nil
                : "Enter a positive k-mer size."

        case .subsampleByProportion:
            guard let value = subsampleByProportionValue else {
                return "Enter a proportion between 0 and 1."
            }
            return (value > 0 && value <= 1) ? nil : "Enter a proportion between 0 and 1."

        case .subsampleByCount:
            guard let value = subsampleByCountValue else {
                return "Enter a positive read count."
            }
            return value > 0 ? nil : "Enter a positive read count."

        case .extractReadsByID:
            return trimmedNonEmpty(extractReadsByIDQuery) == nil
                ? "Enter a read ID or search pattern."
                : nil

        case .extractReadsByMotif:
            return trimmedNonEmpty(extractReadsByMotifPattern) == nil
                ? "Enter a motif or search pattern."
                : nil

        case .selectReadsBySequence:
            return trimmedNonEmpty(selectReadsBySequenceValue) == nil
                ? "Enter a literal sequence or FASTA path."
                : nil

        case .demultiplexBarcodes:
            if demultiplexBarcodeSource == .builtinKit, trimmedNonEmpty(demultiplexKitID) == nil {
                return "Select a built-in barcode kit or switch to a custom definition."
            }
            if demultiplexEngine == .exactBareBarcode,
               demultiplexBarcodeSource == .builtinKit,
               !demultiplexBuiltInKitOptions.contains(where: { $0.id == demultiplexKitID }) {
                return "Select a bare barcode kit, such as Fluidigm Access Array, or switch to a custom definition."
            }
            return nil

        case .spades, .megahit, .skesa, .flye, .hifiasm:
            // Read class only sets defaults. The embedded assembly window shows
            // a mismatch as a warning and runs the tool as chosen.
            return assemblyReadClassMismatchMessage

        case .mafft:
            if selectedInputURLs.contains(where: { SequenceInputResolver.inputSequenceFormat(for: $0) == .fastq }),
               !mafftAllowFASTQAssemblyInputs {
                return "Confirm FASTQ inputs are assembled or consensus sequences before aligning with MAFFT."
            }
            if let mafftThreads, mafftThreads <= 0 {
                return "Enter a positive thread count or leave Threads blank for automatic selection."
            }
            do {
                _ = try AdvancedCommandLineOptions.parse(mafftExtraOptionsText)
            } catch {
                return "Advanced options are not valid: \(error.localizedDescription)"
            }
            // AS22 (task E4): makeMSAAlignmentRequest() requires a non-nil
            // projectURL and silently returns nil without one. Readiness
            // must reflect that so Run doesn't report "ready" while
            // producing no pending request at all.
            if projectURL == nil {
                return "Open or create a project before aligning with MAFFT."
            }
            return nil

        case .refreshQCSummary, .minimap2, .bwaMem2, .bowtie2, .bbmap, .viralRecon, .kraken2, .esViritu, .taxTriage, .removeHumanReads:
            return nil
        }
    }

    private static func fraction(fromPercent percent: Double) -> Double? {
        guard percent.isFinite, percent > 0 else { return nil }
        return min(percent, 100.0) / 100.0
    }

    private func normalizeSelectionState() {
        let visibleToolIDs = visibleToolIDs(for: selectedCategory)
        if !visibleToolIDs.contains(selectedToolID),
           let firstVisibleTool = visibleToolIDs.first {
            selectedToolID = firstVisibleTool
            return
        }

        embeddedToolReady = selectedToolID.defaultEmbeddedReadiness
        embeddedToolReadinessDetail = nil
        // The run trigger is left alone: a sheet runs on any change of it, so only a Run click may change it (ASSEMBLY-SHEET-PICK-MAY-START-RUN).
        pendingLaunchRequest = nil
        pendingRNASeqQuantRequest = nil
        pendingMappingRequest = nil
        pendingAssemblyRequest = nil
        pendingClassificationConfigs = []
        pendingEsVirituConfigs = []
        pendingTaxTriageConfig = nil
        pendingViralReconRequest = nil
        normalizeOutputMode()
        normalizeDemultiplexSelectionForCurrentEngine()
    }

    private func normalizeDemultiplexSelectionForCurrentEngine() {
        guard demultiplexBarcodeSource == .builtinKit else { return }
        let options = demultiplexBuiltInKitOptions
        guard !options.isEmpty else { return }
        if !options.contains(where: { $0.id == demultiplexKitID }) {
            demultiplexKitID = options[0].id
        }
    }

    private func normalizeOutputMode() {
        if outputMode != selectedToolID.defaultOutputMode && !selectedToolID.supportsConfigurableOutput {
            outputMode = selectedToolID.defaultOutputMode
            return
        }

        if !outputStrategyOptions.contains(outputMode) {
            outputMode = outputStrategyOptions.first ?? selectedToolID.defaultOutputMode
        }
    }

    private static func defaultOutputDirectory(projectURL: URL?, selectedInputURLs: [URL]) -> URL? {
        if let projectURL {
            return projectURL.appendingPathComponent("Analyses", isDirectory: true)
        }

        return selectedInputURLs.first?.deletingLastPathComponent()
    }

    private static func defaultONTGenotypingOutputName(for selectedInputURLs: [URL]) -> String {
        "amplicon-genotyping"
    }

    private static func defaultONTGenotypingAnalysisName(for selectedInputURLs: [URL]) -> String {
        "amplicon-genotyping"
    }

    private static func sanitizeFilenameStem(_ value: String) -> String {
        let mapped = value.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "-"
        }
        let collapsed = String(mapped)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "ont-genotyping" : collapsed
    }

    private static func isExactBareBarcodeCompatible(_ kit: BarcodeKitDefinition) -> Bool {
        guard !kit.isDualIndexed,
              kit.pairingMode == .singleEnd || kit.pairingMode == .symmetric,
              kit.adapterContext is BareAdapterContext else {
            return false
        }
        return kit.barcodes.allSatisfy { barcode in
            barcode.i5Sequence == nil && isBareDNABarcode(barcode.i7Sequence)
        }
    }

    private static func isBareDNABarcode(_ sequence: String) -> Bool {
        let bytes = sequence.utf8
        guard !bytes.isEmpty, bytes.count <= 31 else { return false }
        return bytes.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "A"), UInt8(ascii: "C"), UInt8(ascii: "G"), UInt8(ascii: "T"),
                 UInt8(ascii: "a"), UInt8(ascii: "c"), UInt8(ascii: "g"), UInt8(ascii: "t"):
                return true
            default:
                return false
            }
        }
    }

    private nonisolated static func projectBarcodeDefinitionCandidates(in projectURL: URL?) -> [URL] {
        guard let projectURL else { return [] }
        let fm = FileManager.default
        let allowedExtensions = Set(["csv", "tsv", "txt"])
        guard let enumerator = fm.enumerator(
            at: projectURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var candidates: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            if FASTQBundle.isBundleURL(url) || url.pathExtension.lowercased() == "lungfishref" {
                enumerator.skipDescendants()
                continue
            }
            guard allowedExtensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            candidates.append(url.standardizedFileURL)
        }
        return candidates.sorted {
            displayPath(for: $0, relativeTo: projectURL)
                .localizedStandardCompare(displayPath(for: $1, relativeTo: projectURL)) == .orderedAscending
        }
    }

    #if DEBUG
    /// Test-only passthrough to the private, nonisolated recursive scan, so tests can compare
    /// the async scan's result against a direct call to the same underlying implementation
    /// without duplicating its logic. Not compiled into release builds.
    nonisolated static func directScanForTesting(in projectURL: URL?) -> [URL] {
        projectBarcodeDefinitionCandidates(in: projectURL)
    }
    #endif

    private func trimmedNonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var selectedPrimerReferencePath: String? {
        auxiliaryInputURL(for: .primerSource)?.path
    }

    private var selectedBarcodeDefinitionPath: String? {
        auxiliaryInputURL(for: .barcodeDefinition)?.path
    }

    private var ontGenotypingUsesPreparedSampleInputs: Bool {
        Self.ontGenotypingInputsArePreparedSamples(selectedInputURLs)
    }

    /// Two or more inputs, or one folder that is not a FASTQ bundle, are prepared sample
    /// bundles, which run on the ONT sample-bundle route.
    static func ontGenotypingInputsArePreparedSamples(_ urls: [URL]) -> Bool {
        if urls.count > 1 {
            return true
        }
        guard let onlyInput = urls.first else {
            return false
        }
        return urlIsDirectory(onlyInput) && !FASTQBundle.isBundleURL(onlyInput)
    }

    private static func urlIsDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// Inputs of mixed or unknown read class are a warning in the assembly
    /// window, not a refusal, so this evaluation never blocks for them.
    private var assemblyCompatibilityEvaluation: AssemblyCompatibilityEvaluation {
        AssemblyCompatibility.evaluate(detectedReadTypes: selectedInputURLs.compactMap(AssemblyReadType.detect(fromInputURL:)))
    }

    /// Every assembler stays available. A read class it does not suit is a
    /// warning in the assembly window.
    private func availability(for toolID: FASTQOperationToolID) -> DatasetOperationAvailability {
        .available
    }

    private func visibleToolIDs(for category: FASTQOperationCategoryID) -> [FASTQOperationToolID] {
        if let availableToolIDsOverride {
            let toolIDs = isFASTAInputMode
                ? availableToolIDsOverride.filter(\.supportsFASTA)
                : availableToolIDsOverride
            return toolIDs.filter { workflowLibrary.isWorkflowEnabled($0) }
        }

        if isFASTAInputMode {
            return Self.toolIDs(for: category)
                .filter(\.supportsFASTA)
                .filter { workflowLibrary.isWorkflowEnabled($0) }
        }

        return Self.toolIDs(for: category)
            .filter { workflowLibrary.isWorkflowEnabled($0) }
    }

    private func preferredToolID(for category: FASTQOperationCategoryID) -> FASTQOperationToolID {
        if category == .assembly, availableToolIDsOverride == nil {
            return Self.defaultAssemblyTool(for: detectedAssemblyReadType)
        }
        return visibleToolIDs(for: category).first { $0.categoryID == category }
            ?? visibleToolIDs(for: category).first
            ?? category.defaultToolID
    }

    private static func defaultAssemblyTool(for readType: AssemblyReadType?) -> FASTQOperationToolID {
        guard let readType,
              let preferredTool = AssemblyCompatibility.supportedTools(for: readType).first else {
            return .spades
        }

        switch preferredTool {
        case .spades:
            return .spades
        case .megahit:
            return .megahit
        case .skesa:
            return .skesa
        case .flye:
            return .flye
        case .hifiasm:
            return .hifiasm
        }
    }

    private static func toolID(for tool: AssemblyTool) -> FASTQOperationToolID {
        switch tool {
        case .spades:
            return .spades
        case .megahit:
            return .megahit
        case .skesa:
            return .skesa
        case .flye:
            return .flye
        case .hifiasm:
            return .hifiasm
        }
    }

    private func assemblyRequest(from config: SPAdesAssemblyConfig) -> AssemblyRunRequest? {
        guard let tool = selectedToolID.assemblyTool, tool == .spades else { return nil }
        guard let readType = detectedAssemblyReadType else { return nil }
        guard AssemblyCompatibility.isSupported(tool: tool, for: readType) else {
            return nil
        }

        return AssemblyRunRequest(
            tool: tool,
            readType: readType,
            inputURLs: config.allInputFiles,
            projectName: config.projectName,
            outputDirectory: config.outputDirectory,
            pairedEnd: !config.forwardReads.isEmpty
                && config.forwardReads.count == config.reverseReads.count
                && config.unpairedReads.isEmpty,
            threads: config.threads,
            memoryGB: config.memoryGB,
            minContigLength: config.minContigLength,
            selectedProfileID: config.mode.rawValue,
            extraArguments: config.customArgs
        )
    }

    private func resolvedDeduplicateParameters() -> (substitutions: Int, optical: Bool, opticalDistance: Int) {
        switch removeDuplicatesPreset {
        case .exactPCR:
            return (0, false, 40)
        case .nearDuplicate1:
            return (1, false, 40)
        case .nearDuplicate2:
            return (2, false, 40)
        case .opticalHiSeq:
            return (0, true, 40)
        case .opticalNovaSeq:
            return (0, true, 12000)
        case .custom:
            return (
                removeDuplicatesSubstitutions,
                removeDuplicatesOptical,
                removeDuplicatesOpticalDistance
            )
        }
    }

    private func isPathLikeSequenceFilterValue(_ value: String) -> Bool {
        let lowercased = value.lowercased()
        return value.contains("/")
            || lowercased.hasSuffix(".fa")
            || lowercased.hasSuffix(".fasta")
            || lowercased.hasSuffix(".fna")
            || lowercased.hasSuffix(".fas")
    }

    private static func isSavontFASTQInput(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".fastq")
            || name.hasSuffix(".fastq.gz")
            || name.hasSuffix(".lungfishfastq")
    }
}

enum FASTQOperationToolID: String, CaseIterable, Sendable {
    case refreshQCSummary
    case demultiplexBarcodes
    case ontFluidigmSampleSplit
    case fastpTrim
    case qualityTrim
    case adapterRemoval
    case primerTrimming
    case trimFixedBases
    case filterByReadLength
    case removeHumanReads
    case removeRibosomalRNA
    case removeContaminants
    case removeLowComplexityReads
    case removeDuplicates
    case mergeOverlappingPairs
    case repairPairedEndFiles
    case reverseComplement
    case translate
    case orientReads
    case correctSequencingErrors
    case subsampleByProportion
    case subsampleByCount
    case extractReadsByID
    case extractReadsByMotif
    case selectReadsBySequence
    case savont
    case pbaa
    case ontGenotyping
    case mafft
    case minimap2
    case bwaMem2 = "bwa-mem2"
    case bowtie2
    case bbmap
    case viralRecon
    case spades
    case megahit
    case skesa
    case flye
    case hifiasm
    case kraken2
    case esViritu
    case taxTriage
    case rnaSeqQuant

    var title: String {
        switch self {
        case .refreshQCSummary: return "Refresh QC Summary"
        case .demultiplexBarcodes: return "Demultiplex Barcodes"
        case .ontFluidigmSampleSplit: return "ONT Fluidigm Sample Split"
        case .fastpTrim: return "fastp Adapter & Quality Trim"
        case .qualityTrim: return "Quality Trim"
        case .adapterRemoval: return "Adapter Removal"
        case .primerTrimming: return "Primer Trimming"
        case .trimFixedBases: return "Trim Fixed Bases"
        case .filterByReadLength: return "Filter by Read Length"
        case .removeHumanReads: return "Remove Human Reads"
        case .removeRibosomalRNA: return "Remove Ribosomal RNA Reads"
        case .removeContaminants: return "Remove Contaminants"
        case .removeLowComplexityReads: return "Remove Low-Complexity Reads"
        case .removeDuplicates: return "Remove Duplicate Reads"
        case .mergeOverlappingPairs: return "Merge Overlapping Pairs"
        case .repairPairedEndFiles: return "Repair Paired-End Files"
        case .reverseComplement: return "Reverse Complement All Sequences"
        case .translate: return "Translate All Sequences"
        case .orientReads: return "Orient Reads"
        case .correctSequencingErrors: return "Correct Sequencing Errors"
        case .subsampleByProportion: return "Subsample by Proportion"
        case .subsampleByCount: return "Subsample by Count"
        case .extractReadsByID: return "Extract Reads by ID"
        case .extractReadsByMotif: return "Extract Reads by Motif"
        case .selectReadsBySequence: return "Select Reads by Sequence"
        case .savont: return "Savont Clustering"
        case .pbaa: return "pbAA Amplicon Clustering"
        case .ontGenotyping: return "MiSeq Amplicon MHC Genotyping"
        case .mafft: return "MAFFT"
        case .minimap2: return "minimap2"
        case .bwaMem2: return "BWA-MEM2"
        case .bowtie2: return "Bowtie2"
        case .bbmap: return "BBMap"
        case .viralRecon: return "Viral Recon (SARS-CoV-2)"
        case .spades: return "SPAdes"
        case .megahit: return "MEGAHIT"
        case .skesa: return "SKESA"
        case .flye: return "Flye"
        case .hifiasm: return "Hifiasm"
        case .kraken2: return "Kraken2"
        case .esViritu: return "EsViritu"
        case .taxTriage: return "TaxTriage"
        case .rnaSeqQuant: return "Count Reads per Gene"
        }
    }

    var subtitle: String {
        switch self {
        case .refreshQCSummary: return "Rebuild the QC summary for the current FASTQ data."
        case .demultiplexBarcodes: return "Split pooled reads into barcode-defined samples."
        case .ontFluidigmSampleSplit: return "Split a bulk ONT Fluidigm amplicon bundle into one counted CS1-CS2 insert FASTQ bundle per sample."
        case .fastpTrim: return "Run fastp adapter detection/removal and quality trimming in one pass."
        case .qualityTrim: return "Trim low-quality bases from read ends."
        case .adapterRemoval: return "Remove adapter sequence from reads."
        case .primerTrimming: return "Trim PCR primer sequence from reads."
        case .trimFixedBases: return "Remove a fixed number of bases from either end."
        case .filterByReadLength: return "Keep reads in a requested length range."
        case .removeHumanReads: return "Remove reads against a human database."
        case .removeRibosomalRNA: return "Run Deacon against the managed ribokmers database and retain non-rRNA, rRNA, or both read classes."
        case .removeContaminants: return "Remove spike-ins or other contaminant sequences."
        case .removeLowComplexityReads: return "Remove homopolymer and tandem-repeat reads by sequence entropy."
        case .removeDuplicates: return "Collapse PCR and optical duplicate reads in shotgun libraries. Amplicon reads are identical by design, so keep them."
        case .mergeOverlappingPairs: return "Merge overlapping paired-end reads."
        case .repairPairedEndFiles: return "Restore proper pairing for FASTQ mates."
        case .reverseComplement: return "Reverse-complement nucleotide sequences."
        case .translate: return "Translate nucleotide sequences to amino-acid FASTA."
        case .orientReads: return "Orient reads to a reference strand."
        case .correctSequencingErrors: return "Correct random sequencing errors."
        case .subsampleByProportion: return "Keep a fraction of the input reads."
        case .subsampleByCount: return "Keep a fixed number of reads."
        case .extractReadsByID: return "Select reads matching identifiers."
        case .extractReadsByMotif: return "Select reads containing a motif."
        case .selectReadsBySequence: return "Select reads matching a sequence."
        case .savont: return "Cluster FASTQ reads into counted consensus sequences with Savont."
        case .pbaa: return "Save consensus sequences that pass PacBio HiFi amplicon clustering as a reference bundle."
        case .ontGenotyping: return "Run exact+indel MiSeq amplicon MHC genotyping for ONT barcode-demux or prepared Illumina sample bundles and write one Excel genotype report."
        case .mafft: return "Align nucleotide or protein FASTA records into a native MSA bundle."
        case .minimap2: return "Map reads to a reference sequence with minimap2."
        case .bwaMem2: return "Map Illumina short reads with BWA-MEM2."
        case .bowtie2: return "Map Illumina short reads with Bowtie2."
        case .bbmap: return "Map reads to a reference sequence with BBMap."
        case .viralRecon: return "Run SARS-CoV-2 viral consensus and variant analysis."
        case .spades: return "Assemble reads into contigs."
        case .megahit: return "Assemble short reads with a compact de Bruijn graph."
        case .skesa: return "Assemble isolate-focused short reads conservatively."
        case .flye: return "Assemble ONT long reads into contigs."
        case .hifiasm: return "Assemble ONT or PacBio HiFi/CCS long reads into phased contigs."
        case .kraken2: return "Classify reads taxonomically."
        case .esViritu: return "Detect viruses and report coverage."
        case .taxTriage: return "Run the TaxTriage pathogen workflow."
        case .rnaSeqQuant: return "Count bulk RNA-seq reads with salmon on the index of a reference set."
        }
    }

    var categoryID: FASTQOperationCategoryID {
        switch self {
        case .refreshQCSummary:
            return .qcReporting
        case .demultiplexBarcodes, .ontFluidigmSampleSplit:
            return .demultiplexing
        case .fastpTrim, .qualityTrim, .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength,
             .removeLowComplexityReads, .removeDuplicates:
            return .trimmingFiltering
        case .removeHumanReads, .removeRibosomalRNA, .removeContaminants:
            return .decontamination
        case .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads, .correctSequencingErrors:
            return .readProcessing
        case .subsampleByProportion, .subsampleByCount, .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence:
            return .searchSubsetting
        case .mafft:
            return .alignment
        case .savont, .pbaa:
            return .clustering
        case .minimap2, .bwaMem2, .bowtie2, .bbmap:
            return .mapping
        case .viralRecon:
            return .variantCalling
        case .spades, .megahit, .skesa, .flye, .hifiasm:
            return .assembly
        case .kraken2, .esViritu, .taxTriage:
            return .classification
        case .ontGenotyping:
            return .genotyping
        case .rnaSeqQuant:
            return .rnaSeq
        }
    }

    var requiredInputKinds: [FASTQOperationInputKind] {
        switch self {
        case .refreshQCSummary:
            return [.fastqDataset]
        case .demultiplexBarcodes, .ontFluidigmSampleSplit:
            return [.fastqDataset, .barcodeDefinition]
        case .fastpTrim, .qualityTrim, .adapterRemoval, .trimFixedBases, .filterByReadLength,
             .removeRibosomalRNA, .removeLowComplexityReads,
             .removeDuplicates, .mergeOverlappingPairs, .repairPairedEndFiles,
             .reverseComplement, .translate, .correctSequencingErrors, .subsampleByProportion, .subsampleByCount,
             .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence, .mafft, .viralRecon,
             .spades, .megahit, .skesa, .flye, .hifiasm, .rnaSeqQuant:
            return [.fastqDataset]
        case .primerTrimming:
            return [.fastqDataset, .primerSource]
        case .removeHumanReads:
            // `.database` is a generic file chooser that only
            // accepts directories/extensionless files/db/k2d/sqlite/json,
            // so the managed Deacon `.idx` index could never be selected
            // through it, and whatever was picked was discarded anyway
            // (the request only reads the file's stem as a registry id).
            // Human-read scrubbing always targets a managed database
            // resolved by id (see `removeHumanReadsDatabaseID`), so it is
            // not a required auxiliary input.
            return [.fastqDataset]
        case .kraken2, .esViritu, .taxTriage:
            return [.fastqDataset, .database]
        case .removeContaminants:
            return [.fastqDataset, .contaminantReference]
        case .orientReads, .minimap2, .bwaMem2, .bowtie2, .bbmap:
            return [.fastqDataset, .referenceSequence]
        case .ontGenotyping:
            return [.fastqDataset, .referenceSequence, .barcodeDefinition]
        case .savont:
            return [.fastqDataset]
        case .pbaa:
            return [.fastqDataset, .referenceSequence]
        }
    }

    var defaultOutputMode: FASTQOperationOutputMode {
        if self == .mafft { return .fixedBatch }
        if self == .savont || self == .pbaa { return .perInput }
        if self == .ontFluidigmSampleSplit { return .fixedBatch }
        if self == .ontGenotyping { return .fixedBatch }
        if self == .rnaSeqQuant { return .fixedBatch }
        return categoryID == .classification ? .fixedBatch : .perInput
    }

    func sidebarItem(
        availability: DatasetOperationAvailability = .available,
        help: String? = nil
    ) -> DatasetOperationToolSidebarItem {
        DatasetOperationToolSidebarItem(
            id: rawValue,
            title: title,
            subtitle: subtitle,
            availability: availability,
            help: help
        )
    }

    var usesEmbeddedConfiguration: Bool {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return true
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return false
        }
    }

    var supportsConfigurableOutput: Bool {
        if self == .mafft { return false }
        if self == .savont || self == .pbaa { return false }
        if self == .ontFluidigmSampleSplit { return false }
        if self == .ontGenotyping { return false }
        if self == .rnaSeqQuant { return false }
        return categoryID != .classification && self != .removeRibosomalRNA
    }

    var createsOrModifiesScientificData: Bool {
        true
    }

    var requiresProvenance: Bool {
        createsOrModifiesScientificData
    }

    var defaultEmbeddedReadiness: Bool {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return false
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return true
        }
    }

    var embeddedReadinessText: String {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap:
            return "Complete the mapping settings to continue."
        case .viralRecon:
            return "Complete the viral recon settings to continue."
        case .kraken2, .esViritu, .taxTriage:
            return "Complete the classifier settings to continue."
        case .spades, .megahit, .skesa, .flye, .hifiasm:
            return "Complete the assembly settings to continue."
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return "Complete the required tool settings to continue."
        }
    }

    var assemblyTool: AssemblyTool? {
        switch self {
        case .spades: return .spades
        case .megahit: return .megahit
        case .skesa: return .skesa
        case .flye: return .flye
        case .hifiasm: return .hifiasm
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .minimap2,
             .bwaMem2, .bowtie2, .bbmap, .viralRecon, .kraken2, .esViritu, .taxTriage, .rnaSeqQuant: return nil
        }
    }

    var mappingTool: MappingTool? {
        switch self {
        case .minimap2: return .minimap2
        case .bwaMem2: return .bwaMem2
        case .bowtie2: return .bowtie2
        case .bbmap: return .bbmap
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .viralRecon,
             .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage, .rnaSeqQuant: return nil
        }
    }

    var supportsFASTA: Bool {
        switch self {
        case .demultiplexBarcodes, .adapterRemoval, .primerTrimming,
             .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads,
             .removeDuplicates, .reverseComplement, .translate, .orientReads,
             .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .mafft, .minimap2,
             .bwaMem2, .bowtie2, .bbmap, .spades, .megahit, .skesa,
             .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return true
        case .refreshQCSummary, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim, .savont, .pbaa, .ontGenotyping, .mergeOverlappingPairs,
             .repairPairedEndFiles, .correctSequencingErrors, .viralRecon, .rnaSeqQuant:
            return false
        }
    }
}

enum FASTQOperationInputKind: String, CaseIterable, Sendable {
    case fastqDataset
    case referenceSequence
    case database
    case barcodeDefinition
    case primerSource
    case contaminantReference

    var title: String {
        switch self {
        case .fastqDataset:
            return "FASTQ Datasets"
        case .referenceSequence:
            return "Reference Sequence"
        case .database:
            return "Database"
        case .barcodeDefinition:
            return "Barcode Definition"
        case .primerSource:
            return "Primer Reference"
        case .contaminantReference:
            return "Contaminant Reference"
        }
    }

    var missingSelectionText: String {
        switch self {
        case .referenceSequence:
            return "Select a reference sequence to continue."
        case .database:
            return "Select a database to continue."
        case .barcodeDefinition:
            return "Select a custom barcode definition to continue."
        case .primerSource:
            return "Select a primer reference FASTA to continue."
        case .contaminantReference:
            return "Select a contaminant reference to continue."
        case .fastqDataset:
            return "Select at least one FASTQ dataset."
        }
    }

    func accepts(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let fastaLike = ["fa", "fasta", "fna", "fas", "ffn", "frn", "faa", "gb", "gbk", "gbff", "embl", "lungfishref"]
        let textLike = ["txt", "csv", "tsv", "json", "fasta", "fa"]

        switch self {
        case .fastqDataset:
            return true
        case .referenceSequence, .contaminantReference:
            return fastaLike.contains(ext)
        case .database:
            return url.hasDirectoryPath || ext.isEmpty || ["db", "k2d", "sqlite", "json"].contains(ext)
        case .barcodeDefinition:
            return textLike.contains(ext)
        case .primerSource:
            return fastaLike.contains(ext)
        }
    }
}

enum FASTQDemultiplexBarcodeSource: String, CaseIterable, Sendable {
    case builtinKit
    case customDefinition
}

enum FASTQOperationOutputMode: String, CaseIterable, Sendable {
    case perInput
    case groupedResult
    case fixedBatch
}

enum FASTQOperationLaunchRequest: Sendable, Equatable {
    case refreshQCSummary(inputURLs: [URL])
    case derivative(request: FASTQDerivativeRequest, inputURLs: [URL], outputMode: FASTQOperationOutputMode)
    case ontFluidigmSampleSplit(inputFASTQURL: URL, barcodeDefinitionsURL: URL, threads: Int)
    case ontPacBioBarcodeDemux(
        inputFASTQURL: URL,
        barcodeDefinitionsURL: URL,
        threads: Int,
        chunkJobs: Int,
        maxReadsPerSlice: Int,
        maxBytesPerCutadapt: Int64
    )
    case map(inputURLs: [URL], referenceURL: URL, outputMode: FASTQOperationOutputMode)
    case assemble(request: AssemblyRunRequest, outputMode: FASTQOperationOutputMode)
    case savont(request: FASTQSavontClusteringRequest)
    case pbaa(request: PBAAClusteringRunRequest)
    case ontGenotyping(request: ONTBarcodeDemuxGenotypingRunRequest)
}

private extension AssemblyTool {
    var defaultReadType: AssemblyReadType {
        switch self {
        case .spades, .megahit, .skesa:
            return .illuminaShortReads
        case .flye:
            return .ontReads
        case .hifiasm:
            return .pacBioHiFi
        }
    }
}
