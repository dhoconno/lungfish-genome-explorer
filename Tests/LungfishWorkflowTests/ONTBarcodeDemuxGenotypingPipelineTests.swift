import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

final class ONTBarcodeDemuxGenotypingPipelineTests: XCTestCase {
    func testGenotypeOnlyRequestPreservesIntentInCLIArgv() {
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [URL(fileURLWithPath: "/tmp/reads.fastq")],
            referenceSourceURL: URL(fileURLWithPath: "/tmp/ref.lungfishmhcref"),
            barcodeDefinitionsURL: nil,
            outputDirectory: URL(fileURLWithPath: "/tmp/result"),
            outputName: "result"
        )
        XCTAssertTrue(request.argv.contains("--genotype-only"))
        XCTAssertFalse(request.argv.contains("--haplotype-definition"))
    }

    func testProvenanceToolDescriptorsUseManifestSpecsForManagedAndPackTools() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let descriptors = ONTBarcodeDemuxGenotypingPipeline.managedToolDescriptors(
            ids: ["minimap2", "samtools", "pysam", "openpyxl", "not-a-tool"],
            manifest: manifest
        )
        XCTAssertEqual(descriptors.count, 4, "unknown ids are dropped")

        func descriptor(_ id: String) throws -> [String: Any] {
            try XCTUnwrap(descriptors.first { ($0["id"] as? String) == id }, "missing descriptor for \(id)")
        }

        // minimap2 is an optional pack tool: its spec must be the manifest's build-pinned packTools entry.
        let minimap2 = try descriptor("minimap2")
        let packSpec = try XCTUnwrap(manifest.packTools.first { $0.toolID == "minimap2" })
        XCTAssertEqual(minimap2["packageSpec"] as? String, packSpec.packageSpec)
        XCTAssertEqual(minimap2["packID"] as? String, packSpec.packID)
        XCTAssertEqual(minimap2["version"] as? String, packSpec.version)
        XCTAssertEqual(minimap2["environment"] as? String, packSpec.environment)
        XCTAssertEqual(minimap2["executables"] as? [String], packSpec.executables)
        XCTAssertNotNil(CondaSpec(spec: try XCTUnwrap(packSpec.packageSpec))?.build, "manifest pack spec must carry a build string")

        // samtools is a managed (required-pack) tool: spec comes from manifest.tools.
        let samtools = try descriptor("samtools")
        let managed = try XCTUnwrap(manifest.tool(named: "samtools"))
        XCTAssertEqual(samtools["packageSpec"] as? String, managed.packageSpec)
        XCTAssertEqual(samtools["environment"] as? String, managed.environment)
    }

    func testProcessExitWaiterReturnsAlreadyExitedStatusWithoutTerminationNotification() async throws {
        let terminationRequested = LockedFlag()
        let waiter = ONTGenotypingProcessExitWaiter(pollInterval: 0.001)

        let status = try await waiter.wait(
            tool: "fake minimap2",
            deadline: ONTGenotypingProcessDeadline(timeout: 1),
            observation: ONTGenotypingProcessExitObservation(),
            isRunning: { false },
            terminationStatus: { 23 },
            requestTermination: { terminationRequested.set() }
        )

        XCTAssertEqual(status, 23)
        XCTAssertFalse(terminationRequested.value)
    }

    func testProcessExitWaiterRecoversLostMergeAndIndexTerminationNotifications() async throws {
        let waiter = ONTGenotypingProcessExitWaiter(pollInterval: 0.001)

        for (tool, expectedStatus) in [("samtools merge", Int32(17)), ("samtools index", Int32(19))] {
            let status = try await waiter.wait(
                tool: tool,
                deadline: ONTGenotypingProcessDeadline(timeout: 1),
                observation: ONTGenotypingProcessExitObservation(),
                isRunning: { false },
                terminationStatus: { expectedStatus },
                requestTermination: {}
            )

            XCTAssertEqual(status, expectedStatus, tool)
        }
    }

    func testProcessExitWaiterBoundsMissingExitAndRequestsTermination() async throws {
        let terminationRequested = LockedFlag()
        let waiter = ONTGenotypingProcessExitWaiter(pollInterval: 0.001)

        do {
            _ = try await waiter.wait(
                tool: "fake minimap2",
                deadline: ONTGenotypingProcessDeadline(timeout: 0.01),
                observation: ONTGenotypingProcessExitObservation(),
                isRunning: { true },
                terminationStatus: { 0 },
                requestTermination: { terminationRequested.set() }
            )
            XCTFail("Expected a bounded process wait timeout")
        } catch let error as ONTGenotypingProcessWaitError {
            XCTAssertEqual(error, .timedOut(tool: "fake minimap2", seconds: 0.01))
        }

        XCTAssertTrue(terminationRequested.value)
    }

    func testProcessExitWaiterCancellationRequestsTermination() async {
        let terminationRequested = LockedFlag()
        let waiter = ONTGenotypingProcessExitWaiter(pollInterval: 0.001)
        let task = Task {
            try await waiter.wait(
                tool: "fake minimap2",
                deadline: ONTGenotypingProcessDeadline(timeout: 60),
                observation: ONTGenotypingProcessExitObservation(),
                isRunning: { true },
                terminationStatus: { 0 },
                requestTermination: { terminationRequested.set() }
            )
        }

        await Task.yield()
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertTrue(terminationRequested.value)
        } catch {
            XCTFail("Expected CancellationError, received \(error)")
        }
    }

    func testRequestDefaultsAnalysisNameToOutputBasenameAndAvoidsDuplicateWorkbookSuffix() {
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: URL(fileURLWithPath: "/data/barcode08.lungfishfastq"),
            referenceSourceURL: URL(fileURLWithPath: "/data/reference.lungfishref"),
            barcodeDefinitionsURL: URL(fileURLWithPath: "/data/fluidigm_barcode8.txt"),
            outputDirectory: URL(fileURLWithPath: "/tmp/out", isDirectory: true),
            outputName: "barcode08-mhc"
        )

        XCTAssertEqual(request.analysisName, "barcode08-mhc")
        XCTAssertEqual(request.workbookURL.lastPathComponent, "barcode08-mhc.xlsx")
    }

    func testRequestArgvRecordsRerunnableCLIArguments() {
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: URL(fileURLWithPath: "/data/barcode08.lungfishfastq"),
            referenceSourceURL: URL(fileURLWithPath: "/data/reference.lungfishref"),
            barcodeDefinitionsURL: URL(fileURLWithPath: "/data/fluidigm_barcode8.txt"),
            outputDirectory: URL(fileURLWithPath: "/tmp/out", isDirectory: true),
            outputName: "barcode08-mhc",
            demuxManifestURL: URL(fileURLWithPath: "/data/barcode08.lungfishfastq/demux-manifest.json"),
            analysisName: "ONT08",
            threads: 14,
            sortThreads: 4,
            minSupport: 2,
            haplotypeAssayID: "MHC-exon2-miSeq",
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.rhesus-macaques",
            extraArguments: ["-N", "50"]
        )

        XCTAssertEqual(request.reportCSVURL.lastPathComponent, "barcode08-mhc.retained-demux-genotypes.csv")
        XCTAssertEqual(request.sampleSummaryCSVURL.lastPathComponent, "barcode08-mhc.retained-demux-samples.csv")
        XCTAssertEqual(request.workbookURL.lastPathComponent, "barcode08-mhc_ONT08.xlsx")
        XCTAssertEqual(request.retainedBAMURL.lastPathComponent, "barcode08-mhc.retained.demuxed.bam")
        XCTAssertTrue(request.argv.contains("genotype"))
        XCTAssertEqual(try testValue(after: "--mode", in: request.argv), "ont-barcode-demux")
        XCTAssertEqual(try testValue(after: "--read-type", in: request.argv), "ont")
        XCTAssertTrue(request.argv.contains("--analysis-name"))
        XCTAssertTrue(request.argv.contains("ONT08"))
        XCTAssertEqual(try testValue(after: "--haplotype-assay", in: request.argv), "MHC-exon2-miSeq")
        XCTAssertEqual(
            try testValue(after: "--haplotype-definition", in: request.argv),
            "MHC-exon2-miSeq.rhesus-macaques"
        )
        XCTAssertFalse(request.argv.contains("--require-both-end-softclips"))
        XCTAssertFalse(request.argv.contains("--require-full-reference-span"))
        XCTAssertFalse(request.argv.contains("--allow-indels"))
        XCTAssertFalse(request.argv.contains("--max-mismatches"))
        XCTAssertFalse(request.argv.contains("--demux-retained-reads-only"))
        XCTAssertTrue(request.argv.contains("--extra-args"))
        XCTAssertTrue(request.argv.contains("-N 50"))
    }

    func testRequestDefinesSaneWorkbookNameWithoutComparison() {
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: URL(fileURLWithPath: "/data/barcode08.lungfishfastq"),
            referenceSourceURL: URL(fileURLWithPath: "/data/reference.lungfishref"),
            barcodeDefinitionsURL: URL(fileURLWithPath: "/data/fluidigm_barcode8.txt"),
            outputDirectory: URL(fileURLWithPath: "/tmp/out", isDirectory: true),
            outputName: "barcode08 mhc retained",
            analysisName: "ONT 08"
        )

        XCTAssertEqual(request.outputName, "barcode08-mhc-retained")
        XCTAssertEqual(request.analysisName, "ONT08")
        XCTAssertEqual(request.workbookURL.lastPathComponent, "barcode08-mhc-retained_ONT08.xlsx")
    }

    func testHaplotypeDropoutEvaluatorUsesMinSupportWithoutPercentThresholds() throws {
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: URL(fileURLWithPath: "/data/barcode08.lungfishfastq"),
            referenceSourceURL: URL(fileURLWithPath: "/data/reference.lungfishref"),
            barcodeDefinitionsURL: URL(fileURLWithPath: "/data/fluidigm_barcode8.txt"),
            outputDirectory: URL(fileURLWithPath: "/tmp/out", isDirectory: true),
            minSupport: 10
        )

        let evaluator = try XCTUnwrap(request.haplotypeDropoutEvaluator)
        XCTAssertEqual(evaluator.absolute, 10)
        XCTAssertNil(evaluator.sampleFraction)
        XCTAssertNil(evaluator.locusFraction)
        XCTAssertEqual(evaluator.locusFractionOverrides, [:])
    }

    func testRunWritesCompleteCanonicalProvenanceEnvelope() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)

        let inputFASTQ = root.appendingPathComponent("barcode08.fastq")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("barcode08.lungfishgenotype", isDirectory: true)
        // Definitions are now project-scoped `.lungfishmhcref` bundles (no compiled-in
        // built-ins), so the assay-scoped definition the provenance envelope records is
        // resolved from a bundle whose reference FASTA also drives mapping.
        let referenceBundle = try makeMHCReferenceBundle(
            root: root,
            definition: Self.mhcDefinition(
                id: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
                assayID: "MHC-exon2-miSeq"
            ),
            genotypeLocusDisplayOrder: ["MHC-F", "MHC-B", "MHC-DQA"]
        )
        try "@r0\nACGT\n+\nIIII\n".write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try #"{"sampleTotals":{"DW472":1},"totalInputReads":1}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputFASTQ,
            referenceSourceURL: referenceBundle,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode08-mhc",
            demuxManifestURL: demuxManifest,
            analysisName: nil,
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            haplotypeAssayID: "MHC-exon2-miSeq",
            haplotypeSpeciesCode: "MCM",
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
            extraArguments: ["-N", "5"]
        )

        let result = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let portableManifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        XCTAssertEqual(portableManifest.genotypeLocusDisplayOrder, ["MHC-F", "MHC-B", "MHC-DQA"])
        let portableProvenance = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: outputDirectory.appendingPathComponent(portableManifest.provenancePath)))
        XCTAssertNotNil(portableProvenance.options.explicit["genotypeLocusDisplayOrder"])
        XCTAssertNotNil(portableProvenance.options.resolvedDefaults["genotypeLocusDisplayOrder"])

        let historyOperations = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent(
                ProjectOperationHistoryWriter.historyDirectoryName,
                isDirectory: true
            ),
            includingPropertiesForKeys: nil
        )
        let successOperation = try XCTUnwrap(historyOperations.first {
            FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("cleanup-disposition.json").path
            )
                && !FileManager.default.fileExists(
                    atPath: $0.appendingPathComponent("failure-provenance.json").path
                )
                && !FileManager.default.fileExists(
                    atPath: $0.appendingPathComponent(
                        "failure-provenance-preparation-error.json"
                    ).path
                )
        })
        let successDisposition = try jsonObject(
            at: successOperation.appendingPathComponent(
                "cleanup-disposition.json"
            )
        )
        let successEntries = try XCTUnwrap(
            successDisposition["entries"] as? [[String: Any]]
        )
        XCTAssertTrue(successEntries.contains {
            $0["path"] as? String == request.mappingBAMURL.path
                && $0["disposition"] as? String == "removed"
        })
        XCTAssertTrue(successEntries.contains {
            ($0["path"] as? String)?.hasSuffix("/.amplicon-genotyping") == true
                && $0["disposition"] as? String == "removed"
        })

        XCTAssertEqual(result.provenanceURL.lastPathComponent, ProvenanceRecorder.provenanceFilename)
        let genotypeManifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        let embeddedRecordStore = try XCTUnwrap(genotypeManifest.referenceRecordStore)
        XCTAssertEqual(embeddedRecordStore.databasePath, "metadata/genbank_records.sqlite")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: outputDirectory.appendingPathComponent(embeddedRecordStore.databasePath).path
        ))

        let provenance = try jsonObject(at: request.provenanceURL)
        XCTAssertEqual(provenance["toolName"] as? String, "lungfish fastq genotype")
        XCTAssertEqual(provenance["workflowName"] as? String, "ONT Barcode Demux Genotyping")
        XCTAssertNotNil(provenance["toolVersion"] as? String)
        XCTAssertNotNil(provenance["workflowVersion"] as? String)
        XCTAssertEqual(provenance["argv"] as? [String], request.argv)
        XCTAssertEqual(provenance["durableReplayArgv"] as? [String], request.argv)

        let options = try XCTUnwrap(provenance["options"] as? [String: Any])
        XCTAssertEqual(options["inputFASTQ"] as? String, inputFASTQ.standardizedFileURL.path)
        XCTAssertEqual(options["outputDirectory"] as? String, outputDirectory.standardizedFileURL.path)
        XCTAssertEqual(options["threads"] as? Int, 2)
        XCTAssertEqual(options["sortThreads"] as? Int, 1)
        XCTAssertEqual(options["minSupport"] as? Int, 1)
        XCTAssertEqual(options["mappingPreset"] as? String, "map-ont")
        XCTAssertEqual(options["haplotypeAssayID"] as? String, "MHC-exon2-miSeq")
        XCTAssertEqual(options["haplotypeSpeciesCode"] as? String, "MCM")
        XCTAssertEqual(options["haplotypeDefinitionSetID"] as? String, "MHC-exon2-miSeq.mauritian-cynomolgus-macaques")
        XCTAssertNotNil(options["haplotypeDefinitionSHA256"] as? String)
        XCTAssertEqual(options["requireFullReferenceSpan"] as? Bool, true)
        XCTAssertEqual(options["diagnosticPositionFilter"] as? Bool, false)
        XCTAssertEqual(options["diagnosticPositionStrictLoci"] as? [String], [])
        XCTAssertEqual(options["extraArguments"] as? [String], ["-N", "5"])
        let defaults = try XCTUnwrap(provenance["resolvedDefaults"] as? [String: Any])
        XCTAssertEqual(defaults["sortThreads"] as? Int, 4)
        XCTAssertEqual(defaults["minSupport"] as? Int, 1)
        let runtime = try XCTUnwrap(provenance["runtimeIdentity"] as? [String: Any])
        XCTAssertEqual(runtime["condaRoot"] as? String, condaRoot.standardizedFileURL.path)

        let inputs = try XCTUnwrap(provenance["inputs"] as? [[String: Any]])
        XCTAssertTrue(inputs.contains { record in
            record["path"] as? String == inputFASTQ.standardizedFileURL.path
                && record["sha256"] as? String != nil
                && record["sizeBytes"] as? Int != nil
        }, "\(inputs)")
        XCTAssertTrue(inputs.contains { record in
            record["path"] as? String == barcodeDefinitions.standardizedFileURL.path
                && record["sha256"] as? String != nil
                && record["sizeBytes"] as? Int != nil
        }, "\(inputs)")

        let output = try XCTUnwrap(provenance["output"] as? [String: Any])
        XCTAssertEqual(output["path"] as? String, outputDirectory.standardizedFileURL.path)
        XCTAssertEqual(output["role"] as? String, "output")
        let outputs = try XCTUnwrap(provenance["outputs"] as? [[String: Any]])
        XCTAssertTrue(outputs.contains { record in
            record["path"] as? String == result.workbookURL.path
                && record["sha256"] as? String != nil
                && record["sizeBytes"] as? Int != nil
        }, "\(outputs)")
        let embeddedRecordStoreURL = outputDirectory.appendingPathComponent(embeddedRecordStore.databasePath)
        XCTAssertTrue(outputs.contains { record in
            record["path"] as? String == embeddedRecordStoreURL.path
                && record["sha256"] as? String == embeddedRecordStore.sha256
                && record["sizeBytes"] as? Int != nil
        }, "\(outputs)")
        XCTAssertFalse(outputs.contains { ($0["path"] as? String)?.hasSuffix(".bam") == true }, "\(outputs)")
        XCTAssertFalse(outputs.contains { ($0["path"] as? String)?.hasSuffix(".bam.bai") == true }, "\(outputs)")
        XCTAssertTrue(inputs.contains { record in
            record["role"] as? String == "haplotype-definition"
                && record["sha256"] as? String != nil
                && record["sizeBytes"] as? Int != nil
        }, "\(inputs)")
        let files = try XCTUnwrap(provenance["files"] as? [[String: Any]])
        XCTAssertTrue(files.contains { $0["path"] as? String == inputFASTQ.standardizedFileURL.path })
        XCTAssertTrue(files.contains { $0["path"] as? String == result.workbookURL.path })
        XCTAssertEqual(provenance["exitStatus"] as? Int, 0)
        XCTAssertNotNil(provenance["wallTimeSeconds"] as? Double)

        let steps = try XCTUnwrap(provenance["steps"] as? [[String: Any]])
        XCTAssertFalse(steps.isEmpty)
        XCTAssertTrue(steps.allSatisfy { $0["exitStatus"] as? Int == 0 })
        XCTAssertTrue(steps.allSatisfy { $0["wallTimeSeconds"] as? Double != nil }, "\(steps)")

        let canonicalEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertEqual(canonicalEnvelope.workflowName, "ONT Barcode Demux Genotyping")
        XCTAssertEqual(canonicalEnvelope.toolName, "lungfish fastq genotype")
        XCTAssertEqual(canonicalEnvelope.argv, request.argv)
        XCTAssertEqual(canonicalEnvelope.durableReplayArgv, request.argv)
        XCTAssertEqual(canonicalEnvelope.options.explicit["inputFASTQ"], .string(inputFASTQ.standardizedFileURL.path))
        XCTAssertEqual(canonicalEnvelope.options.explicit["outputDirectory"], .string(outputDirectory.standardizedFileURL.path))
        XCTAssertEqual(canonicalEnvelope.options.explicit["threads"], .integer(2))
        XCTAssertEqual(canonicalEnvelope.options.explicit["haplotypeAssayID"], .string("MHC-exon2-miSeq"))
        XCTAssertEqual(
            canonicalEnvelope.options.explicit["haplotypeDefinitionSetID"],
            .string("MHC-exon2-miSeq.mauritian-cynomolgus-macaques")
        )
        XCTAssertNotNil(canonicalEnvelope.options.explicit["haplotypeDefinitionSHA256"])
        XCTAssertEqual(canonicalEnvelope.options.resolvedDefaults["sortThreads"], .integer(4))
        XCTAssertEqual(canonicalEnvelope.options.resolvedDefaults["minSupport"], .integer(1))
        XCTAssertEqual(canonicalEnvelope.output?.path, outputDirectory.standardizedFileURL.path)
        XCTAssertEqual(canonicalEnvelope.output?.role, .output)
        XCTAssertTrue(canonicalEnvelope.files.contains { descriptor in
            descriptor.path == inputFASTQ.standardizedFileURL.path
                && descriptor.checksumSHA256 != nil
                && descriptor.fileSize != nil
        }, "\(canonicalEnvelope.files)")
        XCTAssertTrue(canonicalEnvelope.outputs.contains { descriptor in
            descriptor.path == result.workbookURL.path
                && descriptor.checksumSHA256 != nil
                && descriptor.fileSize != nil
        }, "\(canonicalEnvelope.outputs)")
        XCTAssertTrue(canonicalEnvelope.outputs.contains { descriptor in
            descriptor.path == embeddedRecordStoreURL.path
                && descriptor.checksumSHA256 == embeddedRecordStore.sha256
                && descriptor.fileSize == UInt64(embeddedRecordStore.sizeBytes)
        }, "\(canonicalEnvelope.outputs)")
        XCTAssertFalse(canonicalEnvelope.outputs.contains { $0.path.hasSuffix(".bam") }, "\(canonicalEnvelope.outputs)")
        XCTAssertFalse(canonicalEnvelope.outputs.contains { $0.path.hasSuffix(".bam.bai") }, "\(canonicalEnvelope.outputs)")
        XCTAssertTrue(canonicalEnvelope.steps.contains { step in
            step.outputs.contains { descriptor in
                descriptor.path == request.mappingBAMURL.path
                    && descriptor.checksumSHA256 != nil
                    && descriptor.fileSize != nil
            }
        }, "\(canonicalEnvelope.steps)")
        XCTAssertTrue(canonicalEnvelope.steps.contains { step in
            step.outputs.contains { descriptor in
                descriptor.path == request.retainedBAMURL.path
                    && descriptor.checksumSHA256 != nil
                    && descriptor.fileSize != nil
            }
        }, "\(canonicalEnvelope.steps)")
        for url in [
            request.mappingBAMURL,
            request.mappingBAIURL,
            request.retainedBAMURL,
            request.retainedBAIURL,
        ] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: url.path),
                "Regenerable ONT genotyping BAM intermediate should be removed: \(url.path)"
            )
        }
        XCTAssertTrue(canonicalEnvelope.files.contains { descriptor in
            descriptor.path.hasSuffix("haplotype-definition.json")
                && descriptor.checksumSHA256 != nil
                && descriptor.fileSize != nil
        }, "\(canonicalEnvelope.files)")
        XCTAssertEqual(canonicalEnvelope.exitStatus, 0)
        XCTAssertNotNil(canonicalEnvelope.wallTimeSeconds)
        XCTAssertFalse(canonicalEnvelope.steps.isEmpty)
        XCTAssertTrue(canonicalEnvelope.steps.allSatisfy { $0.exitStatus == 0 })
        XCTAssertTrue(canonicalEnvelope.steps.allSatisfy { $0.wallTimeSeconds != nil }, "\(canonicalEnvelope.steps)")
    }

    func testRunPublishesUnifiedReportWithoutCurrentWorkbook() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)

        let inputFASTQ = root.appendingPathComponent("barcode08.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("barcode08.lungfishgenotype", isDirectory: true)
        try "@r0\nACGT\n+\nIIII\n".write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try ">allele1\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try #"{"sampleTotals":{"DW472":1},"totalInputReads":1}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputFASTQ,
            referenceSourceURL: referenceFASTA,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode08-mhc",
            demuxManifestURL: demuxManifest,
            threads: 2,
            sortThreads: 1
        )

        let result = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let manifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        let primaryWorkbookURL = try ONTGenotypeResultBundle.primaryWorkbookURL(for: outputDirectory)
        let currentWorkbookURL = try ONTGenotypeResultBundle.currentWorkbookURL(for: outputDirectory)

        XCTAssertNil(manifest.reviewableRowCatalog)
        XCTAssertNil(manifest.currentWorkbookPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.outputDirectory.appendingPathComponent("artifacts/workbooks/current.xlsx").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.workbookURL.appendingPathExtension("provenance.json").path))
        XCTAssertEqual(manifest.primaryWorkbookPath, request.workbookURL.lastPathComponent)
        XCTAssertNil(manifest.workbookRevisions)
        XCTAssertEqual(result.workbookURL, primaryWorkbookURL)
        XCTAssertEqual(currentWorkbookURL, primaryWorkbookURL, "Historical accessor falls back to the only report.")
        let loaded = try ONTGenotypeResultBundle.loadResult(from: outputDirectory)
        XCTAssertEqual(loaded.artifacts.primaryWorkbookURL, primaryWorkbookURL)
        XCTAssertEqual(loaded.artifacts.workbookURL, primaryWorkbookURL)
        let receipt = try jsonObject(at: request.reportProvenanceURL)
        let runtime = try XCTUnwrap(receipt["runtime"] as? [String: Any])
        let renderer = try XCTUnwrap(runtime["renderer"] as? [String: Any])
        XCTAssertEqual((renderer["sheets"] as? [[String: Any]])?.compactMap { $0["name"] as? String },
            ["Genotype Matrix - All", "Genotype Matrix - Filtered", "Export Metadata"])
        XCTAssertEqual((receipt["output"] as? [String: Any])?["path"] as? String, request.workbookURL.path)
        XCTAssertEqual(loaded.calls.first?.passedUniqueReads, 1)
    }

    // MARK: - Run record (the bundle stays out of listings until the run succeeds)

    private final class IncompleteObservation: @unchecked Sendable {
        private let lock = NSLock()
        private var observed: [Bool] = []
        func record(_ value: Bool) { lock.withLock { observed.append(value) } }
        var values: [Bool] { lock.withLock { observed } }
    }

    private func makeRunRecordRequest(
        root: URL,
        lockedReferenceSHA256: String? = nil
    ) throws -> (ONTBarcodeDemuxGenotypingRunRequest, ONTBarcodeDemuxGenotypingPipeline) {
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let inputFASTQ = root.appendingPathComponent("barcode08.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent(
            "Project.lungfish/Analyses/Genotypes/barcode08.lungfishgenotype",
            isDirectory: true
        )
        try "@r0\nACGT\n+\nIIII\n".write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try ">allele1\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try #"{"sampleTotals":{"DW472":1},"totalInputReads":1}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputFASTQ,
            referenceSourceURL: referenceFASTA,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode08-mhc",
            demuxManifestURL: demuxManifest,
            projectURL: root.appendingPathComponent("Project.lungfish", isDirectory: true),
            threads: 2,
            sortThreads: 1,
            lockedReferenceSHA256: lockedReferenceSHA256
        )
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        )
        return (request, pipeline)
    }

    func testDirectCLIRunHidesTheBundleUntilItSucceeds() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (request, pipeline) = try makeRunRecordRequest(root: root)
        let observation = IncompleteObservation()
        let outputDirectory = request.outputDirectory

        _ = try await pipeline.run(request) { fraction, _ in
            if fraction >= 0.04, fraction < 0.98 {
                observation.record(AnalysisRunRecord.isIncomplete(outputDirectory))
            }
        }

        XCTAssertFalse(observation.values.isEmpty)
        XCTAssertTrue(observation.values.allSatisfy { $0 }, "the bundle carries a run record for the whole run")
        XCTAssertFalse(AnalysisRunRecord.isIncomplete(outputDirectory), "success removes the record")
        let siblings = try FileManager.default.contentsOfDirectory(atPath: outputDirectory.deletingLastPathComponent().path)
        XCTAssertFalse(siblings.contains { $0.contains(".creating-") }, "no staging directory is left: \(siblings)")
        XCTAssertFalse(siblings.contains { $0.hasSuffix(".lock") }, "a finished run leaves no lock file: \(siblings)")
    }

    func testRunLaunchedByALiveProducerLeavesItsRecordForThatProducer() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (request, pipeline) = try makeRunRecordRequest(root: root)
        // The app creates the bundle with its own record before starting the CLI.
        let launcherRecord = AnalysisRunRecord(
            analysisName: "Amplicon genotyping",
            command: "app",
            startedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        XCTAssertEqual(try AnalysisRunRecord.beginRun(in: request.outputDirectory, record: launcherRecord), .owned)

        _ = try await pipeline.run(request)

        XCTAssertEqual(AnalysisRunRecord.load(from: request.outputDirectory), launcherRecord,
                       "the launcher completes the bundle when its operation completes")
    }

    func testFailedDirectCLIRunKeepsTheBundleHiddenAndInPlace() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        // A locked-reference digest mismatch fails the run after the bundle exists.
        let (request, pipeline) = try makeRunRecordRequest(root: root, lockedReferenceSHA256: String(repeating: "0", count: 64))

        do {
            _ = try await pipeline.run(request)
            XCTFail("expected the locked reference digest check to fail the run")
        } catch {}

        XCTAssertTrue(FileManager.default.fileExists(atPath: request.outputDirectory.path), "nothing is deleted")
        XCTAssertTrue(AnalysisRunRecord.isIncomplete(request.outputDirectory))
        XCTAssertEqual(AnalysisRunRecord.load(from: request.outputDirectory)?.outcome, .failed)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: request.outputDirectory.deletingLastPathComponent().path)
        XCTAssertFalse(siblings.contains { $0.hasSuffix(".lock") }, "a failed run leaves no lock file: \(siblings)")
    }

    func testRunLockFileStaysOnlyWhileAnActiveSupportWorkspaceRecordsIt() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Lock.lungfish", isDirectory: true)
        let support = project.appendingPathComponent("r.lungfishgenotype/.amplicon-genotyping", isDirectory: true)
        XCTAssertFalse(ONTBarcodeDemuxGenotypingPipeline.runLockFileStillNeeded(supportDirectory: support, projectRoot: project))

        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let request = OwnedWorkDirectoryCreationRequest(
            projectURL: project, parentDirectoryURL: support.deletingLastPathComponent(),
            prefix: ".amplicon-genotyping-", runID: UUID(),
            processIdentity: try OwnedProcessIdentity.current(), state: .active,
            lockRelativePath: ".r.lungfishgenotype.amplicon-genotyping-run.lock",
            keepIntermediates: false, toolName: "test", toolVersion: "test"
        )
        try OwnedWorkDirectoryMarkerStore.bindExistingDirectory(support, request: request)
        XCTAssertTrue(ONTBarcodeDemuxGenotypingPipeline.runLockFileStillNeeded(supportDirectory: support, projectRoot: project))

        try OwnedWorkDirectoryMarkerStore.transition(
            support, expectedProjectURL: project, expectedRunID: request.runID, to: .failed
        )
        XCTAssertFalse(ONTBarcodeDemuxGenotypingPipeline.runLockFileStillNeeded(supportDirectory: support, projectRoot: project))
    }

    func testRunSynthesizesDemuxManifestForImportedONTBarcodeBundleWithoutPriorDemuxOutput() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)

        let inputBundle = root.appendingPathComponent("barcode11.lungfishfastq", isDirectory: true)
        let chunksDirectory = inputBundle.appendingPathComponent("chunks", isDirectory: true)
        let firstChunk = chunksDirectory.appendingPathComponent("chunk-0.fastq")
        let secondChunk = chunksDirectory.appendingPathComponent("chunk-1.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let outputDirectory = root.appendingPathComponent("barcode11-mhc.lungfishgenotype", isDirectory: true)

        try FileManager.default.createDirectory(at: chunksDirectory, withIntermediateDirectories: true)
        try "@r0\nACGT\n+\nIIII\n".write(to: firstChunk, atomically: true, encoding: .utf8)
        try "@r1\nTGCA\n+\nIIII\n".write(to: secondChunk, atomically: true, encoding: .utf8)
        try ">allele1\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try FASTQSourceFileManifest(files: [
            .init(filename: "chunks/chunk-0.fastq", originalPath: firstChunk.path, sizeBytes: 18, isSymlink: false),
            .init(filename: "chunks/chunk-1.fastq", originalPath: secondChunk.path, sizeBytes: 18, isSymlink: false),
        ]).save(to: inputBundle)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputBundle,
            referenceSourceURL: referenceFASTA,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode11-mhc",
            threads: 2,
            sortThreads: 1,
            keepIntermediates: true
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let manifestURL = outputDirectory
            .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
            .appendingPathComponent("inputs", isDirectory: true)
            .appendingPathComponent("demux-manifest.json")
        let manifest = try jsonObject(at: manifestURL)
        XCTAssertEqual(manifest["inputReadCount"] as? Int, 2)
        let barcodes = try XCTUnwrap(manifest["barcodes"] as? [[String: Any]])
        XCTAssertEqual(barcodes.map { $0["barcodeID"] as? String }, ["DW472"])
        XCTAssertNil(barcodes.first?["readCount"] as? Int)
        XCTAssertEqual(manifest["manifestSource"] as? String, "synthesized-from-fastq-inputs")
        let workMarker = try OwnedWorkDirectoryMarkerStore.load(
            from: outputDirectory.appendingPathComponent(".amplicon-genotyping"),
            expectedProjectURL: root
        )
        XCTAssertEqual(workMarker.state, .completed)
        XCTAssertTrue(workMarker.keepIntermediates)
        XCTAssertTrue(workMarker.lockRelativePath?.hasSuffix(".lock") == true)
    }

    func testRunCapturesPrimaryHaplotypeAnalysisDefinitionAndPromptInUnifiedReport() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)

        let inputFASTQ = root.appendingPathComponent("barcode08.fastq")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("barcode08.lungfishgenotype", isDirectory: true)
        let referenceBundle = try makeMHCReferenceBundle(
            root: root,
            definition: Self.mhcDefinition(
                id: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
                assayID: "MHC-exon2-miSeq"
            )
        )
        try "@r0\nACGT\n+\nIIII\n".write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try #"{"sampleTotals":{"DW472":1},"totalInputReads":1}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputFASTQ,
            referenceSourceURL: referenceBundle,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode08-mhc",
            demuxManifestURL: demuxManifest,
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            haplotypeDropoutLocusFraction: 0.05,
            haplotypeAssayID: "MHC-exon2-miSeq",
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
            presetID: MCMHaplotypingPreset.mcmMHCmiseq.id,
            presetVersion: MCMHaplotypingPreset.mcmMHCmiseq.version
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let manifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        XCTAssertNil(manifest.currentWorkbookPath)
        XCTAssertNil(manifest.workbookRevisions)
        XCTAssertEqual(manifest.primaryWorkbookPath, request.workbookURL.lastPathComponent)
        let receipt = try jsonObject(at: request.reportProvenanceURL)
        let snapshotDescriptor = try XCTUnwrap(receipt["snapshot"] as? [String: Any])
        let snapshot = try JSONDecoder().decode(GenotypeWorkbookPresentation.Snapshot.self,
            from: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(snapshotDescriptor["path"] as? String))))
        XCTAssertTrue(snapshot.hasHaplotypeContent)
        let primary = try JSONDecoder().decode(GenotypeHaplotypeAnalysis.self, from: Data(contentsOf: request.haplotypeAnalysisURL))
        XCTAssertEqual(primary.samples.first?.sample, "DW472")
        XCTAssertEqual(snapshot.calls.first { $0.sampleID == "DW472" && $0.locus == "MHC-A" }?.h1.pipeline, "M1A")
        XCTAssertEqual(snapshot.calls.first { $0.sampleID == "DW472" && $0.locus == "MHC-DQ" }?.h1.pipeline, "M1DQ")
        let files = try FileManager.default.subpathsOfDirectory(atPath: outputDirectory.path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".current-haplotype-analysis.json") || $0.hasSuffix("/current.xlsx") })
        // AI haplotyping is
        // disabled, so the run no longer copies the AI specialist prompt
        // into artifacts/ai-haplotyping/prompts or records a provenance
        // step for it.
        let prompt = request.specialistPromptSnapshotURL
        XCTAssertFalse(FileManager.default.fileExists(atPath: prompt.path))
        XCTAssertFalse(files.contains { $0.contains("ai-haplotyping") })
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertFalse(envelope.outputs.contains { $0.path == prompt.path })
        XCTAssertTrue(envelope.outputs.contains { $0.path == request.haplotypeAnalysisURL.path })
        XCTAssertFalse(envelope.steps.contains { $0.toolName == "MCM specialist prompt snapshot" })
        let definitionInputs = envelope.steps.flatMap(\.inputs).filter { $0.path.hasSuffix("haplotype-definition.json") }
        XCTAssertFalse(definitionInputs.isEmpty)
        let frozenURL = GenotypeHaplotypeAnalysisResolver.retainedDefinitionSnapshotURL(for: outputDirectory)
        let frozenBytes = try Data(contentsOf: frozenURL)
        XCTAssertTrue(envelope.outputs.contains { $0.path == frozenURL.path })
        let capturedDefinition = try JSONDecoder().decode(GenotypeHaplotypeDefinitionSet.self, from: XCTUnwrap(snapshot.capturedScientificInputs?["definition.json"]))
        XCTAssertEqual(capturedDefinition, try JSONDecoder().decode(GenotypeHaplotypeDefinitionSet.self, from: frozenBytes))
        let witness = try XCTUnwrap((receipt["inputs"] as? [[String: Any]])?.first { $0["path"] as? String == frozenURL.path })
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(witness["capturedPath"] as? String))), frozenBytes)
        for descriptor in definitionInputs {
            XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: URL(fileURLWithPath: descriptor.path)))
        }

    }

    func testAutoModeWithBarcodesAndMultipleInputsUsesONTPresetAndAllInputs() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)

        let firstFASTQ = root.appendingPathComponent("barcode10.fastq")
        let secondFASTQ = root.appendingPathComponent("barcode11.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("combined-mhc.lungfishgenotype", isDirectory: true)
        try "@r0\nACGT\n+\nIIII\n".write(to: firstFASTQ, atomically: true, encoding: .utf8)
        try "@r1\nACGT\n+\nIIII\n".write(to: secondFASTQ, atomically: true, encoding: .utf8)
        try ">allele1\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)
        try #"{"sampleTotals":{"DW472":2},"totalInputReads":2}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [firstFASTQ, secondFASTQ],
            referenceSourceURL: referenceFASTA,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "combined-mhc",
            demuxManifestURL: demuxManifest,
            threads: 2,
            sortThreads: 1
        )

        let result = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let provenance = try jsonObject(at: request.provenanceURL)
        let options = try XCTUnwrap(provenance["options"] as? [String: Any])
        XCTAssertEqual(options["resolvedMode"] as? String, AmpliconGenotypingMode.ontBarcodeDemux.rawValue)
        XCTAssertEqual(options["resolvedReadType"] as? String, AmpliconGenotypingReadType.ont.rawValue)
        XCTAssertEqual(options["mappingPreset"] as? String, "map-ont")
        XCTAssertEqual(options["inputFASTQs"] as? [String], [
            firstFASTQ.standardizedFileURL.path,
            secondFASTQ.standardizedFileURL.path,
        ])
        XCTAssertEqual(provenance["mappingInputFileCount"] as? Int, 2)

        let canonicalEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertEqual(canonicalEnvelope.options.explicit["resolvedMode"], .string("ont-barcode-demux"))
        XCTAssertEqual(canonicalEnvelope.options.explicit["resolvedReadType"], .string("ont"))
        XCTAssertEqual(canonicalEnvelope.options.explicit["mappingPreset"], .string("map-ont"))
        XCTAssertTrue(canonicalEnvelope.files.contains { $0.path == firstFASTQ.standardizedFileURL.path })
        XCTAssertTrue(canonicalEnvelope.files.contains { $0.path == secondFASTQ.standardizedFileURL.path })
        XCTAssertEqual(result.provenanceURL.lastPathComponent, ProvenanceRecorder.provenanceFilename)
    }

    func testRunIlluminaModeConsumesPreparedSampleBundlesWithoutMergingReads() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("miseq-mhc.lungfishgenotype", isDirectory: true)
        try """
        >A1_063_01
        ACGTACGT
        >14_M1_DQA1_24_03
        ACGTACGT
        >14_M1_DQB1_18_01_01
        ACGTACGT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        ACGTACGT
        >14_M4_DQB1_06_08
        ACGTACGT

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)

        let sampleA = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "ACGTACGT"
        )
        let sampleB = try makeMergedFASTQBundle(
            root: root,
            name: "DW002",
            sequence: "ACGTACGT"
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sampleA.bundleURL, sampleB.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-mhc",
            analysisName: "MiSeqMHC",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let catalogURL = outputDirectory.appendingPathComponent(
            "artifacts/projections/genotype-reviewable-rows.json"
        )
        let priorCatalog = Data("prior-reviewable-row-catalog".utf8)
        try FileManager.default.createDirectory(
            at: catalogURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try priorCatalog.write(to: catalogURL)

        let failingPipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            ),
            fileRemover: { url in
                if url.standardizedFileURL
                    == request.reportCSVURL.standardizedFileURL {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            },
            reviewableRowCatalogPublisher: {
                inputs, outputDirectory, authorityCheck in
                guard let rosterIndex = inputs.argv.firstIndex(
                    of: "--sample-roster"
                ),
                inputs.argv.indices.contains(rosterIndex + 1) else {
                    throw GenotypeReviewableRowCatalogPublisherError
                        .invalidInputDescriptor("missing test sample roster")
                }
                let rosterURL = URL(
                    fileURLWithPath: inputs.argv[rosterIndex + 1]
                )
                var changedRoster = try Data(contentsOf: rosterURL)
                changedRoster.append(0x0a)
                let changedRosterData = changedRoster
                return try GenotypeReviewableRowCatalogPublisher()
                    .publish(
                        inputs,
                        to: outputDirectory,
                        postPublicationAuthorityCheck: {
                            try changedRosterData.write(
                                to: rosterURL,
                                options: .atomic
                            )
                            try authorityCheck()
                        }
                    )
            }
        )
        do {
            _ = try await failingPipeline.run(request)
            XCTFail("Expected review catalog publication failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("authority changed"),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains(request.reportCSVURL.path),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains("permission")
                    || error.localizedDescription.contains("write"),
                error.localizedDescription
            )
            let failedEnvelope = try XCTUnwrap(
                ProvenanceEnvelopeReader.load(from: outputDirectory)
            )
            XCTAssertEqual(failedEnvelope.exitStatus, 1)
            let failedStep = try XCTUnwrap(failedEnvelope.steps.first {
                $0.toolName == "lungfish genotype reviewable row catalog publisher"
            })
            XCTAssertFalse(failedStep.argv.isEmpty)
            XCTAssertEqual(failedStep.exitStatus, 1)
            XCTAssertTrue(
                failedStep.stderr?.contains("authority changed")
                    == true
            )
            XCTAssertFalse(failedStep.inputs.isEmpty)
            XCTAssertEqual(failedStep.outputs.first?.path, catalogURL.path)
            XCTAssertTrue(failedEnvelope.stderr?.contains("authority changed") == true)
            XCTAssertEqual(try Data(contentsOf: catalogURL), priorCatalog)

            let operationRoot = try XCTUnwrap(
                FileManager.default.contentsOfDirectory(
                    at: root.appendingPathComponent(
                        ProjectOperationHistoryWriter.historyDirectoryName,
                        isDirectory: true
                    ),
                    includingPropertiesForKeys: nil
                ).first
            )
            let disposition = try jsonObject(
                at: operationRoot.appendingPathComponent(
                    "cleanup-disposition.json"
                )
            )
            let entries = try XCTUnwrap(
                disposition["entries"] as? [[String: Any]]
            )
            XCTAssertTrue(entries.contains {
                $0["path"] as? String
                    == request.reportCSVURL.standardizedFileURL.path
                    && $0["disposition"] as? String
                        == "retained-cleanup-failed"
                    && ($0["error"] as? String)?.isEmpty == false
            })
        }

        let result = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let successHistoryOperations =
            try FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent(
                    ProjectOperationHistoryWriter.historyDirectoryName,
                    isDirectory: true
                ),
                includingPropertiesForKeys: nil
            )
        let miSeqSuccessOperation = try XCTUnwrap(
            successHistoryOperations.first {
                FileManager.default.fileExists(
                    atPath: $0.appendingPathComponent(
                        "cleanup-disposition.json"
                    ).path
                )
                    && !FileManager.default.fileExists(
                        atPath: $0.appendingPathComponent(
                            "failure-provenance.json"
                        ).path
                    )
            }
        )
        let miSeqSuccessDisposition = try jsonObject(
            at: miSeqSuccessOperation.appendingPathComponent(
                "cleanup-disposition.json"
            )
        )
        let miSeqSuccessEntries = try XCTUnwrap(
            miSeqSuccessDisposition["entries"] as? [[String: Any]]
        )
        XCTAssertTrue(miSeqSuccessEntries.contains {
            $0["path"] as? String == request.mappingBAMURL.path
                && $0["disposition"] as? String == "removed"
        })

        XCTAssertEqual(result.provenanceURL.lastPathComponent, ProvenanceRecorder.provenanceFilename)
        XCTAssertEqual(Array(request.argv.prefix(3)), ["lungfish-cli", "fastq", "genotype-cohort"])
        XCTAssertEqual(try testValue(after: "--mode", in: request.argv), "illumina-paired")
        XCTAssertEqual(try testValue(after: "--read-type", in: request.argv), "illumina")
        XCTAssertFalse(request.argv.contains("--barcodes"))

        let provenance = try jsonObject(at: request.provenanceURL)
        XCTAssertEqual(provenance["toolName"] as? String, "lungfish fastq genotype")
        XCTAssertEqual(provenance["workflowName"] as? String, "Illumina Paired Amplicon Genotyping")
        let options = try XCTUnwrap(provenance["options"] as? [String: Any])
        XCTAssertEqual(options["resolvedMode"] as? String, "illumina-paired")
        XCTAssertEqual(options["resolvedReadType"] as? String, "illumina")
        XCTAssertEqual(options["mappingPreset"] as? String, "sr")
        XCTAssertEqual(options["requireBothEndSoftclips"] as? Bool, false)
        XCTAssertEqual(options["demuxRetainedReadsOnly"] as? Bool, false)
        XCTAssertTrue(options["illuminaMergeResults"] is NSNull)
        let preparation = try XCTUnwrap(options["illuminaInputPreparation"] as? [String: Any])
        XCTAssertEqual(preparation["internalMergePerformed"] as? Bool, false)
        XCTAssertEqual(preparation["pairMergePerformedDuringRun"] as? Bool, false)
        // Present-and-false, never absent, so a pre-merged bundle is
        // distinguishable from an artifact written before merging was recorded.
        let premergedStats = try jsonObject(at: request.statsJSONURL)
        XCTAssertEqual(premergedStats["pairMergePerformedDuringRun"] as? Bool, false)
        XCTAssertNil(premergedStats["pairMergeSummary"])
        XCTAssertNil(premergedStats["sampleManifest"])

        let inputs = try XCTUnwrap(provenance["inputs"] as? [[String: Any]])
        XCTAssertTrue(inputs.contains { $0["path"] as? String == sampleA.fastqURL.standardizedFileURL.path && $0["sha256"] as? String != nil }, "\(inputs)")
        XCTAssertTrue(inputs.contains { $0["path"] as? String == sampleB.fastqURL.standardizedFileURL.path && $0["sha256"] as? String != nil }, "\(inputs)")
        XCTAssertFalse(inputs.contains { ($0["path"] as? String)?.hasSuffix("merge-illumina-pairs.py") == true }, "\(inputs)")
        XCTAssertFalse(inputs.contains { ($0["path"] as? String)?.contains("illumina-merged") == true }, "\(inputs)")
        XCTAssertTrue(inputs.contains { ($0["path"] as? String)?.hasSuffix("illumina-sample-manifest.json") == true }, "\(inputs)")

        let canonicalEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertEqual(canonicalEnvelope.workflowName, "Illumina Paired Amplicon Genotyping")
        XCTAssertEqual(canonicalEnvelope.toolName, "lungfish fastq genotype")
        XCTAssertEqual(canonicalEnvelope.options.explicit["resolvedMode"], .string("illumina-paired"))
        XCTAssertEqual(canonicalEnvelope.options.explicit["resolvedReadType"], .string("illumina"))
        XCTAssertEqual(canonicalEnvelope.options.explicit["illuminaMergeResults"], .null)
        XCTAssertTrue(canonicalEnvelope.files.contains { $0.path == sampleB.fastqURL.standardizedFileURL.path && $0.checksumSHA256 != nil })
        XCTAssertFalse(canonicalEnvelope.files.contains { $0.path.hasSuffix("merge-illumina-pairs.py") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.retainedBAMURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.retainedBAIURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.mappingBAMURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.mappingBAIURL.path))
        XCTAssertTrue(canonicalEnvelope.outputs.contains { descriptor in
            descriptor.path == request.retainedBAMURL.path
                && descriptor.checksumSHA256 != nil
                && descriptor.fileSize != nil
        })
        XCTAssertTrue(canonicalEnvelope.outputs.contains { descriptor in
            descriptor.path == request.retainedBAIURL.path
                && descriptor.checksumSHA256 != nil
                && descriptor.fileSize != nil
        })
        XCTAssertTrue(canonicalEnvelope.steps.contains { step in
            step.toolName == "Lungfish Provisional exon 2 artifact publisher"
                && step.inputs.contains { $0.path == request.reportCSVURL.path }
                && step.inputs.contains { $0.path == referenceFASTA.standardizedFileURL.path }
                && step.outputs.isEmpty
                && step.exitStatus == 0
        })
        let reviewCatalogStep = try XCTUnwrap(canonicalEnvelope.steps.first {
            $0.toolName == "lungfish genotype reviewable row catalog publisher"
        })
        XCTAssertEqual(reviewCatalogStep.argv, reviewCatalogStep.durableReplayArgv)
        XCTAssertEqual(reviewCatalogStep.exitStatus, 0)
        XCTAssertNil(reviewCatalogStep.stderr)

        let manifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        XCTAssertEqual(manifest.workflowKind, .miSeqAmpliconMHCGenotype)
        XCTAssertEqual(manifest.workflowMode, .genotypeOnly)
        XCTAssertNil(manifest.haplotypeAnalysisPath)
        XCTAssertNil(manifest.haplotypeDefinitionSetID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.haplotypeAnalysisURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:
            GenotypeHaplotypeAnalysisResolver.retainedDefinitionSnapshotURL(for: outputDirectory).path))
        XCTAssertNotNil(manifest.alignmentArtifacts?.genotypingEvidence)
        XCTAssertNil(manifest.alignmentArtifacts?.reciprocalEvidence)
        XCTAssertNil(manifest.provisionalExon2Artifacts)
        let evidence = try XCTUnwrap(manifest.alignmentArtifacts?.genotypingEvidence)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(evidence.bam.path).path
            )
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(evidence.bai.path).path
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(".amplicon-genotyping").path
            ),
            "Default success cleanup must remove the regenerable support root"
        )
        let reviewCatalog = try XCTUnwrap(manifest.reviewableRowCatalog)
        let reviewCatalogURL = outputDirectory.appendingPathComponent(reviewCatalog.path)
        XCTAssertEqual(
            reviewCatalog.sha256,
            try ProvenanceFileHasher.sha256(of: reviewCatalogURL)
        )
        XCTAssertEqual(
            reviewCatalog.sizeBytes,
            Int64(try ProvenanceFileHasher.fileSize(of: reviewCatalogURL))
        )
    }

    func testRunIlluminaModeRecordsRunTimePairMergeInDurableStatsJSON() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("miseq-unmerged.lungfishgenotype", isDirectory: true)
        try """
        >A1_063_01
        ACGTACGT
        >14_M1_DQA1_24_03
        ACGTACGT
        >14_M1_DQB1_18_01_01
        ACGTACGT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        ACGTACGT
        >14_M4_DQB1_06_08
        ACGTACGT

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)

        let unmerged = try makeInterleavedPairFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "ACGTACGT",
            fragments: 3
        )
        let premerged = try makeMergedFASTQBundle(
            root: root,
            name: "DW002",
            sequence: "ACGTACGT"
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [unmerged.bundleURL, premerged.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-unmerged",
            analysisName: "MiSeqUnmerged",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )

        let announcements = LockedMessages()
        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request) { _, message in
            announcements.append(message)
        }

        // The support root holding the sample manifest is deleted on success,
        // so the merge record has to live in an artifact that survives.
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(".amplicon-genotyping").path
            )
        )
        let stats = try jsonObject(at: request.statsJSONURL)
        XCTAssertEqual(stats["pairMergePerformedDuringRun"] as? Bool, true)
        let summary = try XCTUnwrap(stats["pairMergeSummary"] as? [String: Any])
        XCTAssertEqual(summary["mergedSampleCount"] as? Int, 1)
        XCTAssertEqual(summary["totalSampleCount"] as? Int, 2)
        XCTAssertEqual(summary["mergedFragments"] as? Int, 3)
        XCTAssertEqual(summary["unmergedReads"] as? Int, 0)
        XCTAssertEqual(summary["tool"] as? String, "bbmerge.sh")
        XCTAssertTrue(
            (summary["reason"] as? String)?.contains("Illumina Amplicon Merge") == true,
            "\(summary)"
        )
        let mergedSamples = try XCTUnwrap(summary["mergedSamples"] as? [[String: Any]])
        XCTAssertEqual(mergedSamples.count, 1)
        XCTAssertEqual(mergedSamples.first?["sample"] as? String, "DW001")
        XCTAssertEqual(mergedSamples.first?["mergedFragments"] as? Int, 3)
        XCTAssertEqual(mergedSamples.first?["disposition"] as? String, "bbmerge-merged")

        // The stats JSON used to point at the scratch manifest, which is gone by
        // the time anybody reads it.
        if let manifestPath = stats["sampleManifest"] as? String {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: manifestPath),
                "sampleManifest must not reference a deleted path: \(manifestPath)"
            )
        }

        // The announcement stays, so an operator watching the run still sees it.
        let announcedMessages = announcements.values
        XCTAssertTrue(
            announcedMessages.contains { $0.contains("unmerged read pairs") },
            "\(announcedMessages)"
        )

        let provenance = try jsonObject(at: request.provenanceURL)
        let options = try XCTUnwrap(provenance["options"] as? [String: Any])
        let preparation = try XCTUnwrap(options["illuminaInputPreparation"] as? [String: Any])
        XCTAssertEqual(preparation["internalMergePerformed"] as? Bool, true)
    }

    /// The run denominator handed to the retained-read filter used to sum
    /// each sample's raw record count, so a run of merged pairs reported
    /// `overall_unique_retained_percent` at half of every sample's value
    /// (376 fragments over 752 mate records). It now sums the same
    /// fragment-denominated `totalPairs` the per-sample percentages use, and
    /// says so.
    func testRunIlluminaModeCountsTheRunDenominatorInFragments() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("miseq-fragments.lungfishgenotype", isDirectory: true)
        try """
        >A1_063_01
        ACGTACGT
        >14_M1_DQA1_24_03
        ACGTACGT
        >14_M1_DQB1_18_01_01
        ACGTACGT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        ACGTACGT
        >14_M4_DQB1_06_08
        ACGTACGT

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)

        // DW001 holds 3 unmerged pairs (6 mate records); DW002 one merged read.
        let unmerged = try makeInterleavedPairFASTQBundle(root: root, name: "DW001", sequence: "ACGTACGT", fragments: 3)
        let premerged = try makeMergedFASTQBundle(root: root, name: "DW002", sequence: "ACGTACGT")

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [unmerged.bundleURL, premerged.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-fragments",
            analysisName: "MiSeqFragments",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            keepIntermediates: true,
            mode: .illuminaPaired,
            readType: .illumina
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let manifestURL = outputDirectory
            .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
            .appendingPathComponent("inputs", isDirectory: true)
            .appendingPathComponent("illumina-sample-manifest.json")
        let manifest = try jsonObject(at: manifestURL)
        XCTAssertEqual(manifest["inputReadCount"] as? Int, 4, "3 merged fragments + 1 pre-merged read")
        XCTAssertEqual(manifest["inputReadCountUnit"] as? String, "fragments")
        XCTAssertEqual(manifest["inputRecordCount"] as? Int, 7, "6 mate records + 1 pre-merged read")
        let samples = try XCTUnwrap(manifest["samples"] as? [[String: Any]])
        XCTAssertEqual(samples.map { $0["totalPairs"] as? Int }, [3, 1])
        XCTAssertEqual(samples.map { $0["readCount"] as? Int }, [6, 1])
        XCTAssertEqual(
            samples.map { $0["totalPairs"] as? Int }.compactMap { $0 }.reduce(0, +),
            manifest["inputReadCount"] as? Int,
            "the run denominator is the sum of the per-sample denominators"
        )
    }

    func testImportedPlainFASTACompletesAmpliconPipelineAndRealWorkbook() async throws {
        let python = ProcessInfo.processInfo.environment["LUNGFISH_TEST_OPENPYXL_PYTHON"]
            ?? (try? runPython(["-c", "import openpyxl, sys; print(sys.executable)"]))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let python else { throw XCTSkip("An openpyxl Python runtime is required; set LUNGFISH_TEST_OPENPYXL_PYTHON") }
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let micromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot, genotypeRows: [
            "DW001,05_M4_A1_031_01,11,11", "DW001,16_A102,3,3", "DW001,unclassified-control,2,2",
        ])
        // Mapping/filtering remain deterministic test doubles; the workbook writer
        // runs the production Python script against a real openpyxl installation.
        let reportPython = condaRoot.appendingPathComponent("envs/openpyxl/bin/python")
        try FileManager.default.removeItem(at: reportPython)
        try FileManager.default.createSymbolicLink(atPath: reportPython.path, withDestinationPath: python)
        let fasta = root.appendingPathComponent("legacy.fa")
        try ">05_M4_A1_031_01\nAACCGGTT\n>16_A102\nAAAACCCC\n>unclassified-control\nTTTTGGGG\n".write(to: fasta, atomically: true, encoding: .utf8)
        let reference = try await ReferenceBundleBuilder().build(configuration: BuildConfiguration(
            name: "Legacy raw", identifier: "test.legacy-raw", fastaURL: fasta,
            outputDirectory: root, source: SourceInfo(organism: "Macaca fascicularis", assembly: "test"),
            compressFASTA: false
        ))
        let sample = try makeMergedFASTQBundle(root: root, name: "DW001", sequence: "AACCGGTT")
        let output = root.appendingPathComponent("legacy.lungfishgenotype", isDirectory: true)
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL], referenceSourceURL: reference,
            outputDirectory: output, outputName: "legacy", threads: 2, sortThreads: 1,
            minSupport: 1, mode: .illuminaPaired, readType: .illumina
        )
        _ = try await ONTBarcodeDemuxGenotypingPipeline(condaManager: CondaManager(
            rootPrefix: condaRoot, bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "test-micromamba" }
        )).run(request)
        let result = try ONTGenotypeResultBundle.loadResult(from: output)
        XCTAssertEqual(Set(result.calls.map(\.genotype)), Set(["05_M4_A1_031_01", "16_A102", "unclassified-control"]))
        XCTAssertEqual(result.calls.first { $0.genotype == "16_A102" }?.locusGroup, "Unknown")
        let catalog = try XCTUnwrap(result.reviewableRowCatalog)
        XCTAssertEqual(Set(catalog.rows.map(\.displayName)), Set(result.calls.map(\.genotype)))
        XCTAssertEqual(catalog.rows.first { $0.displayName == "05_M4_A1_031_01" }?.supportBySample["DW001"], 11)
        XCTAssertEqual(catalog.rows.first { $0.displayName == "16_A102" }?.locus, "Unknown")
        let workbook = try ONTGenotypeResultBundle.currentWorkbookURL(for: output)
        let inspection = try runPython([
            "-c", "import sys,zipfile; from openpyxl import load_workbook; assert zipfile.is_zipfile(sys.argv[1]); w=load_workbook(sys.argv[1]); assert any(c.value == 'DW001' for s in w for row in s for c in row); print(len(w.sheetnames))",
            workbook.path,
        ], environment: ["PATH": URL(fileURLWithPath: python).deletingLastPathComponent().path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "")])
        XCTAssertGreaterThan(Int(inspection.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0, 0)
        let provenance = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: output))
        XCTAssertTrue(provenance.outputs.contains { $0.path == workbook.path && $0.checksumSHA256 != nil && $0.fileSize != nil })
        XCTAssertTrue(provenance.steps.contains { $0.toolName == "minimap2" })
    }

    func testRunIlluminaModePublishesObservedNovelSequenceAsProvisionalExon2() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let provisionalGenotype = "Mafa-A1*007:08:01:01_1nt_nov"
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot,
            genotypeRows: [
                "DW001,\(provisionalGenotype),12,11",
                "DW001,Mafa-B*013:01,8,8",
            ]
        )
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent(
            "miseq-provisional.lungfishgenotype",
            isDirectory: true
        )
        try """
        >\(provisionalGenotype)
        AACCGGTT
        >Mafa-B*013:01
        TTTTCCCC

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-provisional",
            analysisName: "MiSeq provisional",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let result = try ONTGenotypeResultBundle.loadResult(from: outputDirectory)
        let provisional = try XCTUnwrap(
            result.provisionalExon2SequencesByGenotype[provisionalGenotype]
        )
        XCTAssertEqual(provisional.designation, "Provisional exon 2")
        XCTAssertEqual(provisional.sequence, "AACCGGTT")
        XCTAssertEqual(provisional.sampleSupport, [
            ONTGenotypeProvisionalExon2SampleSupport(
                sample: "DW001",
                passedAlignments: 12,
                passedUniqueReads: 11
            ),
        ])
        let catalogURL = try XCTUnwrap(result.provisionalExon2ArtifactURLs.catalogJSON)
        let fastaURL = try XCTUnwrap(result.provisionalExon2ArtifactURLs.sequencesFASTA)
        XCTAssertTrue(FileManager.default.fileExists(atPath: catalogURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fastaURL.path))
        XCTAssertEqual(result.alignmentArtifactURLs.genotypingBAM, request.retainedBAMURL)
        XCTAssertEqual(result.alignmentArtifactURLs.genotypingBAI, request.retainedBAIURL)
        XCTAssertNil(result.alignmentArtifactURLs.reciprocalBAM)
        XCTAssertNil(result.alignmentArtifactURLs.reciprocalBAI)
        let reviewCatalog = try XCTUnwrap(result.reviewableRowCatalog)
        let provisionalReviewRow = try XCTUnwrap(reviewCatalog.rows.first {
            $0.displayName == provisionalGenotype
        })
        XCTAssertEqual(provisionalReviewRow.kind, .provisionalExon2)
        XCTAssertEqual(provisionalReviewRow.stableID, "sha256:\(provisional.sequenceSHA256)")
        XCTAssertEqual(reviewCatalog.samples, ["DW001"])
        XCTAssertEqual(
            provisionalReviewRow.supportBySample,
            ["DW001": 11]
        )

        let canonicalEnvelope = try XCTUnwrap(
            ProvenanceEnvelopeReader.load(from: outputDirectory)
        )
        for artifactURL in [request.retainedBAMURL, request.retainedBAIURL, catalogURL, fastaURL] {
            XCTAssertTrue(canonicalEnvelope.outputs.contains { descriptor in
                descriptor.path == artifactURL.standardizedFileURL.path
                    && descriptor.checksumSHA256 != nil
                    && descriptor.fileSize != nil
            }, "Missing durable scientific output \(artifactURL.path)")
        }
        let publicationStep = try XCTUnwrap(canonicalEnvelope.steps.first {
            $0.toolName == "Lungfish Provisional exon 2 artifact publisher"
        })
        XCTAssertEqual(publicationStep.argv, publicationStep.durableReplayArgv)
        XCTAssertEqual(publicationStep.resolvedOptions["databaseResolution"], .boolean(false))
        XCTAssertEqual(Set(publicationStep.outputs.map(\.path)), Set([catalogURL.path, fastaURL.path]))
    }

    func testIlluminaProvisionalPublicationFailureRollsBackScientificOutputs() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let missingGenotype = "Mafa-A1*007:08:01:01_1nt_nov"
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot,
            genotypeRows: [
                "DW001,\(missingGenotype),12,11",
            ]
        )
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try """
        >Mafa-B*013:01
        TTTTCCCC

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let outputDirectory = root.appendingPathComponent(
            "miseq-provisional-failure.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-provisional-failure",
            analysisName: "MiSeq provisional failure",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
            XCTFail("Expected provisional publication to fail")
        } catch {
            XCTAssertEqual(
                error as? AmpliconGenotypeScientificArtifactPublisherError,
                .missingReferenceRecord(missingGenotype)
            )
        }

        for url in [
            request.mappingBAMURL,
            request.mappingBAIURL,
            request.retainedBAMURL,
            request.retainedBAIURL,
            request.reportCSVURL,
            request.sampleSummaryCSVURL,
            request.statsJSONURL,
            outputDirectory.appendingPathComponent(
                "artifacts/sequences/observed-provisional-exon2.json"
            ),
            outputDirectory.appendingPathComponent(
                "artifacts/sequences/observed-provisional-exon2.fasta"
            ),
            ONTGenotypeResultBundle.manifestURL(in: outputDirectory),
        ] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: url.path),
                "Failed publication left an unprovenanced scientific output: \(url.path)"
            )
        }
    }

    func testIlluminaDownstreamReportFailureRollsBackPublishedScientificOutputs() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let provisionalGenotype = "Mafa-A1*007:08:01:01_1nt_nov"
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot,
            genotypeRows: [
                "DW001,\(provisionalGenotype),12,11",
            ],
            failWorkbookReport: true
        )
        let referenceBundle = try makeMHCReferenceBundle(root: root, definition: Self.mhcDefinition(
            id: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques", assayID: "MHC-exon2-miSeq"))
        let referenceFASTA = referenceBundle.appendingPathComponent("reference.fa")
        try """
        >\(provisionalGenotype)
        AACCGGTT

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let outputDirectory = root.appendingPathComponent(
            "miseq-downstream-failure.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceBundle,
            outputDirectory: outputDirectory,
            outputName: "miseq-downstream-failure",
            analysisName: "MiSeq downstream failure",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
            mode: .illuminaPaired,
            readType: .illumina
        )

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
            XCTFail("Expected workbook report generation to fail")
        } catch {
            guard case GenotypeExcelExportService.ExportError.rendererFailed(let status, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(status, 73)
        }

        let sequenceDirectory = outputDirectory
            .appendingPathComponent("artifacts/sequences", isDirectory: true)
        for url in [
            request.mappingBAMURL,
            request.mappingBAIURL,
            request.retainedBAMURL,
            request.retainedBAIURL,
            request.reportCSVURL,
            request.sampleSummaryCSVURL,
            request.statsJSONURL,
            request.workbookURL,
            request.reportProvenanceURL,
            request.haplotypeAnalysisURL,
            outputDirectory.appendingPathComponent("artifacts/haplotyping/haplotype-definition.json"),
            request.provenanceURL,
            outputDirectory.appendingPathComponent(ProvenanceWriter.provenanceFilename),
            outputDirectory.appendingPathComponent(
                ProvenanceWriter.bundleProvenanceDirectoryName,
                isDirectory: true
            ),
            outputDirectory.appendingPathComponent(
                GenotypeReferenceRecordStoreSnapshot.relativeDatabasePath
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.json"
            ),
            sequenceDirectory.appendingPathComponent(
                "observed-provisional-exon2.fasta"
            ),
            ONTGenotypeResultBundle.manifestURL(in: outputDirectory),
        ] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: url.path),
                "Downstream failure left an unprovenanced output: \(url.path)"
            )
        }
    }


    func testPreManifestFailureRemovesOnlyThisRunsDefinitionAndReplayAssets() async throws {
        try await exercisePreManifestReportFailure(retainArtifacts: false)
    }

    func testPreManifestCleanupFailureAttestsSurvivingDefinitionAndEveryReplayFile() async throws {
        try await exercisePreManifestReportFailure(retainArtifacts: true)
    }

    func testPostCommitCleanupFailurePreservesSelectedDefinitionAndEveryReplayFile() async throws {
        try await exercisePreManifestReportFailure(retainArtifacts: true, postCommit: true)
    }

    func testPreManifestSubstitutedReplayMemberIsNeitherRemovedNorAttested() async throws {
        try await exercisePreManifestReportFailure(retainArtifacts: true, substituteMember: true)
    }

    func testPreexistingUnownedDefinitionIsNotOverwrittenAdoptedOrRemoved() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let condaRoot = root.appendingPathComponent("conda")
        let micromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot,
            genotypeRows: ["DW001,Mafa-A1*001:01,12,11"])
        let reference = try makeMHCReferenceBundle(root: root, definition: Self.mhcDefinition(
            id: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques", assayID: "MHC-exon2-miSeq"))
        try ">Mafa-A1*001:01\nAACCGGTT\n".write(to: reference.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(root: root, name: "DW001", sequence: "AACCGGTT")
        let output = root.appendingPathComponent("unowned-definition.lungfishgenotype")
        let definition = output.appendingPathComponent("artifacts/haplotyping/haplotype-definition.json")
        try FileManager.default.createDirectory(at: definition.deletingLastPathComponent(), withIntermediateDirectories: true)
        let unownedBytes = Data("preexisting definition belongs to another run".utf8)
        try unownedBytes.write(to: definition)
        let identity = try FileSystemObjectIdentity.noFollow(definition)
        let request = ONTBarcodeDemuxGenotypingRunRequest(inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: reference, outputDirectory: output, outputName: "unowned-definition",
            threads: 2, sortThreads: 1, minSupport: 1,
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
            mode: .illuminaPaired, readType: .illumina)
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(condaManager: CondaManager(rootPrefix: condaRoot,
            bundledMicromambaProvider: { micromamba }, bundledMicromambaVersionProvider: { "test" }))
        do {
            _ = try await pipeline.run(request)
            XCTFail("An unowned definition must not be overwritten")
        } catch { }
        XCTAssertEqual(try Data(contentsOf: definition), unownedBytes)
        XCTAssertEqual(try FileSystemObjectIdentity.noFollow(definition), identity)
        let operations = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent(ProjectOperationHistoryWriter.historyDirectoryName), includingPropertiesForKeys: nil)
        let failure = try jsonObject(at: XCTUnwrap(operations.first).appendingPathComponent("failure-provenance.json"))
        let outputs = try XCTUnwrap(failure["outputs"] as? [[String: Any]])
        XCTAssertFalse(outputs.contains { $0["path"] as? String == definition.standardizedFileURL.path })
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.workbookURL.path))
    }

    private func exercisePreManifestReportFailure(
        retainArtifacts: Bool, postCommit: Bool = false, substituteMember: Bool = false
    ) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let condaRoot = root.appendingPathComponent("conda")
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot,
            genotypeRows: ["DW001,Mafa-A1*001:01,12,11"])
        let reference = try makeMHCReferenceBundle(root: root, definition: Self.mhcDefinition(
            id: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques", assayID: "MHC-exon2-miSeq"))
        try ">Mafa-A1*001:01\nAACCGGTT\n".write(to: reference.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(root: root, name: "DW001", sequence: "AACCGGTT")
        let output = root.appendingPathComponent("failed-report.lungfishgenotype")
        let request = ONTBarcodeDemuxGenotypingRunRequest(inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: reference, outputDirectory: output, outputName: "failed-report",
            threads: 2, sortThreads: 1, minSupport: 1,
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques",
            mode: .illuminaPaired, readType: .illumina)
        let definition = output.appendingPathComponent("artifacts/haplotyping/haplotype-definition.json")
        let foreign = output.appendingPathComponent(request.workbookURL.lastPathComponent + ".export-other-run")
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let foreignFile = foreign.appendingPathComponent("snapshot.json")
        try Data("unowned report capture".utf8).write(to: foreignFile)
        let unrelatedTarget = root.appendingPathComponent("unrelated-symlink-target")
        let unrelatedBytes = Data("never traverse or attest this unrelated target".utf8)
        try unrelatedBytes.write(to: unrelatedTarget)
        let captures = LockedMessages()
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(condaManager: CondaManager(rootPrefix: condaRoot,
            bundledMicromambaProvider: { bundledMicromamba }, bundledMicromambaVersionProvider: { "test" }),
            fileRemover: { url in
                if (postCommit && url.lastPathComponent.contains(".amplicon-genotyping"))
                    || (!postCommit && retainArtifacts && (url.lastPathComponent.contains(".export-")
                        || url.lastPathComponent.contains("haplotype-definition.json"))) {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            })
        do {
            _ = try await pipeline.run(request) { progress, _ in
                guard progress == 0.93 else { return }
                do {
                    let receipt = try JSONSerialization.jsonObject(with: Data(contentsOf: request.reportProvenanceURL)) as? [String: Any]
                    guard let snapshot = receipt?["snapshot"] as? [String: Any],
                          let path = snapshot["path"] as? String else { throw CocoaError(.fileReadCorruptFile) }
                    let replayRoot = URL(fileURLWithPath: path).deletingLastPathComponent()
                    captures.append("root\u{0}" + replayRoot.path)
                    for file in [definition] + (try FileManager.default.contentsOfDirectory(at: replayRoot, includingPropertiesForKeys: nil)) {
                        captures.append(file.path + "\u{0}" + (try Data(contentsOf: file)).base64EncodedString())
                    }
                    if substituteMember {
                        let snapshot = replayRoot.appendingPathComponent("snapshot.json")
                        try FileManager.default.moveItem(at: snapshot, to: root.appendingPathComponent("original-snapshot.json"))
                        try FileManager.default.createSymbolicLink(at: snapshot, withDestinationURL: unrelatedTarget)
                    }
                    if !postCommit {
                        try FileManager.default.createDirectory(at: ONTGenotypeResultBundle.manifestURL(in: output),
                            withIntermediateDirectories: false)
                    }
                } catch { captures.append("error\u{0}" + error.localizedDescription) }
            }
            XCTFail("The injected publication or cleanup failure must be surfaced")
        } catch { }
        let records = captures.values.map { $0.components(separatedBy: "\u{0}") }
        XCTAssertFalse(records.contains { $0.first == "error" }, captures.values.joined(separator: "\n"))
        let replayRoot = URL(fileURLWithPath: try XCTUnwrap(records.first { $0.first == "root" }?[1]))
        let files = records.filter { $0.first != "root" && $0.first != "error" }
        XCTAssertTrue(files.contains { $0[0].hasSuffix("/snapshot.json") })
        XCTAssertTrue(files.contains { $0[0].hasSuffix("/request.json") })
        XCTAssertTrue(files.contains { $0[0].hasSuffix("/renderer.py") })
        XCTAssertTrue(files.contains { $0[0].hasSuffix("/replay.sh") })
        XCTAssertEqual(files.filter { URL(fileURLWithPath: $0[0]).lastPathComponent.hasPrefix("input-") }.count, 5)
        XCTAssertEqual(try Data(contentsOf: foreignFile), Data("unowned report capture".utf8))
        XCTAssertEqual(FileManager.default.fileExists(atPath: replayRoot.path), retainArtifacts)
        XCTAssertEqual(FileManager.default.fileExists(atPath: definition.path), retainArtifacts)
        XCTAssertEqual(FileManager.default.fileExists(atPath: request.workbookURL.path), postCommit)
        XCTAssertEqual(FileManager.default.fileExists(atPath: request.reportProvenanceURL.path), postCommit)
        if postCommit {
            let published = try ONTGenotypeResultBundle.loadResult(from: output)
            XCTAssertNotNil(published.haplotypeAnalysis)
            XCTAssertEqual(published.calls.map(\.passedUniqueReads), [11])
        }
        XCTAssertEqual(try Data(contentsOf: unrelatedTarget), unrelatedBytes)
        let operations = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent(ProjectOperationHistoryWriter.historyDirectoryName), includingPropertiesForKeys: nil)
        let operation = try XCTUnwrap(operations.first)
        let failure = try jsonObject(at: operation.appendingPathComponent("failure-provenance.json"))
        let descriptors = try XCTUnwrap(failure["outputs"] as? [[String: Any]])
        XCTAssertFalse(descriptors.contains { ($0["path"] as? String)?.hasPrefix(foreign.path) == true })
        for file in files {
            let url = URL(fileURLWithPath: file[0]).standardizedFileURL
            let expected = try XCTUnwrap(Data(base64Encoded: file[1]))
            if substituteMember && url.lastPathComponent == "snapshot.json" {
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), unrelatedTarget.path)
                XCTAssertFalse(descriptors.contains { $0["path"] as? String == url.path })
                let diagnostics = try XCTUnwrap(failure["reportArtifactDiagnostics"] as? [[String: String]])
                XCTAssertTrue(diagnostics.contains { $0["path"] == url.path && $0["error"]?.isEmpty == false })
            } else if retainArtifacts {
                XCTAssertEqual(try Data(contentsOf: url), expected)
                let actualPaths = descriptors.compactMap { $0["path"] as? String }
                let descriptor = try XCTUnwrap(descriptors.first { $0["path"] as? String == url.path }, "Missing failed-run descriptor: \(url.path); actual=\(actualPaths)")
                XCTAssertEqual(descriptor["sha256"] as? String, try ProvenanceFileHasher.sha256(of: url))
                XCTAssertEqual((descriptor["fileSize"] as? NSNumber)?.uint64Value, UInt64(expected.count))
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
                XCTAssertFalse(descriptors.contains { $0["path"] as? String == url.path })
            }
        }
    }

    func testPostCommitIntermediateCleanupFailurePreservesProvenancedResult() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try """
        >A1_063_01
        AACCGGTT
        >14_M1_DQA1_24_03
        AACCGGTT
        >14_M1_DQB1_18_01_01
        AACCGGTT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        AACCGGTT
        >14_M4_DQB1_06_08
        AACCGGTT

        """.write(
            to: referenceFASTA,
            atomically: true,
            encoding: .utf8
        )
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let outputDirectory = root.appendingPathComponent(
            "miseq-cleanup-failure.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-cleanup-failure",
            analysisName: "MiSeq cleanup failure",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            ),
            fileRemover: { url in
                if url.lastPathComponent.contains(
                    request.mappingBAMURL.lastPathComponent
                )
                    || url.lastPathComponent.contains(
                        ".amplicon-genotyping"
                    ) {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Cleanup failure must be surfaced after durable outputs are published")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("permission")
                    || error.localizedDescription.contains("write"),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains(
                    outputDirectory
                        .appendingPathComponent(".amplicon-genotyping")
                        .path
                ),
                error.localizedDescription
            )
        }

        let manifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        XCTAssertNotNil(manifest.alignmentArtifacts?.genotypingEvidence)
        for url in [
            request.retainedBAMURL,
            request.retainedBAIURL,
            request.reportCSVURL,
            request.sampleSummaryCSVURL,
            request.statsJSONURL,
            request.workbookURL,
            request.reportProvenanceURL,
            request.provenanceURL,
            outputDirectory.appendingPathComponent(ProvenanceWriter.provenanceFilename),
            ONTGenotypeResultBundle.manifestURL(in: outputDirectory),
        ] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: url.path),
                "Post-commit cleanup failure removed valid output: \(url.path)"
            )
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.mappingBAMURL.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: outputDirectory
                    .appendingPathComponent(".amplicon-genotyping")
                    .path
            ),
            "Failed cleanup must retain the exact owned support root."
        )
        let historyRoot = root.appendingPathComponent(
            ProjectOperationHistoryWriter.historyDirectoryName,
            isDirectory: true
        )
        let operations = try FileManager.default.contentsOfDirectory(
            at: historyRoot,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(operations.count, 1)
        let failureReceipt = operations[0].appendingPathComponent(
            "failure-provenance.json"
        )
        let failure = try jsonObject(at: failureReceipt)
        XCTAssertEqual(failure["exitStatus"] as? Int, 1)
        XCTAssertEqual(
            failure["toolName"] as? String,
            "lungfish fastq genotype"
        )
        XCTAssertEqual(
            failure["toolVersion"] as? String,
            WorkflowRun.currentAppVersion
        )
        XCTAssertEqual(failure["argv"] as? [String], request.argv)
        XCTAssertFalse(
            (failure["reproducibleCommand"] as? String)?.isEmpty ?? true
        )
        XCTAssertEqual(
            (failure["resolvedOptions"] as? [String: Any])?["keepIntermediates"] as? Bool,
            false
        )
        let resolvedOptions = try XCTUnwrap(
            failure["resolvedOptions"] as? [String: Any]
        )
        let resolvedDefaults = try XCTUnwrap(
            failure["resolvedDefaults"] as? [String: Any]
        )
        let requiredOptionKeys: Set<String> = [
            "aiSpecialistPresetID", "analysisName", "barcodeDefinitions",
            "demuxManifest",
            "extraArguments", "haplotypeAssayID",
            "haplotypeDefinitionScope", "haplotypeDefinitionSetID",
            "haplotypeDropoutLocusFraction",
            "haplotypeDropoutLocusFractionOverrides",
            "haplotypeDropoutSampleFraction", "haplotypeSpeciesCode",
            "keepIntermediates", "lockedReferenceSHA256", "minSupport",
            "mode", "outputDirectory", "outputName", "presetID",
            "presetVersion", "project", "readType", "referenceSource",
            "sortThreads", "threads",
        ]
        XCTAssertTrue(
            requiredOptionKeys.isSubset(of: Set(resolvedOptions.keys)),
            "Missing resolved options: \(requiredOptionKeys.subtracting(resolvedOptions.keys))"
        )
        XCTAssertTrue(
            requiredOptionKeys.isSubset(of: Set(resolvedDefaults.keys)),
            "Missing resolved defaults: \(requiredOptionKeys.subtracting(resolvedDefaults.keys))"
        )
        let runtime = try XCTUnwrap(failure["runtimeIdentity"] as? [String: Any])
        XCTAssertFalse((runtime["executablePath"] as? String)?.isEmpty ?? true)
        XCTAssertFalse((runtime["operatingSystem"] as? String)?.isEmpty ?? true)
        XCTAssertEqual(runtime["condaRoot"] as? String, condaRoot.path)
        XCTAssertFalse(
            (runtime["condaEnvironments"] as? [String])?.isEmpty ?? true
        )
        let failureInputs = try XCTUnwrap(
            failure["inputs"] as? [[String: Any]]
        )
        for expectedInput in [sample.fastqURL, referenceFASTA] {
            let descriptor = try XCTUnwrap(failureInputs.first {
                $0["path"] as? String == expectedInput.standardizedFileURL.path
            })
            XCTAssertNotNil(descriptor["sha256"] as? String)
            XCTAssertNotNil(descriptor["fileSize"] as? Int)
        }
        XCTAssertFalse(
            failureInputs.contains {
                ($0["path"] as? String)?.contains(".amplicon-genotyping")
                    == true
            },
            "Failure provenance must hash original scientific inputs, not transient duplicates."
        )
        let failureOutputs = try XCTUnwrap(
            failure["outputs"] as? [[String: Any]]
        )
        for descriptor in failureOutputs {
            XCTAssertNotNil(descriptor["sha256"] as? String)
            XCTAssertNotNil(descriptor["fileSize"] as? Int)
        }
        XCTAssertTrue(
            (failure["stderr"] as? String)?.contains("permission") == true,
            failure["stderr"] as? String ?? "Missing failed-run stderr"
        )
        let disposition = try jsonObject(
            at: operations[0].appendingPathComponent(
                "cleanup-disposition.json"
            )
        )
        let entries = try XCTUnwrap(disposition["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains {
            $0["path"] as? String == request.mappingBAMURL.standardizedFileURL.path
                && $0["disposition"] as? String == "retained-cleanup-failed"
                && ($0["error"] as? String)?.isEmpty == false
        })
        let supportPath = outputDirectory
            .appendingPathComponent(".amplicon-genotyping")
            .standardizedFileURL.path
        XCTAssertTrue(entries.contains {
            $0["path"] as? String == supportPath
                && $0["disposition"] as? String == "retained-cleanup-failed"
                && ($0["error"] as? String)?.isEmpty == false
        })

        let unsafeProject = root.appendingPathComponent(
            "unsafe-history-project",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: unsafeProject,
            withIntermediateDirectories: false
        )
        let unsafeOutput = unsafeProject.appendingPathComponent(
            "miseq-history-failure.lungfishgenotype",
            isDirectory: true
        )
        let unsafeRequest = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: unsafeOutput,
            outputName: "miseq-history-failure",
            analysisName: "MiSeq history failure",
            projectURL: unsafeProject,
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let unsafePipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            ),
            fileRemover: { url in
                if url.lastPathComponent.contains(
                    unsafeRequest.mappingBAMURL.lastPathComponent
                ) {
                    let history = unsafeProject.appendingPathComponent(ProjectOperationHistoryWriter.historyDirectoryName)
                    let retainedHistory = unsafeProject.appendingPathComponent("fixture-retained-history")
                    if !FileManager.default.fileExists(atPath: retainedHistory.path) {
                        try FileManager.default.moveItem(at: history, to: retainedHistory)
                        try Data("unsafe".utf8).write(to: history)
                    }
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            }
        )

        do {
            _ = try await unsafePipeline.run(unsafeRequest)
            XCTFail("Failure-history publication failure must be surfaced")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains(
                    "failed-run provenance could not be durably published"
                ),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains(
                    unsafeOutput
                        .appendingPathComponent(".amplicon-genotyping")
                        .path
                ),
                error.localizedDescription
            )
        }
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: unsafeOutput
                    .appendingPathComponent(".amplicon-genotyping")
                    .path
            ),
            "The support root must remain when no durable failure envelope exists."
        )
    }

    func testCleanupJournalInitialCreationFailureDoesNotMutateMiSeqWorkRoots() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (request, pipeline) = try makeCleanupJournalAmpliconRun(
            root: root,
            cleanupJournalObserver: { event in
                if case .beforeInitialCreation = event {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Expected cleanup journal creation failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("cleanup journal")
                    || error.localizedDescription.contains("permission"),
                error.localizedDescription
            )
            for expected in [
                "initial creation",
                ProjectOperationHistoryWriter.historyDirectoryName,
                "cleanup-plan.json",
                request.outputDirectory.path,
                "published artifacts valid: true",
                "retained roots:",
            ] {
                XCTAssertTrue(
                    error.localizedDescription.contains(expected),
                    error.localizedDescription
                )
            }
        }

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: request.mappingBAMURL.path)
        )
        let supportDirectory = request.outputDirectory.appendingPathComponent(
            ".amplicon-genotyping",
            isDirectory: true
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: supportDirectory.path)
        )
        let marker = try OwnedWorkDirectoryMarkerStore.load(
            from: supportDirectory,
            expectedProjectURL: root
        )
        XCTAssertEqual(marker.state, .active)
    }

    func testCleanupJournalTerminalAppendFailureLeavesRecoverableMiSeqPlan() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (request, pipeline) = try makeCleanupJournalAmpliconRun(
            root: root,
            cleanupJournalObserver: { event in
                if case .beforeTerminalAppend = event {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Expected cleanup journal terminal append failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("cleanup journal")
                    || error.localizedDescription.contains("permission"),
                error.localizedDescription
            )
            for expected in [
                "terminal append",
                ProjectOperationHistoryWriter.historyDirectoryName,
                "cleanup-plan.json",
                request.outputDirectory.path,
                "published artifacts valid: true",
                "retained roots:",
            ] {
                XCTAssertTrue(
                    error.localizedDescription.contains(expected),
                    error.localizedDescription
                )
            }
        }

        let historyRoot = root.appendingPathComponent(
            ProjectOperationHistoryWriter.historyDirectoryName,
            isDirectory: true
        )
        let operation = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: historyRoot,
                includingPropertiesForKeys: nil
            ).first
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: operation.appendingPathComponent(
                    "cleanup-disposition.json"
                ).path
            )
        )
        let plan = try jsonObject(
            at: operation.appendingPathComponent("cleanup-plan.json")
        )
        XCTAssertEqual(
            plan["state"] as? String,
            "planned-terminal-disposition-pending"
        )
        XCTAssertTrue(
            (plan["recoveryRule"] as? String)?.contains(
                "device/inode"
            ) == true
        )
        let entries = try XCTUnwrap(plan["entries"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(entries.count, 3)
        for entry in entries {
            let path = try XCTUnwrap(entry["path"] as? String)
            XCTAssertFalse(
                (entry["intendedAction"] as? String)?.isEmpty ?? true
            )
            XCTAssertNotNil(
                (entry["identity"] as? [String: Any])?["inode"]
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: path),
                "The durable plan must permit exact removed-disposition recovery."
            )
        }
    }

    func testCleanupPlanIdentityMismatchRetainsSubstitutedMiSeqDirectoryAndFile() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directoryToken = Data("replacement-support-directory".utf8)
        let fileToken = Data("replacement-alignment-file".utf8)
        let heldDirectory = root.appendingPathComponent(
            "held-planned-support",
            isDirectory: true
        )
        let heldFile = root.appendingPathComponent("held-planned-alignment")
        let witnessURL = root.appendingPathComponent(
            "replacement-identity-witness.json"
        )
        let (request, pipeline) = try makeCleanupJournalAmpliconRun(
            root: root,
            cleanupJournalObserver: { event in
                guard case .afterInitialCreationBeforeMutation = event else {
                    return
                }
                let historyRoot = root.appendingPathComponent(
                    ProjectOperationHistoryWriter.historyDirectoryName,
                    isDirectory: true
                )
                let operation = try XCTUnwrap(
                    FileManager.default.contentsOfDirectory(
                        at: historyRoot,
                        includingPropertiesForKeys: nil
                    ).first
                )
                let object = try XCTUnwrap(
                    try JSONSerialization.jsonObject(
                        with: Data(
                            contentsOf: operation.appendingPathComponent(
                                "cleanup-plan.json"
                            )
                        )
                    ) as? [String: Any]
                )
                let entries = try XCTUnwrap(
                    object["entries"] as? [[String: Any]]
                )
                let supportPath = try XCTUnwrap(
                    entries.first {
                        $0["intendedAction"] as? String
                            == "remove-owned-support-directory-after-marker-completion"
                    }?["path"] as? String
                )
                let alignmentPath = try XCTUnwrap(
                    entries.first {
                        $0["intendedAction"] as? String
                            == "remove-regenerable-alignment-intermediate"
                            && (($0["path"] as? String)?.hasSuffix(".bam")
                                ?? false)
                    }?["path"] as? String
                )
                let support = URL(
                    fileURLWithPath: supportPath,
                    isDirectory: true
                )
                let alignment = URL(fileURLWithPath: alignmentPath)
                try FileManager.default.moveItem(
                    at: support,
                    to: heldDirectory
                )
                try FileManager.default.createDirectory(
                    at: support,
                    withIntermediateDirectories: false
                )
                try directoryToken.write(
                    to: support.appendingPathComponent("replacement-token")
                )
                try FileManager.default.moveItem(
                    at: alignment,
                    to: heldFile
                )
                try fileToken.write(to: alignment)
                let directoryIdentity =
                    try FileSystemObjectIdentity.noFollow(support)
                let fileIdentity =
                    try FileSystemObjectIdentity.noFollow(alignment)
                try JSONSerialization.data(
                    withJSONObject: [
                        "directoryPath": support.path,
                        "directoryDevice": directoryIdentity.device,
                        "directoryInode": directoryIdentity.inode,
                        "filePath": alignment.path,
                        "fileDevice": fileIdentity.device,
                        "fileInode": fileIdentity.inode,
                    ],
                    options: [.sortedKeys]
                ).write(to: witnessURL)
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Identity mismatch must be surfaced.")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains(
                    "did not match detached identity"
                ),
                error.localizedDescription
            )
        }

        let support = request.outputDirectory.appendingPathComponent(
            ".amplicon-genotyping",
            isDirectory: true
        )
        XCTAssertEqual(
            try Data(
                contentsOf: support.appendingPathComponent(
                    "replacement-token"
                )
            ),
            directoryToken
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: heldDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: heldFile.path))
        let witness = try XCTUnwrap(
            try JSONSerialization.jsonObject(
                with: Data(contentsOf: witnessURL)
            ) as? [String: Any]
        )
        let witnessedDirectory = URL(
            fileURLWithPath: try XCTUnwrap(
                witness["directoryPath"] as? String
            ),
            isDirectory: true
        )
        let witnessedFile = URL(
            fileURLWithPath: try XCTUnwrap(
                witness["filePath"] as? String
            )
        )
        let survivingDirectoryIdentity =
            try FileSystemObjectIdentity.noFollow(witnessedDirectory)
        let survivingFileIdentity =
            try FileSystemObjectIdentity.noFollow(witnessedFile)
        XCTAssertEqual(
            survivingDirectoryIdentity.inode,
            (witness["directoryInode"] as? NSNumber)?.uint64Value
        )
        XCTAssertEqual(
            survivingDirectoryIdentity.device,
            (witness["directoryDevice"] as? NSNumber)?.uint64Value
        )
        XCTAssertEqual(
            survivingFileIdentity.inode,
            (witness["fileInode"] as? NSNumber)?.uint64Value
        )
        XCTAssertEqual(
            survivingFileIdentity.device,
            (witness["fileDevice"] as? NSNumber)?.uint64Value
        )
        XCTAssertEqual(try Data(contentsOf: witnessedFile), fileToken)

        let operation = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent(
                    ProjectOperationHistoryWriter.historyDirectoryName,
                    isDirectory: true
                ),
                includingPropertiesForKeys: nil
            ).first
        )
        let terminal = try jsonObject(
            at: operation.appendingPathComponent(
                "cleanup-disposition.json"
            )
        )
        let entries = try XCTUnwrap(
            terminal["entries"] as? [[String: Any]]
        )
        XCTAssertGreaterThanOrEqual(
            entries.filter {
                $0["disposition"] as? String
                    == "retained-identity-mismatch"
            }.count,
            2
        )
    }

    func testFailureProvenanceSourceDescriptorFailureWritesIncompleteReceiptAndRecordsExactCleanupPath() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try """
        >A1_063_01
        AACCGGTT
        >14_M1_DQA1_24_03
        AACCGGTT
        >14_M1_DQB1_18_01_01
        AACCGGTT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        AACCGGTT
        >14_M4_DQB1_06_08
        AACCGGTT

        """.write(
            to: referenceFASTA,
            atomically: true,
            encoding: .utf8
        )
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let outputDirectory = root.appendingPathComponent(
            "miseq-failure-provenance-preparation.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-failure-provenance-preparation",
            analysisName: "MiSeq failure provenance preparation",
            projectURL: root,
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            ),
            fileRemover: { url in
                if url.lastPathComponent.contains(
                    request.mappingBAMURL.lastPathComponent
                ) {
                    try """
                    @DW001:1:1:1:1:1:1
                    TTGGCCAA
                    +
                    IIIIIIII

                    """.write(
                        to: sample.fastqURL,
                        atomically: true,
                        encoding: .utf8
                    )
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Expected cleanup and provenance-preparation failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains(request.mappingBAMURL.path),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains(sample.fastqURL.path),
                error.localizedDescription
            )
            XCTAssertTrue(
                error.localizedDescription.contains(
                    "failure-provenance input preparation"
                ),
                error.localizedDescription
            )
        }

        let operation = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent(
                    ProjectOperationHistoryWriter.historyDirectoryName,
                    isDirectory: true
                ),
                includingPropertiesForKeys: nil
            ).first
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: operation.appendingPathComponent(
                    "failure-provenance.json"
                ).path
            ),
            "A source-descriptor failure must not publish a falsely complete failure envelope."
        )
        let receipt = try jsonObject(
            at: operation.appendingPathComponent(
                "failure-provenance-preparation-error.json"
            )
        )
        XCTAssertEqual(
            receipt["kind"] as? String,
            "incomplete-failure-provenance-preparation"
        )
        XCTAssertEqual(receipt["inputPath"] as? String, sample.fastqURL.path)
        XCTAssertEqual(receipt["argv"] as? [String], request.argv)
        XCTAssertEqual(receipt["exitStatus"] as? Int, 1)
        XCTAssertTrue(
            (receipt["originalError"] as? String)?.contains(
                request.mappingBAMURL.path
            ) == true
        )
        let disposition = try jsonObject(
            at: operation.appendingPathComponent("cleanup-disposition.json")
        )
        let entries = try XCTUnwrap(disposition["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains {
            $0["path"] as? String == request.mappingBAMURL.path
                && $0["disposition"] as? String == "retained-cleanup-failed"
        })
    }

    func testMarkerBindingFailureRollsBackSupportRootAndPublishesFailureEnvelope() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let inputFASTQ = root.appendingPathComponent("reads.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try "@r0\nACGT\n+\nIIII\n".write(
            to: inputFASTQ,
            atomically: true,
            encoding: .utf8
        )
        try ">A1_063_01\nACGT\n".write(
            to: referenceFASTA,
            atomically: true,
            encoding: .utf8
        )
        let outputDirectory = root.appendingPathComponent(
            "marker-failure.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [inputFASTQ],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "marker-failure",
            projectURL: root,
            threads: 1,
            sortThreads: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let failingStore = DurableAtomicFileStore(operations: .init(
            syncFile: { Darwin.fsync($0) },
            syncDirectory: { _ in
                errno = ENOSPC
                return -1
            }
        ))
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(rootPrefix: root.appendingPathComponent("conda")),
            workDirectoryMarkerBinder: { directory, creation in
                try OwnedWorkDirectoryMarkerStore.bindExistingDirectory(
                    directory,
                    request: creation,
                    atomicFileStore: failingStore
                )
            }
        )

        do {
            _ = try await pipeline.run(request)
            XCTFail("Expected ownership-marker publication failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("fsync")
                    || error.localizedDescription.contains("No space"),
                error.localizedDescription
            )
        }

        let supportDirectory = outputDirectory.appendingPathComponent(
            ".amplicon-genotyping",
            isDirectory: true
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: supportDirectory.path),
            "Marker failure must not leave an unmarked support root."
        )
        let historyRoot = root.appendingPathComponent(
            ProjectOperationHistoryWriter.historyDirectoryName,
            isDirectory: true
        )
        let operation = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: historyRoot,
                includingPropertiesForKeys: nil
            ).first
        )
        let failure = try jsonObject(
            at: operation.appendingPathComponent("failure-provenance.json")
        )
        XCTAssertEqual(failure["exitStatus"] as? Int, 1)
        XCTAssertTrue(
            (failure["stderr"] as? String)?.contains("fsync") == true,
            failure["stderr"] as? String ?? "Missing marker failure stderr"
        )
        let disposition = try jsonObject(
            at: operation.appendingPathComponent("cleanup-disposition.json")
        )
        let entries = try XCTUnwrap(disposition["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains {
            $0["path"] as? String == supportDirectory.standardizedFileURL.path
                && $0["disposition"] as? String == "already-removed"
        })
    }

    func testIlluminaCohortMapsEachSampleWithSeparateMinimap2Invocation() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("miseq-cohort.lungfishgenotype", isDirectory: true)
        let minimap2Log = root.appendingPathComponent("minimap2-invocations.log")
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot, minimap2LogPath: minimap2Log.path)
        try """
        >A1_063_01
        ACGTACGT
        >14_M1_DQA1_24_03
        ACGTACGT
        >14_M1_DQB1_18_01_01
        ACGTACGT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        ACGTACGT
        >14_M4_DQB1_06_08
        ACGTACGT

        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)

        let samples = try ["DW001", "DW002", "DW003"].map { name in
            try makeMergedFASTQBundle(root: root, name: name, sequence: "ACGTACGT")
        }

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: samples.map(\.bundleURL),
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-cohort",
            analysisName: "MiSeqCohort",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let minimap2Invocations = try String(contentsOf: minimap2Log, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        XCTAssertEqual(minimap2Invocations.count, 3)
        XCTAssertTrue(minimap2Invocations.allSatisfy { $0.hasSuffix(" -") }, "\(minimap2Invocations)")
        XCTAssertFalse(minimap2Invocations.contains { $0.contains(".sample-prefixed.fastq") }, "\(minimap2Invocations)")
        XCTAssertTrue(try samplePrefixedFASTQFiles(in: outputDirectory).isEmpty)

        let provenance = try jsonObject(at: request.provenanceURL)
        let steps = try XCTUnwrap(provenance["steps"] as? [[String: Any]])
        XCTAssertEqual(steps.filter { $0["toolName"] as? String == "minimap2" }.count, 3)

        let canonicalEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertEqual(canonicalEnvelope.steps.filter { $0.toolName == "minimap2" }.count, 3)
    }

    func testCancellationTerminatesMappingWhileStreamedInputIsBlocked() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let outputDirectory = root.appendingPathComponent("blocked-stream.lungfishgenotype", isDirectory: true)
        let noReadMarker = root.appendingPathComponent("minimap2-not-reading.marker")
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot,
            minimap2NoReadMarkerPath: noReadMarker.path
        )
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try ">allele1\nACGTACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "blocked",
            sequence: String(repeating: "A", count: 512_000)
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "blocked-stream",
            analysisName: "BlockedStream",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            keepIntermediates: true,
            mode: .ontSampleBundles,
            readType: .ont
        )
        let task = Task {
            try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
        }

        do {
            try await waitForFile(at: noReadMarker, timeout: 30)
        } catch {
            task.cancel()
            _ = try? await task.value
            throw error
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let cancellationStartedAt = Date()
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // The blocked minimap2 sleeps 120 s, so the bound shows cancellation
            // stopped it and leaves room for the parallel unit tier.
            XCTAssertLessThan(Date().timeIntervalSince(cancellationStartedAt), 30)
        }
    }

    func testStreamWriteFailureDoesNotMaskMinimap2StatusAndStderr() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot, minimap2FailBeforeRead: true)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("failed-stream.lungfishgenotype", isDirectory: true)
        try ">allele1\nACGTACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "failed",
            sequence: String(repeating: "A", count: 512_000)
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "failed-stream",
            analysisName: "FailedStream",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            keepIntermediates: true,
            mode: .ontSampleBundles,
            readType: .ont
        )

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
            XCTFail("Expected minimap2 failure")
        } catch let error as ONTBarcodeDemuxGenotypingError {
            guard case .processFailed(let tool, let status, let stderr) = error else {
                return XCTFail("Expected processFailed, received \(error)")
            }
            XCTAssertEqual(tool, "minimap2")
            XCTAssertEqual(status, 37)
            XCTAssertTrue(stderr.contains("intentional minimap2 failure"), stderr)
        }
    }

    func testFailingSortTerminatesOutputProducingMinimap2() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot,
            minimap2ProduceForever: true,
            samtoolsFailSort: true
        )
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("failed-sort.lungfishgenotype", isDirectory: true)
        try ">allele1\nACGTACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "failed-sort",
            sequence: String(repeating: "A", count: 512_000)
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "failed-sort",
            analysisName: "FailedSort",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .ontSampleBundles,
            readType: .ont
        )
        let startedAt = Date()

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
            XCTFail("Expected samtools sort failure")
        } catch let error as ONTBarcodeDemuxGenotypingError {
            guard case .processFailed(let tool, let status, let stderr) = error else {
                return XCTFail("Expected processFailed, received \(error)")
            }
            XCTAssertEqual(tool, "samtools sort")
            XCTAssertEqual(status, 29)
            XCTAssertTrue(stderr.contains("intentional samtools sort failure"), stderr)
            // An unstopped minimap2 produces output forever. The bound only
            // catches a slow stop, with room for the parallel unit tier.
            XCTAssertLessThan(Date().timeIntervalSince(startedAt), 60)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.mappingBAMURL.path))
    }

    func testMinimap2FailingAfterOutputLeavesNoSortedBAM() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot, minimap2FailAfterOutput: true)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("failed-mid-stream.lungfishgenotype", isDirectory: true)
        try ">allele1\nACGTACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        let sample = try makeMergedFASTQBundle(root: root, name: "mid-stream", sequence: "ACGTACGT")

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "failed-mid-stream",
            analysisName: "FailedMidStream",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            keepIntermediates: true,
            mode: .ontSampleBundles,
            readType: .ont
        )

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline(
                condaManager: CondaManager(
                    rootPrefix: condaRoot,
                    bundledMicromambaProvider: { bundledMicromamba },
                    bundledMicromambaVersionProvider: { "test-micromamba" }
                )
            ).run(request)
            XCTFail("Expected minimap2 failure")
        } catch let error as ONTBarcodeDemuxGenotypingError {
            guard case .processFailed(let tool, let status, let stderr) = error else {
                return XCTFail("Expected processFailed, received \(error)")
            }
            XCTAssertEqual(tool, "minimap2")
            XCTAssertEqual(status, 41)
            XCTAssertTrue(stderr.contains("intentional mid-stream minimap2 failure"), stderr)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: request.mappingBAMURL.path),
            "A failed minimap2 must not leave a sorted BAM behind"
        )
    }

    func testONTSampleBundleCohortUsesONTPresetAndCountWeightedSampleManifest() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let outputDirectory = root.appendingPathComponent("ont-cohort.lungfishgenotype", isDirectory: true)
        let minimap2Log = root.appendingPathComponent("minimap2-invocations.log")
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(at: condaRoot, minimap2LogPath: minimap2Log.path)
        try ">allele1\nACGTACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)

        let sampleA = try makeCountedFASTQBundle(
            root: root,
            name: "LF2871",
            records: [("u000001;size=7", "ACGTACGT")]
        )
        let sampleB = try makeCountedFASTQBundle(
            root: root,
            name: "LF2872",
            records: [("u000001;size=3", "ACGTACGT")]
        )

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sampleA.bundleURL, sampleB.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "ont-cohort",
            analysisName: "ONTCohort",
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            keepIntermediates: true,
            mode: .ontSampleBundles,
            readType: .ont,
            resultWorkflowKind: .miSeqAmpliconMHCGenotype
        )

        _ = try await ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            )
        ).run(request)

        let minimap2Invocations = try String(contentsOf: minimap2Log, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        XCTAssertEqual(minimap2Invocations.count, 1)
        XCTAssertTrue(minimap2Invocations.allSatisfy { $0.contains("-x map-ont") }, "\(minimap2Invocations)")
        XCTAssertFalse(minimap2Invocations.contains { $0.contains("-x sr") }, "\(minimap2Invocations)")
        XCTAssertTrue(minimap2Invocations[0].hasSuffix(" -"), "\(minimap2Invocations)")
        XCTAssertFalse(minimap2Invocations[0].contains(".sample-prefixed.fastq"), "\(minimap2Invocations)")
        XCTAssertTrue(try samplePrefixedFASTQFiles(in: outputDirectory).isEmpty)

        let sampleManifestURL = outputDirectory
            .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
            .appendingPathComponent("inputs", isDirectory: true)
            .appendingPathComponent("ont-sample-bundle-manifest.json")
        let sampleManifest = try jsonObject(at: sampleManifestURL)
        XCTAssertEqual(sampleManifest["mode"] as? String, "ont-sample-bundles")
        XCTAssertEqual(sampleManifest["inputReadCount"] as? Int, 10)
        let samples = try XCTUnwrap(sampleManifest["samples"] as? [[String: Any]])
        XCTAssertEqual(samples.map { $0["sample"] as? String }, ["LF2871", "LF2872"])
        XCTAssertEqual(samples.map { $0["readCount"] as? Int }, [7, 3])
        let filterScriptURL = outputDirectory
            .appendingPathComponent(".amplicon-genotyping", isDirectory: true)
            .appendingPathComponent("filter-demux-retained-bam.py")
        let filterScript = try String(contentsOf: filterScriptURL, encoding: .utf8)
        XCTAssertTrue(filterScript.contains("def sequence_for_barcode_assignment(read):"))
        XCTAssertTrue(filterScript.contains("is_reverse = read.is_reverse"))
        XCTAssertTrue(filterScript.contains("except AttributeError:"))

        let provenance = try jsonObject(at: request.provenanceURL)
        let options = try XCTUnwrap(provenance["options"] as? [String: Any])
        XCTAssertEqual(options["resolvedMode"] as? String, "ont-sample-bundles")
        XCTAssertEqual(options["resolvedReadType"] as? String, "ont")
        XCTAssertEqual(
            options["resultWorkflowKind"] as? String,
            GenotypeResultWorkflowKind.miSeqAmpliconMHCGenotype.rawValue
        )
        XCTAssertEqual(
            options["resultWorkflowMode"] as? String,
            GenotypeResultWorkflowMode.genotypeOnly.rawValue
        )
        XCTAssertEqual(options["mappingPreset"] as? String, "map-ont")
        XCTAssertEqual(options["requireBothEndSoftclips"] as? Bool, true)
        let sampleBundlePreparation = try XCTUnwrap(options["sampleBundleInputPreparation"] as? [String: Any])
        XCTAssertEqual(sampleBundlePreparation["mappingInputTransport"] as? String, "stdin-sample-prefixed-fastq")
        XCTAssertEqual(sampleManifest["requiresBothEndSoftclips"] as? Bool, true)

        let canonicalEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        XCTAssertEqual(canonicalEnvelope.workflowName, "ONT Sample Bundle Amplicon Genotyping")
        XCTAssertEqual(canonicalEnvelope.options.explicit["resolvedMode"], .string("ont-sample-bundles"))
        XCTAssertEqual(
            canonicalEnvelope.options.explicit["resultWorkflowKind"],
            .string(GenotypeResultWorkflowKind.miSeqAmpliconMHCGenotype.rawValue)
        )
        XCTAssertEqual(
            canonicalEnvelope.options.explicit["resultWorkflowMode"],
            .string(GenotypeResultWorkflowMode.genotypeOnly.rawValue)
        )

        let manifest = try ONTGenotypeResultBundle.loadManifest(from: outputDirectory)
        XCTAssertEqual(manifest.kind, GenotypeResultWorkflowKind.miSeqAmpliconMHCGenotype.rawValue)
        XCTAssertEqual(manifest.workflowKind, .miSeqAmpliconMHCGenotype)
        XCTAssertEqual(manifest.workflowMode, .genotypeOnly)
        XCTAssertNil(manifest.haplotypeAnalysisPath)
        XCTAssertNil(manifest.haplotypeDefinitionSetID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.haplotypeAnalysisURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:
            GenotypeHaplotypeAnalysisResolver.retainedDefinitionSnapshotURL(for: outputDirectory).path))
        XCTAssertEqual(canonicalEnvelope.steps.filter { $0.toolName == "minimap2" }.count, 1)
    }

    func testResolveIlluminaSampleInputsDisambiguatesCollidingSanitizedSampleIDs() async throws {
        let tmp = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let bundleA = try makeIlluminaFastqBundle(named: "Sample 1", reads: ["rA1", "rA2"], in: tmp)
        let bundleB = try makeIlluminaFastqBundle(named: "Sample_1", reads: ["rB1"], in: tmp)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let samples = try await ONTBarcodeDemuxGenotypingPipeline
            .resolveIlluminaSampleInputsForTesting(from: [bundleA, bundleB], stagingDirectory: staging)

        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(Set(samples.map(\.sampleID)).count, 2, "Sanitized sample IDs must be unique")
        XCTAssertEqual(Set(samples.map(\.prefixedFASTQURL)).count, 2, "Prefixed FASTQ destinations must be unique")
        XCTAssertEqual(samples.map(\.readCount).reduce(0, +), 3)  // no overwrite: 2 + 1
    }

    // MARK: - Fragment-denominated sample totals

    /// Without a merge, `totalFragmentCount` must equal `readCount` (the
    /// input was already single-end/pre-merged, one record per fragment).
    func testTotalFragmentCountEqualsReadCountWithoutMerge() {
        let sample = ONTBarcodeDemuxGenotypingPipeline.IlluminaSampleInput(
            sampleID: "sampleA",
            sourceURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            fastqURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            prefixedFASTQURL: URL(fileURLWithPath: "/tmp/a.prefixed.fastq"),
            readCount: 500,
            readCountSource: "fastq-weighted-record-count"
        )
        XCTAssertEqual(sample.totalFragmentCount, 500)
    }

    /// Worked example: 1,000 interleaved pairs (readCount = 2,000
    /// mates), 900 merged and 100 unmerged mates (50 unmerged fragments).
    /// The fragment total must be 900 + 50 = 950, not 2,000 -- the defect
    /// halved retention percentages because `readCount` (pre-merge mates)
    /// was used as the denominator against a post-merge (fragment) numerator.
    func testTotalFragmentCountUsesPairCountAfterMerge() {
        var sample = ONTBarcodeDemuxGenotypingPipeline.IlluminaSampleInput(
            sampleID: "sampleA",
            sourceURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            fastqURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            prefixedFASTQURL: URL(fileURLWithPath: "/tmp/a.prefixed.fastq"),
            readCount: 2000,
            readCountSource: "fastq-weighted-record-count"
        )
        sample.mergeOutcome = IlluminaAmpliconPairMerger.Outcome(
            mappingFASTQURL: URL(fileURLWithPath: "/tmp/a.merged.fastq"),
            disposition: .merged,
            pairCount: 900 + (100 / 2),
            mergedCount: 900,
            unmergedReadCount: 100,
            mappingReadCount: 1000,
            arguments: [],
            stagingRoot: nil,
            stderr: ""
        )
        XCTAssertEqual(sample.totalFragmentCount, 950, "readCount (2000 mates) must not be used once fragment-accurate pairCount is available")
        XCTAssertNotEqual(sample.totalFragmentCount, sample.readCount)
    }

    /// A merge outcome with disposition `.alreadyMerged` (nothing was run)
    /// must fall back to `readCount`, not `pairCount` (which is 0 in that
    /// case per `IlluminaAmpliconPairMerger`'s contract).
    func testTotalFragmentCountFallsBackToReadCountWhenAlreadyMerged() {
        var sample = ONTBarcodeDemuxGenotypingPipeline.IlluminaSampleInput(
            sampleID: "sampleA",
            sourceURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            fastqURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            prefixedFASTQURL: URL(fileURLWithPath: "/tmp/a.prefixed.fastq"),
            readCount: 500,
            readCountSource: "fastq-weighted-record-count"
        )
        sample.mergeOutcome = IlluminaAmpliconPairMerger.Outcome(
            mappingFASTQURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            disposition: .alreadyMerged,
            pairCount: 0,
            mergedCount: 0,
            unmergedReadCount: 0,
            mappingReadCount: 500,
            arguments: [],
            stagingRoot: nil,
            stderr: ""
        )
        XCTAssertEqual(sample.totalFragmentCount, 500)
    }

    /// A mixed sample's merged/orphan reads bypass bbmerge but are still
    /// fragments: the sample denominator must include them. Omitting them
    /// made a merged-at-import cohort (no adjacent mates at all) report a
    /// run denominator of 0 in 2026.9.55.
    func testTotalFragmentCountIncludesMixedPassthroughReads() {
        var sample = ONTBarcodeDemuxGenotypingPipeline.IlluminaSampleInput(
            sampleID: "sampleA",
            sourceURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            fastqURL: URL(fileURLWithPath: "/tmp/a.fastq"),
            prefixedFASTQURL: URL(fileURLWithPath: "/tmp/a.prefixed.fastq"),
            readCount: 1100,
            readCountSource: "fastq-weighted-record-count"
        )
        var outcome = IlluminaAmpliconPairMerger.Outcome(
            mappingFASTQURL: URL(fileURLWithPath: "/tmp/a.merged.fastq"),
            disposition: .merged,
            pairCount: 0,
            mergedCount: 0,
            unmergedReadCount: 0,
            mappingReadCount: 1100,
            arguments: [],
            stagingRoot: nil,
            stderr: ""
        )
        outcome.unpairedPassthroughCount = 1100
        sample.mergeOutcome = outcome
        XCTAssertEqual(sample.totalFragmentCount, 1100)
    }

    /// The filter writes `retainedUniquePercentOfTotalReads: null` when the
    /// run denominator is 0 or unknown. That must decode, not abort a run
    /// whose genotyping succeeded.
    func testFilterStatsDecodeNullRetainedPercent() throws {
        let stdout = #"{"totalInputReads": 0, "totalInputReadsUnit": "fragments", "totalAlignments": 10, "passedAlignments": 9, "retainedUniqueReads": 1563637, "retainedUniquePercentOfTotalReads": null, "assignedUniqueRetainedReads": 1563637, "unassignedUniqueRetainedReads": 0, "barcodes": null}"#
        let stats = try XCTUnwrap(ONTBarcodeDemuxGenotypingPipeline.decodeFilterStats(stdout))
        XCTAssertNil(stats.retainedUniquePercentOfTotalReads)
        XCTAssertEqual(stats.retainedUniqueReads, 1563637)
        XCTAssertEqual(stats.totalInputReads, 0)
    }

    func testResolveIlluminaSampleInputsDisambiguatesCollidingStagedFilenames() async throws {
        let tmp = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        // "Sample-1" and "Sample--1" sanitize to DISTINCT sample IDs (sampleID(from:)
        // collapses runs of "_" but leaves "-" untouched, so the double hyphen
        // survives), yet safeFilenameStem collapses runs of "-" so both yield the
        // identical staged stem "Sample-1". Without independent filename
        // disambiguation the second staged FASTQ overwrites the first and its reads
        // never reach minimap2.
        let bundleA = try makeIlluminaFastqBundle(named: "Sample-1", reads: ["rA1", "rA2"], in: tmp)
        let bundleB = try makeIlluminaFastqBundle(named: "Sample--1", reads: ["rB1"], in: tmp)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let samples = try await ONTBarcodeDemuxGenotypingPipeline
            .resolveIlluminaSampleInputsForTesting(from: [bundleA, bundleB], stagingDirectory: staging)

        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(Set(samples.map(\.sampleID)).count, 2, "Sanitized sample IDs must be unique")
        XCTAssertEqual(Set(samples.map(\.prefixedFASTQURL)).count, 2, "Staged FASTQ filenames must be unique")
        XCTAssertEqual(samples.map(\.readCount).reduce(0, +), 3)  // no overwrite: 2 + 1
    }

    func testResolveSampleInputsExpandsSelectedFASTQFolder() async throws {
        let tmp = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let demultiplexedFolder = tmp.appendingPathComponent("Demultiplexed ONT", isDirectory: true)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: demultiplexedFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let firstFASTQ = demultiplexedFolder.appendingPathComponent("LF2871.fastq")
        let secondFASTQ = demultiplexedFolder.appendingPathComponent("LF2872.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: firstFASTQ, atomically: true, encoding: .utf8)
        try "@r2\nTGCA\n+\nIIII\n".write(to: secondFASTQ, atomically: true, encoding: .utf8)

        let samples = try await ONTBarcodeDemuxGenotypingPipeline
            .resolveIlluminaSampleInputsForTesting(from: [demultiplexedFolder], stagingDirectory: staging)

        XCTAssertEqual(samples.map(\.sourceURL), [
            firstFASTQ.standardizedFileURL,
            secondFASTQ.standardizedFileURL,
        ])
        XCTAssertEqual(samples.map(\.sampleID), ["LF2871", "LF2872"])
        XCTAssertEqual(samples.map(\.readCount), [1, 1])
    }

    func testResolveSampleInputsPrefersImportedBundleCachedReadCounts() async throws {
        let tmp = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let bundle = try makeCountedFASTQBundleWithCachedStatistics(
            root: tmp,
            name: "LF2871",
            records: [("u000001", "ACGTACGT")],
            cachedReadCount: 42
        )

        let samples = try await ONTBarcodeDemuxGenotypingPipeline
            .resolveIlluminaSampleInputsForTesting(from: [bundle.bundleURL], stagingDirectory: staging)

        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].sampleID, "LF2871")
        XCTAssertEqual(samples[0].readCount, 42)
    }

    func testResolveSampleInputsPrefersParentRecipeManifestReadCountOverCachedInsertCount() async throws {
        let tmp = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let outputFolder = tmp.appendingPathComponent("ont-fluidigm-samples", isDirectory: true)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let bundle = try makeCountedFASTQBundleWithCachedStatistics(
            root: outputFolder,
            name: "LF2871",
            records: [("u000001", "ACGTACGT")],
            cachedReadCount: 1
        )
        try """
        {
          "inputReadCount": 100,
          "samples": [
            {
              "sample": "LF2871",
              "bundle": "LF2871.lungfishfastq",
              "readCount": 42,
              "extractedReadCount": 1
            }
          ]
        }
        """.write(
            to: outputFolder.appendingPathComponent(ONTFluidigmAmpliconMaterializer.manifestFilename),
            atomically: true,
            encoding: .utf8
        )

        let samples = try await ONTBarcodeDemuxGenotypingPipeline
            .resolveIlluminaSampleInputsForTesting(from: [bundle.bundleURL], stagingDirectory: staging)

        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].sampleID, "LF2871")
        XCTAssertEqual(samples[0].readCount, 42)
    }

    func testRunRejectsInvalidHaplotypeDefinitionBeforeCreatingOutputs() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let inputFASTQ = root.appendingPathComponent("barcode08.fastq")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodeDefinitions = root.appendingPathComponent("barcodes.csv")
        let outputDirectory = root.appendingPathComponent("barcode08.lungfishgenotype", isDirectory: true)
        try "@r0\nACGT\n+\nIIII\n".write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try ">allele1\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodeDefinitions, atomically: true, encoding: .utf8)

        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURL: inputFASTQ,
            referenceSourceURL: referenceFASTA,
            barcodeDefinitionsURL: barcodeDefinitions,
            outputDirectory: outputDirectory,
            outputName: "barcode08-mhc",
            haplotypeAssayID: "unsupported-assay",
            haplotypeDefinitionSetID: "MHC-exon2-miSeq.mauritian-cynomolgus-macaques"
        )

        do {
            _ = try await ONTBarcodeDemuxGenotypingPipeline().run(request)
            XCTFail("Expected invalid assay-scoped haplotype definition to fail during preflight")
        } catch ONTBarcodeDemuxGenotypingError.invalidHaplotypeDefinitionForAssay(let definitionID, let assayID) {
            XCTAssertEqual(definitionID, "MHC-exon2-miSeq.mauritian-cynomolgus-macaques")
            XCTAssertEqual(assayID, "unsupported-assay")
            XCTAssertFalse(FileManager.default.fileExists(atPath: outputDirectory.path))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testResolveInputFASTQURLsUsesOriginalPathWhenBundleChunksAreMissing() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ont-barcode-demux-resolve-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let bundle = root.appendingPathComponent("barcode08.lungfishfastq", isDirectory: true)
        let chunks = bundle.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        let original0 = root.appendingPathComponent("original-0.fastq.gz")
        let original1 = root.appendingPathComponent("original-1.fastq.gz")
        try Data("@r0\nACGT\n+\nIIII\n".utf8).write(to: original0)
        try Data("@r1\nTGCA\n+\nIIII\n".utf8).write(to: original1)
        let copied1 = chunks.appendingPathComponent("copied-1.fastq.gz")
        try Data("@r1\nTGCA\n+\nIIII\n".utf8).write(to: copied1)

        let manifest = FASTQSourceFileManifest(files: [
            .init(
                filename: "chunks/missing-0.fastq.gz",
                originalPath: original0.path,
                sizeBytes: 18,
                isSymlink: false
            ),
            .init(
                filename: "chunks/copied-1.fastq.gz",
                originalPath: original1.path,
                sizeBytes: 18,
                isSymlink: false
            ),
        ])
        try manifest.save(to: bundle)

        let resolved = try ONTBarcodeDemuxGenotypingPipeline.resolveInputFASTQURLs(for: bundle)

        XCTAssertEqual(resolved, [original0.standardizedFileURL, copied1.standardizedFileURL])
    }

    func testResolveInputFASTQURLsAcceptsRawFastqPassDirectoryAndSkipsAppleDoubleFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ont-barcode-demux-fastq-pass-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let fastq0 = root.appendingPathComponent("FBC_pass_barcode08_0.fastq.gz")
        let fastq1 = root.appendingPathComponent("FBC_pass_barcode08_1.fastq.gz")
        let appleDouble = root.appendingPathComponent("._FBC_pass_barcode08_1.fastq.gz")
        try Data("@r0\nACGT\n+\nIIII\n".utf8).write(to: fastq0)
        try Data("@r1\nTGCA\n+\nIIII\n".utf8).write(to: fastq1)
        try Data("not a fastq\n".utf8).write(to: appleDouble)

        let resolved = try ONTBarcodeDemuxGenotypingPipeline.resolveInputFASTQURLs(for: root)

        XCTAssertEqual(resolved, [fastq0.standardizedFileURL, fastq1.standardizedFileURL])
    }

    func testRetainedDemuxGenotypeCSVIncludesRowsBelowHaplotypeMinSupport() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodesCSV = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        try """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        class Read:
            # Barcode assignment
            # now anchors on CS1/rc(CS2) rather than searching the whole
            # read, so the fixture sequence must carry that layout
            # (CS1 + insert + rc(CS2) + barcode) instead of a bare
            # "barcode somewhere in the read" string.
            def __init__(self, query_name, reference_name):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = 0
                self.reference_end = 4
                self.query_sequence = "ACACTGACGACATGGTTCTACA" + "TT" + "AGACCAAGTCTCTGCTACCGTA" + "ACGT"
                self.is_reverse = False
                self.cigartuples = [(4, 2), (0, 4), (4, 2)]
                self.is_unmapped = False
                self.tags = {}

            def get_tag(self, tag):
                if tag == "MD":
                    return "4"
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

        READS = [
            Read("good-1", "MHC-A-good"),
            Read("good-2", "MHC-A-good"),
            Read("good-3", "MHC-A-good"),
            Read("spurious-1", "MHC-A-lowunique"),
            Read("spurious-1", "MHC-A-lowunique"),
            Read("spurious-1", "MHC-A-lowunique"),
            Read("spurious-1", "MHC-A-lowunique"),
        ]

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try """
        >MHC-A-good
        ACGT
        >MHC-A-lowunique
        ACGT
        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodesCSV, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":10,"barcodes":[{"barcodeID":"DW472","readCount":10}]}"#
            .write(to: demuxManifest, atomically: true, encoding: .utf8)

        _ = try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--barcodes", barcodesCSV.path,
            "--demux-manifest", demuxManifest.path,
            "--output-dir", outputDirectory.path,
            "--prefix", "barcode10",
            "--require-both-end-softclips",
            "--max-mismatches", "0",
            "--min-support", "3",
        ], environment: ["PYTHONPATH": root.path])

        let genotypesCSV = outputDirectory.appendingPathComponent("barcode10.retained_demux_genotypes.csv")
        let csv = try String(contentsOf: genotypesCSV, encoding: .utf8)
        XCTAssertTrue(csv.contains("DW472,MHC-A-good,3,3"), csv)
        XCTAssertTrue(csv.contains("DW472,MHC-A-lowunique,4,1"), csv)
    }

    func testRetainedDemuxGenotypeCSVIncludesRowsBelowHaplotypePercentThresholds() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodesCSV = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        try """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        class Read:
            # Barcode assignment
            # now anchors on CS1/rc(CS2) rather than searching the whole
            # read, so the fixture sequence must carry that layout
            # (CS1 + insert + rc(CS2) + barcode) instead of a bare
            # "barcode somewhere in the read" string.
            def __init__(self, query_name, reference_name):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = 0
                self.reference_end = 4
                self.query_sequence = "ACACTGACGACATGGTTCTACA" + "TT" + "AGACCAAGTCTCTGCTACCGTA" + "ACGT"
                self.is_reverse = False
                self.cigartuples = [(4, 2), (0, 4), (4, 2)]
                self.is_unmapped = False
                self.tags = {}

            def get_tag(self, tag):
                if tag == "MD":
                    return "4"
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

        READS = (
            [Read(f"a-good-{i}", "02_M1_G_good") for i in range(100)]
            + [Read("a-sample-low", "02_M1_G_sample_low")]
            + [Read(f"dqa-good-{i}", "14_M1_DQA1_good") for i in range(90)]
            + [Read(f"dqa-bleed-{i}", "14_M1_DQA1_bleed") for i in range(9)]
        )

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try """
        >02_M1_G_good
        ACGT
        >02_M1_G_sample_low
        ACGT
        >14_M1_DQA1_good
        ACGT
        >14_M1_DQA1_bleed
        ACGT
        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try "sample,barcode\nDW472,ACGT\n".write(to: barcodesCSV, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":200,"barcodes":[{"barcodeID":"DW472","readCount":200}]}"#
            .write(to: demuxManifest, atomically: true, encoding: .utf8)

        _ = try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--barcodes", barcodesCSV.path,
            "--demux-manifest", demuxManifest.path,
            "--output-dir", outputDirectory.path,
            "--prefix", "barcode10",
            "--require-both-end-softclips",
            "--max-mismatches", "0",
            "--min-support", "1",
            "--haplotype-min-sample-percent", "1",
            "--haplotype-min-locus-percent", "0",
            "--haplotype-min-locus-percent-override", "MHC-DQ=10",
        ], environment: ["PYTHONPATH": root.path])

        let genotypesCSV = outputDirectory.appendingPathComponent("barcode10.retained_demux_genotypes.csv")
        let csv = try String(contentsOf: genotypesCSV, encoding: .utf8)
        XCTAssertTrue(csv.contains("DW472,02_M1_G_good,100,100"), csv)
        XCTAssertTrue(csv.contains("DW472,14_M1_DQA1_good,90,90"), csv)
        XCTAssertTrue(csv.contains("DW472,02_M1_G_sample_low,1,1"), csv)
        XCTAssertTrue(csv.contains("DW472,14_M1_DQA1_bleed,9,9"), csv)
    }

    /// The reviewer's reproduction
    /// at the Python filter level. Twenty reads of a DRB1 allele (whose
    /// insert embeds the FLD0026 barcode as a substring, mirroring the real
    /// MCM DRB alleles the audit found) and twenty reads of an unrelated
    /// class I allele, all truly from Monkey_FLD0001. Before the anchored
    /// fix, `assign_barcode` found the embedded FLD0026 k-mer via a free
    /// substring search and moved half the DRB reads to a phantom
    /// Monkey_FLD0026 row. After the fix, all forty reads stay in
    /// Monkey_FLD0001 and no FLD0026 row appears at all.
    func testAnchoredBarcodeAssignmentKeepsReadsWithEmbeddedOtherSampleBarcodeInTrueSample() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodesCSV = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        // Read layout: CS1 + insert(embeds FLD0026 barcode) + rc(CS2) + FLD0001 barcode.
        // FLD0001's own barcode is the true, anchored one; FLD0026's barcode
        // only ever appears buried inside the insert, never anchored.
        try """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        CS1 = "ACACTGACGACATGGTTCTACA"
        CS2RC = "AGACCAAGTCTCTGCTACCGTA"
        FLD0001_BARCODE = "AAAACCCCGG"
        FLD0026_BARCODE = "GAGTGTCACT"

        class Read:
            def __init__(self, query_name, reference_name, insert):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = 0
                self.reference_end = 4
                self.query_sequence = CS1 + insert + CS2RC + FLD0001_BARCODE
                self.is_reverse = False
                self.cigartuples = [(4, 2), (0, 4), (4, 2)]
                self.is_unmapped = False
                self.tags = {}

            def get_tag(self, tag):
                if tag == "MD":
                    return "4"
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

        DRB_INSERT_EMBEDDING_FLD0026 = "ACGT" + FLD0026_BARCODE + "TTTTGGGGCCCCAAAA"
        CLASS_I_INSERT = "ACGTACGTACGTACGTACGTACGTACGTACGT"

        READS = (
            [Read(f"drb-{i}", "MCM_MHC_MiSeq_0168", DRB_INSERT_EMBEDDING_FLD0026) for i in range(20)]
            + [Read(f"classi-{i}", "MCM_MHC_MiSeq_0002", CLASS_I_INSERT) for i in range(20)]
        )

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try """
        >MCM_MHC_MiSeq_0168
        ACGT
        >MCM_MHC_MiSeq_0002
        ACGT
        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try """
        sample,barcode
        FLD0001,AAAACCCCGG
        FLD0026,GAGTGTCACT
        """.write(to: barcodesCSV, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":40,"barcodes":[{"barcodeID":"FLD0001","readCount":40}]}"#
            .write(to: demuxManifest, atomically: true, encoding: .utf8)

        _ = try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--barcodes", barcodesCSV.path,
            "--demux-manifest", demuxManifest.path,
            "--output-dir", outputDirectory.path,
            "--prefix", "barcode10",
            "--require-both-end-softclips",
            "--max-mismatches", "0",
        ], environment: ["PYTHONPATH": root.path])

        let genotypesCSV = outputDirectory.appendingPathComponent("barcode10.retained_demux_genotypes.csv")
        let csv = try String(contentsOf: genotypesCSV, encoding: .utf8)
        XCTAssertTrue(csv.contains("FLD0001,MCM_MHC_MiSeq_0168,20,20"), csv)
        XCTAssertTrue(csv.contains("FLD0001,MCM_MHC_MiSeq_0002,20,20"), csv)
        XCTAssertFalse(csv.contains("FLD0026"), "no reads may be attributed to FLD0026: its barcode only ever appears embedded in the insert, never anchored -- \(csv)")
    }

    /// A barcode sheet with two
    /// samples sharing an effective barcode sequence must be rejected
    /// before the filter runs, mirroring the Swift materializers'
    /// `ONTFluidigmBarcodeCollisionValidation`.
    func testAnchoredBarcodeAssignmentRejectsCollidingBarcodeSheet() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let barcodesCSV = root.appendingPathComponent("barcodes.csv")
        let demuxManifest = root.appendingPathComponent("demux-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        try """
        __version__ = "fake"
        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}
        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                pass
            def __enter__(self):
                return self
            def __exit__(self, exc_type, exc, tb):
                return False
            def fetch(self, until_eof=True):
                return []
        def index(path):
            pass
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try ">ref\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try """
        sample,barcode
        FLD0001,AAAACCCCGG
        FLD0002,AAAACCCCGG
        """.write(to: barcodesCSV, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":0,"barcodes":[]}"#.write(to: demuxManifest, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--barcodes", barcodesCSV.path,
            "--demux-manifest", demuxManifest.path,
            "--output-dir", outputDirectory.path,
            "--prefix", "barcode10",
        ], environment: ["PYTHONPATH": root.path])) { error in
            let message = (error as NSError).userInfo[NSLocalizedDescriptionKey] as? String ?? ""
            XCTAssertTrue(message.contains("same effective barcode"), message)
        }
    }

    func testRetainedDemuxFilterUsesSizeHeaderCountsForQueryPrefixSamples() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let sampleManifest = root.appendingPathComponent("sample-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        try """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        class Read:
            def __init__(self, query_name, reference_name):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = 0
                self.reference_end = 4
                self.query_sequence = "TTACGTAA"
                self.cigartuples = [(4, 2), (0, 4), (4, 2)]
                self.is_unmapped = False
                self.tags = {}

            def get_tag(self, tag):
                if tag == "MD":
                    return "4"
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

        READS = [
            Read("LF2871|u000001;size=7", "MHC-A-good"),
            Read("LF2871|u000002;size=3", "MHC-A-low"),
        ]

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try """
        >MHC-A-good
        ACGT
        >MHC-A-low
        ACGT
        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":10,"samples":[{"sample":"LF2871","readCount":10}]}"#
            .write(to: sampleManifest, atomically: true, encoding: .utf8)

        _ = try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--demux-manifest", sampleManifest.path,
            "--sample-manifest", sampleManifest.path,
            "--assignment-mode", "query-prefix",
            "--output-dir", outputDirectory.path,
            "--prefix", "ont-cohort",
            "--max-mismatches", "0",
            "--min-support", "1",
        ], environment: ["PYTHONPATH": root.path])

        let genotypesCSV = outputDirectory.appendingPathComponent("ont-cohort.retained_demux_genotypes.csv")
        let csv = try String(contentsOf: genotypesCSV, encoding: .utf8)
        XCTAssertTrue(csv.contains("LF2871,MHC-A-good,7,7,10,10,100.000000,10,10,100.000000"), csv)
        XCTAssertTrue(csv.contains("LF2871,MHC-A-low,3,3,10,10,100.000000,10,10,100.000000"), csv)

        let sampleCSV = outputDirectory.appendingPathComponent("ont-cohort.retained_demux_samples.csv")
        let sampleText = try String(contentsOf: sampleCSV, encoding: .utf8)
        XCTAssertTrue(sampleText.contains("LF2871,10,10,10,100.000000,10,100.000000"), sampleText)

        let stats = try jsonObject(at: outputDirectory.appendingPathComponent("ont-cohort.retained_demux_stats.json"))
        XCTAssertEqual(stats["retainedUniqueReads"] as? Int, 10)
        XCTAssertEqual(stats["assignedUniqueRetainedReads"] as? Int, 10)
    }

    func testRetainedDemuxFilterRequiresFullReferenceExactSubstitutionMatch() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("filter-demux-retained-bam.py")
        let fakePysamURL = root.appendingPathComponent("pysam.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let sampleManifest = root.appendingPathComponent("sample-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)

        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        try """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        class Read:
            def __init__(self, query_name, reference_name, start, end, md, pairs):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = start
                self.reference_end = end
                self.query_sequence = "TTACGTAA"
                self.cigartuples = [(0, max(0, end - start))]
                self.is_unmapped = False
                self.tags = {}
                self.md = md
                self.pairs = pairs

            def get_tag(self, tag):
                if tag == "MD":
                    return self.md
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

            def get_aligned_pairs(self, matches_only=False):
                return list(self.pairs)

        READS = [
            # Exact full-reference alignments are retained and indels remain allowed elsewhere by CIGAR/MD semantics.
            Read("LF2871|exact;size=13", "MHC-A-ref1|source_loci=MHC-A", 0, 6, "6", [(0, 0), (1, 1), (2, 2), (3, 3), (4, 4), (5, 5)]),
            # Any substitution mismatch is rejected, even when it is not diagnostic for the reference set.
            Read("LF2871|non_diag;size=5", "MHC-A-ref1|source_loci=MHC-A", 0, 6, "1C4", [(0, 0), (1, 1), (2, 2), (3, 3), (4, 4), (5, 5)]),
            # Mismatch at a diagnostic position is also rejected by the same exact-read rule.
            Read("LF2871|diag_mismatch;size=7", "MHC-A-ref1|source_loci=MHC-A", 0, 6, "4T1", [(0, 0), (1, 1), (2, 2), (3, 3), (4, 4), (5, 5)]),
            # Clipped relative to the reference is rejected even if diagnostic positions would be covered.
            Read("LF2871|clipped;size=3", "MHC-A-ref1|source_loci=MHC-A", 2, 5, "3", [(0, 2), (1, 3), (2, 4)]),
            # MHC-E follows the same strict rule as the other loci.
            Read("LF2871|mhce_mismatch;size=11", "MHC-E-ref1|source_loci=MHC-E", 0, 6, "1C4", [(0, 0), (1, 1), (2, 2), (3, 3), (4, 4), (5, 5)]),
        ]

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """.write(to: fakePysamURL, atomically: true, encoding: .utf8)
        try """
        >MHC-A-ref1|source_loci=MHC-A
        ACGTAC
        >MHC-A-ref2|source_loci=MHC-A
        ACGTTC
        >MHC-E-ref1|source_loci=MHC-E
        ACGTAC
        >MHC-E-ref2|source_loci=MHC-E
        ACGTTC
        """.write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":39,"samples":[{"sample":"LF2871","readCount":39}]}"#
            .write(to: sampleManifest, atomically: true, encoding: .utf8)

        _ = try runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--demux-manifest", sampleManifest.path,
            "--sample-manifest", sampleManifest.path,
            "--assignment-mode", "query-prefix",
            "--output-dir", outputDirectory.path,
            "--prefix", "ont-cohort",
            "--max-mismatches", "0",
            "--min-support", "1",
        ], environment: ["PYTHONPATH": root.path])

        let genotypesCSV = outputDirectory.appendingPathComponent("ont-cohort.retained_demux_genotypes.csv")
        let csv = try String(contentsOf: genotypesCSV, encoding: .utf8)
        XCTAssertTrue(csv.contains("LF2871,MHC-A-ref1|source_loci=MHC-A,13,13"), csv)
        XCTAssertFalse(csv.contains("MHC-E-ref1"), csv)

        let stats = try jsonObject(at: outputDirectory.appendingPathComponent("ont-cohort.retained_demux_stats.json"))
        XCTAssertEqual(stats["diagnosticPositionFilter"] as? Bool, false)
        XCTAssertEqual(stats["requireFullReferenceSpan"] as? Bool, true)
        XCTAssertEqual(stats["diagnosticPositionStrictLoci"] as? [String], [])
        XCTAssertEqual(stats["retainedUniqueReads"] as? Int, 13)
    }


    private func pythonCanImportOpenpyxl() -> Bool {
        (try? runPython(["-c", "import openpyxl"])) != nil
    }

    private func makeMinimalComparisonWorkbook(at url: URL) throws {
        let code = #"""
import sys
from openpyxl import Workbook
from openpyxl.styles import Font

path = sys.argv[1]
wb = Workbook()
ws = wb.active
ws.title = "31262_MiSeq255_Kenyon20_pivot"
values = {
    (1, 1): "Animal ID", (1, 4): "Animal A", (1, 5): "Animal B",
    (2, 1): "GS ID", (2, 2): "Total", (2, 3): "Average", (2, 4): "DW472", (2, 5): "DW473",
    (3, 1): "Mapped Read Count", (3, 2): "=SUM(D3:E3)", (3, 3): "=AVERAGE(D3:E3)", (3, 4): 10, (3, 5): 20,
    (4, 1): "total_read_count", (4, 4): 100, (4, 5): 100,
    (5, 1): "percent_reads_unmapped", (5, 4): 90, (5, 5): 80,
    (6, 1): "MHC-A Haplotype 1", (6, 4): "M1A", (6, 5): "M2A",
    (7, 1): "MHC-A Haplotype 2", (7, 4): "M1A", (7, 5): "M2A",
    (8, 1): "MHC-B Haplotype 1", (9, 1): "MHC-B Haplotype 2",
    (10, 1): "MHC-DRB Haplotype 1", (11, 1): "MHC-DRB Haplotype 2",
    (12, 1): "MHC-DQA Haplotype 1", (13, 1): "MHC-DQA Haplotype 2",
    (14, 1): "MHC-DQB Haplotype 1", (15, 1): "MHC-DQB Haplotype 2",
    (16, 1): "MHC-DPA Haplotype 1", (17, 1): "MHC-DPA Haplotype 2",
    (18, 1): "MHC-DPB Haplotype 1", (19, 1): "MHC-DPB Haplotype 2",
    (20, 1): "Comments", (20, 2): "Subtotal", (20, 3): "# Obs.", (20, 4): "template comment",
    (21, 1): "Mafa-F alleles",
    (22, 1): "01_M1_F_01_w_06", (22, 2): "=SUM(D22:E22)", (22, 3): "=COUNT(D22:E22)",
    (23, 1): "01_M2_F_02", (23, 2): "=SUM(D23:E23)", (23, 3): "=COUNT(D23:E23)",
    (24, 1): "Mafa-G alleles",
    (25, 1): "02_M1_G_01", (25, 2): "=SUM(D25:E25)", (25, 3): "=COUNT(D25:E25)",
}
for (row, col), value in values.items():
    ws.cell(row, col).value = value
for row in [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,24]:
    ws.cell(row, 1).font = Font(bold=True)
wb.save(path)
"""#
        _ = try runPython(["-c", code, url.path])
    }

    private func inspectWorkbook(_ url: URL) throws -> [String: Any] {
        let code = #"""
import json
import sys
from openpyxl import load_workbook

wb = load_workbook(sys.argv[1], data_only=False)
ws = wb[wb.sheetnames[0]]

def row_for(label):
    for row in range(1, ws.max_row + 1):
        if ws.cell(row, 1).value == label:
            return row
    return None

kept = row_for("01_M1_F_01_w_06")
hap = row_for("MHC-A Haplotype 1")
comments = row_for("Comments")
payload = {
    "sheetnames": wb.sheetnames,
    "readCountLabel": ws.cell(3, 1).value,
    "hasTotalReadCountRow": row_for("total_read_count") is not None,
    "hasPercentRetainedRow": row_for("percent_reads_retained_after_filtering") is not None,
    "haplotypeSampleCellsAreBlank": all(ws.cell(hap, col).value is None for col in range(4, 6)) if hap else False,
    "commentsSampleCellsAreBlank": all(ws.cell(comments, col).value is None for col in range(4, 6)) if comments else False,
    "hasKeptAllele": kept is not None,
    "hasZeroAllele": row_for("01_M2_F_02") is not None,
    "hasEmptyLocusHeader": row_for("Mafa-G alleles") is not None,
    "analysisSampleColumns": [
        ws.cell(2, col).value
        for col in range(4, ws.max_column + 1)
        if ws.cell(2, col).value is not None
    ],
    "keptAlleleDW472Count": ws.cell(kept, 4).value if kept else None,
    "readCountTotal": ws.cell(3, 2).value,
    "readCountAverage": ws.cell(3, 3).value,
    "keptAlleleSubtotal": ws.cell(kept, 2).value if kept else None,
    "keptAlleleObservedSamples": ws.cell(kept, 3).value if kept else None,
    "formulaCellsInAnalysisSummary": [
        f"{cell.coordinate}:{cell.value}"
        for row in ws.iter_rows()
        for cell in row
        if isinstance(cell.value, str) and cell.value.startswith("=")
    ],
    "containsUnassignedInWorkbook": any(
        str(cell.value).strip().lower() == "unassigned"
        for sheet in wb.worksheets
        for row in sheet.iter_rows()
        for cell in row
        if cell.value is not None
    ),
}
print(json.dumps(payload))
"""#
        let output = try runPython(["-c", code, url.path])
        let data = Data(output.utf8)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func inspectHaplotypeWorkbook(_ url: URL) throws -> [String: Any] {
        let code = #"""
import json
import os
import sys
from openpyxl import load_workbook

path = sys.argv[1]
provenance = os.path.join(os.path.dirname(path), "report-provenance.json")
wb = load_workbook(path, data_only=False)
ws = wb[wb.sheetnames[0]]

def row_for(label):
    for row in range(1, ws.max_row + 1):
        if ws.cell(row, 1).value == label:
            return row
    return None

with open(provenance) as handle:
    provenance_payload = json.load(handle)

hap1 = row_for("MHC-A Haplotype 1")
hap2 = row_for("MHC-A Haplotype 2")
dq_hap1 = row_for("MHC-DQ Haplotype 1")
dq_hap2 = row_for("MHC-DQ Haplotype 2")
payload = {
    "sheetnames": wb.sheetnames,
    "mhcAHaplotype1": ws.cell(hap1, 4).value if hap1 else None,
    "mhcAHaplotype2": ws.cell(hap2, 4).value if hap2 else None,
    "mhcDQHaplotype1": ws.cell(dq_hap1, 4).value if dq_hap1 else None,
    "mhcDQHaplotype2": ws.cell(dq_hap2, 4).value if dq_hap2 else None,
    "haplotypeSheetRows": wb["Haplotype Calls"].max_row if "Haplotype Calls" in wb.sheetnames else 0,
    "provenanceIncludesHaplotypes": any(item.get("role") == "analysis" for item in provenance_payload.get("inputs", [])),
}
print(json.dumps(payload))
"""#
        let output = try runPython(["-c", code, url.path])
        let data = Data(output.utf8)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func inspectMCMClientCurrentWorkbook(_ url: URL, provenanceJSON: URL) throws -> [String: Any] {
        let code = #"""
import json
import sys
from openpyxl import load_workbook

workbook_path = sys.argv[1]
provenance_path = sys.argv[2]
wb = load_workbook(workbook_path, data_only=False)

def row_for(ws, label):
    for row in range(1, ws.max_row + 1):
        if ws.cell(row, 1).value == label:
            return row
    return None

def header_map(ws):
    values = {}
    for col in range(1, ws.max_column + 1):
        value = ws.cell(1, col).value
        if value is not None:
            values[str(value)] = col
    return values

def sample_row(ws, sample):
    for row in range(1, ws.max_row + 1):
        for col in range(1, ws.max_column + 1):
            if ws.cell(row, col).value == sample:
                return row
    return None

def sample_col(ws, sample):
    for col in range(1, ws.max_column + 1):
        for row in range(1, min(ws.max_row, 4) + 1):
            if ws.cell(row, col).value == sample:
                return col
    return None

def first_nonempty_after_header(ws):
    for row in range(2, ws.max_row + 1):
        value = ws.cell(row, 1).value
        if value not in (None, ""):
            return row
    return None

def fill_rgb(cell):
    value = cell.fill.fgColor.rgb
    if isinstance(value, str):
        return value
    return None

def font_color(cell):
    color = cell.font.color
    if color is None:
        return None
    if color.type == "rgb":
        return color.rgb
    if color.type == "theme":
        return f"theme:{color.theme}:{color.tint}"
    return str(color.type)

def autofilter_ref(ws):
    return ws.auto_filter.ref or ""

def guide_value(label):
    guide = wb["Interpretation Guide"]
    for row in range(1, guide.max_row + 1):
        if guide.cell(row, 1).value == label:
            value = guide.cell(row, 2).value
            return None if value is None else str(value)
    return None

def section_for(row):
    if not row:
        return None
    sections = {
        "Mafa-F alleles",
        "Mafa-G alleles",
        "Mafa-AG alleles",
        "Mafa-A major alleles",
        "Mafa-A minor alleles",
        "Mafa-70 alleles",
        "Mafa-E alleles",
        "Mafa-B alleles",
        "Mafa-DRB alleles",
        "Mafa-DQA/DQB alleles",
        "Mafa-DPA/DPB alleles",
    }
    for candidate in range(row - 1, 0, -1):
        value = full.cell(candidate, 1).value
        if value in sections:
            return value
    return None

abbr = wb["Abbreviated Haplotypes"]
abbr_headers = header_map(abbr)
abbr_row = sample_row(abbr, "DW472")
abbr_homo_row = sample_row(abbr, "DW473")
custom = wb["Custom Sort"]
custom_row = sample_row(custom, "DW472")
custom_homo_row = sample_row(custom, "DW473")
custom_section_row = first_nonempty_after_header(custom)
full = wb["Full Sequencing Results 1"]
full_col = sample_col(full, "DW472")
full_homo_col = sample_col(full, "DW473")
row_m2_genotype = row_for(full, "02_M2_G_02_06_156bp")
row_shared_genotype = row_for(full, "02_M4M7_G_02_04_156bp")
row_metadata_genotype = row_for(full, "Mafa-A1*063:01:01:01/Mafa-A1*063:02:01:01")
definition = wb["MHC Alleles Per MHC Haplotype"]
definition_values = [
    cell.value
    for row in definition.iter_rows()
    for cell in row
    if cell.value is not None
]
with open(provenance_path) as handle:
    provenance = json.load(handle)

m2_cell = abbr.cell(abbr_row, abbr_headers["Haplotype 2"]) if abbr_row else None
metadata_cell = full.cell(row_metadata_genotype, 1) if row_metadata_genotype else None
payload = {
    "sheetnames": wb.sheetnames,
    "abbreviatedHaplotype1": abbr.cell(abbr_row, abbr_headers["Haplotype 1"]).value if abbr_row else None,
    "abbreviatedHaplotype2": abbr.cell(abbr_row, abbr_headers["Haplotype 2"]).value if abbr_row else None,
    "abbreviatedHomozygoteHaplotype1": abbr.cell(abbr_homo_row, abbr_headers["Haplotype 1"]).value if abbr_homo_row else None,
    "abbreviatedHomozygoteHaplotype2": abbr.cell(abbr_homo_row, abbr_headers["Haplotype 2"]).value if abbr_homo_row else None,
    "abbreviatedReadCountHeader": abbr.cell(1, 3).value,
    "abbreviatedA2FontName": abbr.cell(abbr_row, 1).font.name if abbr_row else None,
    "abbreviatedA2FontSize": abbr.cell(abbr_row, 1).font.sz if abbr_row else None,
    "abbreviatedA2FontBold": abbr.cell(abbr_row, 1).font.bold if abbr_row else None,
    "abbreviatedAutoFilter": autofilter_ref(abbr),
    "guideAssay": guide_value("Haplotype assay"),
    "guideDefinition": guide_value("Haplotype definition"),
    "guideMinReads": guide_value("Haplotype min reads"),
    "guideMinSamplePercent": guide_value("Haplotype min sample percent"),
    "guideMinLocusPercent": guide_value("Haplotype min locus percent"),
    "guideLocusOverrides": guide_value("Haplotype locus percent overrides"),
    "customSortFirstSection": custom.cell(custom_section_row, 1).value if custom_section_row else None,
    "customSortSampleID": custom.cell(custom_row, 1).value if custom_row else None,
    "customSortFirstSectionSampleID": custom.cell(custom_section_row + 1, 1).value if custom_section_row else None,
    "customSortHomozygoteSampleID": custom.cell(custom_homo_row, 1).value if custom_homo_row else None,
    "customSortSectionFontName": custom.cell(custom_section_row, 1).font.name if custom_section_row else None,
    "customSortSectionFontSize": custom.cell(custom_section_row, 1).font.sz if custom_section_row else None,
    "customSortA1FontSize": custom.cell(1, 1).font.sz,
    "customSortAutoFilter": autofilter_ref(custom),
    "customSortHomozygoteHaplotype1": custom.cell(custom_homo_row, abbr_headers["Haplotype 1"]).value if custom_homo_row else None,
    "customSortHomozygoteHaplotype2": custom.cell(custom_homo_row, abbr_headers["Haplotype 2"]).value if custom_homo_row else None,
    "mhcAHaplotype1": full.cell(row_for(full, "MHC-A Haplotype 1"), full_col).value if full_col else None,
    "mhcAHaplotype2": full.cell(row_for(full, "MHC-A Haplotype 2"), full_col).value if full_col else None,
    "fullHomozygoteAHaplotype1": full.cell(row_for(full, "MHC-A Haplotype 1"), full_homo_col).value if full_homo_col else None,
    "fullHomozygoteAHaplotype2": full.cell(row_for(full, "MHC-A Haplotype 2"), full_homo_col).value if full_homo_col else None,
    "fullDQAHaplotype1": full.cell(row_for(full, "MHC-DQA Haplotype 1"), full_col).value if full_col and row_for(full, "MHC-DQA Haplotype 1") else None,
    "fullDQBHaplotype1": full.cell(row_for(full, "MHC-DQB Haplotype 1"), full_col).value if full_col and row_for(full, "MHC-DQB Haplotype 1") else None,
    "fullDPAHaplotype1": full.cell(row_for(full, "MHC-DPA Haplotype 1"), full_col).value if full_col and row_for(full, "MHC-DPA Haplotype 1") else None,
    "fullDPBHaplotype1": full.cell(row_for(full, "MHC-DPB Haplotype 1"), full_col).value if full_col and row_for(full, "MHC-DPB Haplotype 1") else None,
    "fullCollapsedDQRowExists": row_for(full, "MHC-DQ Haplotype 1") is not None,
    "fullCollapsedDPRowExists": row_for(full, "MHC-DP Haplotype 1") is not None,
    "fullHasGenericGenotypeHeader": row_for(full, "Genotype") is not None,
    "fullMafaGHeaderRow": row_for(full, "Mafa-G alleles"),
    "fullMafaAGHeaderRow": row_for(full, "Mafa-AG alleles"),
    "fullMafaAMajorHeaderRow": row_for(full, "Mafa-A major alleles"),
    "fullMafaBHeaderRow": row_for(full, "Mafa-B alleles"),
    "m2GenotypeFill": fill_rgb(full.cell(row_m2_genotype, full_col)) if row_m2_genotype and full_col else None,
    "m2GenotypeFontColor": font_color(full.cell(row_m2_genotype, full_col)) if row_m2_genotype and full_col else None,
    "m2GenotypeRowBold": full.cell(row_m2_genotype, full_col).font.bold if row_m2_genotype and full_col else None,
    "m2AlleleNameFontName": full.cell(row_m2_genotype, 1).font.name if row_m2_genotype else None,
    "m2AlleleNameFontSize": full.cell(row_m2_genotype, 1).font.sz if row_m2_genotype else None,
    "m2AlleleNameFontColor": font_color(full.cell(row_m2_genotype, 1)) if row_m2_genotype else None,
    "m2AlleleNameBold": full.cell(row_m2_genotype, 1).font.bold if row_m2_genotype else None,
    "sharedAlleleNameFontName": full.cell(row_shared_genotype, 1).font.name if row_shared_genotype else None,
    "sharedAlleleNameFontSize": full.cell(row_shared_genotype, 1).font.sz if row_shared_genotype else None,
    "sharedAlleleNameFontColor": font_color(full.cell(row_shared_genotype, 1)) if row_shared_genotype else None,
    "sharedAlleleNameBold": full.cell(row_shared_genotype, 1).font.bold if row_shared_genotype else None,
    "fullA1FontSize": full.cell(1, 1).font.sz,
    "metadataCompactLabel": metadata_cell.value if metadata_cell else None,
    "metadataLabelSection": section_for(row_metadata_genotype),
    "metadataLabelHasMiSeqComment": bool(metadata_cell and metadata_cell.comment and "MCM_MHC_MiSeq_0068" in metadata_cell.comment.text),
    "metadataLabelHasPrimaryBadge": bool(metadata_cell and metadata_cell.comment and "primary_expressed" in metadata_cell.comment.text),
    "definitionIncludesM1A": "M1A" in definition_values,
    "definitionIncludesM1G": any("02_M1_G_02_07_2mis_156bp" in str(value) for value in definition_values),
    "m2Fill": fill_rgb(m2_cell) if m2_cell is not None else None,
    "m2FontColor": font_color(m2_cell) if m2_cell is not None else None,
    "containsBOM": any(
        isinstance(cell.value, str) and "\ufeff" in cell.value
        for sheet in wb.worksheets
        for row in sheet.iter_rows()
        for cell in row
    ),
    "provenanceMode": provenance.get("mode"),
    "provenanceOutputWorkbook": provenance.get("outputWorkbook"),
}
print(json.dumps(payload))
"""#
        let output = try runPython(["-c", code, url.path, provenanceJSON.path])
        let data = Data(output.utf8)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func runPython(_ arguments: [String], environment: [String: String] = [:]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3"] + arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "ONTBarcodeDemuxGenotypingPipelineTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: err]
            )
        }
        return out
    }

    private func makeCleanupJournalAmpliconRun(
        root: URL,
        cleanupJournalObserver:
            @escaping @Sendable (GenotypingCleanupJournalEvent) throws -> Void
    ) throws -> (
        ONTBarcodeDemuxGenotypingRunRequest,
        ONTBarcodeDemuxGenotypingPipeline
    ) {
        let condaRoot = root.appendingPathComponent(
            "conda",
            isDirectory: true
        )
        let bundledMicromamba = try makeFakeONTGenotypingCondaRoot(
            at: condaRoot
        )
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        try """
        >A1_063_01
        AACCGGTT
        >14_M1_DQA1_24_03
        AACCGGTT
        >14_M1_DQB1_18_01_01
        AACCGGTT
        >14_M2M6_DQB1_06g:14_M_DQB1_06_01_01
        AACCGGTT
        >14_M4_DQB1_06_08
        AACCGGTT

        """.write(
            to: referenceFASTA,
            atomically: true,
            encoding: .utf8
        )
        let sample = try makeMergedFASTQBundle(
            root: root,
            name: "DW001",
            sequence: "AACCGGTT"
        )
        let outputDirectory = root.appendingPathComponent(
            "miseq-cleanup-journal.lungfishgenotype",
            isDirectory: true
        )
        let request = ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: [sample.bundleURL],
            referenceSourceURL: referenceFASTA,
            outputDirectory: outputDirectory,
            outputName: "miseq-cleanup-journal",
            analysisName: "MiSeq cleanup journal",
            projectURL: root,
            threads: 2,
            sortThreads: 1,
            minSupport: 1,
            mode: .illuminaPaired,
            readType: .illumina
        )
        let pipeline = ONTBarcodeDemuxGenotypingPipeline(
            condaManager: CondaManager(
                rootPrefix: condaRoot,
                bundledMicromambaProvider: { bundledMicromamba },
                bundledMicromambaVersionProvider: { "test-micromamba" }
            ),
            cleanupJournalObserver: cleanupJournalObserver
        )
        return (request, pipeline)
    }

    private func jsonObject(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func firstHaplotypeCall(
        in analysis: [String: Any],
        sample expectedSample: String,
        locus expectedLocus: String
    ) -> [String: Any]? {
        guard let samples = analysis["samples"] as? [[String: Any]],
              let sample = samples.first(where: { $0["sample"] as? String == expectedSample }),
              let calls = sample["calls"] as? [[String: Any]] else {
            return nil
        }
        return calls.first { $0["locus"] as? String == expectedLocus }
    }

    private func testValue(after flag: String, in arguments: [String]) throws -> String {
        let index = try XCTUnwrap(arguments.firstIndex(of: flag), "Missing flag \(flag)")
        return try XCTUnwrap(arguments[safe: arguments.index(after: index)])
    }

    private func makePairedFASTQBundle(
        root: URL,
        name: String,
        r1Sequence: String,
        r2Sequence: String
    ) throws -> (bundleURL: URL, r1URL: URL, r2URL: URL) {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let r1URL = bundleURL.appendingPathComponent("\(name)_R1.fastq")
        let r2URL = bundleURL.appendingPathComponent("\(name)_R2.fastq")
        try "@\(name):1:1:1:1:1:1 1:N:0:1\n\(r1Sequence)\n+\n\(String(repeating: "I", count: r1Sequence.count))\n"
            .write(to: r1URL, atomically: true, encoding: .utf8)
        try "@\(name):1:1:1:1:1:1 2:N:0:1\n\(r2Sequence)\n+\n\(String(repeating: "I", count: r2Sequence.count))\n"
            .write(to: r2URL, atomically: true, encoding: .utf8)
        let classification = ReadClassification(
            pairedR1File: r1URL.lastPathComponent,
            pairedR1Count: 1,
            pairedR2File: r2URL.lastPathComponent,
            pairedR2Count: 1
        )
        try ReadManifest(classification: classification, sourceOperation: "synthetic-test").save(to: bundleURL)
        return (bundleURL, r1URL, r2URL)
    }

    private func makeMergedFASTQBundle(
        root: URL,
        name: String,
        sequence: String
    ) throws -> (bundleURL: URL, fastqURL: URL) {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("\(name).fastq")
        try "@\(name):1:1:1:1:1:1\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
            .write(to: fastqURL, atomically: true, encoding: .utf8)
        return (bundleURL, fastqURL)
    }

    /// Builds a bundle whose FASTQ holds interleaved, unmerged R1/R2 pairs.
    ///
    /// This is the shape that reaches the pipeline when a MiSeq run is imported
    /// without the Illumina Amplicon Merge recipe, and the case the run-time
    /// merge exists to rescue.
    private func makeInterleavedPairFASTQBundle(
        root: URL,
        name: String,
        sequence: String,
        fragments: Int = 4
    ) throws -> (bundleURL: URL, fastqURL: URL) {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("\(name).fastq")
        let quality = String(repeating: "I", count: sequence.count)
        let text = (0..<fragments).map { index in
            let identifier = "\(name):1:1:1:1:\(index)"
            return """
            @\(identifier) 1:N:0:1
            \(sequence)
            +
            \(quality)
            @\(identifier) 2:N:0:1
            \(sequence)
            +
            \(quality)

            """
        }.joined()
        try text.write(to: fastqURL, atomically: true, encoding: .utf8)
        return (bundleURL, fastqURL)
    }

    private func waitForFile(at url: URL, timeout: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !FileManager.default.fileExists(atPath: url.path) {
            guard Date() < deadline else {
                throw NSError(
                    domain: "ONTBarcodeDemuxGenotypingPipelineTests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(url.path)"]
                )
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func makeCountedFASTQBundle(
        root: URL,
        name: String,
        records: [(identifier: String, sequence: String)]
    ) throws -> (bundleURL: URL, fastqURL: URL) {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("deduplicated-amplicons.fastq")
        let text = records.map { record in
            "@\(record.identifier)\n\(record.sequence)\n+\n\(String(repeating: "I", count: record.sequence.count))\n"
        }.joined()
        try text.write(to: fastqURL, atomically: true, encoding: .utf8)
        return (bundleURL, fastqURL)
    }

    private func makeCountedFASTQBundleWithCachedStatistics(
        root: URL,
        name: String,
        records: [(identifier: String, sequence: String)],
        cachedReadCount: Int
    ) throws -> (bundleURL: URL, fastqURL: URL) {
        let output = try makeCountedFASTQBundle(root: root, name: name, records: records)
        let operation = FASTQDerivativeOperation(kind: .demultiplex, createdAt: Date())
        let manifest = FASTQDerivedBundleManifest(
            name: name,
            parentBundleRelativePath: ".",
            rootBundleRelativePath: ".",
            rootFASTQFilename: output.fastqURL.lastPathComponent,
            payload: .full(fastqFilename: output.fastqURL.lastPathComponent),
            lineage: [operation],
            operation: operation,
            cachedStatistics: .countsOnlyFixture(readCount: cachedReadCount, baseCount: Int64(cachedReadCount * 8)),
            pairingMode: nil
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: output.bundleURL)
        return output
    }

    private func makeIlluminaFastqBundle(
        named name: String,
        reads: [String],
        in root: URL
    ) throws -> URL {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("reads.fastq")
        let records = reads.map { readID in
            "@\(readID)\nACGTACGT\n+\n\(String(repeating: "I", count: 8))\n"
        }
        try records.joined().write(to: fastqURL, atomically: true, encoding: .utf8)
        return bundleURL
    }

    private func samplePrefixedFASTQFiles(in root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        return enumerator.compactMap { item -> URL? in
            guard let url = item as? URL else { return nil }
            return url.lastPathComponent.hasSuffix(".sample-prefixed.fastq") ? url : nil
        }
    }

    /// A minimal assay-scoped definition set used to populate project `.lungfishmhcref`
    /// bundles. Built-in (compiled-in) definitions were removed, so tests that need a
    /// resolvable definition build one of these and write it into a bundle.
    private static func mhcDefinition(id: String, assayID: String) -> GenotypeHaplotypeDefinitionSet {
        GenotypeHaplotypeDefinitionSet(
            id: id,
            assayID: assayID,
            displayName: "Mauritian cynomolgus macaques",
            speciesName: "Mauritian cynomolgus macaque",
            speciesCode: "MCM",
            prefix: "Mafa",
            locusDefinitions: [
                GenotypeHaplotypeLocusDefinition(
                    locus: "MHC-A",
                    sourceLocus: "Mafa-A",
                    haplotypes: [
                        GenotypeHaplotypeDefinition(name: "M1A", diagnosticAlleles: ["A1_063"])
                    ]
                ),
                GenotypeHaplotypeLocusDefinition(
                    locus: "MHC-DQ",
                    sourceLocus: "Mafa-DQ",
                    haplotypes: [
                        GenotypeHaplotypeDefinition(
                            name: "M1DQ",
                            diagnosticAlleles: ["14_M1_DQA1_24_03", "14_M1_DQB1_18_01_01"],
                            minimumMatches: 2
                        )
                    ]
                )
            ]
        )
    }

    /// Builds a project-scoped `.lungfishmhcref` reference bundle containing `definition`
    /// and a tiny reference FASTA, returning the bundle URL. The pipeline resolves the
    /// haplotype definition directly from this bundle and maps reads against its FASTA.
    private func makeMHCReferenceBundle(
        root: URL,
        definition: GenotypeHaplotypeDefinitionSet,
        name: String = "MCM MHC",
        genotypeLocusDisplayOrder: [String]? = nil
    ) throws -> URL {
        let bundleURL = root.appendingPathComponent("MCM-MHC.lungfishmhcref", isDirectory: true)
        let definitionRelativePath = "haplotypes/\(definition.id).lungfishhaplotypedef.json"
        let definitionURL = bundleURL.appendingPathComponent(definitionRelativePath)
        try FileManager.default.createDirectory(
            at: definitionURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try ">allele1\nACGT\n".write(
            to: bundleURL.appendingPathComponent("reference.fa"),
            atomically: true,
            encoding: .utf8
        )
        let embeddedReferenceURL = bundleURL.appendingPathComponent("reference.lungfishref", isDirectory: true)
        let embeddedDatabaseURL = embeddedReferenceURL.appendingPathComponent("metadata/genbank_records.sqlite")
        try FileManager.default.createDirectory(
            at: embeddedDatabaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let record = GenBankRecord(
            sequence: try Sequence(name: "allele1", alphabet: .dna, bases: "ACGT"),
            annotations: [
                SequenceAnnotation(
                    type: .gene,
                    name: "Mafa-A1*001:01",
                    start: 0,
                    end: 4,
                    qualifiers: ["allele": AnnotationQualifier("Mafa-A1*001:01")]
                ),
            ],
            locus: LocusInfo(name: "allele1", length: 4, moleculeType: .dna, topology: .linear)
        )
        let created = try GenBankRecordDatabase.create(records: [record], at: embeddedDatabaseURL)
        try BundleManifest(
            name: "Annotated MHC Reference",
            identifier: "test.annotated-mhc-reference",
            source: SourceInfo(organism: "Macaca fascicularis", assembly: "test"),
            recordStore: ReferenceRecordStoreInfo(
                schemaVersion: GenBankRecordDatabase.schemaVersion,
                format: ReferenceRecordStoreInfo.supportedFormat,
                databasePath: "metadata/genbank_records.sqlite",
                recordCount: created.recordCount
            )
        ).save(to: embeddedReferenceURL)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(definition).write(to: definitionURL, options: .atomic)
        try MHCAmpliconReferenceBundle.writeManifest(
            MHCAmpliconReferenceBundleManifest(
                name: name,
                referenceFastaPath: "reference.fa",
                referenceBundlePath: "reference.lungfishref",
                haplotypeDefinitionPaths: [definitionRelativePath],
                defaultHaplotypeDefinitionID: definition.id,
                metrics: MHCAmpliconReferenceBundleMetrics(referenceCount: 1, haplotypeDefinitionCount: 1),
                genotypeLocusDisplayOrder: genotypeLocusDisplayOrder,
                createdAt: "2026-05-30T00:00:00Z"
            ),
            to: bundleURL
        )
        return bundleURL.standardizedFileURL
    }

    private func makeFakeONTGenotypingCondaRoot(
        at root: URL,
        genotypeRows: [String] = [
            "DW472,A1_063_01,1,1",
            "DW472,14_M1_DQA1_24_03,100,100",
            "DW472,14_M1_DQB1_18_01_01,100,100",
            "DW472,14_M2M6_DQB1_06g:14_M_DQB1_06_01_01,4,4",
            "DW472,14_M4_DQB1_06_08,4,4",
        ],
        failWorkbookReport: Bool = false,
        // The five parameters below used to be process-wide environment variables
        // (setenv/unsetenv around the test body). Under the gate's parallel unit
        // tier, an unrelated test sharing the same xctest process could shell out
        // to this same fake minimap2/samtools during the window those variables
        // were set, inheriting them -- observed as orphaned `exec yes ...`
        // processes pinned at ~90% CPU for 90+ minutes after the owning test
        // finished. Baking these into the generated script text at
        // creation time instead makes each test's fake tools behave only for
        // that test's own private `root`, with no process-wide state.
        minimap2LogPath: String? = nil,
        minimap2NoReadMarkerPath: String? = nil,
        minimap2FailBeforeRead: Bool = false,
        minimap2ProduceForever: Bool = false,
        minimap2FailAfterOutput: Bool = false,
        samtoolsFailSort: Bool = false
    ) throws -> URL {
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let micromambaScript = #"""
            #!/bin/sh
            set -eu
            if [ "${1:-}" = "--version" ] || [ "${1:-}" = "-v" ]; then
              echo "test-micromamba"
              exit 0
            fi
            if [ "${1:-}" != "run" ]; then
              echo "unsupported micromamba invocation: $*" >&2
              exit 2
            fi
            shift
            if [ "${1:-}" != "-n" ]; then
              echo "missing environment" >&2
              exit 2
            fi
            env_name="$2"
            shift 2
            tool="$1"
            shift
            exec "$MAMBA_ROOT_PREFIX/envs/$env_name/bin/$tool" "$@"
            """#
        let bundledMicromamba = root.deletingLastPathComponent().appendingPathComponent("bundled-micromamba")
        try writeExecutable(micromambaScript, to: bundledMicromamba)
        try writeExecutable(micromambaScript, to: bin.appendingPathComponent("micromamba"))

        let minimap2Bin = root.appendingPathComponent("envs/minimap2/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: minimap2Bin, withIntermediateDirectories: true)
        let minimap2LogLine = minimap2LogPath.map { "printf '%s\\n' \"$*\" >> \(shellQuoted($0))" } ?? ":"
        let minimap2NoReadMarkerLine = minimap2NoReadMarkerPath.map {
            "printf '%s\\n' \"$$\" > \(shellQuoted($0)); sleep 120; exit 0"
        } ?? ":"
        try writeExecutable(
            #"""
            #!/bin/sh
            set -eu
            \#(minimap2LogLine)
            preset=""
            query_count=0
            seen_reference=0
            uses_stdin=0
            while [ "$#" -gt 0 ]; do
              case "$1" in
                -x)
                  preset="$2"
                  shift 2
                  ;;
                -t|-R)
                  shift 2
                  ;;
                -a|--MD)
                  shift
                  ;;
                -)
                  query_count=$((query_count + 1))
                  uses_stdin=1
                  shift
                  ;;
                -*)
                  shift
                  ;;
                *)
                  if [ "$seen_reference" -eq 0 ]; then
                    seen_reference=1
                  else
                    query_count=$((query_count + 1))
                    if [ "$1" = "-" ]; then
                      uses_stdin=1
                    fi
                  fi
                  shift
                  ;;
              esac
            done
            if [ "$preset" = "sr" ] && [ "$query_count" -gt 1 ]; then
              echo "fake minimap2 refuses multiple short-read query files: $query_count" >&2
              exit 42
            fi
            \#(minimap2FailBeforeRead ? "echo \"intentional minimap2 failure\" >&2; exit 37" : ":")
            \#(minimap2ProduceForever ? "exec yes '@HD\tVN:1.6'" : ":")
            \#(minimap2FailAfterOutput ? "printf '@HD\\tVN:1.6\\n'; echo \"intentional mid-stream minimap2 failure\" >&2; exit 41" : ":")
            \#(minimap2NoReadMarkerLine)
            if [ "$uses_stdin" -eq 1 ]; then
              cat >/dev/null
            fi
            printf '@HD\tVN:1.6\n'
            """#,
            to: minimap2Bin.appendingPathComponent("minimap2")
        )

        let bbtoolsBin = root.appendingPathComponent("envs/bbtools/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bbtoolsBin, withIntermediateDirectories: true)
        try writeExecutable(
            #"""
            #!/bin/sh
            set -eu
            input=""
            merged=""
            unmerged=""
            for argument in "$@"; do
              case "$argument" in
                in=*) input="${argument#in=}" ;;
                out=*) merged="${argument#out=}" ;;
                outu=*) unmerged="${argument#outu=}" ;;
              esac
            done
            # Collapse each interleaved pair into one merged record and leave the
            # unmerged stream empty, which is what bbmerge does for a fully
            # overlapping amplicon library.
            awk 'NR % 8 == 1 { sub(/ .*$/, "", $0); print } NR % 8 == 2 || NR % 8 == 3 || NR % 8 == 4 { print }' \
              "$input" > "$merged"
            : > "$unmerged"
            echo "fake bbmerge merged pairs" >&2
            """#,
            to: bbtoolsBin.appendingPathComponent("bbmerge.sh")
        )

        let samtoolsBin = root.appendingPathComponent("envs/samtools/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: samtoolsBin, withIntermediateDirectories: true)
        try writeExecutable(
            #"""
            #!/bin/sh
            set -eu
            command="$1"
            shift
            if [ "$command" = "sort" ]; then
              \#(samtoolsFailSort ? "echo \"intentional samtools sort failure\" >&2; exit 29" : ":")
              output=""
              while [ "$#" -gt 0 ]; do
                case "$1" in
                  -o)
                    output="$2"
                    shift 2
                    ;;
                  *)
                    shift
                    ;;
                esac
              done
              cat >/dev/null
              printf 'BAM' > "$output"
              exit 0
            fi
            if [ "$command" = "merge" ]; then
              output=""
              while [ "$#" -gt 0 ]; do
                case "$1" in
                  -f)
                    shift
                    ;;
                  *)
                    if [ -z "$output" ]; then
                      output="$1"
                    fi
                    shift
                    ;;
                esac
              done
              printf 'BAM' > "$output"
              exit 0
            fi
            if [ "$command" = "index" ]; then
              printf 'BAI' > "$1.bai"
              exit 0
            fi
            echo "unsupported samtools command: $command" >&2
            exit 2
            """#,
            to: samtoolsBin.appendingPathComponent("samtools")
        )

        let genotypeRowWrites = genotypeRows.map {
            "        handle.write(\(String(reflecting: $0 + "\n")))"
        }.joined(separator: "\n")
        let sampleSummaryRows = genotypeRows.reduce(into: [String]()) {
            samples,
            row in
            guard let sample = row.split(separator: ",", maxSplits: 1).first.map(
                String.init
            ),
            !sample.isEmpty,
            !samples.contains(sample) else {
                return
            }
            samples.append(sample)
        }
        let sampleSummaryRowWrites = sampleSummaryRows.map {
            "        handle.write(\(String(reflecting: $0 + ",1,1\n")))"
        }.joined(separator: "\n")
        let fakePython = #"""
        #!/usr/bin/env python3
        import json
        import os
        import sys
        import time

        def option(name, default=None):
            if name not in sys.argv:
                return default
            index = sys.argv.index(name)
            return sys.argv[index + 1]

        script = os.path.basename(sys.argv[1]) if len(sys.argv) > 1 else ""
        started = time.time()
        if script == "renderer.py":
            if \#(failWorkbookReport ? "True" : "False"):
                print("intentional workbook report failure", file=sys.stderr)
                sys.exit(73)
            real_python = os.environ.get("LUNGFISH_TEST_PYTHON", os.path.expanduser("~/.lungfish/conda/envs/openpyxl/bin/python3"))
            os.execv(real_python, [real_python] + sys.argv[1:])
        if script == "filter-demux-retained-bam.py":
            output_dir = option("--output-dir")
            prefix = option("--prefix")
            os.makedirs(output_dir, exist_ok=True)
            outputs = {
                "bam": os.path.join(output_dir, f"{prefix}.retained.demuxed.bam"),
                "bai": os.path.join(output_dir, f"{prefix}.retained.demuxed.bam.bai"),
                "genotypes": os.path.join(output_dir, f"{prefix}.retained_demux_genotypes.csv"),
                "samples": os.path.join(output_dir, f"{prefix}.retained_demux_samples.csv"),
                "stats": os.path.join(output_dir, f"{prefix}.retained_demux_stats.json"),
                "provenance": os.path.join(output_dir, "retained-demux-genotyping-provenance.json"),
            }
            with open(outputs["bam"], "w") as handle:
                handle.write("retained bam\n")
            with open(outputs["bai"], "w") as handle:
                handle.write("retained bai\n")
            with open(outputs["genotypes"], "w") as handle:
                handle.write("sample,genotype,passed_alignments,passed_unique_reads\n")
        \#(genotypeRowWrites)
            with open(outputs["samples"], "w") as handle:
                handle.write("sample,passed_alignments,passed_unique_reads\n")
        \#(sampleSummaryRowWrites)
            stats = {
                "totalInputReads": 1,
                "totalAlignments": 1,
                "passedAlignments": 1,
                "retainedQueryNamesBeforeDemux": 1,
                "retainedUniqueReads": 1,
                "retainedUniquePercentOfTotalReads": 100.0,
                "assignedUniqueRetainedReads": 1,
                "unassignedUniqueRetainedReads": 0,
            }
            with open(outputs["stats"], "w") as handle:
                json.dump(stats, handle)
            with open(outputs["provenance"], "w") as handle:
                json.dump({"argv": sys.argv, "exitStatus": 0}, handle)
            print(json.dumps(stats))
            sys.exit(0)

        print(f"unsupported fake python script: {script}", file=sys.stderr)
        sys.exit(2)
        """#
        for environment in ["pysam", "openpyxl"] {
            let pythonBin = root.appendingPathComponent("envs/\(environment)/bin", isDirectory: true)
            try FileManager.default.createDirectory(at: pythonBin, withIntermediateDirectories: true)
            try writeExecutable(fakePython, to: pythonBin.appendingPathComponent("python"))
        }
        return bundledMicromamba
    }

    private func writeExecutable(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Wraps a literal path (baked into a generated fake-tool script at
    /// creation time, never read from the environment) in single quotes for
    /// safe interpolation into `/bin/sh` source.
    private func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ONTBarcodeDemuxGenotypingPipelineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private final class LockedMessages: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ message: String) {
        lock.lock()
        storage.append(message)
        lock.unlock()
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set() {
        lock.lock()
        storage = true
        lock.unlock()
    }
}
