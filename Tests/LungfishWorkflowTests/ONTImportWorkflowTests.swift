import Foundation
import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class ONTImportWorkflowTests: XCTestCase {
    private var tempDir: URL!

    private enum IntentionalProvenanceFailure: Error {
        case finalOutputVisibleDuringProvenanceWrite(String)
        case writerFailure
    }

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ont-workflow-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testImportWritesRootAndFocusedBundleProvenance() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow()

        let result = try await workflow.importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
        ) { _, _ in }

        let rootEnvelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(rootEnvelope.workflowName, "lungfish fastq import-ont")
        XCTAssertEqual(rootEnvelope.toolName, "lungfish fastq import-ont")
        XCTAssertEqual(rootEnvelope.exitStatus, 0)
        XCTAssertNotNil(rootEnvelope.wallTimeSeconds)
        XCTAssertTrue(rootEnvelope.argv.contains(sourceURL.path))

        let bundleURL = try XCTUnwrap(result.importResult.bundleURLs.first)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL
                .appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName, isDirectory: true)
                .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
                .path
        ))

        let copiedChunkURL = bundleURL
            .appendingPathComponent("chunks", isDirectory: true)
            .appendingPathComponent("chunk_0.fastq")
        let focusedURL = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(
            for: copiedChunkURL,
            inBundle: bundleURL
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: focusedURL.path))
    }

    /// A bundle the import made that no barcode folder of the source matches is a fault of the import, not a folder
    /// the person chose, so its words must not call the folder a non-ONT folder (review fix UX SF1).
    func testABundleWithNoBarcodeFolderIsNotCalledANonONTFolder() {
        let error = ONTImportWorkflow.ImportError.missingBarcodeFolder("barcode85.lungfishfastq")
        XCTAssertEqual(
            error.errorDescription,
            "ONT import could not match 'barcode85.lungfishfastq' to a barcode folder of the source, "
                + "so it could not record which files the bundle came from. Import the run folder again."
        )
    }

    func testProvenanceDescriptorsUseOriginalInputsAndFinalOutputs() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: [
            "barcode01": ["chunk_0.fastq", "chunk_1.fastq"],
        ])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow()

        let result = try await workflow.importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
        ) { _, _ in }

        let rootProvenanceURL = outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let envelope = try readEnvelope(rootProvenanceURL)
        let rootProvenanceText = try String(contentsOf: rootProvenanceURL, encoding: .utf8)
        XCTAssertFalse(rootProvenanceText.contains("ont-import-staging"))
        let originalChunkURLs = [
            sourceURL.appendingPathComponent("barcode01").appendingPathComponent("chunk_0.fastq"),
            sourceURL.appendingPathComponent("barcode01").appendingPathComponent("chunk_1.fastq"),
        ]
        for chunkURL in originalChunkURLs {
            let descriptor = try XCTUnwrap(envelope.files.first {
                $0.path == canonicalPath(chunkURL) && $0.role == .input
            }, "Missing input \(canonicalPath(chunkURL)); files:\n\(envelope.files.map(\.path).sorted().joined(separator: "\n"))")
            XCTAssertNotNil(descriptor.checksumSHA256)
            XCTAssertNotNil(descriptor.fileSize)
        }

        let outputPaths = Set(envelope.outputs.map(\.path))
        XCTAssertTrue(outputPaths.contains(canonicalPath(outputURL.appendingPathComponent(DemultiplexManifest.filename))))

        let bundleURL = try XCTUnwrap(result.importResult.bundleURLs.first)
        XCTAssertTrue(outputPaths.contains(canonicalPath(bundleURL)))
        XCTAssertFalse(outputPaths.contains {
            $0.contains(".lungfishfastq/chunks/")
                || $0.contains(".lungfishfastq/source-files.json")
                || $0.contains(".lungfishfastq/preview.fastq")
        })

        let bundleProvenanceURL = bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let bundleEnvelope = try readEnvelope(bundleProvenanceURL)
        let bundleProvenanceText = try String(contentsOf: bundleProvenanceURL, encoding: .utf8)
        XCTAssertFalse(bundleProvenanceText.contains("ont-import-staging"))
        let copiedChunkURLs = [
            bundleURL.appendingPathComponent("chunks").appendingPathComponent("chunk_0.fastq"),
            bundleURL.appendingPathComponent("chunks").appendingPathComponent("chunk_1.fastq"),
        ]
        for copiedChunkURL in copiedChunkURLs {
            let descriptor = try XCTUnwrap(bundleEnvelope.outputs.first { $0.path == canonicalPath(copiedChunkURL) })
            XCTAssertNotNil(descriptor.checksumSHA256)
            XCTAssertNotNil(descriptor.fileSize)
        }
        for originalChunkURL in originalChunkURLs {
            XCTAssertFalse(outputPaths.contains(canonicalPath(originalChunkURL)))
        }
    }

    func testParentProvenanceDoesNotWriteChildBundleOutputSidecars() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: [
            "barcode01": ["chunk_0.fastq"],
            "barcode02": ["chunk_0.fastq"],
        ])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow()

        let result = try await workflow.importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
        ) { _, _ in }

        let rootEnvelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertFalse(rootEnvelope.outputs.contains {
            $0.path.contains(".lungfishfastq/chunks/")
                || $0.path.contains(".lungfishfastq/source-files.json")
                || $0.path.contains(".lungfishfastq/preview.fastq")
        })

        for bundleURL in result.importResult.bundleURLs {
            let copiedChunkURL = bundleURL
                .appendingPathComponent("chunks", isDirectory: true)
                .appendingPathComponent("chunk_0.fastq")
            let childSidecarURL = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(
                for: copiedChunkURL,
                inBundle: bundleURL
            ))
            let parentSidecarURL = outputURL
                .appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName, isDirectory: true)
                .appendingPathComponent(bundleURL.lastPathComponent, isDirectory: true)
                .appendingPathComponent("chunks", isDirectory: true)
                .appendingPathComponent("chunk_0.fastq.lungfish-provenance.json")

            XCTAssertTrue(
                FileManager.default.fileExists(atPath: childSidecarURL.path),
                "Expected child bundle sidecar at \(childSidecarURL.path)"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: parentSidecarURL.path),
                "Parent provenance should not duplicate child bundle output sidecars at \(parentSidecarURL.path)"
            )
        }
    }

    func testBundleProvenanceContainsOnlyThatBarcodeInputsAndOutputs() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: [
            "barcode01": ["chunk_0.fastq", "chunk_1.fastq"],
            "barcode02": ["chunk_0.fastq"],
        ])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow()

        let result = try await workflow.importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
        ) { _, _ in }

        for bundleURL in result.importResult.bundleURLs {
            let barcodeName = bundleURL.deletingPathExtension().lastPathComponent
            let envelope = try readEnvelope(bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
            let allInputs = envelope.files.filter { $0.role == .input }.map(\.path)
                + envelope.steps.flatMap(\.inputs).map(\.path)
            let allOutputs = envelope.outputs.map(\.path)
                + envelope.steps.flatMap(\.outputs).map(\.path)

            XCTAssertFalse(allInputs.isEmpty)
            XCTAssertTrue(
                allInputs.allSatisfy { $0.contains("/\(barcodeName)/") },
                "Bundle \(bundleURL.lastPathComponent) contains unrelated inputs:\n\(allInputs.sorted().joined(separator: "\n"))"
            )
            XCTAssertTrue(
                allOutputs.allSatisfy { $0.hasPrefix(canonicalPath(bundleURL) + "/") },
                "Bundle \(bundleURL.lastPathComponent) contains unrelated outputs:\n\(allOutputs.sorted().joined(separator: "\n"))"
            )
        }
    }

    func testProvenanceWriteFailureRollsBackCreatedBundlesAndManifest() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let finalBundleURL = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let finalManifestURL = outputURL.appendingPathComponent(DemultiplexManifest.filename)
        let workflow = ONTImportWorkflow { _, _ in
            if FileManager.default.fileExists(atPath: finalBundleURL.path) {
                throw IntentionalProvenanceFailure.finalOutputVisibleDuringProvenanceWrite(finalBundleURL.path)
            }
            if FileManager.default.fileExists(atPath: finalManifestURL.path) {
                throw IntentionalProvenanceFailure.finalOutputVisibleDuringProvenanceWrite(finalManifestURL.path)
            }
            throw IntentionalProvenanceFailure.writerFailure
        }

        do {
            _ = try await workflow.importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL,
                    outputDirectory: outputURL,
                    maxConcurrentBarcodes: 1
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
            ) { _, _ in }
            XCTFail("Expected provenance writer failure")
        } catch IntentionalProvenanceFailure.writerFailure {
            // Expected.
        } catch IntentionalProvenanceFailure.finalOutputVisibleDuringProvenanceWrite(let path) {
            XCTFail("Final output became visible before provenance succeeded: \(path)")
        } catch {
            XCTFail("Expected intentional provenance failure, got \(error)")
        }

        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent(DemultiplexManifest.filename).path
        ))
    }

    func testImporterFailureRollsBackPreviouslyCreatedBundles() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let invalidBarcodeURL = sourceURL.appendingPathComponent("barcode02", isDirectory: true)
        try FileManager.default.createDirectory(at: invalidBarcodeURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: invalidBarcodeURL.appendingPathComponent("chunk_0.fastq", isDirectory: true),
            withIntermediateDirectories: true
        )
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow()

        do {
            _ = try await workflow.importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL,
                    outputDirectory: outputURL,
                    maxConcurrentBarcodes: 1
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
            ) { _, _ in }
            XCTFail("Expected importer failure")
        } catch {
            XCTAssertFalse(error is ONTImportWorkflow.ImportError)
        }

        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent("barcode02.lungfishfastq").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent(DemultiplexManifest.filename).path
        ))
    }

    func testOptimizationFailureRollsBackCreatedBundlesAndManifest() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow(optimizationRunner: { _, _, _ in
            throw NSError(domain: "ONTImportWorkflowTests.optimization", code: 17)
        })

        do {
            _ = try await workflow.importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL,
                    outputDirectory: outputURL,
                    maxConcurrentBarcodes: 1,
                    storageMode: .flattened
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL),
                optimization: ONTImportWorkflow.OptimizationConfig(optimizeStorage: true)
            ) { _, _ in }
            XCTFail("Expected optimization failure")
        } catch {
            XCTAssertEqual((error as NSError).domain, "ONTImportWorkflowTests.optimization")
        }

        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent(DemultiplexManifest.filename).path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename).path
        ))
    }

    func testOptimizationProvenanceUsesFinalBundlePathsAfterStaging() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let workflow = ONTImportWorkflow(optimizationRunner: { bundleURL, _, _ in
            guard let inputURL = FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL) else {
                throw ONTImportWorkflow.ImportError.missingFlattenedPayload(bundleURL.path)
            }
            let optimizedURL = bundleURL.appendingPathComponent("optimized.fastq")
            try """
            @optimized
            ACGT
            +
            !!!!

            """.write(to: optimizedURL, atomically: true, encoding: .utf8)
            // The storage step removes the payload it read, as the pipeline does, since a bundle that keeps it beside
            // the output stops the import (fix round 2 of lane F-TGCLUMP).
            let input = try ProvenanceFileDescriptor.file(url: inputURL, format: .fastq, role: .input)
            try FileManager.default.removeItem(at: inputURL)
            return [
                ProvenanceStep(
                    toolName: "test-optimizer",
                    toolVersion: "test-version",
                    argv: ["test-optimizer", bundleURL.path],
                    durableReplayArgv: ["test-optimizer", bundleURL.path],
                    reproducibleCommand: "test-optimizer \(bundleURL.path)",
                    inputs: [input],
                    outputs: [
                        try ProvenanceFileDescriptor.file(url: optimizedURL, format: .fastq, role: .output),
                    ],
                    exitStatus: 0
                ),
            ]
        })

        let result = try await workflow.importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1,
                storageMode: .flattened
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL),
            optimization: ONTImportWorkflow.OptimizationConfig(optimizeStorage: true)
        ) { _, _ in }

        let bundleURL = try XCTUnwrap(result.importResult.bundleURLs.first)
        let optimizedURL = bundleURL.appendingPathComponent("optimized.fastq")
        XCTAssertTrue(FileManager.default.fileExists(atPath: optimizedURL.path))

        let provenanceURL = bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let provenanceText = try String(contentsOf: provenanceURL, encoding: .utf8)
        XCTAssertFalse(provenanceText.contains("ont-import-staging"))

        let envelope = try readEnvelope(provenanceURL)
        let optimizerStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "test-optimizer" })
        XCTAssertTrue(optimizerStep.argv.contains(bundleURL.path))
        XCTAssertTrue(optimizerStep.outputs.contains { $0.path == canonicalPath(optimizedURL) })
    }

    func testPreflightRefusesExistingBundleWithoutDeletingIt() async throws {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let existingBundleURL = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: existingBundleURL, withIntermediateDirectories: true)
        let sentinelURL = existingBundleURL.appendingPathComponent("sentinel.txt")
        try "do not delete".write(to: sentinelURL, atomically: true, encoding: .utf8)
        let workflow = ONTImportWorkflow()

        do {
            _ = try await workflow.importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL,
                    outputDirectory: outputURL,
                    maxConcurrentBarcodes: 1
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
            ) { _, _ in }
            XCTFail("Expected output conflict")
        } catch let error as ONTImportWorkflow.ImportError {
            guard case .outputAlreadyExists(let paths) = error else {
                return XCTFail("Expected outputAlreadyExists, got \(error)")
            }
            XCTAssertEqual(paths, [existingBundleURL.path])
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelURL.path))
    }

    /// Issue #966: chunked ONT run imports must persist Oxford Nanopore read
    /// metadata where the read-class readers look (the primary chunk), so
    /// mapping and assembly accept reads whose headers carry no ONT tags.
    func testChunkedImportPersistsONTReadTypeForReadClassDetection() async throws {
        let sourceURL = tempDir.appendingPathComponent("fastq_pass", isDirectory: true)
        for barcode in ["barcode85", "barcode86"] {
            let barcodeURL = sourceURL.appendingPathComponent(barcode, isDirectory: true)
            try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
            for index in 0..<2 {
                // ENA-style headers: header sniffing cannot identify the platform.
                let text = "@ERR12259924.\(index + 1) \(barcode)\nACGTACGTACGT\n+\nIIIIIIIIIIII\n"
                try text.write(
                    to: barcodeURL.appendingPathComponent("\(barcode)_\(index).fastq"),
                    atomically: true,
                    encoding: .utf8
                )
            }
        }
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)

        let result = try await ONTImportWorkflow().importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
        ) { _, _ in }

        XCTAssertEqual(result.importResult.bundleURLs.count, 2)
        for bundleURL in result.importResult.bundleURLs {
            XCTAssertTrue(FASTQBundle.isMultiFileBundle(bundleURL))
            let primaryURL = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL))
            XCTAssertNil(MappingReadClass.detect(fromFASTQ: primaryURL))

            let persisted = FASTQMetadataStore.load(for: primaryURL)
            XCTAssertEqual(persisted?.sequencingPlatform, .oxfordNanopore, bundleURL.lastPathComponent)
            XCTAssertEqual(persisted?.assemblyReadType, .ontReads, bundleURL.lastPathComponent)
            // Whole-dataset statistics stay on the bundle sidecar, not the first chunk.
            XCTAssertNil(persisted?.computedStatistics)

            XCTAssertEqual(MappingReadClass.detect(fromInputURL: bundleURL), .ontReads)
            XCTAssertEqual(AssemblyReadType.detect(fromInputURL: bundleURL), .ontReads)
            let inspection = MappingInputInspection.inspect(urls: [bundleURL])
            XCTAssertEqual(inspection.readClass, .ontReads)
            XCTAssertFalse(
                MappingCompatibility.evaluate(
                    tool: .minimap2,
                    mode: .minimap2MapONT,
                    readClass: inspection.readClass
                ).isBlocked
            )
        }
    }

    // MARK: - Which tools the import runs (Phase 2.10 lane A53 M1)
    //
    // The trace. `ONTImportWorkflow.importDirectory` reaches two kinds of launch. Counting the reads of
    // a chunk starts the system `/usr/bin/gzcat` and `/usr/bin/wc` through a bare `Process`
    // (`ONTDirectoryImporter.countReadsInFASTQ`), on every import, with no managed tool. Storage
    // optimization starts bbtools `clumpify.sh` and its helpers through `FASTQIngestionPipeline`, and only
    // when `--optimize-storage` is set, which needs flattened storage. `ONTBAMImportMaterializer`, the
    // one place samtools could run, belongs to `FASTQBatchImporter` and is not on this path. The three
    // tests pin that split at the workflow's optimization seam. The live form of the optimization step
    // is `FastqImportONTOptimizeStorageConformanceTests`.

    private final class OptimizationCalls: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [(bundle: String, threads: Int, binning: QualityBinningScheme)] = []

        func record(bundle: URL, config: ONTImportWorkflow.OptimizationConfig) {
            lock.lock()
            defer { lock.unlock() }
            recorded.append((bundle.lastPathComponent, config.threads, config.qualityBinning))
        }

        var calls: [(bundle: String, threads: Int, binning: QualityBinningScheme)] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }
    }

    func testAPlainImportRunsNoStorageOptimizationInEitherStorageMode() async throws {
        for mode in [ONTImportStorageMode.chunked, .flattened] {
            let calls = OptimizationCalls()
            let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
            let outputURL = tempDir.appendingPathComponent("plain-\(mode.rawValue)", isDirectory: true)

            _ = try await ONTImportWorkflow(optimizationRunner: { bundle, config, _ in
                calls.record(bundle: bundle, config: config)
                return []
            }).importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL,
                    outputDirectory: outputURL,
                    maxConcurrentBarcodes: 1,
                    storageMode: mode
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
            ) { _, _ in }

            XCTAssertTrue(calls.calls.isEmpty, "a \(mode.rawValue) import without --optimize-storage runs no optimization")
            try FileManager.default.removeItem(at: sourceURL)
        }
    }

    func testOptimizeStorageRunsOncePerBarcodeBundleWithTheThreadsAndBinningAsked() async throws {
        let calls = OptimizationCalls()
        let sourceURL = try makeONTSource(barcodeChunks: [
            "barcode01": ["chunk_0.fastq"], "barcode02": ["chunk_0.fastq"],
        ])
        let outputURL = tempDir.appendingPathComponent("optimized", isDirectory: true)

        _ = try await ONTImportWorkflow(optimizationRunner: { bundle, config, _ in
            calls.record(bundle: bundle, config: config)
            return []
        }).importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL,
                outputDirectory: outputURL,
                maxConcurrentBarcodes: 1,
                storageMode: .flattened
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL),
            optimization: ONTImportWorkflow.OptimizationConfig(
                optimizeStorage: true, qualityBinning: .illumina4, threads: 3
            )
        ) { _, _ in }

        XCTAssertEqual(calls.calls.map(\.bundle), ["barcode01.lungfishfastq", "barcode02.lungfishfastq"])
        XCTAssertEqual(calls.calls.map(\.threads), [3, 3])
        XCTAssertEqual(calls.calls.map(\.binning), [.illumina4, .illumina4])
    }

    // MARK: - Lane F-TGCLUMP (owner 2026-12-15): the storage tool chosen for a run folder reaches each bundle

    private final class ToolCalls: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [ClumpingTool] = []
        func append(_ tool: ClumpingTool) { lock.lock(); recorded.append(tool); lock.unlock() }
        var values: [ClumpingTool] { lock.lock(); defer { lock.unlock() }; return recorded }
    }

    func testOptimizeStorageHandsEachBundleTheChosenToolAndRecordsIt() async throws {
        let tools = ToolCalls()
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"], "barcode02": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("trim-galore", isDirectory: true)

        let result = try await ONTImportWorkflow(optimizationRunner: { _, config, _ in
            tools.append(config.clumpingTool)
            return []
        }).importDirectory(
            config: ONTImportConfig(
                sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened
            ),
            context: makeContext(sourceURL: sourceURL, outputURL: outputURL),
            optimization: ONTImportWorkflow.OptimizationConfig(optimizeStorage: true, clumpingTool: .trimGalore)
        ) { _, _ in }

        XCTAssertEqual(tools.values, [.trimGalore, .trimGalore])
        let options = result.provenanceEnvelope.options.resolvedDefaults
        XCTAssertEqual(options["clumpingTool"], .string("trim-galore"))
        XCTAssertEqual(options["resolvedClumpingTool"], .string("trim-galore"))
        XCTAssertEqual(options["qualityBinningApplied"], .boolean(false), "Trim Galore bins nothing")
    }

    /// The default runner asks the pipeline for the chosen tool and names the reads ONT reads, so a named tool runs
    /// and `auto` follows the platform rule. `--optimize-storage` alone keeps its meaning, BBTools clumpify.
    func testTheDefaultRunnerAsksThePipelineForTheChosenToolOnONTReads() {
        let bundle = URL(fileURLWithPath: "/tmp/run/barcode01.lungfishfastq", isDirectory: true)
        let payload = bundle.appendingPathComponent("reads.fastq.gz")
        func config(_ optimization: ONTImportWorkflow.OptimizationConfig) -> FASTQIngestionConfig {
            ONTImportWorkflow.ingestionConfig(payloadURL: payload, bundleURL: bundle, optimization: optimization)
        }
        let chosen = config(.init(optimizeStorage: true, clumpingTool: .trimGalore))
        XCTAssertEqual(chosen.clumpingTool, .trimGalore)
        XCTAssertEqual(chosen.platform, .oxfordNanopore)
        XCTAssertEqual(chosen.clumpingTool.resolve(estimatedInputBytes: 1, platform: chosen.platform).resolved, .trimGalore)
        let automatic = config(.init(optimizeStorage: true, clumpingTool: .auto))
        XCTAssertEqual(
            automatic.clumpingTool.resolve(estimatedInputBytes: 1, platform: automatic.platform).resolved,
            ClumpingTool.none, "auto follows the platform rule, which clumps no long reads"
        )
        XCTAssertEqual(config(.init(optimizeStorage: true)).clumpingTool, .bbtools)
    }

    /// A run folder of three reads, and a stand-in for Trim Galore that keeps two of them. `breakSidecar` also turns the
    /// bundle's metadata sidecar into a folder, so nothing can be written there.
    private func importThroughStandInTrimGalore(
        into name: String, breakSidecar: Bool = false
    ) async throws -> (result: ONTImportWorkflow.Result, outputURL: URL) {
        let barcode = tempDir.appendingPathComponent("fastq_pass/barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        try (fastqText(readID: "keep-1") + fastqText(readID: "keep-2") + fastqText(readID: "short"))
            .write(to: barcode.appendingPathComponent("chunk_0.fastq"), atomically: true, encoding: .utf8)
        let outputURL = tempDir.appendingPathComponent(name, isDirectory: true)
        let kept = fastqText(readID: "keep-1") + fastqText(readID: "keep-2")

        let result = try await ONTImportWorkflow(optimizationRunner: { bundle, _, _ in
            let payload = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            try kept.write(to: payload, atomically: true, encoding: .utf8)
            if breakSidecar {
                let sidecar = FASTQMetadataStore.metadataURL(for: bundle)
                try? FileManager.default.removeItem(at: sidecar)
                try FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: true)
            }
            return []
        }).importDirectory(
            config: ONTImportConfig(
                sourceDirectory: barcode.deletingLastPathComponent(), outputDirectory: outputURL,
                maxConcurrentBarcodes: 1, storageMode: .flattened
            ),
            context: makeContext(sourceURL: barcode.deletingLastPathComponent(), outputURL: outputURL),
            optimization: ONTImportWorkflow.OptimizationConfig(optimizeStorage: true, clumpingTool: .trimGalore)
        ) { _, _ in }
        return (result, outputURL)
    }

    /// Fix round 1 (Codex S2). Trim Galore removes reads. The manifest keeps the reads each barcode was assigned, so
    /// its accounting still balances, and the record names the reads stored and the reads storage removed.
    func testTrimGaloreStorageRecordsTheReadsItRemovedApartFromTheAssignment() async throws {
        let (result, outputURL) = try await importThroughStandInTrimGalore(into: "recounted")

        let manifest = result.importResult.manifest
        XCTAssertEqual(manifest.barcodes.map(\.readCount), [3], "the reads assigned to the barcode")
        XCTAssertTrue(manifest.isAccountingBalanced)
        XCTAssertEqual(DemultiplexManifest.load(from: outputURL)?.barcodes.map(\.readCount), [3])
        XCTAssertEqual(result.importResult.totalReadCount, 3)
        XCTAssertEqual(result.provenanceEnvelope.options.resolvedDefaults["readsRemovedByStorage"], .integer(1))
        let bundle = try XCTUnwrap(result.importResult.bundleURLs.first)
        XCTAssertEqual(FASTQMetadataStore.load(for: bundle)?.computedStatistics?.readCount, 2, "the reads the bundle stores")
        let child = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self, from: Data(contentsOf: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        )
        XCTAssertEqual(child.options.resolvedDefaults["storedReadCount"], .integer(2))
        XCTAssertEqual(child.options.resolvedDefaults["readsRemovedByStorage"], .integer(1))
    }

    /// Fix round 1 (Codex S2). Statistics that cannot be stored stop the import, so no import publishes the counts
    /// from before Trim Galore ran. At the base the failed save was only logged and the import succeeded.
    func testATrimGaloreImportWhoseStatisticsCannotBeStoredFails() async throws {
        do {
            _ = try await importThroughStandInTrimGalore(into: "unstored", breakSidecar: true)
            XCTFail("the import published statistics it could not store")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(
                atPath: tempDir.appendingPathComponent("unstored/barcode01.lungfishfastq").path
            ), "a failed import publishes no bundle")
        }
    }

    /// Fix round 1 (Codex S2). On ONT reads `auto` resolves to no tool before the import decides whether storage runs,
    /// so `auto` stores what `none` stores: no tool runs, no score is binned, and the record says so.
    func testAutoOnONTReadsStoresWhatNoneStores() async throws {
        for tool in [ClumpingTool.auto, .none] {
            let calls = ToolCalls()
            let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
            let outputURL = tempDir.appendingPathComponent("tool-\(tool.rawValue)", isDirectory: true)

            let result = try await ONTImportWorkflow(optimizationRunner: { _, config, _ in
                calls.append(config.clumpingTool)
                return []
            }).importDirectory(
                config: ONTImportConfig(
                    sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened
                ),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL),
                optimization: ONTImportWorkflow.OptimizationConfig(
                    optimizeStorage: true, clumpingTool: tool, qualityBinning: .fiveStep
                )
            ) { _, _ in }

            XCTAssertEqual(calls.values, [], "\(tool.rawValue) runs no storage tool")
            let options = result.provenanceEnvelope.options.resolvedDefaults
            XCTAssertEqual(options["clumpingTool"], .string(tool.rawValue))
            XCTAssertEqual(options["resolvedClumpingTool"], .string("none"), tool.rawValue)
            XCTAssertEqual(options["optimizeStorage"], .boolean(false), tool.rawValue)
            XCTAssertEqual(options["qualityBinningApplied"], .boolean(false), tool.rawValue)
            try FileManager.default.removeItem(at: sourceURL)
        }
    }

    // MARK: - Fix round 1 (Codex S1): one import's rollback never removes another import's results

    /// Two imports of one run folder into one folder, as two drops of the folder in the window start them, since the
    /// window reserves no destination and the row locks no bundle. The late import passes its preflight before the
    /// first publishes, and its stand-in storage step waits until the first has published, then fails or returns.
    private func raceTwoImports(lateFails: Bool) async throws -> (first: ONTImportWorkflow.Result, late: Error?) {
        let sourceURL = try makeONTSource(barcodeChunks: ["barcode01": ["chunk_0.fastq"]])
        let outputURL = tempDir.appendingPathComponent("Imports/run", isDirectory: true)
        let config = ONTImportConfig(
            sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened
        )
        let context = makeContext(sourceURL: sourceURL, outputURL: outputURL)
        let (stagedStream, staged) = AsyncStream<Void>.makeStream()
        let (publishedStream, published) = AsyncStream<Void>.makeStream()
        let late = Task {
            try await ONTImportWorkflow(optimizationRunner: { _, _, _ in
                staged.yield()
                for await _ in publishedStream { break }
                if lateFails { throw CancellationError() }
                return []
            }).importDirectory(
                config: config, context: context,
                optimization: ONTImportWorkflow.OptimizationConfig(optimizeStorage: true, qualityBinning: QualityBinningScheme.none)
            ) { _, _ in }
        }
        for await _ in stagedStream { break }
        let first = try await ONTImportWorkflow().importDirectory(config: config, context: context) { _, _ in }
        published.yield()
        do {
            _ = try await late.value
            return (first, nil)
        } catch {
            return (first, error)
        }
    }

    private func assertFirstImportIntact(_ first: ONTImportWorkflow.Result, file: StaticString = #filePath, line: UInt = #line) {
        let outputURL = tempDir.appendingPathComponent("Imports/run", isDirectory: true)
        for url in first.importResult.bundleURLs + [
            outputURL.appendingPathComponent(DemultiplexManifest.filename),
            outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename),
        ] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) was removed", file: file, line: line)
        }
        XCTAssertNotNil(DemultiplexManifest.load(from: outputURL), file: file, line: line)
    }

    func testAnImportThatFailsLeavesTheBundlesAnotherImportPublished() async throws {
        let (first, late) = try await raceTwoImports(lateFails: true)
        XCTAssertTrue(late is CancellationError, "\(String(describing: late))")
        assertFirstImportIntact(first)
    }

    func testAnImportThatFindsItsDestinationTakenLeavesTheOtherImportsBundles() async throws {
        let (first, late) = try await raceTwoImports(lateFails: false)
        guard case .outputAlreadyExists? = late as? ONTImportWorkflow.ImportError else {
            return XCTFail("the late import must refuse the taken destination, it threw \(String(describing: late))")
        }
        assertFirstImportIntact(first)
    }

    func testABAMFolderIsNotAnONTImportSoNoBAMConversionRunsOnThisRoute() async throws {
        let sourceURL = tempDir.appendingPathComponent("bam_pass", isDirectory: true)
        let barcodeURL = sourceURL.appendingPathComponent("barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
        try Data("not a fastq".utf8).write(to: barcodeURL.appendingPathComponent("reads.bam"))
        let outputURL = tempDir.appendingPathComponent("bam-project", isDirectory: true)

        do {
            _ = try await ONTImportWorkflow().importDirectory(
                config: ONTImportConfig(sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1),
                context: makeContext(sourceURL: sourceURL, outputURL: outputURL)
            ) { _, _ in }
            XCTFail("a folder with only a BAM is not an ONT run folder")
        } catch let error as ONTImportError {
            guard case .notONTDirectory = error else { return XCTFail("unexpected ONT import error: \(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path), "a refused folder writes nothing")
    }

    private func makeContext(sourceURL: URL, outputURL: URL) -> ONTImportWorkflow.CommandContext {
        let argv = [
            "lungfish", "fastq", "import-ont",
            sourceURL.path, "--output", outputURL.path, "--concurrency", "1",
        ]
        return ONTImportWorkflow.CommandContext(
            caller: .cli,
            workflowName: "lungfish fastq import-ont",
            workflowVersion: "test-version",
            toolName: "lungfish fastq import-ont",
            toolVersion: "test-version",
            argv: argv,
            durableReplayArgv: argv,
            reproducibleCommand: argv.joined(separator: " "),
            explicitOptions: [
                "input": .file(sourceURL),
                "output": .file(outputURL),
                "concurrency": .integer(1),
            ],
            defaultOptions: [
                "includeUnclassified": .boolean(false),
                "concurrency": .integer(4),
                "useVirtualConcatenation": .boolean(true),
            ],
            resolvedOptions: [
                "input": .file(sourceURL),
                "output": .file(outputURL),
                "includeUnclassified": .boolean(false),
                "concurrency": .integer(1),
                "useVirtualConcatenation": .boolean(true),
                "caller": .string("cli"),
            ],
            runtimeIdentity: ProvenanceRuntimeIdentity(
                appVersion: "test-version",
                executablePath: "/tmp/lungfish-test",
                operatingSystemVersion: "test-os",
                architecture: "test-arch"
            )
        )
    }

    private func makeONTSource(barcodeChunks: [String: [String]]) throws -> URL {
        let sourceURL = tempDir.appendingPathComponent("fastq_pass", isDirectory: true)
        for (barcode, filenames) in barcodeChunks {
            let barcodeURL = sourceURL.appendingPathComponent(barcode, isDirectory: true)
            try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
            for filename in filenames {
                try fastqText(readID: "\(barcode)-\(filename)")
                    .write(to: barcodeURL.appendingPathComponent(filename), atomically: true, encoding: .utf8)
            }
        }
        return sourceURL
    }

    private func fastqText(readID: String) -> String {
        """
        @\(readID) runid=test flow_cell_id=FLO-MIN sample_id=S1 barcode=barcode01 basecall_model_version_id=dorado-test
        ACGT
        +
        !!!!

        """
    }

    private func readEnvelope(_ url: URL) throws -> ProvenanceEnvelope {
        let data = try Data(contentsOf: url)
        return try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: data)
    }

    private func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
