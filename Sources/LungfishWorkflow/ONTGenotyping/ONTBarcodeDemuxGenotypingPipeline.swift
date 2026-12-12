import Foundation
import Darwin
import LungfishCore
import LungfishIO

private struct GenotypeReviewableReferenceManifestProjection: Decodable {
    struct Genome: Decodable {
        let path: String
    }

    struct RecordStore: Decodable {
        let databasePath: String

        enum CodingKeys: String, CodingKey {
            case databasePath = "database_path"
        }
    }

    struct Annotation: Decodable {
        let id: String?
        let databasePath: String?

        enum CodingKeys: String, CodingKey {
            case id
            case databasePath = "database_path"
        }
    }

    let genome: Genome?
    let recordStore: RecordStore?
    let annotations: [Annotation]?

    enum CodingKeys: String, CodingKey {
        case genome
        case recordStore = "record_store"
        case annotations
    }
}

struct ONTGenotypingProcessExitWaiter: Sendable {
    let pollInterval: TimeInterval

    init(pollInterval: TimeInterval = 0.025) {
        self.pollInterval = max(0.001, pollInterval)
    }

    func wait(
        tool: String,
        deadline: ONTGenotypingProcessDeadline,
        observation: ONTGenotypingProcessExitObservation,
        isRunning: @escaping @Sendable () -> Bool,
        terminationStatus: @escaping @Sendable () -> Int32,
        requestTermination: @escaping @Sendable () -> Void
    ) async throws -> Int32 {
        let pollNanoseconds = Self.nanoseconds(for: pollInterval)

        return try await withTaskCancellationHandler {
            do {
                while true {
                    try Task.checkCancellation()

                    if let status = observation.status {
                        return status
                    }
                    if !isRunning() {
                        return terminationStatus()
                    }
                    if deadline.hasExpired {
                        requestTermination()
                        throw ONTGenotypingProcessWaitError.timedOut(
                            tool: tool,
                            seconds: deadline.timeout
                        )
                    }

                    try await Task.sleep(nanoseconds: pollNanoseconds)
                }
            } catch is CancellationError {
                requestTermination()
                throw CancellationError()
            }
        } onCancel: {
            requestTermination()
        }
    }

    fileprivate static func nanoseconds(for interval: TimeInterval) -> UInt64 {
        guard interval.isFinite else { return UInt64.max }
        let clamped = max(0, interval)
        let nanoseconds = clamped * 1_000_000_000
        guard nanoseconds < Double(UInt64.max) else { return UInt64.max }
        return UInt64(nanoseconds)
    }
}

struct ONTGenotypingProcessDeadline: Sendable {
    let timeout: TimeInterval
    private let deadlineNanoseconds: UInt64

    init(timeout: TimeInterval, now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        self.timeout = timeout
        let duration = ONTGenotypingProcessExitWaiter.nanoseconds(for: timeout)
        let deadline = now.addingReportingOverflow(duration)
        self.deadlineNanoseconds = deadline.overflow ? UInt64.max : deadline.partialValue
    }

    var hasExpired: Bool {
        DispatchTime.now().uptimeNanoseconds >= deadlineNanoseconds
    }
}

private final class ONTGenotypingMappingProcessGroup: @unchecked Sendable {
    private let lock = NSLock()
    private let processes: [Process]
    private var terminationRequested = false

    init(processes: [Process]) {
        self.processes = processes
    }

    func requestTermination() {
        let processesToTerminate: [Process]
        lock.lock()
        if terminationRequested {
            processesToTerminate = []
        } else {
            terminationRequested = true
            processesToTerminate = processes
        }
        lock.unlock()

        for process in processesToTerminate where process.isRunning {
            ProcessTreeTerminator.terminate(rootProcess: process, gracePeriod: 0)
        }
    }
}

private struct AmpliconWorkDirectoryDispositionEnvelope: Codable, Sendable {
    let schemaVersion: Int
    let runID: UUID
    let entries: [AmpliconWorkDirectoryDisposition]
}

private struct AmpliconFailureProvenancePreparationError: Error, LocalizedError {
    let inputPath: String
    let operation: String
    let underlyingDescription: String

    var errorDescription: String? {
        "Incomplete failure-provenance input preparation for \(inputPath): "
            + "\(operation) failed (\(underlyingDescription))"
    }
}

public struct ONTBarcodeDemuxGenotypingPipeline: Sendable {
    private let condaManager: CondaManager
    private let referenceImporter: ReferenceBundleImportService
    private let fileRemover: @Sendable (URL) throws -> Void
    private let cleanupJournalObserver:
        @Sendable (GenotypingCleanupJournalEvent) throws -> Void
    private let workDirectoryMarkerBinder:
        @Sendable (URL, OwnedWorkDirectoryCreationRequest) throws -> Void
    private let reviewableRowCatalogPublisher:
        @Sendable (
            GenotypeReviewableRowCatalogInputs,
            URL,
            @escaping @Sendable () throws -> Void
        ) throws -> GenotypeReviewableRowCatalogPublication

    public init(
        condaManager: CondaManager = .shared,
        referenceImporter: ReferenceBundleImportService = .shared
    ) {
        self.condaManager = condaManager
        self.referenceImporter = referenceImporter
        self.fileRemover = { url in
            try FileManager.default.removeItem(at: url)
        }
        self.cleanupJournalObserver = { _ in }
        self.workDirectoryMarkerBinder = { directory, request in
            try OwnedWorkDirectoryMarkerStore.bindExistingDirectory(
                directory,
                request: request
            )
        }
        self.reviewableRowCatalogPublisher = {
            inputs, outputDirectory, authorityCheck in
            try GenotypeReviewableRowCatalogPublisher().publish(
                inputs,
                to: outputDirectory,
                postPublicationAuthorityCheck: authorityCheck
            )
        }
    }

    init(
        condaManager: CondaManager,
        referenceImporter: ReferenceBundleImportService = .shared,
        fileRemover: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.removeItem(at: $0)
        },
        cleanupJournalObserver:
            @escaping @Sendable (GenotypingCleanupJournalEvent) throws -> Void = { _ in },
        workDirectoryMarkerBinder:
            @escaping @Sendable (
                URL,
                OwnedWorkDirectoryCreationRequest
            ) throws -> Void = {
                try OwnedWorkDirectoryMarkerStore.bindExistingDirectory(
                    $0,
                    request: $1
                )
            },
        reviewableRowCatalogPublisher:
            @escaping @Sendable (
                GenotypeReviewableRowCatalogInputs,
                URL,
                @escaping @Sendable () throws -> Void
            ) throws -> GenotypeReviewableRowCatalogPublication = {
                try GenotypeReviewableRowCatalogPublisher().publish(
                    $0,
                    to: $1,
                    postPublicationAuthorityCheck: $2
                )
            }
    ) {
        self.condaManager = condaManager
        self.referenceImporter = referenceImporter
        self.fileRemover = fileRemover
        self.cleanupJournalObserver = cleanupJournalObserver
        self.workDirectoryMarkerBinder = workDirectoryMarkerBinder
        self.reviewableRowCatalogPublisher = reviewableRowCatalogPublisher
    }

    public func run(
        _ request: ONTBarcodeDemuxGenotypingRunRequest,
        progressHandler: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ONTBarcodeDemuxGenotypingResult {
        let runClock = ProvenanceRunClock()
        let runID = UUID()
        let processIdentity = try OwnedProcessIdentity.current()
        let outputParent = request.outputDirectory.deletingLastPathComponent().standardizedFileURL
        if let projectURL = request.projectURL,
           !Self.outputDirectory(request.outputDirectory, isInsideProject: projectURL) {
            // The run's work directory, its cleanup markers, and its
            // operation history are bound to the project, so an output
            // directory elsewhere cannot be honoured. Say so before any
            // directory is created instead of failing later on the marker
            // binding with an opaque owned-work-directory error.
            throw ONTBarcodeDemuxGenotypingError.outputDirectoryOutsideProject(
                outputDirectory: request.outputDirectory,
                projectURL: projectURL
            )
        }
        try FileManager.default.createDirectory(at: outputParent, withIntermediateDirectories: true)
        let projectRoot = (request.projectURL ?? outputParent).standardizedFileURL
        let lockURL = outputParent.appendingPathComponent(
            ".\(request.outputDirectory.lastPathComponent).amplicon-genotyping-run.lock"
        )
        let runLock = try OwnedRunLock.acquire(at: lockURL)
        defer {
            // However the run ended, its lock file is removed unless the
            // support workspace still carries an active marker that records
            // it: Manage Project Storage needs that lock to prove the
            // abandoned workspace is unlocked before offering to remove it.
            if Self.runLockFileStillNeeded(
                supportDirectory: request.outputDirectory
                    .appendingPathComponent(".amplicon-genotyping", isDirectory: true),
                projectRoot: projectRoot
            ) {
                runLock.release()
            } else {
                runLock.releaseRemovingLockFile()
            }
        }
        let resolvedMode = try resolveMode(for: request)
        let resolvedReadType = resolveReadType(for: request, mode: resolvedMode)
        progressHandler?(0.01, "Validating amplicon genotyping inputs.")
        for inputFASTQURL in request.inputFASTQURLs {
            guard FileManager.default.fileExists(atPath: inputFASTQURL.path) else {
                throw ONTBarcodeDemuxGenotypingError.missingInput(inputFASTQURL)
            }
        }
        if resolvedMode == .ontBarcodeDemux {
            guard let barcodeDefinitionsURL = request.barcodeDefinitionsURL else {
                throw ONTBarcodeDemuxGenotypingError.missingBarcodeDefinitionsForONT
            }
            guard FileManager.default.fileExists(atPath: barcodeDefinitionsURL.path) else {
                throw ONTBarcodeDemuxGenotypingError.missingBarcodeDefinitions(barcodeDefinitionsURL)
            }
        }
        _ = try resolveHaplotypeDefinitionSet(for: request)
        let failureScientificFASTQURLs = try request.inputFASTQURLs.flatMap {
            let resolved = try Self.resolveInputFASTQURLs(for: $0)
            guard !resolved.isEmpty else {
                throw ONTBarcodeDemuxGenotypingError.noFASTQSources($0)
            }
            return resolved
        }
        // The result bundle is filled in place, so it carries a run record
        // (AnalysisRunRecord) from the moment it exists and stays out of the
        // sidebar and analysis listings until this run succeeds. When the app
        // launched this run it already created the bundle with its own record
        // and removes it when its operation completes, so a live launcher's
        // record is left alone. A failed or cancelled run keeps the record
        // and stays hidden; nothing is removed here. An output directory
        // outside a project, or one already holding other content, is not
        // claimed (see AnalysesFolder.beginRunInOutputDirectory).
        let runRecordClaim = try AnalysesFolder.beginRunInOutputDirectory(
            request.outputDirectory,
            projectURL: request.projectURL,
            record: AnalysisRunRecord(
                analysisName: Self.workflowName(for: resolvedMode),
                command: request.argv.map(shellEscape).joined(separator: " "),
                startedAt: runClock.startedAt
            )
        )
        try FileManager.default.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)
        var runRecordCompleted = false
        defer {
            if !runRecordCompleted, runRecordClaim == .owned {
                AnalysisRunRecord.recordOutcome(
                    Task.isCancelled ? .cancelled : .failed,
                    in: request.outputDirectory
                )
            }
        }
        progressHandler?(0.04, "Preparing amplicon genotyping output workspace.")
        // AI haplotyping is
        // disabled (the owner found it unreliable) and every entry point is
        // unreachable, but every MCM-preset run still copied the AI
        // specialist prompt into artifacts/ai-haplotyping/prompts and hashed
        // it into provenance -- a needless step and reviewer confusion
        // ("was AI used here?") while the feature is off. Skip it while AI
        // haplotyping stays disabled.
        let supportDirectory = request.outputDirectory
            .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
        var failureCleanupDispositions: [AmpliconWorkDirectoryDisposition] = []
        var successfulCleanupPlan: GenotypingCleanupPlan?
        var reportArtifacts = GenotypePipelineReportArtifactOwnership()
        do {
        try FileManager.default.createDirectory(
            at: supportDirectory,
            withIntermediateDirectories: false
        )
        try workDirectoryMarkerBinder(
            supportDirectory,
            OwnedWorkDirectoryCreationRequest(
                projectURL: projectRoot,
                parentDirectoryURL: request.outputDirectory,
                prefix: ".amplicon-genotyping-",
                runID: runID,
                processIdentity: processIdentity,
                state: .active,
                lockRelativePath: Self.projectRelativePath(
                    lockURL,
                    projectRoot: projectRoot
                ),
                keepIntermediates: request.keepIntermediates,
                toolName: Self.analysisToolName(for: resolvedMode),
                toolVersion: WorkflowRun.currentAppVersion
            )
        )
        let scriptURL = supportDirectory.appendingPathComponent("filter-demux-retained-bam.py")
        try Self.writeFilterScript(to: scriptURL)

        progressHandler?(0.12, "Resolving reference and FASTQ inputs.")
        var reference = try await resolveReference(for: request)
        if let expectedSHA256 = request.lockedReferenceSHA256 {
            let actualSHA256 = try ProvenanceFileHasher.sha256(of: reference.referenceFASTAURL)
            guard actualSHA256 == expectedSHA256 else {
                throw ONTBarcodeDemuxGenotypingError.lockedReferenceDigestMismatch(
                    expected: expectedSHA256,
                    actual: actualSHA256
                )
            }
        }
        // Collapse identical reference sequences (including
        // reverse complements) to one representative before mapping, so
        // perfect reads are not split arbitrarily across tied copies.
        reference.duplicateCollapse = try GenotypeReferenceDuplicateCollapser.collapse(
            referenceFASTAURL: reference.referenceFASTAURL,
            outputDirectory: supportDirectory.appendingPathComponent("reference", isDirectory: true)
        )

        progressHandler?(0.18, "Resolving managed minimap2, samtools, pysam, and openpyxl tools.")
        let minimap2URL = try await condaManager.toolPath(name: "minimap2", environment: "minimap2")
        let samtoolsURL = try await condaManager.toolPath(name: "samtools", environment: "samtools")
        let pythonURL = try await condaManager.toolPath(name: "python", environment: "pysam")
        let reportPythonURL = try await condaManager.toolPath(name: "python", environment: "openpyxl")

        progressHandler?(0.22, "Preparing platform-specific read inputs.")
        let inputPlan = try await prepareInputPlan(
            request: request,
            resolvedMode: resolvedMode,
            supportDirectory: supportDirectory,
            pythonURL: pythonURL,
            progressHandler: progressHandler
        )
        let inputSnapshot = inputPlan.inputSnapshot
        let mappingInputFASTQURLs = inputPlan.mappingFASTQURLs
        guard !mappingInputFASTQURLs.isEmpty else {
            throw ONTBarcodeDemuxGenotypingError.noFASTQSources(request.inputFASTQURL)
        }

        progressHandler?(0.25, "Mapping amplicon reads with minimap2.")
        let mapping = try await runMapping(
            request: request,
            resolvedMode: resolvedMode,
            referenceFASTAURL: reference.mappingReferenceFASTAURL,
            inputFASTQURLs: mappingInputFASTQURLs,
            illuminaPreparation: inputPlan.illuminaPreparation,
            minimap2URL: minimap2URL,
            samtoolsURL: samtoolsURL
        )

        progressHandler?(0.58, "Filtering retained full-reference alignments and assigning samples.")
        let filter = try await runFilter(
            request: request,
            resolvedMode: resolvedMode,
            referenceFASTAURL: reference.mappingReferenceFASTAURL,
            referenceAmbiguityGroupsURL: reference.duplicateCollapse?.groupsJSONURL,
            barcodeDefinitionsURL: inputSnapshot.barcodeDefinitionsURL,
            demuxManifestURL: inputSnapshot.demuxManifestURL,
            requireBothEndSoftclips: inputPlan.illuminaPreparation?.requiresBothEndSoftclips
                ?? (resolvedMode == .ontBarcodeDemux),
            scriptURL: scriptURL,
            pythonURL: pythonURL
        )
        if filter.stats.totalInputReads <= 0 || filter.stats.retainedUniquePercentOfTotalReads == nil {
            // The genotypes do not depend on the denominator, so finish the
            // run and say the percentage is unavailable rather than failing.
            progressHandler?(
                0.59,
                """
                Warning: the run's input \(filter.stats.totalInputReadsUnit ?? "read") count is \(filter.stats.totalInputReads), \
                so the retained percentage is not available. Genotypes are unaffected.
                """
            )
        }
        if let notCalled = filter.stats.notCalledGenotypeRows, notCalled > 0 {
            progressHandler?(0.59, Self.notCalledRowsMessage(count: notCalled, minSupport: request.minSupport))
        }

        let finalizedResult: ONTBarcodeDemuxGenotypingResult
        let preserveRetainedEvidence: Bool
        do {
            progressHandler?(0.76, "Writing retained-demux genotype summaries.")
            try copyFilterOutput(
                from: request.outputDirectory.appendingPathComponent("\(request.outputName).retained_demux_genotypes.csv"),
                to: request.reportCSVURL
            )
            try copyFilterOutput(
                from: request.outputDirectory.appendingPathComponent("\(request.outputName).retained_demux_samples.csv"),
                to: request.sampleSummaryCSVURL
            )
            try copyFilterOutput(
                from: request.outputDirectory.appendingPathComponent("\(request.outputName).retained_demux_stats.json"),
                to: request.statsJSONURL
            )
            try annotateStatsJSONWithInputPreparation(
                statsJSONURL: request.statsJSONURL,
                illuminaPreparation: inputPlan.illuminaPreparation
            )
            let scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?
            if resolvedMode == .illuminaPaired {
                progressHandler?(0.78, "Publishing genotyping evidence and provisional exon 2 sequences.")
                scientificArtifactPublication =
                    try AmpliconGenotypeScientificArtifactPublisher().publish(
                        reportCSVURL: request.reportCSVURL,
                        referenceFASTAURL: reference.referenceFASTAURL,
                        retainedBAMURL: request.retainedBAMURL,
                        retainedBAIURL: request.retainedBAIURL,
                        outputDirectoryURL: request.outputDirectory
                    )
            } else {
                scientificArtifactPublication = nil
            }

            progressHandler?(0.80, "Applying selected haplotype definition.")
            let haplotypeAnalysis = try writeHaplotypeAnalysisIfRequested(
                request: request,
                supportDirectory: supportDirectory,
                generatedAt: Date(), reportArtifacts: &reportArtifacts
            )

            let referenceRecordStoreSnapshot = try await GenotypeReferenceRecordStoreSnapshot.publish(
                fromReferenceBundle: reference.sourceReferenceBundleURL ?? request.referenceSourceURL,
                toResultBundle: request.outputDirectory
            )
            let reviewableRowCatalogPublication =
                try publishReviewableRowCatalogIfNeeded(
                    request: request,
                    resolvedMode: resolvedMode,
                    reference: reference,
                    scientificArtifactPublication: scientificArtifactPublication
                )
            let reportManifest = try makeBundleManifest(request: request, resolvedMode: resolvedMode,
                provenanceURL: request.provenanceURL, referenceRecordStore: referenceRecordStoreSnapshot?.info,
                scientificArtifactPublication: scientificArtifactPublication,
                reviewableRowCatalogPublication: reviewableRowCatalogPublication, completedAt: Date())
            progressHandler?(0.84, "Writing Excel genotype report.")
            let report = try await runReport(request: request, manifest: reportManifest,
                analysis: haplotypeAnalysis, catalog: reviewableRowCatalogPublication?.document, pythonURL: reportPythonURL, reportArtifacts: &reportArtifacts)
            let reportScriptURL = report.export.snapshotURL.deletingLastPathComponent().appendingPathComponent("renderer.py")
            let completedAt = runClock.now
            progressHandler?(0.93, "Writing reproducibility provenance and bundle manifest.")
            let provenanceURL = try writeProvenance(
                request: request,
                resolvedMode: resolvedMode,
                resolvedReadType: resolvedReadType,
                reference: reference,
                inputFASTQURLs: inputPlan.originalInputFASTQURLs,
                mappingInputFASTQURLs: mappingInputFASTQURLs,
                demuxManifestURL: inputPlan.manifestURL,
                inputSnapshot: inputSnapshot,
                illuminaPreparation: inputPlan.illuminaPreparation,
                inputReads: inputPlan.inputReads,
                scriptURL: scriptURL,
                reportScriptURL: reportScriptURL,
                minimap2URL: minimap2URL,
                samtoolsURL: samtoolsURL,
                pythonURL: pythonURL,
                reportPythonURL: reportPythonURL,
                mapping: mapping,
                filter: filter,
                report: report,
                haplotypeAnalysis: haplotypeAnalysis,
                referenceRecordStoreSnapshot: referenceRecordStoreSnapshot,
                scientificArtifactPublication: scientificArtifactPublication,
                reviewableRowCatalogPublication: reviewableRowCatalogPublication,
                startedAt: runClock.startedAt,
                completedAt: completedAt
            )
            try writeBundleManifest(
                request: request,
                resolvedMode: resolvedMode,
                provenanceURL: provenanceURL,
                referenceRecordStore: referenceRecordStoreSnapshot?.info,
                scientificArtifactPublication: scientificArtifactPublication,
                reviewableRowCatalogPublication: reviewableRowCatalogPublication,
                completedAt: completedAt
            )
            preserveRetainedEvidence = scientificArtifactPublication != nil
            finalizedResult = ONTBarcodeDemuxGenotypingResult(
                outputDirectory: request.outputDirectory,
                mappingBAMURL: request.mappingBAMURL,
                mappingBAIURL: request.mappingBAIURL,
                retainedBAMURL: request.retainedBAMURL,
                retainedBAIURL: request.retainedBAIURL,
                reportCSVURL: request.reportCSVURL,
                sampleSummaryCSVURL: request.sampleSummaryCSVURL,
                statsJSONURL: request.statsJSONURL,
                haplotypeAnalysisURL: haplotypeAnalysis == nil ? nil : request.haplotypeAnalysisURL,
                workbookURL: request.workbookURL,
                reportProvenanceURL: request.reportProvenanceURL,
                provenanceURL: provenanceURL,
                referenceFASTAURL: reference.referenceFASTAURL,
                sourceReferenceBundleURL: reference.sourceReferenceBundleURL,
                totalInputReads: filter.stats.totalInputReads,
                retainedUniqueReads: filter.stats.retainedUniqueReads,
                retainedUniquePercentOfTotalReads: filter.stats.retainedUniquePercentOfTotalReads,
                assignedUniqueRetainedReads: filter.stats.assignedUniqueRetainedReads,
                unassignedUniqueRetainedReads: filter.stats.unassignedUniqueRetainedReads
            )
        } catch {
            var reportedError: Error = error
            let reportDispositions = reportArtifacts.rollback(remover: fileRemover)
            failureCleanupDispositions.append(contentsOf: reportDispositions)
            if let failure = reportDispositions.first(where: { $0.error != nil }) {
                reportedError = ONTBarcodeDemuxGenotypingError.reportFailed(status: 1,
                    stderr: "\(error.localizedDescription); report artifact rollback failed: \(failure.error ?? failure.path)")
            }
            if resolvedMode == .illuminaPaired {
                let dispositions = rollbackScientificOutputsAfterFinalizationFailure(
                    request: request,
                    mapping: mapping,
                    preserveReviewableRowCatalog:
                        error is GenotypeReviewableRowCatalogPublicationFailure
                )
                failureCleanupDispositions.append(contentsOf: dispositions)
                let cleanupFailures = dispositions.filter { $0.error != nil }
                if !cleanupFailures.isEmpty {
                    let details = cleanupFailures.map {
                        "\($0.path): \($0.error ?? "unknown cleanup error")"
                    }.joined(separator: "; ")
                    reportedError = ONTBarcodeDemuxGenotypingError.reportFailed(
                        status: 1,
                        stderr:
                            "\(error.localizedDescription); scientific-output rollback cleanup failed: \(details)"
                    )
                }
            }
            if let failure =
                error as? GenotypeReviewableRowCatalogPublicationFailure {
                do {
                    try ProvenanceWriter().write(
                        failure.provenance,
                        to: request.outputDirectory
                    )
                } catch let provenanceError {
                    throw ONTBarcodeDemuxGenotypingError.reportFailed(
                        status: 1,
                        stderr:
                            "\(reportedError.localizedDescription); failed-run provenance also could not be written (\(provenanceError.localizedDescription))."
                    )
                }
            }
            throw reportedError
        }

        progressHandler?(0.97, "Removing regenerable alignment intermediates.")
        let cleanupPlan = try beginSuccessfulCleanupJournal(
            runID: runID,
            projectRoot: projectRoot,
            request: request,
            mapping: mapping,
            preserveRetainedEvidence: preserveRetainedEvidence,
            supportDirectory: supportDirectory
        )
        successfulCleanupPlan = cleanupPlan
        let alignmentDispositions = cleanupGeneratedAlignmentIntermediates(
            for: request,
            mapping: mapping,
            preserveRetainedEvidence: preserveRetainedEvidence,
            cleanupPlan: cleanupPlan
        )
        failureCleanupDispositions.append(contentsOf: alignmentDispositions)
        if let cleanupFailure = alignmentDispositions.first(where: {
            $0.error != nil
        }) {
            throw ONTBarcodeDemuxGenotypingError.reportFailed(
                status: 1,
                stderr:
                    "Automatic intermediate cleanup failed for "
                    + "\(cleanupFailure.path): "
                    + "\(cleanupFailure.error ?? "unknown cleanup error")"
            )
        }
        let supportPath = supportDirectory.standardizedFileURL.path
        if request.keepIntermediates {
            failureCleanupDispositions.append(
                identityBoundRetainedDisposition(
                    plan: cleanupPlan,
                    url: supportDirectory
                ) { detachedURL in
                    try OwnedWorkDirectoryMarkerStore.transition(
                        detachedURL,
                        expectedProjectURL: projectRoot,
                        expectedRunID: runID,
                        to: .completed
                    )
                }
            )
        } else {
            let disposition = identityBoundRemovalDisposition(
                plan: cleanupPlan,
                url: supportDirectory,
                successDisposition: "removed"
            ) { detachedURL in
                try OwnedWorkDirectoryMarkerStore.transition(
                    detachedURL,
                    expectedProjectURL: projectRoot,
                    expectedRunID: runID,
                    to: .completed
                )
                try fileRemover(detachedURL)
            }
            failureCleanupDispositions.append(disposition)
            if let error = disposition.error {
                throw ONTBarcodeDemuxGenotypingError.reportFailed(
                    status: 1,
                    stderr:
                        "Automatic support-directory cleanup failed for "
                        + "\(supportPath): \(error)"
                )
            }
        }
        try appendSuccessfulCleanupDisposition(
            runID: runID,
            projectRoot: projectRoot,
            outputBundleURL: request.outputDirectory,
            dispositions: failureCleanupDispositions
        )
        progressHandler?(0.98, "Finalizing amplicon genotyping outputs.")
        // Last step: the finished bundle may now appear in the sidebar.
        if let runRecordClaim {
            AnalysisRunRecord.completeRun(runRecordClaim, in: request.outputDirectory)
        }
        runRecordCompleted = true
        return finalizedResult
        } catch let journalError as GenotypingCleanupJournalError {
            throw journalError
        } catch {
            throw recordFailedRunAndCleanupSupportDirectory(
                originalError: error,
                request: request,
                runID: runID,
                projectRoot: projectRoot,
                supportDirectory: supportDirectory,
                runClock: runClock,
                resolvedMode: resolvedMode,
                resolvedReadType: resolvedReadType,
                failureScientificFASTQURLs: failureScientificFASTQURLs,
                cleanupPlan: successfulCleanupPlan,
                additionalDispositions: failureCleanupDispositions,
                reportArtifacts: reportArtifacts
            )
        }
    }

    private static func projectRelativePath(_ url: URL, projectRoot: URL) -> String? {
        // Physical paths, so /tmp and /private/tmp spellings agree.
        guard let relative = CanonicalFilePath.relativePath(of: url, within: projectRoot),
              !relative.isEmpty else { return nil }
        return relative
    }

    /// Whether the run lock file must stay: the support workspace is still
    /// on disk with an active ownership marker (its cleanup did not finish).
    static func runLockFileStillNeeded(supportDirectory: URL, projectRoot: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: supportDirectory.path, isDirectory: &isDirectory) else {
            return false
        }
        guard isDirectory.boolValue,
              let marker = try? OwnedWorkDirectoryMarkerStore.load(
                  from: supportDirectory,
                  expectedProjectURL: projectRoot
              ) else {
            return true
        }
        return marker.state == .active
    }

    /// True when `outputDirectory` is the project itself or below it, so the
    /// run's project-bound work directory can live there. `--project X
    /// --output-dir <outside X>` is refused up front with
    /// ``ONTBarcodeDemuxGenotypingError/outputDirectoryOutsideProject(outputDirectory:projectURL:)``.
    public static func outputDirectory(_ outputDirectory: URL, isInsideProject projectURL: URL) -> Bool {
        // Physical paths (CanonicalFilePath): `--project /tmp/X --output-dir
        // /private/tmp/X/run` names a directory inside the project.
        CanonicalFilePath.isPath(outputDirectory, within: projectURL)
    }

    private func recordFailedRunAndCleanupSupportDirectory(
        originalError: Error,
        request: ONTBarcodeDemuxGenotypingRunRequest,
        runID: UUID,
        projectRoot: URL,
        supportDirectory: URL,
        runClock: ProvenanceRunClock,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType,
        failureScientificFASTQURLs: [URL],
        cleanupPlan: GenotypingCleanupPlan?,
        additionalDispositions: [AmpliconWorkDirectoryDisposition],
        reportArtifacts: GenotypePipelineReportArtifactOwnership
    ) -> Error {
        let historyWriter = ProjectOperationHistoryWriter(
            projectURL: projectRoot
        )
        var reportedError: Error = originalError
        do {
            try writeCompactFailureHistory(
                request: request,
                runID: runID,
                projectRoot: projectRoot,
                runClock: runClock,
                resolvedMode: resolvedMode,
                resolvedReadType: resolvedReadType,
                failureScientificFASTQURLs: failureScientificFASTQURLs,
                error: originalError,
                reportArtifacts: reportArtifacts
            )
        } catch let preparationError as AmpliconFailureProvenancePreparationError {
            reportedError = ONTBarcodeDemuxGenotypingError.reportFailed(
                status: 1,
                stderr:
                    "\(originalError.localizedDescription); "
                    + "\(preparationError.localizedDescription)"
            )
            do {
                let receipt = try failureProvenancePreparationReceiptData(
                    request: request,
                    runID: runID,
                    runClock: runClock,
                    resolvedMode: resolvedMode,
                    resolvedReadType: resolvedReadType,
                    originalError: originalError,
                    preparationError: preparationError
                )
                let cleanupPlanURL = historyWriter.operationDirectoryURL(
                    for: runID
                ).appendingPathComponent(
                    GenotypingCleanupJournal.planPayloadName
                )
                if FileManager.default.fileExists(
                    atPath: cleanupPlanURL.path
                ) {
                    try historyWriter.append(
                        receipt,
                        named:
                            "failure-provenance-preparation-error.json",
                        toOperation: runID
                    )
                } else {
                    _ = try historyWriter.createOperation(
                        operationID: runID,
                        payloads: [
                            "failure-provenance-preparation-error.json":
                                receipt,
                        ]
                    )
                }
            } catch {
                return ONTBarcodeDemuxGenotypingError.reportFailed(
                    status: 1,
                    stderr:
                        "\(reportedError.localizedDescription); incomplete "
                        + "failure-provenance preparation receipt could not be "
                        + "durably published (\(error.localizedDescription)); "
                        + "retained current-run support directory: "
                        + supportDirectory.standardizedFileURL.path
                )
            }
        } catch {
            return ONTBarcodeDemuxGenotypingError.reportFailed(
                status: 1,
                stderr:
                    "\(originalError.localizedDescription); failed-run provenance could not be durably published (\(error.localizedDescription)); retained current-run support directory: \(supportDirectory.standardizedFileURL.path)"
            )
        }

        let supportPath = supportDirectory.standardizedFileURL.path
        var supportDisposition = AmpliconWorkDirectoryDisposition(
            path: supportPath,
            disposition: "already-removed",
            error: nil
        )
        if FileManager.default.fileExists(atPath: supportPath)
            || cleanupPlan?.entry(for: supportDirectory) != nil {
            if let cleanupPlan {
                if request.keepIntermediates {
                    supportDisposition = identityBoundRetainedDisposition(
                        plan: cleanupPlan,
                        url: supportDirectory
                    ) { detachedURL in
                        try OwnedWorkDirectoryMarkerStore.transition(
                            detachedURL,
                            expectedProjectURL: projectRoot,
                            expectedRunID: runID,
                            to: .failed
                        )
                    }
                } else {
                    supportDisposition = identityBoundRemovalDisposition(
                        plan: cleanupPlan,
                        url: supportDirectory,
                        successDisposition: "removed"
                    ) { detachedURL in
                        try OwnedWorkDirectoryMarkerStore.transition(
                            detachedURL,
                            expectedProjectURL: projectRoot,
                            expectedRunID: runID,
                            to: .failed
                        )
                        try fileRemover(detachedURL)
                    }
                }
            } else {
                do {
                    let marker = try OwnedWorkDirectoryMarkerStore.load(
                        from: supportDirectory,
                        expectedProjectURL: projectRoot
                    )
                    if marker.state == .active {
                        try OwnedWorkDirectoryMarkerStore.transition(
                            supportDirectory,
                            expectedProjectURL: projectRoot,
                            expectedRunID: runID,
                            to: .failed
                        )
                    }
                    if request.keepIntermediates {
                        supportDisposition = .init(
                            path: supportPath,
                            disposition: "retained-by-request",
                            error: nil
                        )
                    } else {
                        try fileRemover(supportDirectory)
                        supportDisposition = .init(
                            path: supportPath,
                            disposition: "removed",
                            error: nil
                        )
                    }
                } catch {
                    supportDisposition = .init(
                        path: supportPath,
                        disposition: "retained-cleanup-failed",
                        error: error.localizedDescription
                    )
                }
            }
        }

        let dispositions = additionalDispositions + [supportDisposition]
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(
                AmpliconWorkDirectoryDispositionEnvelope(
                    schemaVersion: 1,
                    runID: runID,
                    entries: dispositions
                )
            )
            try historyWriter.append(
                data,
                named: "cleanup-disposition.json",
                toOperation: runID
            )
        } catch {
            return ONTBarcodeDemuxGenotypingError.reportFailed(
                status: 1,
                stderr:
                    "\(reportedError.localizedDescription); cleanup disposition for \(supportPath) could not be durably appended (\(error.localizedDescription))"
            )
        }

        let cleanupFailures = dispositions.filter { $0.error != nil }
        if !cleanupFailures.isEmpty {
            let details = cleanupFailures.map {
                "\($0.path): \($0.error ?? "unknown cleanup error")"
            }.joined(separator: "; ")
            return ONTBarcodeDemuxGenotypingError.reportFailed(
                status: 1,
                stderr:
                    "\(reportedError.localizedDescription); current-run cleanup failed: \(details)"
            )
        }
        return reportedError
    }

    private func failureProvenancePreparationReceiptData(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        runID: UUID,
        runClock: ProvenanceRunClock,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType,
        originalError: Error,
        preparationError: AmpliconFailureProvenancePreparationError
    ) throws -> Data {
        let completedAt = runClock.now
        let payload: [String: Any] = [
            "schemaVersion": 1,
            "kind": "incomplete-failure-provenance-preparation",
            "runID": runID.uuidString.lowercased(),
            "workflowName": Self.workflowName(for: resolvedMode),
            "workflowVersion": "1",
            "toolName": "lungfish fastq genotype",
            "toolVersion": WorkflowRun.currentAppVersion,
            "argv": request.argv,
            "durableReplayArgv": request.argv,
            "reproducibleCommand":
                request.argv.map(shellEscape).joined(separator: " "),
            "resolvedOptions": failureResolvedOptions(
                request: request,
                resolvedMode: resolvedMode,
                resolvedReadType: resolvedReadType
            ),
            "resolvedDefaults": failureResolvedDefaults(),
            "runtimeIdentity": [
                "executablePath": CommandLine.arguments.first
                    ?? CLICommandIdentity.executableName,
                "operatingSystem":
                    ProcessInfo.processInfo.operatingSystemVersionString,
                "processIdentifier":
                    ProcessInfo.processInfo.processIdentifier,
                "condaRoot": condaManager.rootPrefix.path,
                "condaEnvironments": [
                    "minimap2", "samtools", "pysam", "openpyxl",
                ],
            ],
            "inputPath": preparationError.inputPath,
            "output": request.outputDirectory.path,
            "preparationError": preparationError.localizedDescription,
            "originalError": originalError.localizedDescription,
            "startedAt": ISO8601DateFormatter().string(from: runClock.startedAt),
            "completedAt": ISO8601DateFormatter().string(from: completedAt),
            "wallTimeSeconds": completedAt.timeIntervalSince(runClock.startedAt),
            "exitStatus": 1,
            "stderr": [
                originalError.localizedDescription,
                preparationError.localizedDescription,
            ].joined(separator: "\n"),
        ]
        return try JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys]
        )
    }

    private func failureScientificInputDescriptors(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        failureScientificFASTQURLs: [URL]
    ) throws -> [[String: Any]] {
        let canonicalProvenanceURL = request.outputDirectory
            .appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let authoritativeDescriptors: [String: ProvenanceFileDescriptor]
        do {
            let envelope = try ProvenanceEnvelopeReader.load(
                from: request.outputDirectory
            )
            authoritativeDescriptors = (envelope?.files ?? []).reduce(
                into: [:]
            ) { result, descriptor in
                guard descriptor.checksumSHA256 != nil,
                      descriptor.fileSize != nil else {
                    return
                }
                let path = URL(fileURLWithPath: descriptor.path)
                    .standardizedFileURL.path
                result[path] = result[path] ?? descriptor
            }
        } catch {
            throw AmpliconFailureProvenancePreparationError(
                inputPath: canonicalProvenanceURL.path,
                operation: "load authoritative scientific-input descriptors",
                underlyingDescription: error.localizedDescription
            )
        }
        var candidates = failureScientificFASTQURLs.map { ($0, "input") }

        let referenceURL: URL
        if let bundledReference = MHCAmpliconReferenceBundle.referenceFASTAURL(
            in: request.referenceSourceURL
        ) {
            referenceURL = bundledReference
        } else if let primaryReference = SequenceInputResolver
            .resolvePrimarySequenceURL(for: request.referenceSourceURL) {
            referenceURL = primaryReference
        } else {
            referenceURL = request.referenceSourceURL
        }
        candidates.append((referenceURL, "reference"))
        for url in [
            request.barcodeDefinitionsURL,
            request.demuxManifestURL,
        ].compactMap({ $0 }) {
            candidates.append((url, "input"))
        }

        var seen = Set<String>()
        return try candidates.compactMap { candidate in
            let url = candidate.0.standardizedFileURL
            guard seen.insert(url.path).inserted else { return nil }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(
                atPath: url.path,
                isDirectory: &isDirectory
            ), !isDirectory.boolValue else {
                throw AmpliconFailureProvenancePreparationError(
                    inputPath: url.path,
                    operation: "locate required scientific input",
                    underlyingDescription: "file is missing or is not a regular file"
                )
            }
            do {
                let descriptor = try failureFileDescriptor(
                    url,
                    role: candidate.1
                )
                if let authoritative = authoritativeDescriptors[url.path],
                   (
                       descriptor["sha256"] as? String
                           != authoritative.checksumSHA256
                           || descriptor["fileSize"] as? UInt64
                               != authoritative.fileSize
                   ) {
                    throw AmpliconFailureProvenancePreparationError(
                        inputPath: url.path,
                        operation:
                            "verify scientific input against the finalized "
                            + "provenance authority",
                        underlyingDescription:
                            "the file changed after the successful provenance "
                            + "snapshot"
                    )
                }
                return descriptor
            } catch let preparationError
                as AmpliconFailureProvenancePreparationError {
                throw preparationError
            } catch {
                throw AmpliconFailureProvenancePreparationError(
                    inputPath: url.path,
                    operation: "hash required scientific input",
                    underlyingDescription: error.localizedDescription
                )
            }
        }
    }

    private func failureScientificOutputDescriptors(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) throws -> [[String: Any]] {
        let canonicalProvenanceURL = request.outputDirectory
            .appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let sequenceDirectory = request.outputDirectory.appendingPathComponent(
            "artifacts/sequences",
            isDirectory: true
        )
        let candidates = [
            request.retainedBAMURL,
            request.retainedBAIURL,
            request.reportCSVURL,
            request.sampleSummaryCSVURL,
            request.statsJSONURL,
            request.workbookURL,
            request.reportProvenanceURL,
            request.haplotypeAnalysisURL,
            request.specialistPromptSnapshotURL,
            request.provenanceURL,
            canonicalProvenanceURL,
            ProvenanceSigningConfiguration.signatureURL(
                for: canonicalProvenanceURL
            ),
            ProvenanceSigningConfiguration.publicKeyURL(
                for: canonicalProvenanceURL
            ),
            ONTGenotypeResultBundle.manifestURL(in: request.outputDirectory),
            request.outputDirectory.appendingPathComponent(
                GenotypeReferenceRecordStoreSnapshot.relativeDatabasePath
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.json"
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.fasta"
            ),
            request.outputDirectory.appendingPathComponent(
                "artifacts/projections/genotype-reviewable-rows.json"
            ),
        ]
        var seen = Set<String>()
        return try candidates.compactMap { candidate in
            let url = candidate.standardizedFileURL
            guard seen.insert(url.path).inserted else { return nil }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(
                atPath: url.path,
                isDirectory: &isDirectory
            ), !isDirectory.boolValue else {
                return nil
            }
            return try failureFileDescriptor(url, role: "output")
        }
    }

    private func failureFileDescriptor(
        _ url: URL,
        role: String
    ) throws -> [String: Any] {
        [
            "path": url.standardizedFileURL.path,
            "role": role,
            "fileSize": try ProvenanceFileHasher.fileSize(of: url),
            "sha256": try ProvenanceFileHasher.sha256(of: url),
        ]
    }

    private func failureResolvedOptions(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType
    ) -> [String: Any] {
        let resultWorkflowKind = Self.resolvedResultWorkflowKind(
            for: request,
            resolvedMode: resolvedMode
        )
        let resultWorkflowMode = Self.resolvedResultWorkflowMode(
            for: request,
            resolvedMode: resolvedMode
        )
        return [
            "inputFASTQs": request.inputFASTQURLs.map(\.path),
            "referenceSource": request.referenceSourceURL.path,
            "barcodeDefinitions":
                request.barcodeDefinitionsURL?.path as Any? ?? NSNull(),
            "outputDirectory": request.outputDirectory.path,
            "outputName": request.outputName,
            "demuxManifest":
                request.demuxManifestURL?.path as Any? ?? NSNull(),
            "analysisName": request.analysisName,
            "project": request.projectURL?.path as Any? ?? NSNull(),
            "threads": request.threads,
            "sortThreads": request.sortThreads,
            "minSupport": request.minSupport,
            "keepIntermediates": request.keepIntermediates,
            "haplotypeDropoutSampleFraction":
                request.haplotypeDropoutSampleFraction as Any? ?? NSNull(),
            "haplotypeDropoutLocusFraction":
                request.haplotypeDropoutLocusFraction as Any? ?? NSNull(),
            "haplotypeDropoutLocusFractionOverrides":
                request.haplotypeDropoutLocusFractionOverrides,
            "haplotypeAssayID":
                request.haplotypeAssayID as Any? ?? NSNull(),
            "haplotypeSpeciesCode":
                request.haplotypeSpeciesCode as Any? ?? NSNull(),
            "haplotypeDefinitionScope":
                request.haplotypeDefinitionScope?.rawValue as Any? ?? NSNull(),
            "haplotypeDefinitionSetID":
                request.haplotypeDefinitionSetID as Any? ?? NSNull(),
            "presetID": request.presetID as Any? ?? NSNull(),
            "presetVersion": request.presetVersion as Any? ?? NSNull(),
            "lockedReferenceSHA256":
                request.lockedReferenceSHA256 as Any? ?? NSNull(),
            "extraArguments": request.extraArguments,
            "mode": request.mode.rawValue,
            "resolvedMode": resolvedMode.rawValue,
            "readType": request.readType.rawValue,
            "resolvedReadType": resolvedReadType.rawValue,
            "resultWorkflowKind": resultWorkflowKind?.rawValue as Any? ?? NSNull(),
            "resultWorkflowMode": resultWorkflowMode?.rawValue as Any? ?? NSNull(),
            "aiSpecialistPresetID":
                request.aiSpecialistPresetID as Any? ?? NSNull(),
        ]
    }

    private func failureResolvedDefaults() -> [String: Any] {
        [
            "inputFASTQs": [],
            "referenceSource": NSNull(),
            "barcodeDefinitions": NSNull(),
            "outputDirectory": NSNull(),
            "outputName": "amplicon-genotyping",
            "demuxManifest": NSNull(),
            "analysisName": "amplicon-genotyping",
            "project": NSNull(),
            "threads": max(1, ProcessInfo.processInfo.activeProcessorCount),
            "sortThreads": 4,
            "minSupport": 1,
            "keepIntermediates": false,
            "haplotypeDropoutSampleFraction": NSNull(),
            "haplotypeDropoutLocusFraction": NSNull(),
            "haplotypeDropoutLocusFractionOverrides": [:],
            "haplotypeAssayID": NSNull(),
            "haplotypeSpeciesCode": NSNull(),
            "haplotypeDefinitionScope": NSNull(),
            "haplotypeDefinitionSetID": NSNull(),
            "presetID": NSNull(),
            "presetVersion": NSNull(),
            "lockedReferenceSHA256": NSNull(),
            "extraArguments": [],
            "mode": AmpliconGenotypingMode.auto.rawValue,
            "resolvedMode": AmpliconGenotypingMode.auto.rawValue,
            "readType": AmpliconGenotypingReadType.auto.rawValue,
            "resolvedReadType": AmpliconGenotypingReadType.auto.rawValue,
            "resultWorkflowKind": NSNull(),
            "resultWorkflowMode": NSNull(),
            "aiSpecialistPresetID": NSNull(),
        ]
    }

    private func writeCompactFailureHistory(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        runID: UUID,
        projectRoot: URL,
        runClock: ProvenanceRunClock,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType,
        failureScientificFASTQURLs: [URL],
        error: Error,
        reportArtifacts: GenotypePipelineReportArtifactOwnership
    ) throws {
        let completedAt = runClock.now
        let inputs = try failureScientificInputDescriptors(
            for: request,
            failureScientificFASTQURLs: failureScientificFASTQURLs
        )
        let reportInventory = reportArtifacts.failureInventory()
        let outputs = try failureScientificOutputDescriptors(for: request) + reportInventory.outputs
        let resolvedOptions = failureResolvedOptions(
            request: request,
            resolvedMode: resolvedMode,
            resolvedReadType: resolvedReadType
        )
        let resolvedDefaults = failureResolvedDefaults()
        let payload: [String: Any] = [
            "schemaVersion": 1,
            "runID": runID.uuidString.lowercased(),
            "toolName": "lungfish fastq genotype",
            "toolVersion": WorkflowRun.currentAppVersion,
            "workflowName": Self.workflowName(for: resolvedMode),
            "workflowVersion": "1",
            "argv": request.argv,
            "durableReplayArgv": request.argv,
            "reproducibleCommand": request.argv.map(shellEscape).joined(separator: " "),
            "resolvedOptions": resolvedOptions,
            "resolvedDefaults": resolvedDefaults,
            "runtimeIdentity": [
                "executablePath": CommandLine.arguments.first
                    ?? CLICommandIdentity.executableName,
                "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
                "processIdentifier": ProcessInfo.processInfo.processIdentifier,
                "condaRoot": condaManager.rootPrefix.path,
                "condaEnvironments": [
                    "minimap2",
                    "samtools",
                    "pysam",
                    "openpyxl",
                ],
            ],
            "inputs": inputs,
            "files": inputs + outputs,
            "outputs": outputs,
            "reportArtifactDiagnostics": reportInventory.diagnostics,
            "output": request.outputDirectory.path,
            "startedAt": ISO8601DateFormatter().string(from: runClock.startedAt),
            "completedAt": ISO8601DateFormatter().string(from: completedAt),
            "wallTimeSeconds": completedAt.timeIntervalSince(runClock.startedAt),
            "exitStatus": 1,
            "stderr": error.localizedDescription,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys]
        )
        let writer = ProjectOperationHistoryWriter(projectURL: projectRoot)
        let cleanupPlanURL = writer.operationDirectoryURL(
            for: runID
        ).appendingPathComponent(GenotypingCleanupJournal.planPayloadName)
        if FileManager.default.fileExists(atPath: cleanupPlanURL.path) {
            try writer.append(
                data,
                named: "failure-provenance.json",
                toOperation: runID
            )
        } else {
            _ = try writer.createOperation(
                operationID: runID,
                payloads: ["failure-provenance.json": data]
            )
        }
    }

    private struct ReferenceResolution {
        let referenceFASTAURL: URL
        let sourceReferenceBundleURL: URL?
        /// Identical-sequence collapse applied before mapping.
        var duplicateCollapse: GenotypeReferenceDuplicateCollapser.Collapse? = nil

        /// FASTA that minimap2 and the filter see: the collapsed copy when the
        /// reference had duplicate sequences, otherwise the original.
        var mappingReferenceFASTAURL: URL {
            duplicateCollapse?.mappingReferenceFASTAURL ?? referenceFASTAURL
        }
    }

    private struct SmallInputSnapshot {
        let barcodeDefinitionsURL: URL
        let demuxManifestURL: URL
        let stagedInputURLs: [URL]
    }

    private struct InputPlan {
        let mappingFASTQURLs: [URL]
        let originalInputFASTQURLs: [URL]
        let manifestURL: URL
        let inputSnapshot: SmallInputSnapshot
        let illuminaPreparation: IlluminaPreparation?
        var inputReads: [GenotypingInputReads] = []
    }

    private struct IlluminaPreparation {
        let mode: AmpliconGenotypingMode
        let sampleManifestURL: URL
        let sampleDefinitionsURL: URL
        let samples: [IlluminaSampleInput]
        let sourceFASTQURLs: [URL]
        let mappingFASTQURLs: [URL]
        let requiresBothEndSoftclips: Bool
        let pairMerge: PairMergeProvenance
    }

    /// Whether this run merged read pairs itself, and with what outcome.
    ///
    /// A run-time merge means the inputs were imported without the Illumina
    /// Amplicon Merge recipe. That is a materially different provenance from a
    /// bundle merged at import, and the difference decides whether the DRB loci
    /// could be genotyped at all, so it has to survive the run rather than only
    /// appear in the progress feed. The same record is written into the sample
    /// manifest, the durable stats JSON, and the provenance envelope so no two
    /// artifacts can disagree.
    private struct PairMergeProvenance {
        let mergedSampleCount: Int
        let totalSampleCount: Int
        let mergedFragments: Int
        let unmergedReads: Int
        let mergedSamples: [[String: Any]]

        var performed: Bool { mergedSampleCount > 0 }

        init(samples: [IlluminaSampleInput]) {
            // Pair the sample with its outcome up front so the per-sample rows
            // below carry plain values: JSONSerialization throws on a wrapped
            // Optional, and this record must never be the thing that fails a run.
            let merged = samples.compactMap { sample -> (IlluminaSampleInput, IlluminaAmpliconPairMerger.Outcome)? in
                guard let outcome = sample.mergeOutcome, outcome.didMerge else { return nil }
                return (sample, outcome)
            }
            mergedSampleCount = merged.count
            totalSampleCount = samples.count
            mergedFragments = merged.reduce(0) { $0 + $1.1.mergedCount }
            unmergedReads = merged.reduce(0) { $0 + $1.1.unmergedReadCount }
            mergedSamples = merged.map { sample, outcome in
                [
                    "sample": sample.sampleID,
                    "disposition": outcome.disposition.rawValue,
                    "mergedFragments": outcome.mergedCount,
                    "unmergedReads": outcome.unmergedReadCount,
                    "mappedRecordCount": outcome.mappingReadCount,
                ]
            }
        }

        /// The keys to splice into any artifact that should carry the record.
        ///
        /// `pairMergePerformedDuringRun` is always present, including when it is
        /// false: an absent key would leave a reader unable to tell "did not
        /// merge" apart from "written by a build that did not record merging".
        func recordDictionary() -> [String: Any] {
            var record: [String: Any] = ["pairMergePerformedDuringRun": performed]
            guard performed else { return record }
            record["pairMergeSummary"] = [
                "mergedSampleCount": mergedSampleCount,
                "totalSampleCount": totalSampleCount,
                "mergedFragments": mergedFragments,
                "unmergedReads": unmergedReads,
                "reason": "inputs were not merged at import; run the Illumina Amplicon Merge recipe to merge at import time",
                "tool": "bbmerge.sh",
                "mergedSamples": mergedSamples,
            ]
            return record
        }
    }

    private struct MappingStepResult {
        let minimap2Arguments: [String]
        let samtoolsSortArguments: [String]
        let samtoolsMergeArguments: [String]?
        let samtoolsIndexArguments: [String]
        let minimap2Stderr: String
        let samtoolsSortStderr: String
        let samtoolsMergeStderr: String
        let samtoolsIndexStderr: String
        let wallClockSeconds: TimeInterval
        let invocations: [MappingInvocationResult]
        let transientBAMURLs: [URL]
    }

    private struct MappingInvocationResult {
        let inputFASTQURLs: [URL]
        let outputBAMURL: URL
        let minimap2Arguments: [String]
        let samtoolsSortArguments: [String]
        let minimap2Stderr: String
        let samtoolsSortStderr: String
        let wallClockSeconds: TimeInterval
    }

    private struct FilterStepResult {
        let arguments: [String]
        let stdout: String
        let stderr: String
        let wallClockSeconds: TimeInterval
        let stats: RetainedDemuxStats
    }

    private struct ReportStepResult {
        let arguments: [String]
        let stdout: String
        let stderr: String
        let wallClockSeconds: TimeInterval
        let summary: ReportSummary
        let export: GenotypeExcelExportService.ExportResult
    }

    struct RetainedDemuxStats: Decodable {
        let totalInputReads: Int
        /// "fragments" once the filter was handed fragment-denominated
        /// totals; absent from stats written by older builds.
        let totalInputReadsUnit: String?
        let totalAlignments: Int
        let passedAlignments: Int
        let retainedQueryNamesBeforeDemux: Int?
        let retainedUniqueReads: Int
        /// The filter writes null when the run denominator is 0 or unknown.
        /// A missing percentage must not fail a run whose genotyping worked.
        let retainedUniquePercentOfTotalReads: Double?
        let assignedUniqueRetainedReads: Int
        let unassignedUniqueRetainedReads: Int
        /// BIO-PROBES 5b: rows of assigned samples kept in the CSV under the
        /// read floor, marked not called. Only the sample-bundle route
        /// writes it.
        var notCalledGenotypeRows: Int? = nil
    }

    /// BIO-PROBES 5b: the filter marks rows under `--min-support` as not
    /// called on the ONT Fluidigm sample-bundle route only.
    static func notCalledFilterArguments(resolvedMode: AmpliconGenotypingMode) -> [String] {
        resolvedMode == .ontSampleBundles ? ["--mark-not-called"] : []
    }

    static func notCalledRowsMessage(count: Int, minSupport: Int) -> String {
        let rows = count == 1 ? "1 genotype row" : "\(count) genotype rows"
        let verb = count == 1 ? "stays" : "stay"
        let notCounted = count == 1
            ? "It does not count as a call or as haplotype evidence. To count it"
            : "They do not count as calls or as haplotype evidence. To count them"
        let floor = minSupport == 1 ? "1 unique read" : "\(minSupport) unique reads"
        return """
        \(rows) with fewer than \(floor) \(verb) in the genotype CSV marked "not called". \
        \(notCounted), run again with --min-support 1.
        """
    }

    /// Decodes the retained-read filter's stdout summary.
    static func decodeFilterStats(_ stdout: String) -> RetainedDemuxStats? {
        guard let data = stdout.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RetainedDemuxStats.self, from: data)
    }

    private struct ReportSummary: Decodable {
        let outputXLSX: String
        let provenanceJSON: String
        let openpyxlVersion: String
        let sheetNames: [String]
    }

    private func resolveMode(for request: ONTBarcodeDemuxGenotypingRunRequest) throws -> AmpliconGenotypingMode {
        try Self.resolvedMode(for: request)
    }

    /// The route a request runs on once `--mode auto` is resolved. The CLI
    /// uses it to pick the read floor of the route that will run (BIO-PROBES
    /// 5b), so the recorded `--min-support` is the floor the run used.
    public static func resolvedMode(for request: ONTBarcodeDemuxGenotypingRunRequest) throws -> AmpliconGenotypingMode {
        switch request.mode {
        case .ontBarcodeDemux, .ontSampleBundles, .illuminaPaired:
            return request.mode
        case .auto:
            if request.readType == .ont {
                if request.barcodeDefinitionsURL == nil, request.inputFASTQURLs.count > 1 {
                    return .ontSampleBundles
                }
                return .ontBarcodeDemux
            }
            if request.readType == .illumina {
                return .illuminaPaired
            }
            if request.barcodeDefinitionsURL != nil {
                return .ontBarcodeDemux
            }
            guard let first = request.inputFASTQURLs.first else {
                throw ONTBarcodeDemuxGenotypingError.ambiguousGenotypingMode
            }
            if request.inputFASTQURLs.count > 1 {
                // FLDFIX-2 B1: each input's platform comes from what it
                // records, and from its read names only when it records none,
                // so ONT sample bundles run the sample-bundle route and its
                // 2-read floor. The split names reads `u000001;size=N`, which
                // name no platform. Inputs that show no platform keep the
                // paired route. SF1: ONT and short-read inputs together are
                // refused, since neither route fits all of them.
                var oxfordNanoporeInputs: [URL] = []
                var shortReadInputs: [URL] = []
                for input in request.inputFASTQURLs {
                    switch Self.severalInputRoute(of: input) {
                    case .ontSampleBundles?: oxfordNanoporeInputs.append(input)
                    case .illuminaPaired?: shortReadInputs.append(input)
                    default: break
                    }
                }
                if !oxfordNanoporeInputs.isEmpty, !shortReadInputs.isEmpty {
                    throw ONTBarcodeDemuxGenotypingError.mixedReadPlatforms(
                        oxfordNanoporeInputs: oxfordNanoporeInputs.map(\.lastPathComponent),
                        shortReadInputs: shortReadInputs.map(\.lastPathComponent)
                    )
                }
                return oxfordNanoporeInputs.isEmpty ? .illuminaPaired : .ontSampleBundles
            }
            if let route = Self.platformRoute(ofFASTQs: try Self.resolveInputFASTQURLs(for: first), severalInputs: false) {
                return route
            }
            throw ONTBarcodeDemuxGenotypingError.ambiguousGenotypingMode
        }
    }

    /// The route the reads of `fastqURLs` call for, or nil when their headers
    /// name no platform. Short reads (Illumina, Element, MGI) run the paired
    /// route. ONT reads run the sample-bundle route when there are several
    /// inputs and no barcode file, and the barcode route otherwise.
    private static func platformRoute(ofFASTQs fastqURLs: [URL], severalInputs: Bool) -> AmpliconGenotypingMode? {
        let detected = fastqURLs.compactMap { LungfishIO.SequencingPlatform.detect(fromFASTQ: $0) }
        if detected.contains(where: { [.illumina, .element, .mgi].contains($0) }) {
            return .illuminaPaired
        }
        if detected.contains(.oxfordNanopore) {
            return severalInputs ? .ontSampleBundles : .ontBarcodeDemux
        }
        return nil
    }

    /// The route one of several inputs calls for, or nil when it shows no
    /// platform. What the input records comes first: the platform of its
    /// sidecar, or of the bundle it derives from, then the manifest of the ONT
    /// Fluidigm split that wrote it. Its read names decide only when it
    /// records neither (FLDFIX-2 B1).
    static func severalInputRoute(of input: URL) -> AmpliconGenotypingMode? {
        if let platform = FASTQLongReadRule.recordedPlatform(of: input) {
            switch platform {
            case .illumina, .element, .mgi: return .illuminaPaired
            case .oxfordNanopore: return .ontSampleBundles
            default: break
            }
        }
        if FASTQBundle.isBundleURL(input), recordsONTFluidigmSplit(input) {
            return .ontSampleBundles
        }
        guard let files = try? resolveInputFASTQURLs(for: input) else { return nil }
        return platformRoute(ofFASTQs: files, severalInputs: true)
    }

    /// The command words of the ONT Fluidigm splits. Both read ONT reads only.
    /// `ont-fluidigm-samples` cuts each read to its insert, and
    /// `ont-fluidigm-whole-read-samples` keeps whole reads.
    static let ontFluidigmSplitCommandWords: Set<String> = ["ont-fluidigm-samples", "ont-fluidigm-whole-read-samples"]

    /// Whether an ONT Fluidigm split wrote `bundleURL` or a bundle it derives
    /// from. Each split records its command in every sample bundle's manifest
    /// (`operation.toolCommand`): `lungfish fastq ont-fluidigm-samples` in
    /// older builds, `lungfish-cli fastq ont-fluidigm-samples ...` or the app's
    /// form since. Only the words before the first path or option count, so a
    /// folder named `ont-fluidigm-samples` in a path does not. The first word
    /// names the tool, and a tool can be named by a path or by a word that
    /// starts with `-`, so the first word never ends the words (FLDFIX-3 SF1).
    static func recordsONTFluidigmSplit(_ bundleURL: URL) -> Bool {
        for candidate in [bundleURL] + FASTQLongReadRule.ancestors(of: bundleURL) {
            guard let manifest = FASTQBundle.loadDerivedManifest(in: candidate) else { continue }
            for command in ([manifest.operation] + manifest.lineage).compactMap(\.toolCommand) {
                let words = command.split(whereSeparator: \.isWhitespace)
                let commandWords = words.prefix(1) + words.dropFirst().prefix { word in
                    !word.hasPrefix("/") && !word.hasPrefix("'/") && !word.hasPrefix("-")
                }
                if commandWords.contains(where: { ontFluidigmSplitCommandWords.contains(String($0)) }) {
                    return true
                }
            }
        }
        return false
    }

    private func resolveReadType(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        mode: AmpliconGenotypingMode
    ) -> AmpliconGenotypingReadType {
        if request.readType != .auto {
            return request.readType
        }
        switch mode {
        case .ontBarcodeDemux, .ontSampleBundles:
            return .ont
        case .illuminaPaired:
            return .illumina
        case .auto:
            return .auto
        }
    }

    private func prepareInputPlan(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        supportDirectory: URL,
        pythonURL: URL,
        progressHandler: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> InputPlan {
        switch resolvedMode {
        case .ontBarcodeDemux:
            let readSetsDirectory = supportDirectory.appendingPathComponent("read-sets", isDirectory: true)
            let inputReads = try await Self.plannedInputReads(for: request.inputFASTQURLs, readType: .ont, workDirectory: readSetsDirectory)
            let inputFASTQURLs = inputReads.flatMap(\.fastqURLs)
            guard !inputFASTQURLs.isEmpty else {
                throw ONTBarcodeDemuxGenotypingError.noInputFASTQs
            }
            let demuxManifestURL = try await resolveOrSynthesizeDemuxManifest(
                for: request,
                inputFASTQURLs: inputFASTQURLs,
                supportDirectory: supportDirectory
            )
            let inputSnapshot = try snapshotSmallInputs(
                for: request,
                demuxManifestURL: demuxManifestURL,
                supportDirectory: supportDirectory
            )
            return InputPlan(
                mappingFASTQURLs: inputFASTQURLs,
                originalInputFASTQURLs: inputFASTQURLs,
                manifestURL: demuxManifestURL,
                inputSnapshot: inputSnapshot,
                illuminaPreparation: nil,
                inputReads: inputReads
            )

        case .illuminaPaired, .ontSampleBundles:
            let preparation = try await prepareIlluminaInputs(
                request: request,
                mode: resolvedMode,
                supportDirectory: supportDirectory,
                pythonURL: pythonURL,
                progressHandler: progressHandler
            )
            let snapshot = SmallInputSnapshot(
                barcodeDefinitionsURL: preparation.sampleDefinitionsURL,
                demuxManifestURL: preparation.sampleManifestURL,
                stagedInputURLs: [preparation.sampleDefinitionsURL, preparation.sampleManifestURL]
            )
            return InputPlan(
                mappingFASTQURLs: preparation.mappingFASTQURLs,
                originalInputFASTQURLs: preparation.sourceFASTQURLs,
                manifestURL: preparation.sampleManifestURL,
                inputSnapshot: snapshot,
                illuminaPreparation: preparation,
                inputReads: preparation.samples.compactMap(\.inputReads)
            )

        case .auto:
            throw ONTBarcodeDemuxGenotypingError.ambiguousGenotypingMode
        }
    }

    private static func mappingPreset(for mode: AmpliconGenotypingMode) -> String {
        mode == .illuminaPaired ? "sr" : "map-ont"
    }

    private static func mappingPlatform(for mode: AmpliconGenotypingMode) -> String {
        mode == .illuminaPaired ? "ILLUMINA" : "ONT"
    }

    private static func workflowName(for mode: AmpliconGenotypingMode) -> String {
        switch mode {
        case .illuminaPaired:
            return "Illumina Paired Amplicon Genotyping"
        case .ontSampleBundles:
            return "ONT Sample Bundle Amplicon Genotyping"
        case .ontBarcodeDemux, .auto:
            return "ONT Barcode Demux Genotyping"
        }
    }

    private static func analysisToolName(for mode: AmpliconGenotypingMode) -> String {
        switch mode {
        case .illuminaPaired:
            return "illumina-amplicon-genotyping"
        case .ontSampleBundles:
            return "ont-sample-bundle-genotyping"
        case .ontBarcodeDemux, .auto:
            return "ont-genotyping"
        }
    }

    private func prepareIlluminaInputs(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        mode: AmpliconGenotypingMode,
        supportDirectory: URL,
        pythonURL: URL,
        progressHandler: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> IlluminaPreparation {
        let inputsDirectory = supportDirectory.appendingPathComponent("inputs", isDirectory: true)
        let isONTSampleBundles = mode == .ontSampleBundles
        let stagedDirectory = supportDirectory.appendingPathComponent(
            isONTSampleBundles ? "ont-sample-fastqs" : "illumina-sample-fastqs",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: inputsDirectory, withIntermediateDirectories: true)

        var samples = try await Self.resolveIlluminaSampleInputs(
            from: request.inputFASTQURLs,
            stagingDirectory: stagedDirectory,
            readType: isONTSampleBundles ? .ont : .illumina
        )
        _ = pythonURL
        // Illumina pairs must be merged before mapping: the retained-read filter
        // requires a full-reference-span exact match, which a single 251 bp mate
        // cannot achieve against the 244 bp DRB amplicons. Without this the DRB
        // loci silently genotype as zero. See `IlluminaAmpliconPairMerger`.
        if mode == .illuminaPaired {
            samples = try await Self.mergeIlluminaPairsIfNeeded(
                samples: samples,
                supportDirectory: supportDirectory,
                threads: request.threads,
                condaManager: condaManager,
                progressHandler: progressHandler
            )
        }
        let requiresBothEndSoftclips = isONTSampleBundles
            && samples.allSatisfy { Self.sampleInputRetainsFullReadContext($0.sourceURL) }

        let sampleDefinitionsURL = inputsDirectory.appendingPathComponent(
            isONTSampleBundles ? "ont-sample-bundle-definitions.csv" : "illumina-sample-definitions.csv"
        )
        let sampleDefinitionRows = ["sample,barcode"]
            + samples.map { "\($0.sampleID),\(isONTSampleBundles ? "ONT_SAMPLE" : "ILLUMINA_SAMPLE")" }
        try (sampleDefinitionRows.joined(separator: "\n") + "\n")
            .write(to: sampleDefinitionsURL, atomically: true, encoding: .utf8)

        let sampleManifestURL = inputsDirectory.appendingPathComponent(
            isONTSampleBundles ? "ont-sample-bundle-manifest.json" : "illumina-sample-manifest.json"
        )
        let sampleItems = samples.map { sample -> [String: Any] in
            var item: [String: Any] = [
                "sample": sample.sampleID,
                "inputBundle": sample.sourceURL.path,
                "fastq": sample.fastqURL.path,
                "mappingInput": "stdin-sample-prefixed-fastq",
                "mappingInputLabel": sample.prefixedFASTQURL.lastPathComponent,
                "readCount": sample.readCount,
                "readCountSource": sample.readCountSource,
                // Fragment-denominated total, always present so the
                // filter's `sample_total_reads` (and every retention
                // percentage derived from it) counts physical molecules, not
                // pre-merge mates. See `totalFragmentCount` for why this can
                // differ from `readCount`.
                "totalPairs": sample.totalFragmentCount,
                "readCountUnit": "fragments",
                "retainsFullReadContext": isONTSampleBundles
                    ? Self.sampleInputRetainsFullReadContext(sample.sourceURL)
                    : false,
            ]
            if let merge = sample.mergeOutcome {
                var pairMerge: [String: Any] = [
                    "disposition": merge.disposition.rawValue,
                    "mergedFragments": merge.mergedCount,
                    "unmergedReads": merge.unmergedReadCount,
                    "mappedRecordCount": merge.mappingReadCount,
                    "mappingFASTQ": sample.mappingFASTQURL.path,
                    "arguments": merge.arguments,
                ]
                // bbtools' wrapper scripts `eval` their argv, so a project path
                // with a space is re-split and the run has to happen elsewhere.
                // Say so, otherwise `arguments` reads as though the merge
                // touched files outside the project for no stated reason.
                if let stagingRoot = merge.stagingRoot {
                    pairMerge["stagingRoot"] = stagingRoot.path
                    pairMerge["stagingReason"] = "bbmerge.sh word-splits its arguments, so a path containing whitespace was staged on a whitespace-free temporary path"
                }
                item["pairMerge"] = pairMerge
            }
            return item
        }
        // Surface pair merging at the top level, not only per sample: a reader
        // checking whether reads were merged should not have to scan every
        // sample entry to find out.
        let pairMerge = PairMergeProvenance(samples: samples)
        var manifest: [String: Any] = [
            "mode": mode.rawValue,
            // The run denominator in the SAME unit as every sample's
            // `totalPairs`: fragments. Summing `readCount` counted each mate of
            // an unmerged pair, so a run of 376 merged fragments reported
            // `overall_unique_retained_percent` 50 while every sample showed
            // 100. `inputRecordCount` keeps the raw mate/record total for
            // provenance.
            "inputReadCount": samples.reduce(0) { $0 + $1.totalFragmentCount },
            "inputReadCountUnit": "fragments",
            "inputRecordCount": samples.reduce(0) { $0 + $1.readCount },
            "requiresBothEndSoftclips": requiresBothEndSoftclips,
            "samples": sampleItems,
        ]
        manifest.merge(pairMerge.recordDictionary()) { _, new in new }
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: sampleManifestURL, options: .atomic)

        return IlluminaPreparation(
            mode: mode,
            sampleManifestURL: sampleManifestURL,
            sampleDefinitionsURL: sampleDefinitionsURL,
            samples: samples,
            sourceFASTQURLs: samples.map(\.fastqURL),
            mappingFASTQURLs: samples.map(\.mappingFASTQURL),
            requiresBothEndSoftclips: requiresBothEndSoftclips,
            pairMerge: pairMerge
        )
    }

    /// Merges each Illumina sample's read pairs so the retained-read filter can
    /// see full-length amplicons.
    ///
    /// Samples whose FASTQ is already single-end/merged are returned unchanged,
    /// so pre-merged bundles keep their existing behaviour and cost nothing.
    /// A sample is only rewritten to point at merged reads when bbmerge ran and
    /// produced records.
    private static func mergeIlluminaPairsIfNeeded(
        samples: [IlluminaSampleInput],
        supportDirectory: URL,
        threads: Int,
        condaManager: CondaManager,
        progressHandler: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> [IlluminaSampleInput] {
        // Resolve first so a fully pre-merged cohort never needs the bbtools
        // env. The shared layout resolver reads bundle metadata and records;
        // a mixed sample (merged reads plus pairs) counts as paired here and
        // the merger separates its pairs by name before bbmerge.
        var pairedIndices: [Int] = []
        // Samples whose scanned records actually hold adjacent mates. A
        // sample can resolve as mixed from metadata alone (merged at import,
        // sidecar still says interleaved) with no mates to merge; the merger
        // maps those as they are, so they are not counted as unmerged here.
        var samplesWithMates = 0
        for (index, sample) in samples.enumerated() {
            let resolution = FASTQInputLayoutResolver.resolve(inputURLs: [sample.fastqURL])
            if resolution.layout.holdsPairs {
                pairedIndices.append(index)
                if (resolution.classification?.matePairs ?? 1) > 0 {
                    samplesWithMates += 1
                }
            }
        }
        guard !pairedIndices.isEmpty else { return samples }

        // Say so loudly. Reaching here means the inputs were imported without
        // the Illumina Amplicon Merge recipe, and the run's read counts and
        // provenance will differ from a merged-on-import bundle. Silence here
        // is what let a whole locus class (DRB) report zero unnoticed.
        if samplesWithMates > 0 {
            progressHandler?(
                0.23,
                """
                \(samplesWithMates) of \(samples.count) Illumina inputs contain unmerged read pairs. \
                Merging overlapping pairs before mapping so full-length amplicons \
                (including the 244 bp DRB loci) can be genotyped. Import with the \
                Illumina Amplicon Merge recipe to do this at import time instead.
                """
            )
        }
        let bbmergeURL = try await condaManager.toolPath(name: "bbmerge.sh", environment: "bbtools")
        let mergeDirectory = supportDirectory.appendingPathComponent("illumina-merged-fastqs", isDirectory: true)
        var updated = samples
        for index in pairedIndices {
            let sample = samples[index]
            let outcome = try await IlluminaAmpliconPairMerger.prepareForMapping(
                fastqURL: sample.fastqURL,
                bbmergeURL: bbmergeURL,
                workingDirectory: mergeDirectory,
                stem: Self.mergeStem(for: sample),
                threads: threads
            )
            guard outcome.didMerge else { continue }
            updated[index].mappingFASTQURL = outcome.mappingFASTQURL
            updated[index].mergeOutcome = outcome
        }
        return updated
    }

    private static func sampleInputRetainsFullReadContext(_ url: URL) -> Bool {
        guard FASTQBundle.isBundleURL(url),
              let manifest = FASTQBundle.loadDerivedManifest(in: url) else {
            return true
        }
        let filename = manifest.rootFASTQFilename.lowercased()
        if filename.contains("deduplicated-amplicons") {
            return false
        }
        if let notes = manifest.provenance?.notes?.lowercased(),
           notes.contains("cs1-cs2") || notes.contains("insert exemplar") {
            return false
        }
        return true
    }

    private static func resolveIlluminaSampleInputs(
        from urls: [URL],
        stagingDirectory: URL,
        readType: AmpliconGenotypingReadType = .illumina
    ) async throws -> [IlluminaSampleInput] {
        var samples: [IlluminaSampleInput] = []
        var assignedIDs = Set<String>()
        var assignedStems = Set<String>()
        for url in urls.map(\.standardizedFileURL) {
            let rawDirectoryInput = Self.urlIsDirectory(url) && !FASTQBundle.isBundleURL(url)
            let resolvedFASTQs: [URL]
            var planned: GenotypingInputReads?
            if FASTQBundle.isFASTQFileURL(url) {
                resolvedFASTQs = [url]
            } else if FASTQBundle.isBundleURL(url) {
                let readSetsDirectory = stagingDirectory.appendingPathComponent("read-sets", isDirectory: true)
                planned = try await Self.plannedInputReads(for: url, readType: readType, workDirectory: readSetsDirectory, joinsChunks: readType == .ont)
                resolvedFASTQs = planned?.fastqURLs ?? []
            } else if rawDirectoryInput {
                resolvedFASTQs = Self.resolveRawFASTQDirectoryURLs(for: url)
            } else {
                throw ONTBarcodeDemuxGenotypingError.unsupportedIlluminaInput(url)
            }
            guard !resolvedFASTQs.isEmpty else {
                throw ONTBarcodeDemuxGenotypingError.unsupportedIlluminaInput(url)
            }
            if !rawDirectoryInput, resolvedFASTQs.count != 1 {
                throw ONTBarcodeDemuxGenotypingError.unsupportedIlluminaInput(url)
            }
            for fastqURL in resolvedFASTQs {
                let sourceURL = rawDirectoryInput ? fastqURL : url
                let baseID = sampleID(from: sourceURL)
                let sampleID = Self.disambiguatedSampleID(baseID, existing: assignedIDs)
                assignedIDs.insert(sampleID)
                // The staged filename must be disambiguated independently of `sampleID`:
                // `safeFilenameStem` collapses runs of "-" (and folds other punctuation to
                // "-"), so two distinct sample IDs can still map to an identical stem (e.g.
                // "Sample-1" and "Sample--1" both yield "Sample-1"). Reusing the same numeric
                // suffix scheme keeps stems unique so one staged FASTQ never overwrites another.
                // APFS and exFAT fold case, so `assignedStems` holds lowercased stems: "Sample_1" and
                // "sample_1" would otherwise name one file. The sample ID keeps its spelling.
                let stem = Self.disambiguatedStem(safeFilenameStem(sampleID), existingLowercased: assignedStems)
                assignedStems.insert(stem.lowercased())
                let prefixedFASTQURL = stagingDirectory
                    .appendingPathComponent("\(stem).sample-prefixed.fastq")
                // Reads stay tagged by the unique `sampleID`; only the filename derives from `stem`.
                let readCount = try await countWeightedFASTQRecords(in: fastqURL)
                let effectiveReadCount = Self.importedSampleReadCount(
                    sourceURL: sourceURL,
                    fastqURL: fastqURL
                )
                samples.append(IlluminaSampleInput(
                    sampleID: sampleID,
                    sourceURL: sourceURL.standardizedFileURL,
                    fastqURL: fastqURL.standardizedFileURL,
                    prefixedFASTQURL: prefixedFASTQURL.standardizedFileURL,
                    readCount: effectiveReadCount?.count ?? readCount,
                    readCountSource: effectiveReadCount?.source ?? "fastq-weighted-record-count",
                    stem: stem
                ))
                samples[samples.count - 1].inputReads = planned
            }
        }
        // Defense-in-depth: the disambiguation above guarantees uniqueness, but verify
        // both the sample IDs and the staged filenames before returning so a regression
        // surfaces as a clear error rather than silent data loss.
        let ids = samples.map(\.sampleID)
        let firstDuplicateID = ids.first { id in ids.filter { $0 == id }.count > 1 }
        guard firstDuplicateID == nil else {
            throw ONTBarcodeDemuxGenotypingError.duplicateIlluminaSampleID(firstDuplicateID ?? "")
        }
        // Compared by lowercased name, never as URLs: APFS and exFAT make names that differ only in
        // case one file. The error names the first duplicate in its own spelling.
        let stagedNames = samples.map { $0.prefixedFASTQURL.lastPathComponent }
        if Set(stagedNames.map { $0.lowercased() }).count != samples.count {
            let firstDuplicateFile = stagedNames.first { name in
                stagedNames.filter { $0.lowercased() == name.lowercased() }.count > 1
            }
            throw ONTBarcodeDemuxGenotypingError.duplicateIlluminaStagedFile(firstDuplicateFile ?? "")
        }
        return samples
    }

    private static func importedSampleReadCount(sourceURL: URL, fastqURL: URL) -> (count: Int, source: String)? {
        if let readCount = parentRecipeManifestReadCount(for: sourceURL) {
            return (readCount, "parent-recipe-manifest-read-count")
        }
        if let readCount = parentRecipeManifestReadCount(for: fastqURL) {
            return (readCount, "parent-recipe-manifest-read-count")
        }
        if let bundleURL = enclosingFASTQBundleURL(for: sourceURL),
           let manifest = FASTQBundle.loadDerivedManifest(in: bundleURL),
           manifest.cachedStatistics.readCount > 0 {
            return (manifest.cachedStatistics.readCount, "bundle-derived-manifest-cached-statistics")
        }
        if let metadata = FASTQMetadataStore.load(for: sourceURL),
           let readCount = metadata.computedStatistics?.readCount,
           readCount > 0 {
            return (readCount, "source-metadata-computed-statistics")
        }
        if sourceURL != fastqURL,
           let metadata = FASTQMetadataStore.load(for: fastqURL),
           let readCount = metadata.computedStatistics?.readCount,
           readCount > 0 {
            return (readCount, "fastq-metadata-computed-statistics")
        }
        return nil
    }

    private static func enclosingFASTQBundleURL(for url: URL) -> URL? {
        let standardized = url.standardizedFileURL
        if FASTQBundle.isBundleURL(standardized) {
            return standardized
        }
        let parent = standardized.deletingLastPathComponent()
        if FASTQBundle.isBundleURL(parent) {
            return parent.standardizedFileURL
        }
        return nil
    }

    private static func parentRecipeManifestReadCount(for url: URL) -> Int? {
        guard let bundleURL = enclosingFASTQBundleURL(for: url) else { return nil }
        let parent = bundleURL.deletingLastPathComponent()
        let sampleID = bundleURL.deletingPathExtension().lastPathComponent
        let bundleName = bundleURL.lastPathComponent
        for filename in [
            ONTFluidigmAmpliconMaterializer.manifestFilename,
            ONTFluidigmSampleMaterializer.manifestFilename,
        ] {
            let manifestURL = parent.appendingPathComponent(filename)
            guard let data = try? Data(contentsOf: manifestURL),
                  let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let sampleTotals = payload["sampleTotals"] as? [String: Any],
               let count = positiveInt(sampleTotals[sampleID]) {
                return count
            }
            guard let samples = payload["samples"] as? [[String: Any]] else {
                continue
            }
            for sample in samples {
                let manifestSampleID = sample["sample"] as? String ?? sample["sampleID"] as? String
                let manifestBundle = sample["bundle"] as? String
                guard manifestSampleID == sampleID || manifestBundle == bundleName else {
                    continue
                }
                if let count = positiveInt(sample["readCount"]) {
                    return count
                }
                if let count = positiveInt(sample["totalPairs"]) {
                    return count
                }
                if let count = positiveInt(sample["mergedPairs"]) {
                    return count
                }
            }
        }
        return nil
    }

    private static func positiveInt(_ value: Any?) -> Int? {
        switch value {
        case let int as Int where int > 0:
            return int
        case let double as Double where double > 0:
            return Int(double)
        case let string as String:
            guard let int = Int(string), int > 0 else { return nil }
            return int
        default:
            return nil
        }
    }

    /// Returns `base` when unused, otherwise the first `base-N` (N >= 2) not yet
    /// in `existing`, so two inputs that sanitize to the same ID stay distinct.
    private static func disambiguatedSampleID(_ base: String, existing: Set<String>) -> String {
        guard existing.contains(base) else { return base }
        var bump = 2
        var candidate = "\(base)-\(bump)"
        while existing.contains(candidate) {
            bump += 1
            candidate = "\(base)-\(bump)"
        }
        return candidate
    }

    /// Test seam exposing the private Illumina sample-input resolution so the
    /// disambiguation behavior can be exercised in isolation.
    static func resolveIlluminaSampleInputsForTesting(
        from urls: [URL],
        stagingDirectory: URL, readType: AmpliconGenotypingReadType = .illumina
    ) async throws -> [IlluminaSampleInput] {
        try await resolveIlluminaSampleInputs(from: urls, stagingDirectory: stagingDirectory, readType: readType)
    }

    /// Returns `base` unless it is taken once case is ignored, otherwise the first `base-N` (N >= 2)
    /// that is not. `existingLowercased` holds the stems already assigned, each lowercased, because
    /// APFS and exFAT make two names that differ only in case one file. Sample IDs stay case-sensitive
    /// and keep `disambiguatedSampleID`.
    private static func disambiguatedStem(_ base: String, existingLowercased: Set<String>) -> String {
        guard existingLowercased.contains(base.lowercased()) else { return base }
        var bump = 2
        var candidate = "\(base)-\(bump)"
        while existingLowercased.contains(candidate.lowercased()) {
            bump += 1
            candidate = "\(base)-\(bump)"
        }
        return candidate
    }

    /// The stem `mergeIlluminaPairsIfNeeded` gives the pair merger for `sample`: the stem its staged
    /// file is named with, unique among the samples of a run even when case is ignored.
    /// The merger names every file it writes for the sample after this stem, in
    /// one folder shared by the run, so no two samples of a run may share one.
    private static func mergeStem(for sample: IlluminaSampleInput) -> String {
        sample.stem
    }

    /// Test seam exposing the merge stem of one sample, so a test can compare it
    /// with the stem the sample was staged under.
    static func mergeStemForTesting(for sample: IlluminaSampleInput) -> String {
        mergeStem(for: sample)
    }

    private static func countWeightedFASTQRecords(in sourceURL: URL) async throws -> Int {
        let reader = FASTQReader(validateSequence: false)
        var count = 0
        for try await record in reader.records(from: sourceURL) {
            count += Self.readCountWeight(fromIdentifier: record.identifier, description: record.description)
        }
        return count
    }

    private static func writeSamplePrefixedFASTQStream(
        samples: [IlluminaSampleInput],
        to handle: FileHandle
    ) async throws -> Int {
        guard fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let reader = FASTQReader(validateSequence: false)
        var buffer = Data()
        let flushThreshold = 262_144
        var count = 0

        func flushIfNeeded(force: Bool = false) throws {
            guard !buffer.isEmpty, force || buffer.count >= flushThreshold else { return }
            try handle.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
        }

        for sample in samples {
            for try await record in reader.records(from: sample.mappingFASTQURL) {
                let identifier = samplePrefixedIdentifier(for: record, sampleID: sample.sampleID)
                var text = "@\(identifier)"
                if let description = record.description {
                    text += " \(description)"
                }
                text += "\n\(record.sequence)\n+\n\(record.quality.toAscii())\n"
                buffer.append(Data(text.utf8))
                count += Self.readCountWeight(fromIdentifier: record.identifier, description: record.description)
                try flushIfNeeded()
            }
        }
        try flushIfNeeded(force: true)
        return count
    }

    private static func samplePrefixedIdentifier(for record: FASTQRecord, sampleID: String) -> String {
        var identifier = "\(sampleID)|\(record.identifier)"
        if readCountWeight(fromIdentifier: record.identifier, description: nil) == 1,
           let sizeToken = readCountWeightToken(in: record.description),
           !identifier.contains(sizeToken) {
            identifier += ";\(sizeToken)"
        }
        return identifier
    }

    private static func readCountWeightToken(in text: String?) -> String? {
        guard let text else { return nil }
        for token in text.split(whereSeparator: { $0 == ";" || $0 == " " || $0 == "\t" || $0 == "|" }) {
            guard token.hasPrefix("size="),
                  let value = Int(token.dropFirst("size=".count)),
                  value > 0 else {
                continue
            }
            return "size=\(value)"
        }
        return nil
    }

    private static func readCountWeight(fromIdentifier identifier: String, description: String?) -> Int {
        for text in [identifier, description].compactMap({ $0 }) {
            guard let token = readCountWeightToken(in: text),
                  let value = Int(token.dropFirst("size=".count)) else {
                continue
            }
            return value
        }
        return 1
    }

    private static func sampleID(from url: URL) -> String {
        let basename = url.deletingPathExtension().lastPathComponent
        let sanitized = basename.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "_"
        }
        let collapsed = String(sanitized)
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        return collapsed.isEmpty ? "sample" : collapsed
    }

    private static func safeFilenameStem(_ value: String) -> String {
        let sanitized = value.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "-"
        }
        let collapsed = String(sanitized)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "sample" : collapsed
    }

    private func resolveDemuxManifest(for request: ONTBarcodeDemuxGenotypingRunRequest) throws -> URL {
        if let demuxManifestURL = request.demuxManifestURL {
            return demuxManifestURL
        }
        if FASTQBundle.isBundleURL(request.inputFASTQURL) {
            let candidate = request.inputFASTQURL.appendingPathComponent("demux-manifest.json")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let sibling = request.inputFASTQURL
            .deletingLastPathComponent()
            .appendingPathComponent("demux-manifest.json")
        return sibling
    }

    private func resolveOrSynthesizeDemuxManifest(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        inputFASTQURLs: [URL],
        supportDirectory: URL
    ) async throws -> URL {
        let demuxManifestURL = try resolveDemuxManifest(for: request)
        if FileManager.default.fileExists(atPath: demuxManifestURL.path) {
            return demuxManifestURL
        }
        if request.demuxManifestURL != nil {
            throw ONTBarcodeDemuxGenotypingError.missingDemuxManifest(demuxManifestURL)
        }
        return try await synthesizeDemuxManifest(
            for: request,
            inputFASTQURLs: inputFASTQURLs,
            supportDirectory: supportDirectory
        )
    }

    private func synthesizeDemuxManifest(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        inputFASTQURLs: [URL],
        supportDirectory: URL
    ) async throws -> URL {
        guard let barcodeDefinitionsURL = request.barcodeDefinitionsURL else {
            throw ONTBarcodeDemuxGenotypingError.missingBarcodeDefinitionsForONT
        }
        let inputsDirectory = supportDirectory.appendingPathComponent("inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: inputsDirectory, withIntermediateDirectories: true)
        let manifestURL = inputsDirectory.appendingPathComponent("demux-manifest.json")
        let readCount = try await Self.countFASTQRecords(in: inputFASTQURLs)
        let barcodes = try Self.barcodeSampleIDs(from: barcodeDefinitionsURL).map { sampleID in
            [
                "barcodeID": sampleID,
                "readCount": NSNull(),
            ] as [String: Any]
        }
        let payload: [String: Any] = [
            "inputReadCount": readCount,
            "barcodes": barcodes,
            "manifestSource": "synthesized-from-fastq-inputs",
            "sourceFASTQs": inputFASTQURLs.map(\.path),
            "barcodeDefinitions": barcodeDefinitionsURL.path,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: manifestURL, options: .atomic)
        return manifestURL
    }

    private static func countFASTQRecords(in urls: [URL]) async throws -> Int {
        let reader = FASTQReader(validateSequence: false)
        var count = 0
        for url in urls {
            for try await record in reader.records(from: url) {
                count += Self.readCountWeight(fromIdentifier: record.identifier, description: record.description)
            }
        }
        return count
    }

    private static func barcodeSampleIDs(from url: URL) throws -> [String] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let delimiter: Character = text.prefix(2048).filter { $0 == "\t" }.count >= text.prefix(2048).filter { $0 == "," }.count
            ? "\t"
            : ","
        var seen = Set<String>()
        var sampleIDs: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let fields = parseDelimitedFields(String(rawLine), delimiter: delimiter)
            guard fields.count >= 2 else { continue }
            var sampleID = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if sampleID.unicodeScalars.first?.value == 0xfeff {
                sampleID.removeFirst()
            }
            guard !sampleID.isEmpty else { continue }
            if ["sample", "sample_id", "id", "barcodeid"].contains(sampleID.lowercased()) {
                continue
            }
            guard seen.insert(sampleID).inserted else { continue }
            sampleIDs.append(sampleID)
        }
        return sampleIDs
    }

    private static func parseDelimitedFields(_ line: String, delimiter: Character) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                let next = line.index(after: index)
                if inQuotes, next < line.endIndex, line[next] == "\"" {
                    current.append("\"")
                    index = line.index(after: next)
                    continue
                }
                inQuotes.toggle()
            } else if character == delimiter, !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
            index = line.index(after: index)
        }
        fields.append(current)
        return fields
    }

    private func snapshotSmallInputs(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        demuxManifestURL: URL,
        supportDirectory: URL
    ) throws -> SmallInputSnapshot {
        let inputsDirectory = supportDirectory.appendingPathComponent("inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: inputsDirectory, withIntermediateDirectories: true)
        guard let barcodeDefinitionsURL = request.barcodeDefinitionsURL else {
            throw ONTBarcodeDemuxGenotypingError.missingBarcodeDefinitionsForONT
        }

        let barcodeSnapshotURL = try copyInputSnapshot(
            sourceURL: barcodeDefinitionsURL,
            destinationURL: inputsDirectory.appendingPathComponent(
                "barcode-definitions.\(barcodeDefinitionsURL.pathExtension.isEmpty ? "txt" : barcodeDefinitionsURL.pathExtension)"
            )
        )
        let demuxManifestSnapshotURL = try copyInputSnapshot(
            sourceURL: demuxManifestURL,
            destinationURL: inputsDirectory.appendingPathComponent("demux-manifest.json")
        )
        return SmallInputSnapshot(
            barcodeDefinitionsURL: barcodeSnapshotURL,
            demuxManifestURL: demuxManifestSnapshotURL,
            stagedInputURLs: [barcodeSnapshotURL, demuxManifestSnapshotURL]
        )
    }

    private func copyInputSnapshot(sourceURL: URL, destinationURL: URL) throws -> URL {
        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL
        if source == destination {
            return destination
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    private func resolveReference(for request: ONTBarcodeDemuxGenotypingRunRequest) async throws -> ReferenceResolution {
        let sourceURL = request.referenceSourceURL
        if MHCAmpliconReferenceBundle.isBundleURL(sourceURL) {
            guard let fastaURL = MHCAmpliconReferenceBundle.referenceFASTAURL(in: sourceURL) else {
                throw ONTBarcodeDemuxGenotypingError.invalidReference(sourceURL)
            }
            return ReferenceResolution(referenceFASTAURL: fastaURL.standardizedFileURL, sourceReferenceBundleURL: sourceURL)
        }

        if sourceURL.pathExtension.lowercased() == "lungfishref" {
            guard let fastaURL = SequenceInputResolver.resolvePrimarySequenceURL(for: sourceURL),
                  SequenceInputResolver.inputSequenceFormat(for: sourceURL) == .fasta else {
                throw ONTBarcodeDemuxGenotypingError.invalidReference(sourceURL)
            }
            return ReferenceResolution(referenceFASTAURL: fastaURL.standardizedFileURL, sourceReferenceBundleURL: sourceURL)
        }

        if let projectURL = request.projectURL,
           ReferenceBundleImportService.isStandaloneReferenceSource(sourceURL),
           !Self.url(sourceURL, isContainedIn: projectURL) {
            let referenceDirectory = projectURL.appendingPathComponent("Reference Sequences", isDirectory: true)
            let importResult = try await referenceImporter.importAsReferenceBundle(
                sourceURL: sourceURL,
                outputDirectory: referenceDirectory,
                preferredBundleName: sourceURL.deletingPathExtension().lastPathComponent
            )
            guard let fastaURL = SequenceInputResolver.resolvePrimarySequenceURL(for: importResult.bundleURL) else {
                throw ONTBarcodeDemuxGenotypingError.invalidReference(importResult.bundleURL)
            }
            return ReferenceResolution(referenceFASTAURL: fastaURL.standardizedFileURL, sourceReferenceBundleURL: importResult.bundleURL)
        }

        guard let fastaURL = SequenceInputResolver.resolvePrimarySequenceURL(for: sourceURL),
              (SequenceInputResolver.inputSequenceFormat(for: sourceURL) ?? SequenceFormat.from(url: fastaURL)) == .fasta else {
            throw ONTBarcodeDemuxGenotypingError.invalidReference(sourceURL)
        }
        return ReferenceResolution(
            referenceFASTAURL: fastaURL.standardizedFileURL,
            sourceReferenceBundleURL: MappingReferenceStager.enclosingReferenceBundleURL(for: sourceURL)
        )
    }

    private func runMapping(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        referenceFASTAURL: URL,
        inputFASTQURLs: [URL],
        illuminaPreparation: IlluminaPreparation?,
        minimap2URL: URL,
        samtoolsURL: URL
    ) async throws -> MappingStepResult {
        if let illuminaPreparation {
            return try await runSampleBundleMapping(
                request: request,
                resolvedMode: resolvedMode,
                referenceFASTAURL: referenceFASTAURL,
                preparation: illuminaPreparation,
                minimap2URL: minimap2URL,
                samtoolsURL: samtoolsURL
            )
        }

        let runClock = ProvenanceRunClock()
        let invocation = try await runMappingInvocation(
            request: request,
            resolvedMode: resolvedMode,
            referenceFASTAURL: referenceFASTAURL,
            inputFASTQURLs: inputFASTQURLs,
            outputBAMURL: request.mappingBAMURL,
            minimap2URL: minimap2URL,
            samtoolsURL: samtoolsURL,
            stderrStem: request.outputName,
            readGroupID: request.outputName
        )
        let indexStderrURL = request.outputDirectory.appendingPathComponent("\(request.outputName).samtools-index.stderr.log")
        let indexArguments = ["index", request.mappingBAMURL.path]
        let indexStderr = try await runSamtoolsIndex(
            samtoolsURL: samtoolsURL,
            arguments: indexArguments,
            stderrURL: indexStderrURL
        )

        return MappingStepResult(
            minimap2Arguments: invocation.minimap2Arguments,
            samtoolsSortArguments: invocation.samtoolsSortArguments,
            samtoolsMergeArguments: nil,
            samtoolsIndexArguments: indexArguments,
            minimap2Stderr: invocation.minimap2Stderr,
            samtoolsSortStderr: invocation.samtoolsSortStderr,
            samtoolsMergeStderr: "",
            samtoolsIndexStderr: indexStderr,
            wallClockSeconds: runClock.elapsed,
            invocations: [invocation],
            transientBAMURLs: []
        )
    }

    private func runSampleBundleMapping(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        referenceFASTAURL: URL,
        preparation: IlluminaPreparation,
        minimap2URL: URL,
        samtoolsURL: URL
    ) async throws -> MappingStepResult {
        let runClock = ProvenanceRunClock()
        var invocations: [MappingInvocationResult] = []

        if resolvedMode == .illuminaPaired, preparation.samples.count > 1 {
            let mappingDirectory = request.outputDirectory
                .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
                .appendingPathComponent("mapping", isDirectory: true)
            try FileManager.default.createDirectory(at: mappingDirectory, withIntermediateDirectories: true)

            for (index, sample) in preparation.samples.enumerated() {
                let stem = "\(String(format: "%03d", index + 1))-\(Self.safeFilenameStem(sample.sampleID))"
                let sampleBAMURL = mappingDirectory.appendingPathComponent("\(stem).sorted.bam")
                let invocation = try await runMappingInvocation(
                    request: request,
                    resolvedMode: resolvedMode,
                    referenceFASTAURL: referenceFASTAURL,
                    inputFASTQURLs: [sample.mappingFASTQURL],
                    streamedSampleInputs: [sample],
                    outputBAMURL: sampleBAMURL,
                    minimap2URL: minimap2URL,
                    samtoolsURL: samtoolsURL,
                    stderrStem: "\(request.outputName).\(stem)",
                    readGroupID: "\(request.outputName)-\(index + 1)"
                )
                invocations.append(invocation)
            }
        } else {
            let invocation = try await runMappingInvocation(
                request: request,
                resolvedMode: resolvedMode,
                referenceFASTAURL: referenceFASTAURL,
                inputFASTQURLs: preparation.sourceFASTQURLs,
                streamedSampleInputs: preparation.samples,
                outputBAMURL: request.mappingBAMURL,
                minimap2URL: minimap2URL,
                samtoolsURL: samtoolsURL,
                stderrStem: request.outputName,
                readGroupID: request.outputName
            )
            invocations.append(invocation)
        }

        let mergeArguments: [String]?
        let mergeStderr: String
        let transientBAMURLs: [URL]
        if resolvedMode == .illuminaPaired, preparation.samples.count > 1 {
            let mergeStderrURL = request.outputDirectory.appendingPathComponent("\(request.outputName).samtools-merge.stderr.log")
            let arguments = ["merge", "-f", request.mappingBAMURL.path] + invocations.map(\.outputBAMURL.path)
            mergeStderr = try await runSamtoolsMerge(
                samtoolsURL: samtoolsURL,
                arguments: arguments,
                stderrURL: mergeStderrURL
            )
            mergeArguments = arguments
            transientBAMURLs = invocations.map(\.outputBAMURL)
        } else {
            mergeArguments = nil
            mergeStderr = ""
            transientBAMURLs = []
        }

        let indexStderrURL = request.outputDirectory.appendingPathComponent("\(request.outputName).samtools-index.stderr.log")
        let indexArguments = ["index", request.mappingBAMURL.path]
        let indexStderr = try await runSamtoolsIndex(
            samtoolsURL: samtoolsURL,
            arguments: indexArguments,
            stderrURL: indexStderrURL
        )

        return MappingStepResult(
            minimap2Arguments: invocations.first?.minimap2Arguments ?? [],
            samtoolsSortArguments: invocations.first?.samtoolsSortArguments ?? [],
            samtoolsMergeArguments: mergeArguments,
            samtoolsIndexArguments: indexArguments,
            minimap2Stderr: invocations.map(\.minimap2Stderr).joined(separator: "\n"),
            samtoolsSortStderr: invocations.map(\.samtoolsSortStderr).joined(separator: "\n"),
            samtoolsMergeStderr: mergeStderr,
            samtoolsIndexStderr: indexStderr,
            wallClockSeconds: runClock.elapsed,
            invocations: invocations,
            transientBAMURLs: transientBAMURLs
        )
    }

    private func runMappingInvocation(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        referenceFASTAURL: URL,
        inputFASTQURLs: [URL],
        streamedSampleInputs: [IlluminaSampleInput]? = nil,
        outputBAMURL: URL,
        minimap2URL: URL,
        samtoolsURL: URL,
        stderrStem: String,
        readGroupID: String
    ) async throws -> MappingInvocationResult {
        let minimap2StderrURL = request.outputDirectory.appendingPathComponent("\(stderrStem).minimap2.stderr.log")
        let sortStderrURL = request.outputDirectory.appendingPathComponent("\(stderrStem).samtools-sort.stderr.log")
        let mappingPreset = Self.mappingPreset(for: resolvedMode)
        let platform = Self.mappingPlatform(for: resolvedMode)
        let readGroup = "@RG\\tID:\(readGroupID)\\tSM:\(readGroupID)\\tLB:\(request.outputName)\\tPL:\(platform)\\tPU:\(readGroupID)"
        let queryArguments = streamedSampleInputs == nil ? inputFASTQURLs.map(\.path) : ["-"]
        let minimap2Arguments = [
            "-a",
            "-x", mappingPreset,
            "--MD",
            "-t", String(request.threads),
            "-R", readGroup,
        ] + request.extraArguments + [referenceFASTAURL.path] + queryArguments
        let sortArguments = [
            "sort",
            "-@", String(request.sortThreads),
            "-o", outputBAMURL.path,
            "-",
        ]
        let runClock = ProvenanceRunClock()

        try FileManager.default.createDirectory(at: outputBAMURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Any failure below removes what samtools sort wrote, so a failed or
        // cut-short minimap2 can never leave a sorted BAM that looks valid.
        func failing(_ error: Error) -> Error {
            Self.removePartialSortOutput(outputBAMURL)
            return error
        }
        func stderrText(_ url: URL) -> String {
            (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }

        // Sample-prefixed reads reach minimap2 through a pipe this process
        // writes while minimap2 reads. ToolProcess opens the read end through
        // /dev/fd as minimap2's stdin.
        let streamedInput: ONTGenotypingStreamedInput?
        if streamedSampleInputs != nil {
            do {
                streamedInput = try ONTGenotypingStreamedInput()
            } catch {
                throw failing(error)
            }
        } else {
            streamedInput = nil
        }
        let environment = ToolProcessSpec.inheritedEnvironment()
        let minimap2Spec = ToolProcessSpec(
            executableURL: minimap2URL,
            arguments: minimap2Arguments,
            environment: environment,
            stdin: streamedInput.map { .file($0.readURL) } ?? .null,
            stderr: .file(minimap2StderrURL),
            label: "minimap2"
        )
        let sortSpec = ToolProcessSpec(
            executableURL: samtoolsURL,
            arguments: sortArguments,
            environment: environment,
            stdout: .discard,
            stderr: .file(sortStderrURL),
            label: "samtools sort"
        )

        do {
            try Task.checkCancellation()
        } catch {
            streamedInput?.closeReadEnd()
            streamedInput?.closeWriteEnd()
            throw failing(error)
        }
        async let streamedInputCount: Int? = {
            guard let streamedSampleInputs, let streamedInput else { return nil }
            defer { streamedInput.closeWriteEnd() }
            return try await Self.writeSamplePrefixedFASTQStream(
                samples: streamedSampleInputs,
                to: streamedInput.writeHandle
            )
        }()

        // A failing stage stops the other, as `set -o pipefail` would, so a
        // failed minimap2 never lets samtools sort finish on partial input.
        let run: Result<ToolPipelineResult, ToolProcessError>
        do {
            run = .success(try await ToolProcess.runPipeline(
                [minimap2Spec, sortSpec],
                timeout: CondaFamilyProcess.limit(seconds: AnalysisTimeLimit.launchTimeout),
                failurePolicy: .stopAllOnFailure,
                onLaunch: { stage, _ in
                    // minimap2 holds its own copy of the read end now. Closing
                    // ours lets the writer see EPIPE once minimap2 is gone.
                    if stage == 0 { streamedInput?.closeReadEnd() }
                }
            ))
        } catch {
            run = .failure(error)
        }
        streamedInput?.closeReadEnd()
        let streamedInputError: Error?
        do {
            _ = try await streamedInputCount
            streamedInputError = nil
        } catch {
            streamedInputError = error
        }

        let pipeline: ToolPipelineResult
        switch run {
        case .success(let result):
            pipeline = result
        case .failure(.cancelled):
            throw failing(CancellationError())
        case .failure(.timedOut(_, let results)):
            let tool = results.first.map { $0.termination == .exited(code: 0) } == true ? "samtools sort" : "minimap2"
            throw failing(ONTBarcodeDemuxGenotypingError.processTimedOut(
                tool: tool,
                seconds: AnalysisTimeLimit.launchTimeout,
                stderr: stderrText(tool == "minimap2" ? minimap2StderrURL : sortStderrURL)
            ))
        case .failure(let error):
            throw failing(error)
        }

        let minimap2Result = pipeline.stages[0]
        let sortResult = pipeline.stages[1]
        if let failure = Self.mappingPipelineFailure(minimap2: minimap2Result, sort: sortResult) {
            throw failing(ONTBarcodeDemuxGenotypingError.processFailed(
                tool: failure.tool,
                status: failure.status,
                stderr: stderrText(failure.tool == "minimap2" ? minimap2StderrURL : sortStderrURL)
            ))
        }
        for (tool, result, stderrURL) in [
            ("minimap2", minimap2Result, minimap2StderrURL),
            ("samtools sort", sortResult, sortStderrURL),
        ] {
            guard let reason = result.incompleteOutputReason else { continue }
            throw failing(ONTBarcodeDemuxGenotypingError.processFailed(
                tool: tool,
                status: result.status,
                stderr: [stderrText(stderrURL), reason].filter { !$0.isEmpty }.joined(separator: "\n")
            ))
        }
        if let streamedInputError {
            throw failing(streamedInputError)
        }

        return MappingInvocationResult(
            inputFASTQURLs: inputFASTQURLs,
            outputBAMURL: outputBAMURL,
            minimap2Arguments: minimap2Arguments,
            samtoolsSortArguments: sortArguments,
            minimap2Stderr: stderrText(minimap2StderrURL),
            samtoolsSortStderr: stderrText(sortStderrURL),
            wallClockSeconds: runClock.elapsed
        )
    }

    func runSamtoolsMerge(
        samtoolsURL: URL,
        arguments: [String],
        stderrURL: URL
    ) async throws -> String {
        try await runSamtoolsProcess(
            tool: "samtools merge",
            samtoolsURL: samtoolsURL,
            arguments: arguments,
            stderrURL: stderrURL
        )
    }

    func runSamtoolsIndex(
        samtoolsURL: URL,
        arguments: [String],
        stderrURL: URL
    ) async throws -> String {
        try await runSamtoolsProcess(
            tool: "samtools index",
            samtoolsURL: samtoolsURL,
            arguments: arguments,
            stderrURL: stderrURL
        )
    }

    private func runSamtoolsProcess(
        tool: String,
        samtoolsURL: URL,
        arguments: [String],
        stderrURL: URL
    ) async throws -> String {
        try Task.checkCancellation()
        // The caller's environment, no stdout (merge and index write their files by name) and stderr to the
        // log the caller names, as the mapping pipeline above runs samtools sort.
        let spec = ToolProcessSpec(
            executableURL: samtoolsURL,
            arguments: arguments,
            environment: ToolProcessSpec.inheritedEnvironment(),
            stdout: .discard,
            stderr: .file(stderrURL),
            timeout: CondaFamilyProcess.limit(seconds: AnalysisTimeLimit.launchTimeout),
            label: tool
        )
        let run: Result<ToolProcessResult, ToolProcessError>
        do {
            run = .success(try await ToolProcess.run(spec))
        } catch {
            run = .failure(error)
        }
        let result: ToolProcessResult
        switch run {
        case .success(let finished):
            result = finished
        case .failure(.cancelled):
            throw CancellationError()
        case .failure(.timedOut):
            throw ONTBarcodeDemuxGenotypingError.processTimedOut(
                tool: tool,
                seconds: AnalysisTimeLimit.launchTimeout,
                stderr: (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
            )
        case .failure(let error):
            throw error
        }

        let stderr = (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
        guard result.termination == .exited(code: 0) else {
            throw ONTBarcodeDemuxGenotypingError.processFailed(
                tool: tool,
                status: result.status,
                stderr: stderr
            )
        }
        if let reason = result.incompleteOutputReason {
            throw ONTBarcodeDemuxGenotypingError.processFailed(
                tool: tool,
                status: result.status,
                stderr: [stderr, reason].filter { !$0.isEmpty }.joined(separator: "\n")
            )
        }
        return stderr
    }

    private func runFilter(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        referenceFASTAURL: URL,
        referenceAmbiguityGroupsURL: URL?,
        barcodeDefinitionsURL: URL,
        demuxManifestURL: URL,
        requireBothEndSoftclips: Bool,
        scriptURL: URL,
        pythonURL: URL
    ) async throws -> FilterStepResult {
        var arguments = [
            scriptURL.path,
            "--input-bam", request.mappingBAMURL.path,
            "--reference-fasta", referenceFASTAURL.path,
            "--demux-manifest", demuxManifestURL.path,
            "--output-dir", request.outputDirectory.path,
            "--prefix", request.outputName,
            "--max-mismatches", "0",
            "--min-support", String(request.minSupport),
            "--provenance-command", request.argv.map(shellEscape).joined(separator: " "),
        ]
        request.appendHaplotypeThresholdArguments(to: &arguments)
        if let referenceAmbiguityGroupsURL {
            arguments += ["--reference-ambiguity-groups", referenceAmbiguityGroupsURL.path]
        }
        switch resolvedMode {
        case .ontBarcodeDemux:
            arguments += [
                "--assignment-mode", "barcode",
                "--barcodes", barcodeDefinitionsURL.path,
            ]
        case .illuminaPaired, .ontSampleBundles:
            arguments += [
                "--assignment-mode", "query-prefix",
                "--sample-manifest", demuxManifestURL.path,
            ]
        case .auto:
            break
        }
        arguments += Self.notCalledFilterArguments(resolvedMode: resolvedMode)
        if requireBothEndSoftclips {
            arguments.append("--require-both-end-softclips")
        }
        let runClock = ProvenanceRunClock()
        let result = try await condaManager.runTool(
            name: pythonURL.lastPathComponent,
            arguments: arguments,
            environment: "pysam",
            workingDirectory: request.outputDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard result.exitCode == 0 else {
            throw ONTBarcodeDemuxGenotypingError.filterFailed(status: result.exitCode, stderr: result.stderr)
        }
        guard let stats = Self.decodeFilterStats(result.stdout) else {
            throw ONTBarcodeDemuxGenotypingError.invalidFilterOutput(result.stdout)
        }
        return FilterStepResult(
            arguments: arguments,
            stdout: result.stdout,
            stderr: result.stderr,
            wallClockSeconds: runClock.elapsed,
            stats: stats
        )
    }

    private func runReport(
        request: ONTBarcodeDemuxGenotypingRunRequest, manifest: ONTGenotypeResultBundleManifest,
        analysis: GenotypeHaplotypeAnalysis?, catalog: GenotypeReviewableRowCatalog?, pythonURL: URL,
        reportArtifacts: inout GenotypePipelineReportArtifactOwnership
    ) async throws -> ReportStepResult {
        let runClock = ProvenanceRunClock()
        let exported = try await GenotypePipelineExcelReport.write(physicalDirectory: request.outputDirectory,
            finalDirectory: request.outputDirectory, manifest: manifest, analysis: analysis,
            definition: try analysis.map { _ in try JSONDecoder().decode(GenotypeHaplotypeDefinitionSet.self,
                from: Data(contentsOf: haplotypeDefinitionSnapshotURL(for: request))) }, catalog: catalog,
            python: pythonURL, argv: request.argv, commandPath: request.commandPath, condaRoot: condaManager.rootPrefix)
        try reportArtifacts.captureExport(exported)
        return ReportStepResult(arguments: Array(exported.execution.executedArgv.dropFirst()),
            stdout: "", stderr: exported.execution.stderr, wallClockSeconds: runClock.elapsed,
            summary: ReportSummary(outputXLSX: exported.outputURL.path, provenanceJSON: exported.receiptURL.path,
                openpyxlVersion: exported.execution.openpyxlVersion,
                sheetNames: exported.execution.sheetNames),
            export: exported)
    }

    private func writeHaplotypeAnalysisIfRequested(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        supportDirectory: URL,
        generatedAt: Date,
        reportArtifacts: inout GenotypePipelineReportArtifactOwnership
    ) throws -> GenotypeHaplotypeAnalysis? {
        guard let definitionSetID = request.haplotypeDefinitionSetID else {
            return nil
        }
        guard let definitionSet = try resolveHaplotypeDefinitionSet(for: request) else {
            throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinition(definitionSetID)
        }
        let assayID = definitionSet.assayID
        let definition = try writeHaplotypeDefinitionSnapshot(definitionSet, to: haplotypeDefinitionSnapshotURL(for: request))
        defer { definition.close() }
        try reportArtifacts.captureDefinition(definition)

        let manifest = ONTGenotypeResultBundleManifest(
            kind: GenotypeResultWorkflowKind.miSeqAmpliconMHCGenotype.rawValue,
            workflowKind: .miSeqAmpliconMHCGenotype,
            workflowMode: .haplotyped,
            outputName: request.outputName,
            analysisName: request.analysisName,
            primaryWorkbookPath: relativePath(from: request.outputDirectory, to: request.workbookURL),
            longSummaryCSVPath: relativePath(from: request.outputDirectory, to: request.reportCSVURL),
            sampleSummaryCSVPath: relativePath(from: request.outputDirectory, to: request.sampleSummaryCSVURL),
            statsJSONPath: relativePath(from: request.outputDirectory, to: request.statsJSONURL),
            provenancePath: relativePath(from: request.outputDirectory, to: request.provenanceURL),
            haplotypeDefinitionSetID: definitionSetID,
            haplotypeAssayID: assayID,
            presetID: request.presetID,
            presetVersion: request.presetVersion,
            genotypeLocusDisplayOrder: try Self.referenceGenotypeLocusDisplayOrder(request.referenceSourceURL)
        )
        let result = try ONTGenotypeResultBundle.loadResult(from: request.outputDirectory, manifest: manifest)
        let analysis = GenotypeHaplotypeAnalyzer.analyze(
            calls: result.calls,
            definitionSet: definitionSet,
            generatedAt: ISO8601DateFormatter().string(from: generatedAt),
            dropoutFilter: request.haplotypeDropoutEvaluator,
            locusDenominator: GenotypeLocusDenominator(result: result)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(analysis)
        try data.write(to: request.haplotypeAnalysisURL, options: .atomic)
        return analysis
    }

    private func publishReviewableRowCatalogIfNeeded(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        reference: ReferenceResolution,
        scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?
    ) throws -> GenotypeReviewableRowCatalogPublication? {
        guard resolvedMode == .illuminaPaired,
              request.haplotypeDefinitionSetID == nil,
              let scientificArtifactPublication else {
            return nil
        }
        let projectionManifest = ONTGenotypeResultBundleManifest(
            kind: GenotypeResultWorkflowKind.miSeqAmpliconMHCGenotype.rawValue,
            workflowKind: .miSeqAmpliconMHCGenotype,
            workflowMode: .genotypeOnly,
            outputName: request.outputName,
            analysisName: request.analysisName,
            primaryWorkbookPath: relativePath(
                from: request.outputDirectory,
                to: request.workbookURL
            ),
            longSummaryCSVPath: relativePath(
                from: request.outputDirectory,
                to: request.reportCSVURL
            ),
            sampleSummaryCSVPath: relativePath(
                from: request.outputDirectory,
                to: request.sampleSummaryCSVURL
            ),
            statsJSONPath: relativePath(
                from: request.outputDirectory,
                to: request.statsJSONURL
            ),
            provenancePath: relativePath(
                from: request.outputDirectory,
                to: request.provenanceURL
            ),
            genotypeLocusDisplayOrder: try Self.referenceGenotypeLocusDisplayOrder(request.referenceSourceURL)
        )
        let csvAuthority = try GenotypeReviewCSVSemanticAuthority.capture(
            sampleSummaryURL: request.sampleSummaryCSVURL,
            reportURL: request.reportCSVURL
        )
        let result = try ONTGenotypeResultBundle.loadResult(
            from: request.outputDirectory,
            manifest: projectionManifest
        )
        let expectedCalls = result.locusSummaries.flatMap(\.sharedCalls)
            .flatMap { call in
                call.sampleSupport.map { support in
                    ONTGenotypeCall(
                        sample: support.sample,
                        genotype: call.genotype,
                        passedAlignments: support.passedAlignments,
                        passedUniqueReads: support.passedUniqueReads,
                        sampleTotalReads: nil,
                        sampleUniqueRetainedReads: nil,
                        sampleUniqueRetainedPercent: nil,
                        overallInputReads: nil,
                        overallUniqueRetainedReads: nil,
                        overallUniqueRetainedPercent: nil
                    )
                }
            }
        try csvAuthority.requireMatches(
            expectedRoster: result.sampleNames,
            expectedCalls: expectedCalls
        )
        let referenceAuthority = try Self.reviewableReferenceAuthority(
            referenceFASTAURL: reference.referenceFASTAURL,
            sourceReferenceBundleURL: reference.sourceReferenceBundleURL
        )
        let referenceRecords = referenceAuthority.records.filter {
            !$0.alleleName.localizedCaseInsensitiveContains("_nov")
        }
        let candidateSnapshot = try scientificArtifactPublication.catalogJSONURL.map {
            try GenotypeReviewAuthorityFileSnapshot.capture($0)
        }
        let exactCandidateDocument = try candidateSnapshot.map {
            try JSONDecoder().decode(
                ONTGenotypeProvisionalExon2Document.self,
                from: $0.data
            )
        }
        guard exactCandidateDocument
            == scientificArtifactPublication.provisionalExon2Document else {
            throw GenotypeReviewableRowCatalogPublisherError.authorityChanged(
                scientificArtifactPublication.catalogJSONURL?.path
                    ?? "missing provisional exon 2 authority"
            )
        }
        let candidates = exactCandidateDocument?.records.map(
            GenotypeReviewableRowCandidate.init(provisionalExon2:)
        ) ?? []
        struct CallIdentity: Hashable {
            let locus: String
            let genotype: String
        }
        let groupedCalls = Dictionary(
            grouping: csvAuthority.calls,
            by: { CallIdentity(locus: $0.locusGroup, genotype: $0.genotype) }
        )
        let exactCalls = try groupedCalls.map { identity, calls in
            ONTGenotypeSharedCall(
                locus: identity.locus,
                genotype: identity.genotype,
                sampleSupport: try Dictionary(grouping: calls, by: \.sample)
                    .map { sample, rows in
                        ONTGenotypeSampleSupport(
                            sample: sample,
                            passedAlignments: try checkedSupportSum(
                                rows.map(\.passedAlignments),
                                sample: sample
                            ),
                            passedUniqueReads: try checkedSupportSum(
                                rows.map(\.passedUniqueReads),
                                sample: sample
                            )
                        )
                    }
            )
        }
        let outputURL = request.outputDirectory
            .appendingPathComponent("artifacts", isDirectory: true)
            .appendingPathComponent("projections", isDirectory: true)
            .appendingPathComponent("genotype-reviewable-rows.json")
        let argv = [
            "lungfish-internal", "publish-genotype-reviewable-rows",
            "--reference-fasta", reference.referenceFASTAURL.path,
            "--sample-roster", request.sampleSummaryCSVURL.path,
            "--calls", request.reportCSVURL.path,
            "--provisional-exon-2",
            scientificArtifactPublication.catalogJSONURL?.path ?? "none",
            "--output", outputURL.path,
            "--support-metric", "passed-unique-reads",
        ]
        var descriptors = referenceAuthority.descriptors + [
            csvAuthority.sampleSnapshot.descriptor(format: .text, role: .input),
            csvAuthority.reportSnapshot.descriptor(format: .text, role: .input),
        ]
        if let candidateSnapshot {
            descriptors.append(
                candidateSnapshot.descriptor(format: .json, role: .input)
            )
        }
        let publication = try reviewableRowCatalogPublisher(
            GenotypeReviewableRowCatalogInputs(
                referenceRecords: referenceRecords,
                authoritativeSamples: csvAuthority.roster,
                calls: exactCalls,
                candidates: candidates,
                inputDescriptors: descriptors,
                workflowName: Self.workflowName(for: resolvedMode),
                workflowVersion: "1",
                toolVersion: WorkflowRun.currentAppVersion,
                argv: argv,
                userVisibleOptions: [
                    "workflowMode": .string(GenotypeResultWorkflowMode.genotypeOnly.rawValue),
                    "candidateDesignation": .string("provisional-exon-2"),
                ],
                resolvedDefaults: [
                    "supportMetric": .string("passed-unique-reads"),
                    "referenceRowScope": .string("all-exact-run-reference-records"),
                    "candidateDatabaseResolution": .boolean(false),
                ],
                runtimeIdentity: ProvenanceRuntimeIdentity(
                    appVersion: WorkflowRun.currentAppVersion,
                    executablePath: CommandLine.arguments.first
                        ?? ProvenanceRuntimeIdentity.currentExecutablePath,
                    operatingSystemVersion: WorkflowRun.currentHostOS,
                    user: WorkflowRun.currentUser,
                    condaEnvironment: "lungfish-managed-tools",
                    condaPrefix: condaManager.rootPrefix.path
                )
            ),
            request.outputDirectory,
            {
                try csvAuthority.requireUnchanged()
                try referenceAuthority.requireUnchanged()
                try candidateSnapshot?.requireUnchanged()
            }
        )
        return publication
    }

    private func checkedSupportSum(
        _ values: [Int],
        sample: String
    ) throws -> Int {
        var result = 0
        for value in values {
            let addition = result.addingReportingOverflow(value)
            guard !addition.overflow else {
                throw GenotypeReviewableRowCatalogPublisherError
                    .invalidSupport(sample: sample, value: Int.max)
            }
            result = addition.partialValue
        }
        return result
    }

    static func reviewableReferenceAuthority(
        referenceFASTAURL: URL,
        sourceReferenceBundleURL: URL?,
        authorityObserver:
            @Sendable (GenotypeReviewableReferenceAuthorityPhase) throws -> Void = { _ in }
    ) throws -> GenotypeReviewableReferenceAuthority {
        let catalogBundleURL: URL?
        var authorityURLs = [referenceFASTAURL.standardizedFileURL]
        var preCapturedSnapshots:
            [String: GenotypeReviewAuthorityFileSnapshot] = [:]
        if let source = sourceReferenceBundleURL,
           MHCAmpliconReferenceBundle.isBundleURL(source) {
            authorityURLs.append(
                MHCAmpliconReferenceBundle.manifestURL(in: source)
                    .standardizedFileURL
            )
            catalogBundleURL = MHCAmpliconReferenceBundle.referenceBundleURL(in: source)
        } else if sourceReferenceBundleURL?.pathExtension.lowercased()
            == "lungfishref" {
            catalogBundleURL = sourceReferenceBundleURL
        } else {
            catalogBundleURL = nil
        }
        if let catalogBundleURL {
            let manifestURL = catalogBundleURL
                .appendingPathComponent(BundleManifest.filename)
                .standardizedFileURL
            let manifestSnapshot = try GenotypeReviewAuthorityFileSnapshot.capture(
                manifestURL
            )
            preCapturedSnapshots[manifestURL.path] = manifestSnapshot
            let manifest = try JSONDecoder().decode(
                GenotypeReviewableReferenceManifestProjection.self,
                from: manifestSnapshot.data
            )
            authorityURLs.append(manifestURL)
            if let genomePath = manifest.genome?.path {
                authorityURLs.append(try BundleManifest.validatedBundleMemberURL(
                    for: genomePath,
                    in: catalogBundleURL,
                    field: "genome.path"
                ))
            }
            if let databasePath = manifest.recordStore?.databasePath {
                let databaseURL = try BundleManifest.validatedBundleMemberURL(
                    for: databasePath,
                    in: catalogBundleURL,
                    field: "record_store.database_path"
                )
                authorityURLs.append(databaseURL)
                authorityURLs.append(contentsOf: existingSQLiteSidecarURLs(for: databaseURL))
            }
            // `MHCReferenceRecordCatalog.load` also opens every annotation
            // track's SQLite store read-only, so each one must be part of the
            // checksummed snapshot the catalog is parsed from.
            for annotation in manifest.annotations ?? [] {
                guard let databasePath = annotation.databasePath,
                      !databasePath.isEmpty else { continue }
                let databaseURL = try BundleManifest.validatedBundleMemberURL(
                    for: databasePath,
                    in: catalogBundleURL,
                    field: "annotations[\(annotation.id ?? "")].database_path"
                )
                authorityURLs.append(databaseURL)
                authorityURLs.append(contentsOf: existingSQLiteSidecarURLs(for: databaseURL))
            }
        }
        var seenPaths = Set<String>()
        let snapshots = try authorityURLs
            .map(\.standardizedFileURL)
            .filter { seenPaths.insert($0.path).inserted }
            .map {
                if let captured = preCapturedSnapshots[$0.path] {
                    return captured
                }
                return try GenotypeReviewAuthorityFileSnapshot.capture($0)
            }
        try authorityObserver(.afterSnapshotBeforeSemanticLoad)
        let records: [MHCReferenceRecord]
        if let catalogBundleURL {
            records = try recordsFromRetainedCatalogSnapshots(
                snapshots,
                catalogBundleURL: catalogBundleURL
            )
        } else {
            guard let fastaSnapshot = snapshots.first(where: {
                $0.url.standardizedFileURL
                    == referenceFASTAURL.standardizedFileURL
            }) else {
                throw GenotypeReviewableRowCatalogPublisherError
                    .invalidInputDescriptor(referenceFASTAURL.path)
            }
            records = try recordsFromRetainedFASTASnapshot(fastaSnapshot)
        }
        try authorityObserver(.beforeFinalVerification)
        for snapshot in snapshots {
            try snapshot.requireUnchanged()
        }
        let descriptors = snapshots.map {
            $0.descriptor(
                    format: $0.url.pathExtension.lowercased() == "json"
                        ? .json
                        : ($0.url.pathExtension.lowercased().contains("fa") ? .fasta : nil),
                    role: .reference
                )
        }
        return GenotypeReviewableReferenceAuthority(
            records: records,
            descriptors: descriptors,
            snapshots: snapshots
        )
    }

    private static func recordsFromRetainedCatalogSnapshots(
        _ snapshots: [GenotypeReviewAuthorityFileSnapshot],
        catalogBundleURL: URL
    ) throws -> [MHCReferenceRecord] {
        let manifestURL = catalogBundleURL.appendingPathComponent(BundleManifest.filename).standardizedFileURL
        if let manifestSnapshot = snapshots.first(where: { $0.url.standardizedFileURL == manifestURL }) {
            let manifest = try JSONDecoder().decode(
                GenotypeReviewableReferenceManifestProjection.self, from: manifestSnapshot.data
            )
            // A FASTA imported as .lungfishref has no allele record store. Its
            // names remain valid genotyping identities, just as with bare FASTA.
            // Annotated MHC references retain the strict catalog validation below.
            if manifest.recordStore == nil, let genomePath = manifest.genome?.path {
                let genomeURL = try BundleManifest.validatedBundleMemberURL(
                    for: genomePath, in: catalogBundleURL, field: "genome.path"
                ).standardizedFileURL
                guard let fastaSnapshot = snapshots.first(where: { $0.url.standardizedFileURL == genomeURL }) else {
                    throw GenotypeReviewableRowCatalogPublisherError.invalidInputDescriptor(genomeURL.path)
                }
                return try recordsFromRetainedFASTASnapshot(fastaSnapshot)
            }
        }
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "lungfish-review-reference-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: temporaryRoot) }
        let bundleRoot = catalogBundleURL.standardizedFileURL
        let bundlePrefix = bundleRoot.path.hasSuffix("/")
            ? bundleRoot.path
            : bundleRoot.path + "/"
        for snapshot in snapshots {
            let sourcePath = snapshot.url.standardizedFileURL.path
            guard sourcePath.hasPrefix(bundlePrefix) else { continue }
            let relativePath = String(sourcePath.dropFirst(bundlePrefix.count))
            guard !relativePath.isEmpty else { continue }
            let destination = temporaryRoot.appendingPathComponent(relativePath)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try snapshot.data.write(to: destination, options: .atomic)
            // The copy is an immutable image of the verified authority file.
            try fileManager.setAttributes(
                [.posixPermissions: 0o444],
                ofItemAtPath: destination.path
            )
        }
        return try MHCReferenceRecordCatalog.load(from: temporaryRoot).records
    }

    /// SQLite sidecars that can hold committed rows the main database file
    /// does not yet contain. A WAL-mode store keeps committed pages in its
    /// `-wal` file until a checkpoint, so a nonempty WAL travels with the
    /// database into the snapshot and the read-only copy sees the same rows.
    /// The `-shm` index is rebuilt from the WAL and is not snapshotted.
    private static func existingSQLiteSidecarURLs(for databaseURL: URL) -> [URL] {
        ["-wal"].compactMap { suffix in
            let sidecar = databaseURL.deletingLastPathComponent()
                .appendingPathComponent(databaseURL.lastPathComponent + suffix)
            var status = stat()
            guard Darwin.lstat(sidecar.path, &status) == 0,
                  status.st_mode & S_IFMT == S_IFREG,
                  status.st_size > 0 else {
                return nil
            }
            return sidecar
        }
    }

    private static func recordsFromRetainedFASTASnapshot(
        _ snapshot: GenotypeReviewAuthorityFileSnapshot
    ) throws -> [MHCReferenceRecord] {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "lungfish-review-fasta-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: temporaryRoot) }
        let fastaURL = temporaryRoot.appendingPathComponent(
            snapshot.url.lastPathComponent
        )
        try snapshot.data.write(to: fastaURL, options: .atomic)
        return try FASTAReader(url: fastaURL).readAllSync().map {
                let locus = ONTGenotypeCall(
                    sample: "catalog-projection",
                    genotype: $0.name,
                    passedAlignments: 0,
                    passedUniqueReads: 0,
                    sampleTotalReads: nil,
                    sampleUniqueRetainedReads: nil,
                    sampleUniqueRetainedPercent: nil,
                    overallInputReads: nil,
                    overallUniqueRetainedReads: nil,
                    overallUniqueRetainedPercent: nil
                ).locusGroup
                return MHCReferenceRecord(
                    sequenceID: $0.name,
                    alleleName: $0.name,
                    locus: locus,
                    moleculeClass: .genomicDNA,
                    classEvidence: .lengthThresholdFallback,
                    sequenceLength: $0.length
                )
            }
    }

    private func resolveHaplotypeDefinitionSet(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) throws -> GenotypeHaplotypeDefinitionSet? {
        guard let definitionSetID = request.haplotypeDefinitionSetID else {
            return nil
        }
        if let bundledDefinition = try bundledHaplotypeDefinitionSet(
            for: request,
            definitionSetID: definitionSetID
        ) {
            return bundledDefinition
        }
        // The project library resolves bundle definitions AND the bare
        // definitions under `Haplotype Definitions/` (the ones `haplotypes
        // import` writes and `haplotypes list` shows); a bundle copy of the
        // same set shadows the bare one.
        if request.haplotypeSpeciesCode != nil || request.haplotypeDefinitionScope != nil {
            let matchingRecords = haplotypeDefinitionLibrary(for: request)
                .activeRecords(
                    assayID: request.haplotypeAssayID,
                    speciesCode: request.haplotypeSpeciesCode,
                    scope: request.haplotypeDefinitionScope,
                    includeProjectStore: true
                )
                .filter { $0.definitionSet.id == definitionSetID }
            if matchingRecords.count == 1 {
                return matchingRecords[0].definitionSet
            }
            if matchingRecords.isEmpty {
                throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinition(definitionSetID)
            }
            throw ONTBarcodeDemuxGenotypingError.ambiguousHaplotypeDefinition(definitionID: definitionSetID)
        }
        let registry = haplotypeDefinitionRegistry(for: request)
        if let assayID = request.haplotypeAssayID {
            guard registry.assay(id: assayID) != nil else {
                throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinitionForAssay(
                    definitionID: definitionSetID,
                    assayID: assayID
                )
            }
            guard let definitionSet = registry.definitionSet(id: definitionSetID, assayID: assayID) else {
                if registry.definitionSet(id: definitionSetID) == nil {
                    throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinition(definitionSetID)
                }
                throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinitionForAssay(
                    definitionID: definitionSetID,
                    assayID: assayID
                )
            }
            return definitionSet
        }

        let matchingSets = registry.definitionSets(id: definitionSetID)
        if matchingSets.count == 1 {
            return matchingSets[0]
        }
        if matchingSets.isEmpty {
            throw ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinition(definitionSetID)
        }
        throw ONTBarcodeDemuxGenotypingError.ambiguousHaplotypeDefinition(definitionID: definitionSetID)
    }

    private func bundledHaplotypeDefinitionSet(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        definitionSetID: String
    ) throws -> GenotypeHaplotypeDefinitionSet? {
        guard MHCAmpliconReferenceBundle.isBundleURL(request.referenceSourceURL) else {
            return nil
        }
        return try MHCAmpliconReferenceBundle.haplotypeDefinition(
            id: definitionSetID,
            assayID: request.haplotypeAssayID,
            speciesCode: request.haplotypeSpeciesCode,
            in: request.referenceSourceURL
        )
    }

    private func haplotypeDefinitionRegistry(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) -> GenotypeHaplotypeDefinitionRegistry {
        haplotypeDefinitionLibrary(for: request).mergedRegistry(includeProjectStore: true)
    }

    private func haplotypeDefinitionLibrary(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) -> HaplotypeDefinitionLibrary {
        HaplotypeDefinitionLibrary(projectRoot: request.projectURL)
    }

    private func haplotypeDefinitionSnapshotURL(for request: ONTBarcodeDemuxGenotypingRunRequest) -> URL {
        GenotypeHaplotypeAnalysisResolver.retainedDefinitionSnapshotURL(for: request.outputDirectory)
    }

    private func copySpecialistPromptSnapshotIfNeeded(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) throws -> URL? {
        guard let sourceURL = try specialistPromptSourceURL(for: request) else {
            return nil
        }
        let destinationURL = request.specialistPromptSnapshotURL
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    private func specialistPromptSourceURL(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) throws -> URL? {
        guard let preset = MCMHaplotypingPreset.preset(id: request.presetID) else {
            return nil
        }
        return try preset.bundledSpecialistPromptURL()
    }

    private func specialistPromptSnapshotIfPresent(
        for request: ONTBarcodeDemuxGenotypingRunRequest
    ) -> URL? {
        let url = request.specialistPromptSnapshotURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func copyFilterOutput(from source: URL, to destination: URL) throws {
        guard source != destination else { return }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// Copies the run's input-preparation record into the durable stats JSON.
    ///
    /// The filter script writes the stats file from what it can see, which is
    /// the scratch sample manifest under `.amplicon-genotyping`. That directory
    /// is deleted on success, so anything recorded only there is lost, and the
    /// `sampleManifest` path the script wrote dangles. This lifts the merge
    /// record into the stats file, which is a first-class bundle output, and
    /// drops the dangling path so nobody is sent chasing a deleted file.
    ///
    /// The stats file is rewritten before provenance is recorded, so the
    /// checksum in the envelope covers the annotated content.
    private static func referenceDuplicateGroupsRecord(
        _ collapse: GenotypeReferenceDuplicateCollapser.Collapse?
    ) -> [[String: Any]] {
        (collapse?.groups ?? []).map { group in
            [
                "representative": group.representative,
                "members": group.members,
                "reverseComplementMembers": group.reverseComplementMembers,
            ]
        }
    }

    private func annotateStatsJSONWithInputPreparation(
        statsJSONURL: URL,
        illuminaPreparation: IlluminaPreparation?
    ) throws {
        let data = try Data(contentsOf: statsJSONURL)
        guard var stats = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        stats.removeValue(forKey: "sampleManifest")
        if let illuminaPreparation {
            stats.merge(illuminaPreparation.pairMerge.recordDictionary()) { _, new in new }
        }
        let annotated = try JSONSerialization.data(
            withJSONObject: stats,
            options: [.prettyPrinted, .sortedKeys]
        )
        try annotated.write(to: statsJSONURL, options: .atomic)
    }

    @discardableResult
    func writeHaplotypeDefinitionSnapshot(
        _ definitionSet: GenotypeHaplotypeDefinitionSet,
        to url: URL
    ) throws -> DurableAtomicFileStore.OpenPublishedFile {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let directory = try NoFollowFileSystem.openDirectoryHierarchy(parent)
        defer { Darwin.close(directory) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try DurableAtomicFileStore().createWitnessed(encoder.encode(definitionSet), named: url.lastPathComponent,
            inOpenDirectory: directory, displayedAt: parent)
    }

    private func writeProvenance(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType,
        reference: ReferenceResolution,
        inputFASTQURLs: [URL],
        mappingInputFASTQURLs: [URL],
        demuxManifestURL: URL,
        inputSnapshot: SmallInputSnapshot,
        illuminaPreparation: IlluminaPreparation?,
        inputReads: [GenotypingInputReads],
        scriptURL: URL,
        reportScriptURL: URL,
        minimap2URL: URL,
        samtoolsURL: URL,
        pythonURL: URL,
        reportPythonURL: URL,
        mapping: MappingStepResult,
        filter: FilterStepResult,
        report: ReportStepResult,
        haplotypeAnalysis: GenotypeHaplotypeAnalysis?,
        referenceRecordStoreSnapshot: GenotypeReferenceRecordStoreSnapshot.PublishedSnapshot?,
        scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?,
        reviewableRowCatalogPublication: GenotypeReviewableRowCatalogPublication?,
        startedAt: Date,
        completedAt: Date
    ) throws -> URL {
        let provenanceURL = request.outputDirectory.appendingPathComponent("retained-demux-genotyping-provenance.json")
        let inputs = inputFASTQURLs
            .map { fileDescriptorDictionary(url: $0, role: "input-fastq") }
        let mappingInputs = mappingInputFASTQURLs
            .map { fileDescriptorDictionary(url: $0, role: "mapping-fastq") }
        let stagedInputs = inputSnapshot.stagedInputURLs
            .map { fileDescriptorDictionary(url: $0, role: "staged-input") }
        let haplotypeOutputs = haplotypeAnalysis == nil
            ? []
            : [fileDescriptorDictionary(url: request.haplotypeAnalysisURL, role: "analysis"),
               fileDescriptorDictionary(url: haplotypeDefinitionSnapshotURL(for: request), role: "haplotype-definition")]
        let resolvedHaplotypeDefinitionSet = try? resolveHaplotypeDefinitionSet(for: request)
        let haplotypeDefinitionSnapshotURL = self.haplotypeDefinitionSnapshotURL(for: request)
        let haplotypeDefinitionInputs = haplotypeAnalysis == nil
            ? []
            : [fileDescriptorDictionary(url: haplotypeDefinitionSnapshotURL, role: "haplotype-definition")]
        let haplotypeDefinitionSHA256 = (try? ProvenanceFileHasher.sha256(of: haplotypeDefinitionSnapshotURL)) as Any? ?? NSNull()
        let specialistPromptSourceURL = try specialistPromptSourceURL(for: request)
        let specialistPromptSnapshotURL = specialistPromptSnapshotIfPresent(for: request)
        let specialistPromptInputs = specialistPromptSourceURL
            .map { [fileDescriptorDictionary(url: $0, role: "bundled-specialist-prompt")] } ?? []
        let specialistPromptOutputs = specialistPromptSnapshotURL
            .map { [fileDescriptorDictionary(url: $0, role: "specialist-prompt")] } ?? []
        let specialistPromptPath = specialistPromptSnapshotURL
            .map { relativePath(from: request.outputDirectory, to: $0) } as Any? ?? NSNull()
        let specialistPromptSHA256 = specialistPromptSnapshotURL
            .flatMap { try? ProvenanceFileHasher.sha256(of: $0) } as Any? ?? NSNull()
        let haplotypeSteps: [[String: Any]] = haplotypeAnalysis.map { analysis in
            [[
                "toolName": "deterministic genotype haplotype assignment",
                "argv": haplotypeAssignmentArgv(for: request, resolvedAssayID: analysis.assayID),
                "definitionSetID": analysis.definitionSetID,
                "definitionSetName": analysis.definitionSetName,
                "assayID": analysis.assayID,
                "speciesName": analysis.speciesName,
                "definitionInput": haplotypeDefinitionSnapshotURL.path,
                "definitionSHA256": haplotypeDefinitionSHA256,
                "output": request.haplotypeAnalysisURL.path,
                "sampleCount": analysis.samples.count,
                "exitStatus": 0,
                "wallTimeSeconds": 0,
            ]]
        } ?? []
        let specialistPromptSteps: [[String: Any]] = specialistPromptSnapshotURL.map { outputURL in
            [[
                "toolName": "MCM specialist prompt snapshot",
                "argv": [
                    "copy",
                    specialistPromptSourceURL?.path ?? "",
                    outputURL.path,
                ],
                "input": specialistPromptSourceURL?.path as Any? ?? NSNull(),
                "output": outputURL.path,
                "sha256": specialistPromptSHA256,
                "exitStatus": 0,
                "wallTimeSeconds": 0,
            ]]
        } ?? []
        let sampleBundleInputPreparation: Any = illuminaPreparation.map { preparation in
            // `internalMergePerformed` was fixed at false back when merging could
            // only happen at import. The pipeline now merges unmerged pairs
            // itself, so reporting false would hide the very thing a reader
            // consults this key to learn.
            var preparationRecord: [String: Any] = [
                "mode": preparation.mode.rawValue,
                "sourceFASTQs": preparation.sourceFASTQURLs.map(\.path),
                "mappingFASTQs": preparation.mappingFASTQURLs.map(\.path),
                "mappingInputTransport": "stdin-sample-prefixed-fastq",
                "sampleDefinitions": preparation.sampleDefinitionsURL.path,
                "sampleManifest": preparation.sampleManifestURL.path,
                "requiresBothEndSoftclips": preparation.requiresBothEndSoftclips,
                "internalMergePerformed": preparation.pairMerge.performed,
            ]
            preparationRecord.merge(preparation.pairMerge.recordDictionary()) { _, new in new }
            let readSetPlans = Self.readSetPlanRecords(preparation.samples)
            if !readSetPlans.isEmpty { preparationRecord["readSetPlans"] = readSetPlans }
            return preparationRecord
        } as Any? ?? NSNull()
        let illuminaInputPreparation: Any = resolvedMode == .illuminaPaired
            ? sampleBundleInputPreparation
            : NSNull()
        let requireBothEndSoftclips = illuminaPreparation?.requiresBothEndSoftclips
            ?? (resolvedMode == .ontBarcodeDemux)
        let resultWorkflowKind = Self.resolvedResultWorkflowKind(
            for: request,
            resolvedMode: resolvedMode
        )
        let resultWorkflowMode = Self.resolvedResultWorkflowMode(
            for: request,
            resolvedMode: resolvedMode
        )
        let options: [String: Any] = [
            "inputFASTQ": request.inputFASTQURL.path,
            "inputFASTQs": request.inputFASTQURLs.map(\.path),
            "mode": request.mode.rawValue,
            "resolvedMode": resolvedMode.rawValue,
            "readType": request.readType.rawValue,
            "resolvedReadType": resolvedReadType.rawValue,
            "resultWorkflowKind": resultWorkflowKind?.rawValue as Any? ?? NSNull(),
            "resultWorkflowMode": resultWorkflowMode?.rawValue as Any? ?? NSNull(),
            "reference": request.referenceSourceURL.path,
            "genotypeLocusDisplayOrder": try Self.referenceGenotypeLocusDisplayOrder(request.referenceSourceURL) as Any? ?? NSNull(),
            "barcodes": request.barcodeDefinitionsURL?.path as Any? ?? NSNull(),
            "demuxManifest": demuxManifestURL.path,
            "outputDirectory": request.outputDirectory.path,
            "outputName": request.outputName,
            "analysisName": request.analysisName,
            "haplotypeAssayID": resolvedHaplotypeDefinitionSet?.assayID as Any? ?? NSNull(),
            "haplotypeSpeciesCode": request.haplotypeSpeciesCode as Any? ?? NSNull(),
            "haplotypeDefinitionScope": request.haplotypeDefinitionScope?.rawValue as Any? ?? NSNull(),
            "haplotypeDefinitionSetID": request.haplotypeDefinitionSetID as Any? ?? NSNull(),
            "haplotypeDefinitionSHA256": haplotypeDefinitionSHA256,
            "specialistPromptPath": specialistPromptPath,
            "specialistPromptSHA256": specialistPromptSHA256,
            "presetID": request.presetID as Any? ?? NSNull(),
            "presetVersion": request.presetVersion as Any? ?? NSNull(),
            "lockedReferenceSHA256": request.lockedReferenceSHA256 as Any? ?? NSNull(),
            "threads": request.threads,
            "sortThreads": request.sortThreads,
            "minSupport": request.minSupport,
            "keepIntermediates": request.keepIntermediates,
            "haplotypeDropoutSampleFraction": request.haplotypeDropoutSampleFraction as Any? ?? NSNull(),
            "haplotypeDropoutLocusFraction": request.haplotypeDropoutLocusFraction as Any? ?? NSNull(),
            "haplotypeDropoutLocusFractionOverrides": request.haplotypeDropoutLocusFractionOverrides,
            "mappingPreset": Self.mappingPreset(for: resolvedMode),
            "requireBothEndSoftclips": requireBothEndSoftclips,
            "requireFullReferenceSpan": true,
            "diagnosticPositionFilter": false,
            "diagnosticPositionStrictLoci": [],
            "allowIndels": true,
            "maxMismatches": 0,
            "demuxRetainedReadsOnly": resolvedMode == .ontBarcodeDemux,
            "illuminaMergeResults": NSNull(),
            "illuminaInputPreparation": illuminaInputPreparation,
            "sampleBundleInputPreparation": sampleBundleInputPreparation,
            "extraArguments": request.extraArguments,
            "referenceDuplicateGroups": Self.referenceDuplicateGroupsRecord(reference.duplicateCollapse),
        ]
        let resolvedDefaults: [String: Any] = [
            "genotypeLocusDisplayOrder": try Self.referenceGenotypeLocusDisplayOrder(request.referenceSourceURL) as Any? ?? NSNull(),
            "analysisName": request.outputName,
            "mode": AmpliconGenotypingMode.auto.rawValue,
            "readType": AmpliconGenotypingReadType.auto.rawValue,
            "resultWorkflowKind": NSNull(),
            "resultWorkflowMode": NSNull(),
            "haplotypeAssayID": NSNull(),
            "haplotypeSpeciesCode": NSNull(),
            "haplotypeDefinitionScope": NSNull(),
            "haplotypeDefinitionSetID": NSNull(),
            "presetID": NSNull(),
            "presetVersion": NSNull(),
            "lockedReferenceSHA256": NSNull(),
            "specialistPromptPath": NSNull(),
            "specialistPromptSHA256": NSNull(),
            "sortThreads": 4,
            "minSupport": 1,
            "keepIntermediates": false,
            "haplotypeDropoutSampleFraction": NSNull(),
            "haplotypeDropoutLocusFraction": NSNull(),
            "haplotypeDropoutLocusFractionOverrides": [:],
            "mappingPreset": Self.mappingPreset(for: resolvedMode),
            "requireBothEndSoftclips": requireBothEndSoftclips,
            "requireFullReferenceSpan": true,
            "diagnosticPositionFilter": false,
            "diagnosticPositionStrictLoci": [],
            "allowIndels": true,
            "maxMismatches": 0,
            "demuxRetainedReadsOnly": resolvedMode == .ontBarcodeDemux,
            "illuminaMergeResults": NSNull(),
            "illuminaInputPreparation": NSNull(),
            "sampleBundleInputPreparation": NSNull(),
            "extraArguments": [],
            "referenceDuplicateGroups": [],
        ]
        let runtimeIdentity: [String: Any] = [
            "minimap2": minimap2URL.path,
            "samtools": samtoolsURL.path,
            "python": pythonURL.path,
            "reportPython": reportPythonURL.path,
            "openpyxl": report.summary.openpyxlVersion,
            "condaRoot": condaManager.rootPrefix.path,
        ]
        let recordStoreInputs = referenceRecordStoreSnapshot.map {
            [fileDescriptorDictionary(url: $0.sourceURL, role: "reference-metadata")]
        } ?? []
        let recordStoreOutputs = referenceRecordStoreSnapshot.map {
            [fileDescriptorDictionary(url: $0.destinationURL, role: "reference-metadata-snapshot")]
        } ?? []
        let scientificArtifactOutputs = scientificArtifactPublication?.outputURLs.map {
            fileDescriptorDictionary(url: $0, role: $0.pathExtension.lowercased() == "json" ? "report" : "output")
        } ?? []
        let reviewableRowCatalogOutputs = reviewableRowCatalogPublication.map {
            [fileDescriptorDictionary(url: $0.outputURL, role: "report")]
        } ?? []
        let durableAlignmentOutputs: [[String: Any]] = scientificArtifactPublication == nil
            ? []
            : [
                fileDescriptorDictionary(url: request.retainedBAMURL, role: "output"),
                fileDescriptorDictionary(url: request.retainedBAIURL, role: "index"),
            ]
        var provenanceInputs: [[String: Any]] = inputs
        provenanceInputs += mappingInputs
        provenanceInputs += [
            fileDescriptorDictionary(url: reference.referenceFASTAURL, role: "reference"),
            fileDescriptorDictionary(url: demuxManifestURL, role: "input"),
            fileDescriptorDictionary(url: scriptURL, role: "input"),
            fileDescriptorDictionary(url: reportScriptURL, role: "input"),
        ]
        provenanceInputs += request.barcodeDefinitionsURL.map {
            [fileDescriptorDictionary(url: $0, role: "input")]
        } ?? []
        provenanceInputs += stagedInputs
        provenanceInputs += haplotypeDefinitionInputs
        provenanceInputs += specialistPromptInputs
        provenanceInputs += recordStoreInputs
        var transientAlignmentOutputs: [[String: Any]] = [
            fileDescriptorDictionary(url: request.mappingBAMURL, role: "intermediate"),
            fileDescriptorDictionary(url: request.mappingBAIURL, role: "intermediate-index"),
        ] + mapping.transientBAMURLs.map { fileDescriptorDictionary(url: $0, role: "intermediate") }
        if scientificArtifactPublication == nil {
            transientAlignmentOutputs += [
                fileDescriptorDictionary(url: request.retainedBAMURL, role: "intermediate"),
                fileDescriptorDictionary(url: request.retainedBAIURL, role: "intermediate-index"),
            ]
        }
        let provenanceOutputs: [[String: Any]] = [
            fileDescriptorDictionary(url: request.reportCSVURL, role: "report"),
            fileDescriptorDictionary(url: request.sampleSummaryCSVURL, role: "report"),
            fileDescriptorDictionary(url: request.statsJSONURL, role: "output"),
        ] + haplotypeOutputs + [
            fileDescriptorDictionary(url: request.workbookURL, role: "original-report"),
            fileDescriptorDictionary(url: request.reportProvenanceURL, role: "provenance"),
        ] + (try reportArtifactURLs(report).map { fileDescriptorDictionary(url: $0, role: "report-replay") })
            + specialistPromptOutputs
            + recordStoreOutputs
            + durableAlignmentOutputs
            + scientificArtifactOutputs
            + reviewableRowCatalogOutputs
        let primaryOutput = fileDescriptorDictionary(url: request.outputDirectory, role: "output")
        let provenanceFiles = provenanceInputs + transientAlignmentOutputs + provenanceOutputs
        let statistics: [String: Any] = [
            "totalInputReads": filter.stats.totalInputReads,
            "totalInputReadsUnit": filter.stats.totalInputReadsUnit ?? "reads",
            "totalAlignments": filter.stats.totalAlignments,
            "passedAlignments": filter.stats.passedAlignments,
            "retainedUniqueReads": filter.stats.retainedUniqueReads,
            "retainedUniquePercentOfTotalReads": filter.stats.retainedUniquePercentOfTotalReads as Any? ?? NSNull(),
            "assignedUniqueRetainedReads": filter.stats.assignedUniqueRetainedReads,
            "unassignedUniqueRetainedReads": filter.stats.unassignedUniqueRetainedReads,
        ]
        let mappingProcessSteps: [[String: Any]] = mapping.invocations.flatMap { invocation in
            [
                [
                    "toolName": "minimap2",
                    "argv": [minimap2URL.path] + invocation.minimap2Arguments,
                    "exitStatus": 0,
                    "wallClockSeconds": invocation.wallClockSeconds,
                    "wallTimeSeconds": invocation.wallClockSeconds,
                    "stderr": invocation.minimap2Stderr,
                ],
                [
                    "toolName": "samtools sort",
                    "argv": [samtoolsURL.path] + invocation.samtoolsSortArguments,
                    "exitStatus": 0,
                    "wallClockSeconds": invocation.wallClockSeconds,
                    "wallTimeSeconds": invocation.wallClockSeconds,
                    "stderr": invocation.samtoolsSortStderr,
                ],
            ]
        }
        let mergeStep: [[String: Any]] = mapping.samtoolsMergeArguments.map { mergeArguments in
            [[
                "toolName": "samtools merge",
                "argv": [samtoolsURL.path] + mergeArguments,
                "exitStatus": 0,
                "wallClockSeconds": mapping.wallClockSeconds,
                "wallTimeSeconds": mapping.wallClockSeconds,
                "stderr": mapping.samtoolsMergeStderr,
            ]]
        } ?? []
        let recordStoreSteps: [[String: Any]] = referenceRecordStoreSnapshot.map { snapshot in
            [[
                "toolName": "lungfish genotype reference metadata snapshot",
                "toolVersion": WorkflowRun.currentAppVersion,
                "argv": ["copy", snapshot.sourceURL.path, snapshot.destinationURL.path],
                "inputs": [fileDescriptorDictionary(url: snapshot.sourceURL, role: "reference-metadata")],
                "outputs": [fileDescriptorDictionary(url: snapshot.destinationURL, role: "reference-metadata-snapshot")],
                "exitStatus": 0,
                "wallClockSeconds": snapshot.completedAt.timeIntervalSince(snapshot.startedAt),
                "wallTimeSeconds": snapshot.completedAt.timeIntervalSince(snapshot.startedAt),
            ]]
        } ?? []
        let scientificArtifactSteps: [[String: Any]] = scientificArtifactPublication.map { publication in
            [[
                "toolName": "Lungfish Provisional exon 2 artifact publisher",
                "toolVersion": WorkflowRun.currentAppVersion,
                "argv": publication.argv,
                "durableReplayArgv": publication.argv,
                "reproducibleCommand": publication.argv.map(shellEscape).joined(separator: " "),
                "resolvedOptions": [
                    "identifierRule": "case-insensitive-_nov",
                    "sampleScope": "assigned-only",
                    "fastaWrap": 80,
                    "databaseResolution": false,
                ],
                "runtimeIdentity": [
                    "appVersion": WorkflowRun.currentAppVersion,
                    "executablePath": CommandLine.arguments.first ?? "",
                    "operatingSystemVersion": WorkflowRun.currentHostOS,
                ],
                "inputs": [
                    fileDescriptorDictionary(url: request.reportCSVURL, role: "report"),
                    fileDescriptorDictionary(url: reference.referenceFASTAURL, role: "reference"),
                    fileDescriptorDictionary(url: request.retainedBAMURL, role: "output"),
                    fileDescriptorDictionary(url: request.retainedBAIURL, role: "index"),
                ],
                "outputs": scientificArtifactOutputs,
                "exitStatus": 0,
                "wallClockSeconds": publication.completedAt.timeIntervalSince(publication.startedAt),
                "wallTimeSeconds": publication.completedAt.timeIntervalSince(publication.startedAt),
                "stderr": "",
                "startedAt": ISO8601DateFormatter().string(from: publication.startedAt),
                "completedAt": ISO8601DateFormatter().string(from: publication.completedAt),
            ]]
        } ?? []
        let reviewableRowCatalogSteps: [[String: Any]] =
            reviewableRowCatalogPublication.map { publication in
                [[
                    "toolName": publication.provenance.toolName,
                    "toolVersion": publication.provenance.toolVersion,
                    "argv": publication.provenance.argv,
                    "durableReplayArgv": publication.provenance.durableReplayArgv
                        ?? publication.provenance.argv,
                    "reproducibleCommand": publication.provenance.reproducibleCommand,
                    "outputs": reviewableRowCatalogOutputs,
                    "exitStatus": publication.provenance.exitStatus ?? 0,
                    "wallTimeSeconds": publication.provenance.wallTimeSeconds ?? 0,
                    "stderr": publication.provenance.stderr ?? "",
                ]]
            } ?? []
        var steps: [[String: Any]] = mappingProcessSteps
        steps += mergeStep
        steps += [
            [
                "toolName": "samtools index",
                "argv": [samtoolsURL.path] + mapping.samtoolsIndexArguments,
                "exitStatus": 0,
                "wallTimeSeconds": mapping.wallClockSeconds,
                "stderr": mapping.samtoolsIndexStderr,
            ],
            [
                "toolName": "pysam retained-read demux filter",
                "argv": [pythonURL.path] + filter.arguments,
                "exitStatus": 0,
                "wallClockSeconds": filter.wallClockSeconds,
                "wallTimeSeconds": filter.wallClockSeconds,
                "stderr": filter.stderr,
            ],
        ]
        steps += scientificArtifactSteps
        steps += reviewableRowCatalogSteps
        steps += haplotypeSteps
        steps += specialistPromptSteps
        steps += recordStoreSteps
        steps += [
            [
                "toolName": "openpyxl ONT genotype workbook report",
                "argv": [reportPythonURL.path] + report.arguments,
                "exitStatus": 0,
                "wallClockSeconds": report.wallClockSeconds,
                "wallTimeSeconds": report.wallClockSeconds,
                "stderr": report.stderr,
                "summary": [
                    "outputXLSX": report.summary.outputXLSX,
                    "provenanceJSON": report.summary.provenanceJSON,
                    "sheetNames": report.summary.sheetNames,
                ],
            ],
        ]
        let payload: [String: Any] = [
            "createdAt": ISO8601DateFormatter().string(from: completedAt),
            "toolName": "lungfish fastq genotype",
            "toolVersion": WorkflowRun.currentAppVersion,
            "workflowName": Self.workflowName(for: resolvedMode),
            "workflowVersion": "1",
            "argv": request.argv,
            "durableReplayArgv": request.argv,
            "reproducibleCommand": request.argv.map(shellEscape).joined(separator: " "),
            "options": options,
            "resolvedDefaults": resolvedDefaults,
            "runtimeIdentity": runtimeIdentity,
            // bbtools/bbmerge was
            // missing from this list even on runs where Illumina pair
            // merging actually ran (IlluminaAmpliconPairMerger, invoked from
            // mergeIlluminaPairsIfNeeded), so provenance never named a tool
            // that materially changed the read counts and mapping inputs.
            "managedTools": managedToolDescriptors(ids: ["minimap2", "samtools", "pysam", "openpyxl"]
                + (illuminaPreparation?.pairMerge.performed == true ? ["bbtools"] : [])),
            "inputs": provenanceInputs,
            "files": provenanceFiles,
            "transientAlignmentOutputs": transientAlignmentOutputs,
            "stagedInputs": [
                "barcodeDefinitions": inputSnapshot.barcodeDefinitionsURL.path,
                "demuxManifest": inputSnapshot.demuxManifestURL.path,
            ],
            "output": primaryOutput,
            "outputs": provenanceOutputs,
            "inputFileCount": inputFASTQURLs.count,
            "mappingInputFileCount": mappingInputFASTQURLs.count,
            "sourceReferenceBundle": reference.sourceReferenceBundleURL?.path ?? NSNull(),
            "warnings": [reference.duplicateCollapse?.warning].compactMap { $0 },
            "statistics": statistics,
            "steps": steps,
            "exitStatus": 0,
            "wallClockSeconds": completedAt.timeIntervalSince(startedAt),
            "wallTimeSeconds": completedAt.timeIntervalSince(startedAt),
            "startedAt": ISO8601DateFormatter().string(from: startedAt),
            "completedAt": ISO8601DateFormatter().string(from: completedAt),
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: provenanceURL, options: .atomic)

        let canonicalEnvelope = try canonicalProvenanceEnvelope(
            request: request,
            resolvedMode: resolvedMode,
            resolvedReadType: resolvedReadType,
            reference: reference,
            inputFASTQURLs: inputFASTQURLs,
            mappingInputFASTQURLs: mappingInputFASTQURLs,
            demuxManifestURL: demuxManifestURL,
            inputSnapshot: inputSnapshot,
            illuminaPreparation: illuminaPreparation,
            inputReads: inputReads,
            scriptURL: scriptURL,
            reportScriptURL: reportScriptURL,
            minimap2URL: minimap2URL,
            samtoolsURL: samtoolsURL,
            pythonURL: pythonURL,
            reportPythonURL: reportPythonURL,
            mapping: mapping,
            filter: filter,
            report: report,
            haplotypeAnalysis: haplotypeAnalysis,
            referenceRecordStoreSnapshot: referenceRecordStoreSnapshot,
            scientificArtifactPublication: scientificArtifactPublication,
            reviewableRowCatalogPublication: reviewableRowCatalogPublication,
            legacyProvenanceURL: provenanceURL,
            options: options,
            resolvedDefaults: resolvedDefaults,
            startedAt: startedAt,
            completedAt: completedAt
        )
        return try ProvenanceWriter().write(canonicalEnvelope, to: request.outputDirectory)
    }

    private func canonicalProvenanceEnvelope(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        resolvedReadType: AmpliconGenotypingReadType,
        reference: ReferenceResolution,
        inputFASTQURLs: [URL],
        mappingInputFASTQURLs: [URL],
        demuxManifestURL: URL,
        inputSnapshot: SmallInputSnapshot,
        illuminaPreparation: IlluminaPreparation?,
        inputReads: [GenotypingInputReads],
        scriptURL: URL,
        reportScriptURL: URL,
        minimap2URL: URL,
        samtoolsURL: URL,
        pythonURL: URL,
        reportPythonURL: URL,
        mapping: MappingStepResult,
        filter: FilterStepResult,
        report: ReportStepResult,
        haplotypeAnalysis: GenotypeHaplotypeAnalysis?,
        referenceRecordStoreSnapshot: GenotypeReferenceRecordStoreSnapshot.PublishedSnapshot?,
        scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?,
        reviewableRowCatalogPublication: GenotypeReviewableRowCatalogPublication?,
        legacyProvenanceURL: URL,
        options: [String: Any],
        resolvedDefaults: [String: Any],
        startedAt: Date,
        completedAt: Date
    ) throws -> ProvenanceEnvelope {
        let fastqInputs = try inputFASTQURLs.map { try canonicalFileDescriptor(url: $0, role: .input) }
        let mappingFastqInputs = try mappingInputFASTQURLs.map { try canonicalFileDescriptor(url: $0, role: .input) }
        let referenceInput = try canonicalFileDescriptor(url: reference.referenceFASTAURL, role: .reference)
        let barcodeInput = try request.barcodeDefinitionsURL.map { try canonicalFileDescriptor(url: $0, role: .input) }
        let demuxInput = try canonicalFileDescriptor(url: demuxManifestURL, role: .input)
        let filterScriptInput = try canonicalFileDescriptor(url: scriptURL, role: .input)
        let reportScriptInput = try canonicalFileDescriptor(url: reportScriptURL, role: .input)
        let stagedInputs = try inputSnapshot.stagedInputURLs
            .map { try canonicalFileDescriptor(url: $0, role: .input) }
        let haplotypeDefinitionInput = try haplotypeAnalysis.map { _ in
            try canonicalFileDescriptor(url: haplotypeDefinitionSnapshotURL(for: request), role: .input)
        }
        let specialistPromptSource = try specialistPromptSourceURL(for: request).map {
            try canonicalFileDescriptor(url: $0, role: .input)
        }
        let specialistPromptOutput = try specialistPromptSnapshotIfPresent(for: request).map {
            try canonicalFileDescriptor(url: $0, role: .report)
        }
        let recordStoreInput = try referenceRecordStoreSnapshot.map {
            try canonicalFileDescriptor(url: $0.sourceURL, role: .reference)
        }
        var allCanonicalInputs = fastqInputs
        allCanonicalInputs += mappingFastqInputs
        allCanonicalInputs += [referenceInput, demuxInput, filterScriptInput, reportScriptInput]
        allCanonicalInputs += barcodeInput.map { [$0] } ?? []
        allCanonicalInputs += stagedInputs
        allCanonicalInputs += haplotypeDefinitionInput.map { [$0] } ?? []
        allCanonicalInputs += specialistPromptSource.map { [$0] } ?? []
        allCanonicalInputs += recordStoreInput.map { [$0] } ?? []
        let canonicalInputs = deduplicated(allCanonicalInputs)

        let mappingBAM = try canonicalFileDescriptor(url: request.mappingBAMURL, role: .output)
        let mappingBAI = try canonicalFileDescriptor(url: request.mappingBAIURL, role: .index)
        let retainedBAM = try canonicalFileDescriptor(url: request.retainedBAMURL, role: .output)
        let retainedBAI = try canonicalFileDescriptor(url: request.retainedBAIURL, role: .index)
        let genotypeCSV = try canonicalFileDescriptor(url: request.reportCSVURL, role: .report)
        let sampleCSV = try canonicalFileDescriptor(url: request.sampleSummaryCSVURL, role: .report)
        let statsJSON = try canonicalFileDescriptor(url: request.statsJSONURL, role: .output)
        let haplotypeOutput = try haplotypeAnalysis.map { _ in
            try canonicalFileDescriptor(url: request.haplotypeAnalysisURL, role: .report)
        }
        let haplotypeDefinitionOutput = try haplotypeAnalysis.map { _ in
            try canonicalFileDescriptor(url: haplotypeDefinitionSnapshotURL(for: request), role: .output)
        }
        let workbook = try canonicalFileDescriptor(url: request.workbookURL, role: .report)
        let reportProvenance = try canonicalFileDescriptor(url: request.reportProvenanceURL, role: .log)
        let legacyProvenance = try canonicalFileDescriptor(url: legacyProvenanceURL, role: .log)
        let recordStoreOutput = try referenceRecordStoreSnapshot.map {
            try canonicalFileDescriptor(url: $0.destinationURL, role: .output)
        }
        let scientificArtifactOutputs = try scientificArtifactPublication?.outputURLs.map {
            try canonicalFileDescriptor(
                url: $0,
                role: $0.pathExtension.lowercased() == "json" ? .report : .output
            )
        } ?? []
        let reviewableRowCatalogOutputs =
            reviewableRowCatalogPublication?.provenance.outputs ?? []
        let durableAlignmentOutputs = scientificArtifactPublication == nil
            ? []
            : [retainedBAM, retainedBAI]
        var allCanonicalOutputs = [genotypeCSV, sampleCSV, statsJSON]
        allCanonicalOutputs += haplotypeOutput.map { [$0] } ?? []
        allCanonicalOutputs += haplotypeDefinitionOutput.map { [$0] } ?? []
        allCanonicalOutputs += [workbook, reportProvenance, legacyProvenance]
        allCanonicalOutputs += try reportArtifactURLs(report).map { try canonicalFileDescriptor(url: $0, role: .output) }
        allCanonicalOutputs += specialistPromptOutput.map { [$0] } ?? []
        allCanonicalOutputs += recordStoreOutput.map { [$0] } ?? []
        allCanonicalOutputs += durableAlignmentOutputs
        allCanonicalOutputs += scientificArtifactOutputs
        allCanonicalOutputs += reviewableRowCatalogOutputs
        let canonicalOutputs = deduplicated(allCanonicalOutputs)
        let outputDirectory = ProvenanceFileDescriptor(
            path: request.outputDirectory.standardizedFileURL.path,
            role: .output
        )

        let invocationBAMs = try mapping.invocations.map {
            try canonicalFileDescriptor(url: $0.outputBAMURL, role: .output)
        }
        // Each tool step names its lock entry and the version the environment that ran holds, read once here
        // after the run (see DemuxManagedTool).
        let minimap2 = DemuxManagedTool(id: "minimap2", executable: minimap2URL)
        let samtools = DemuxManagedTool(id: "samtools", executable: samtoolsURL)
        let pysam = DemuxManagedTool(id: "pysam", executable: pythonURL)
        var canonicalSteps = try mapping.invocations.flatMap { invocation -> [ProvenanceStep] in
            let invocationInputs = try invocation.inputFASTQURLs.map { try canonicalFileDescriptor(url: $0, role: .input) }
            let invocationBAM = try canonicalFileDescriptor(url: invocation.outputBAMURL, role: .output)
            return [
                minimap2.step(
                    "minimap2", argv: [minimap2URL.path] + invocation.minimap2Arguments,
                    inputs: invocationInputs + [referenceInput], outputs: [invocationBAM],
                    wallTimeSeconds: invocation.wallClockSeconds, stderr: invocation.minimap2Stderr),
                samtools.step(
                    "samtools sort", argv: [samtoolsURL.path] + invocation.samtoolsSortArguments,
                    inputs: invocationInputs + [referenceInput], outputs: [invocationBAM],
                    wallTimeSeconds: invocation.wallClockSeconds, stderr: invocation.samtoolsSortStderr),
            ]
        }
        canonicalSteps.insert(contentsOf: try Self.readSetProvenanceSteps(inputReads), at: 0)
        canonicalSteps += reviewableRowCatalogPublication?.provenance.steps ?? []
        if let mergeArguments = mapping.samtoolsMergeArguments {
            canonicalSteps.append(
                samtools.step(
                    "samtools merge", argv: [samtoolsURL.path] + mergeArguments, inputs: invocationBAMs,
                    outputs: [mappingBAM], wallTimeSeconds: mapping.wallClockSeconds, stderr: mapping.samtoolsMergeStderr)
            )
        }
        canonicalSteps += [
            samtools.step(
                "samtools index", argv: [samtoolsURL.path] + mapping.samtoolsIndexArguments, inputs: [mappingBAM],
                outputs: [mappingBAI], wallTimeSeconds: mapping.wallClockSeconds, stderr: mapping.samtoolsIndexStderr),
            // The filter logic is the app's own script, so the evidence names the pysam package it imports.
            pysam.step(
                "pysam retained-read demux filter", argv: [pythonURL.path] + filter.arguments,
                inputs: [mappingBAM, demuxInput, filterScriptInput] + (barcodeInput.map { [$0] } ?? []),
                outputs: [retainedBAM, retainedBAI, genotypeCSV, sampleCSV, statsJSON, legacyProvenance],
                wallTimeSeconds: filter.wallClockSeconds, stderr: filter.stderr),
        ]
        if let publication = scientificArtifactPublication {
            canonicalSteps.append(
                ProvenanceStep(
                    toolName: "Lungfish Provisional exon 2 artifact publisher",
                    toolVersion: WorkflowRun.currentAppVersion,
                    argv: publication.argv,
                    durableReplayArgv: publication.argv,
                    resolvedOptions: [
                        "identifierRule": .string("case-insensitive-_nov"),
                        "sampleScope": .string("assigned-only"),
                        "fastaWrap": .integer(80),
                        "databaseResolution": .boolean(false),
                    ],
                    runtimeIdentity: ProvenanceRuntimeIdentity(
                        appVersion: WorkflowRun.currentAppVersion,
                        executablePath: CommandLine.arguments.first
                            ?? ProvenanceRuntimeIdentity.currentExecutablePath,
                        operatingSystemVersion: WorkflowRun.currentHostOS,
                        user: WorkflowRun.currentUser
                    ),
                    inputs: [genotypeCSV, referenceInput, retainedBAM, retainedBAI],
                    outputs: scientificArtifactOutputs,
                    exitStatus: 0,
                    wallTimeSeconds: publication.completedAt.timeIntervalSince(publication.startedAt),
                    stderr: "",
                    startedAt: publication.startedAt,
                    completedAt: publication.completedAt
                )
            )
        }
        if let haplotypeOutput {
            canonicalSteps.append(
                ProvenanceStep(
                    toolName: "deterministic genotype haplotype assignment",
                    toolVersion: WorkflowRun.currentAppVersion,
                    argv: haplotypeAssignmentArgv(for: request, resolvedAssayID: haplotypeAnalysis?.assayID),
                    inputs: [genotypeCSV] + (haplotypeDefinitionInput.map { [$0] } ?? []),
                    outputs: [haplotypeOutput] + (haplotypeDefinitionOutput.map { [$0] } ?? []),
                    exitStatus: 0,
                    wallTimeSeconds: 0
                )
            )
        }
        if let specialistPromptSource, let specialistPromptOutput {
            canonicalSteps.append(
                ProvenanceStep(
                    toolName: "MCM specialist prompt snapshot",
                    toolVersion: WorkflowRun.currentAppVersion,
                    argv: ["copy", specialistPromptSource.path, specialistPromptOutput.path],
                    inputs: [specialistPromptSource],
                    outputs: [specialistPromptOutput],
                    exitStatus: 0,
                    wallTimeSeconds: 0
                )
            )
        }
        if let snapshot = referenceRecordStoreSnapshot,
           let recordStoreInput,
           let recordStoreOutput {
            canonicalSteps.append(
                ProvenanceStep(
                    toolName: "lungfish genotype reference metadata snapshot",
                    toolVersion: WorkflowRun.currentAppVersion,
                    argv: ["copy", snapshot.sourceURL.path, snapshot.destinationURL.path],
                    inputs: [recordStoreInput],
                    outputs: [recordStoreOutput],
                    exitStatus: 0,
                    wallTimeSeconds: snapshot.completedAt.timeIntervalSince(snapshot.startedAt),
                    startedAt: snapshot.startedAt,
                    completedAt: snapshot.completedAt
                )
            )
        }
        canonicalSteps.append(
            ProvenanceStep(
                toolName: "openpyxl ONT genotype workbook report",
                toolVersion: report.summary.openpyxlVersion,
                argv: [reportPythonURL.path] + report.arguments,
                inputs: [genotypeCSV, sampleCSV, statsJSON, reportScriptInput]
                    + (haplotypeOutput.map { [$0] } ?? []),
                outputs: [workbook, reportProvenance],
                exitStatus: 0,
                wallTimeSeconds: report.wallClockSeconds,
                stderr: report.stderr
            )
        )
        let canonicalStepFiles: [ProvenanceFileDescriptor] = canonicalSteps.flatMap { step in
            step.inputs + step.outputs
        }
        let canonicalFiles = deduplicated(canonicalInputs + canonicalOutputs + canonicalStepFiles)

        return ProvenanceEnvelope(
            createdAt: completedAt,
            workflowName: Self.workflowName(for: resolvedMode),
            workflowVersion: "1",
            toolName: "lungfish fastq genotype",
            toolVersion: WorkflowRun.currentAppVersion,
            tool: ProvenanceToolIdentity(
                name: "lungfish fastq genotype",
                version: WorkflowRun.currentAppVersion,
                kind: "cli"
            ),
            argv: request.argv,
            durableReplayArgv: request.argv,
            reproducibleCommand: request.argv.map(shellEscape).joined(separator: " "),
            options: ProvenanceOptions(
                explicit: parameterValues(from: options),
                resolvedDefaults: parameterValues(from: resolvedDefaults)
            ),
            runtimeIdentity: ProvenanceRuntimeIdentity(
                appVersion: WorkflowRun.currentAppVersion,
                executablePath: CommandLine.arguments.first ?? ProvenanceRuntimeIdentity.currentExecutablePath,
                operatingSystemVersion: WorkflowRun.currentHostOS,
                user: WorkflowRun.currentUser,
                condaEnvironment: "lungfish-managed-tools",
                condaPrefix: condaManager.rootPrefix.path
            ),
            files: canonicalFiles,
            output: outputDirectory,
            outputs: [outputDirectory] + canonicalOutputs,
            steps: canonicalSteps,
            wallTimeSeconds: completedAt.timeIntervalSince(startedAt),
            exitStatus: 0
        )
    }

    static func referenceGenotypeLocusDisplayOrder(_ referenceURL: URL) throws -> [String]? {
        guard MHCAmpliconReferenceBundle.isBundleURL(referenceURL) else { return nil }
        return try MHCAmpliconReferenceBundle.loadManifest(from: referenceURL).genotypeLocusDisplayOrder
            .map(MHCAlleleDisplayOrder.validatedLocusDisplayOrder)
    }

    private func reportArtifactURLs(_ report: ReportStepResult) throws -> [URL] {
        report.export.artifactURLs
    }

    private func makeBundleManifest(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        provenanceURL: URL,
        referenceRecordStore: ONTGenotypeReferenceRecordStoreInfo?,
        scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?,
        reviewableRowCatalogPublication: GenotypeReviewableRowCatalogPublication?,
        completedAt: Date
    ) throws -> ONTGenotypeResultBundleManifest {
        let resolvedHaplotypeDefinitionSet = try resolveHaplotypeDefinitionSet(for: request)
        let resultWorkflowKind = Self.resolvedResultWorkflowKind(
            for: request,
            resolvedMode: resolvedMode
        )
        let resultWorkflowMode = Self.resolvedResultWorkflowMode(
            for: request,
            resolvedMode: resolvedMode
        )
        return ONTGenotypeResultBundleManifest(
            kind: resultWorkflowKind?.rawValue ?? "ont-barcode-genotype",
            workflowKind: resultWorkflowKind,
            workflowMode: resultWorkflowMode,
            outputName: request.outputName,
            analysisName: request.analysisName,
            primaryWorkbookPath: relativePath(from: request.outputDirectory, to: request.workbookURL),
            longSummaryCSVPath: relativePath(from: request.outputDirectory, to: request.reportCSVURL),
            sampleSummaryCSVPath: relativePath(from: request.outputDirectory, to: request.sampleSummaryCSVURL),
            statsJSONPath: relativePath(from: request.outputDirectory, to: request.statsJSONURL),
            provenancePath: relativePath(from: request.outputDirectory, to: provenanceURL),
            haplotypeAnalysisPath: request.haplotypeDefinitionSetID == nil
                ? nil
                : relativePath(from: request.outputDirectory, to: request.haplotypeAnalysisURL),
            haplotypeDefinitionSetID: request.haplotypeDefinitionSetID,
            haplotypeAssayID: resolvedHaplotypeDefinitionSet?.assayID,
            presetID: request.presetID,
            presetVersion: request.presetVersion,
            createdAt: ISO8601DateFormatter().string(from: completedAt),
            referenceRecordStore: referenceRecordStore,
            alignmentArtifacts: scientificArtifactPublication?.alignmentArtifacts,
            provisionalExon2Artifacts: scientificArtifactPublication?.provisionalExon2Artifacts,
            reviewableRowCatalog: reviewableRowCatalogPublication?.artifact,
            genotypeLocusDisplayOrder: try Self.referenceGenotypeLocusDisplayOrder(request.referenceSourceURL)
        )
    }

    private func writeBundleManifest(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode,
        provenanceURL: URL,
        referenceRecordStore: ONTGenotypeReferenceRecordStoreInfo?,
        scientificArtifactPublication: AmpliconGenotypeScientificArtifactPublication?,
        reviewableRowCatalogPublication: GenotypeReviewableRowCatalogPublication?,
        completedAt: Date
    ) throws {
        let manifest = try makeBundleManifest(request: request, resolvedMode: resolvedMode, provenanceURL: provenanceURL,
            referenceRecordStore: referenceRecordStore, scientificArtifactPublication: scientificArtifactPublication,
            reviewableRowCatalogPublication: reviewableRowCatalogPublication, completedAt: completedAt)
        try ONTGenotypeResultBundle.writeManifest(manifest, to: request.outputDirectory)

        // Physical paths, like the up-front `outputDirectory(_:isInsideProject:)`
        // check: `--project /tmp/X --output-dir /private/tmp/X/run` is inside
        // the project, so the run still gets its Analyses metadata.
        if let projectURL = request.projectURL,
           Self.outputDirectory(request.outputDirectory, isInsideProject: projectURL) {
            try? AnalysesFolder.writeAnalysisMetadata(
                AnalysesFolder.AnalysisMetadata(
                    tool: Self.analysisToolName(for: resolvedMode),
                    isBatch: false,
                    created: completedAt
                ),
                to: request.outputDirectory
            )
        }
    }

    private static func resolvedResultWorkflowKind(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode
    ) -> GenotypeResultWorkflowKind? {
        request.resultWorkflowKind
            ?? (resolvedMode == .illuminaPaired ? .miSeqAmpliconMHCGenotype : nil)
    }

    private static func resolvedResultWorkflowMode(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedMode: AmpliconGenotypingMode
    ) -> GenotypeResultWorkflowMode? {
        guard resolvedResultWorkflowKind(for: request, resolvedMode: resolvedMode) != nil else {
            return nil
        }
        return request.haplotypeDefinitionSetID == nil ? .genotypeOnly : .haplotyped
    }

    private func generatedAlignmentIntermediateURLs(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        mapping: MappingStepResult,
        preserveRetainedEvidence: Bool
    ) -> [URL] {
        var removableURLs = [
            request.mappingBAMURL,
            request.mappingBAIURL,
        ] + mapping.transientBAMURLs
        if !preserveRetainedEvidence {
            removableURLs += [
                request.retainedBAMURL,
                request.retainedBAIURL,
            ]
        }
        return removableURLs
    }

    private func cleanupGeneratedAlignmentIntermediates(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        mapping: MappingStepResult,
        preserveRetainedEvidence: Bool,
        cleanupPlan: GenotypingCleanupPlan
    ) -> [AmpliconWorkDirectoryDisposition] {
        let removableURLs = generatedAlignmentIntermediateURLs(
            for: request,
            mapping: mapping,
            preserveRetainedEvidence: preserveRetainedEvidence
        )
        var seen = Set<String>()
        var dispositions: [AmpliconWorkDirectoryDisposition] = []
        for url in removableURLs.map(\.standardizedFileURL)
        where seen.insert(url.path).inserted
            && cleanupPlan.entry(for: url) != nil {
            if request.keepIntermediates {
                dispositions.append(
                    identityBoundRetainedDisposition(
                        plan: cleanupPlan,
                        url: url,
                        mutation: { _ in }
                    )
                )
                continue
            }
            dispositions.append(
                identityBoundRemovalDisposition(
                    plan: cleanupPlan,
                    url: url,
                    successDisposition: "removed",
                    remover: fileRemover
                )
            )
        }
        return dispositions
    }

    private func beginSuccessfulCleanupJournal(
        runID: UUID,
        projectRoot: URL,
        request: ONTBarcodeDemuxGenotypingRunRequest,
        mapping: MappingStepResult,
        preserveRetainedEvidence: Bool,
        supportDirectory: URL
    ) throws -> GenotypingCleanupPlan {
        var candidates: [
            (
                url: URL,
                intendedAction: GenotypingCleanupIntendedAction
            )
        ] = generatedAlignmentIntermediateURLs(
            for: request,
            mapping: mapping,
            preserveRetainedEvidence: preserveRetainedEvidence
        ).map {
            (
                url: $0,
                intendedAction:
                    request.keepIntermediates
                        ? .retainByRequest
                        : .removeRegenerableAlignmentIntermediate
            )
        }
        candidates.append(
            (
                url: supportDirectory,
                intendedAction:
                    request.keepIntermediates
                        ? .retainByRequestAfterMarkerCompletion
                        : .removeOwnedSupportDirectoryAfterMarkerCompletion
            )
        )
        do {
            let entries = try GenotypingCleanupJournal.planEntries(candidates)
            try cleanupJournalObserver(.beforeInitialCreation)
            let writer = ProjectOperationHistoryWriter(
                projectURL: projectRoot
            )
            _ = try writer.createOperation(
                operationID: runID,
                payloads: [
                    GenotypingCleanupJournal.planPayloadName:
                        try GenotypingCleanupJournal.planData(
                            runID: runID,
                            entries: entries
                        ),
                ]
            )
            let plan = GenotypingCleanupPlan(
                runID: runID,
                operationURL: writer.operationDirectoryURL(for: runID),
                outputBundleURL: request.outputDirectory,
                entriesByPath: Dictionary(
                    uniqueKeysWithValues: entries.map { ($0.path, $0) }
                )
            )
            try cleanupJournalObserver(
                .afterInitialCreationBeforeMutation
            )
            return plan
        } catch {
            let operationURL = ProjectOperationHistoryWriter(
                projectURL: projectRoot
            ).operationDirectoryURL(for: runID)
            throw GenotypingCleanupJournalError(
                runID: runID,
                operationPath: operationURL.path,
                cleanupPlanPath: operationURL.appendingPathComponent(
                    GenotypingCleanupJournal.planPayloadName
                ).path,
                outputBundlePath: request.outputDirectory.path,
                phase: .initialCreation,
                publishedArtifactsValid: true,
                retainedRootPaths: candidates.map {
                    $0.url.standardizedFileURL.path
                },
                underlyingDescription: error.localizedDescription
            )
        }
    }

    private func appendSuccessfulCleanupDisposition(
        runID: UUID,
        projectRoot: URL,
        outputBundleURL: URL,
        dispositions: [AmpliconWorkDirectoryDisposition]
    ) throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(
                AmpliconWorkDirectoryDispositionEnvelope(
                    schemaVersion: 1,
                    runID: runID,
                    entries: dispositions
                )
            )
            try cleanupJournalObserver(.beforeTerminalAppend)
            try ProjectOperationHistoryWriter(
                projectURL: projectRoot
            ).append(
                data,
                named: GenotypingCleanupJournal.terminalPayloadName,
                toOperation: runID
            )
        } catch {
            throw GenotypingCleanupJournalError(
                runID: runID,
                operationPath: ProjectOperationHistoryWriter(
                    projectURL: projectRoot
                ).operationDirectoryURL(for: runID).path,
                cleanupPlanPath: ProjectOperationHistoryWriter(
                    projectURL: projectRoot
                ).operationDirectoryURL(for: runID).appendingPathComponent(
                    GenotypingCleanupJournal.planPayloadName
                ).path,
                outputBundlePath: outputBundleURL.path,
                phase: .terminalAppend,
                publishedArtifactsValid: true,
                retainedRootPaths: dispositions.filter {
                    $0.disposition != "removed"
                }.map(\.path),
                underlyingDescription: error.localizedDescription
            )
        }
    }

    private func identityBoundRemovalDisposition(
        plan: GenotypingCleanupPlan,
        url: URL,
        successDisposition: String,
        remover: (URL) throws -> Void
    ) -> AmpliconWorkDirectoryDisposition {
        let path = url.standardizedFileURL.path
        guard let entry = plan.entry(for: url) else {
            return .init(
                path: path,
                disposition: "retained-identity-mismatch",
                error: "No immutable cleanup-plan identity exists for \(path)."
            )
        }
        switch GenotypingIdentityBoundCleanup.remove(entry, remover: remover) {
        case .removed:
            return .init(
                path: path,
                disposition: successDisposition,
                error: nil
            )
        case .identityMismatch(let detail):
            return .init(
                path: path,
                disposition: "retained-identity-mismatch",
                error: detail
            )
        case .failed(let detail):
            return .init(
                path: path,
                disposition: "retained-cleanup-failed",
                error: detail
            )
        case .retained(let quarantinePath):
            return .init(
                path: path,
                disposition: "retained-cleanup-failed",
                error: quarantinePath.map {
                    "Unexpectedly retained at \($0)."
                } ?? "Unexpectedly retained."
            )
        }
    }

    private func identityBoundRetainedDisposition(
        plan: GenotypingCleanupPlan,
        url: URL,
        mutation: (URL) throws -> Void
    ) -> AmpliconWorkDirectoryDisposition {
        let path = url.standardizedFileURL.path
        guard let entry = plan.entry(for: url) else {
            return .init(
                path: path,
                disposition: "retained-identity-mismatch",
                error: "No immutable cleanup-plan identity exists for \(path)."
            )
        }
        switch GenotypingIdentityBoundCleanup.mutateAndRetain(
            entry,
            mutation: mutation
        ) {
        case .retained:
            return .init(
                path: path,
                disposition: "retained-by-request",
                error: nil
            )
        case .identityMismatch(let detail):
            return .init(
                path: path,
                disposition: "retained-identity-mismatch",
                error: detail
            )
        case .failed(let detail):
            return .init(
                path: path,
                disposition: "retained-cleanup-failed",
                error: detail
            )
        case .removed(let quarantinePath):
            return .init(
                path: path,
                disposition: "retained-cleanup-failed",
                error: "Unexpectedly removed via \(quarantinePath)."
            )
        }
    }

    private func rollbackScientificOutputsAfterFinalizationFailure(
        request: ONTBarcodeDemuxGenotypingRunRequest,
        mapping: MappingStepResult,
        preserveReviewableRowCatalog: Bool
    ) -> [AmpliconWorkDirectoryDisposition] {
        let alignmentURLs = [
            request.mappingBAMURL,
            request.mappingBAIURL,
            request.retainedBAMURL,
            request.retainedBAIURL,
        ] + mapping.transientBAMURLs
        let sequenceDirectory = request.outputDirectory
            .appendingPathComponent("artifacts/sequences", isDirectory: true)
        let canonicalProvenanceURL = request.outputDirectory
            .appendingPathComponent(ProvenanceWriter.provenanceFilename)
        var removableURLs = alignmentURLs + [
            request.reportCSVURL,
            request.sampleSummaryCSVURL,
            request.statsJSONURL,
            request.workbookURL,
            request.reportProvenanceURL,
            request.haplotypeAnalysisURL,
            request.specialistPromptSnapshotURL,
            request.provenanceURL,
            canonicalProvenanceURL,
            ProvenanceSigningConfiguration.signatureURL(for: canonicalProvenanceURL),
            ProvenanceSigningConfiguration.publicKeyURL(for: canonicalProvenanceURL),
            ONTGenotypeResultBundle.manifestURL(in: request.outputDirectory),
            request.outputDirectory.appendingPathComponent(
                GenotypeReferenceRecordStoreSnapshot.relativeDatabasePath
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.json"
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.fasta"
            ),
            request.outputDirectory.appendingPathComponent(
                ProvenanceWriter.bundleProvenanceDirectoryName,
                isDirectory: true
            ),
        ]
        if !preserveReviewableRowCatalog {
            removableURLs.append(
                request.outputDirectory.appendingPathComponent(
                    "artifacts/projections/genotype-reviewable-rows.json"
                )
            )
        }
        var dispositions: [AmpliconWorkDirectoryDisposition] = []
        var seen = Set<String>()
        for url in removableURLs.map(\.standardizedFileURL)
            where seen.insert(url.path).inserted
                && FileManager.default.fileExists(atPath: url.path) {
            do {
                try fileRemover(url)
                dispositions.append(.init(
                    path: url.path,
                    disposition: "removed",
                    error: nil
                ))
            } catch {
                dispositions.append(.init(
                    path: url.path,
                    disposition: "retained-cleanup-failed",
                    error: error.localizedDescription
                ))
            }
        }
        return dispositions
    }

    private func relativePath(from directoryURL: URL, to fileURL: URL) -> String {
        let directoryPath = directoryURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        if filePath.hasPrefix(prefix) {
            return String(filePath.dropFirst(prefix.count))
        }
        return filePath
    }

    private func haplotypeAssignmentArgv(
        for request: ONTBarcodeDemuxGenotypingRunRequest,
        resolvedAssayID: String? = nil
    ) -> [String] {
        guard let definitionSetID = request.haplotypeDefinitionSetID else { return [] }
        var argv: [String] = []
        if let assayID = request.haplotypeAssayID ?? resolvedAssayID {
            argv += ["--haplotype-assay", assayID]
        }
        if let speciesCode = request.haplotypeSpeciesCode {
            argv += ["--haplotype-species", speciesCode]
        }
        if let scope = request.haplotypeDefinitionScope {
            argv += ["--haplotype-definition-scope", scope.rawValue]
        }
        argv += ["--haplotype-definition", definitionSetID]
        return argv
    }

    private func canonicalFileDescriptor(url: URL, role: FileRole) throws -> ProvenanceFileDescriptor {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return ProvenanceFileDescriptor(path: standardized.path, role: role)
        }
        return try ProvenanceFileDescriptor.file(url: standardized, role: role)
    }

    private func parameterValues(from values: [String: Any]) -> [String: ParameterValue] {
        values.mapValues(parameterValue(from:))
    }

    private func parameterValue(from value: Any) -> ParameterValue {
        if value is NSNull {
            return .null
        }
        if let boolValue = value as? Bool {
            return .boolean(boolValue)
        }
        if let intValue = value as? Int {
            return .integer(intValue)
        }
        if let doubleValue = value as? Double {
            return .number(doubleValue)
        }
        if let numberValue = value as? NSNumber {
            let doubleValue = numberValue.doubleValue
            if doubleValue.rounded() == doubleValue {
                return .integer(numberValue.intValue)
            }
            return .number(doubleValue)
        }
        if let stringValue = value as? String {
            return .string(stringValue)
        }
        if let arrayValue = value as? [Any] {
            return .array(arrayValue.map(parameterValue(from:)))
        }
        if let dictionaryValue = value as? [String: Any] {
            return .dictionary(parameterValues(from: dictionaryValue))
        }
        return .string(String(describing: value))
    }

    private func deduplicated(_ descriptors: [ProvenanceFileDescriptor]) -> [ProvenanceFileDescriptor] {
        var seen = Set<String>()
        var result: [ProvenanceFileDescriptor] = []
        for descriptor in descriptors {
            let key = "\(descriptor.role.rawValue)\u{0}\(descriptor.path)"
            if seen.insert(key).inserted {
                result.append(descriptor)
            }
        }
        return result
    }

    private func fileDescriptorDictionary(url: URL, role: String) -> [String: Any] {
        var values: [String: Any] = [
            "path": url.path,
            "role": role,
        ]
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            values["exists"] = false
            return values
        }
        values["exists"] = true
        if let size = attributes[.size] as? NSNumber {
            values["sizeBytes"] = size.int64Value
        }
        if let digest = try? ProvenanceFileHasher.sha256(of: url) {
            values["sha256"] = digest
        }
        return values
    }

    private func managedToolDescriptors(ids: [String]) -> [[String: Any]] {
        Self.managedToolDescriptors(ids: ids, manifest: ManagedToolLock.bundled)
    }

    /// Builds provenance descriptors for the tools this pipeline invokes.
    ///
    /// Each id is looked up with `entry(id:)`, so a required-pack tool and an optional pack tool
    /// such as minimap2 both resolve, and `packageSpec` is always the manifest's build-pinned spec.
    static func managedToolDescriptors(ids: [String], manifest: ManagedToolLock) -> [[String: Any]] {
        ids.compactMap { id in
            let source = manifest.entry(id: ManagedToolID(rawValue: id))?.source
            if case .tool? = source, let tool = manifest.tools.first(where: { $0.id == id }) {
                return [
                    "id": tool.id,
                    "environment": tool.environment,
                    "packageSpec": tool.packageSpec,
                    "executables": tool.executables,
                    "version": tool.version as Any? ?? NSNull(),
                    "license": tool.license as Any? ?? NSNull(),
                    "sourceUrl": tool.sourceUrl as Any? ?? NSNull(),
                ]
            }
            if case .packTool(let packID)? = source, let packTool = manifest.packTools.first(where: { $0.packID == packID && $0.toolID == id }) {
                return [
                    "id": packTool.toolID,
                    "packID": packTool.packID,
                    "environment": packTool.environment,
                    "packageSpec": packTool.packageSpec,
                    "executables": packTool.executables,
                    "version": packTool.version,
                    "license": packTool.license as Any? ?? NSNull(),
                    "sourceUrl": packTool.sourceUrl as Any? ?? NSNull(),
                ]
            }
            return nil
        }
    }

    private func fileHandleForWriting(to url: URL) throws -> FileHandle {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try FileHandle(forWritingTo: url)
    }

    private static func url(_ child: URL, isContainedIn parent: URL) -> Bool {
        let childPath = child.standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        let prefix = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
        return childPath == parentPath || childPath.hasPrefix(prefix)
    }

}
