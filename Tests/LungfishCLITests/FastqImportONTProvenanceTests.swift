import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishCLI
import XCTest

final class FastqImportONTProvenanceTests: XCTestCase {
    // Quality-binning help must describe the actual level
    // counts (illumina4 -> 7 levels, eightLevel -> ~21 levels), not the
    // misleading "4-level"/"8-level" names the raw values imply.
    func testQualityBinningHelpDescribesActualLevelCounts() {
        // ArgumentParser word-wraps help text to terminal width, so compare
        // with whitespace collapsed rather than requiring an exact substring.
        let help = FastqImportONTSubcommand.helpMessage()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        XCTAssertTrue(help.contains("illumina4"), help)
        XCTAssertTrue(help.contains("7 quality levels"), help)
        XCTAssertTrue(help.contains("eightLevel"), help)
        XCTAssertTrue(help.contains("21 quality levels"), help)
    }

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastq-import-ont-cli-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    /// An ONT import given no `--quality-binning` bins in steps of five (`fiveStep`, the default of every platform), and its record names the value in the command it
    /// replays and in its options (lane C2-BINNING), so a replay runs the same whatever the default becomes.
    func testQualityBinningDefaultReachesTheONTRecord() async throws {
        let sourceURL = try makeONTSource()
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let command = try FastqImportONTSubcommand.parse([sourceURL.path, "--output", outputURL.path, "--concurrency", "1"])

        try await command.run()

        let envelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let binned = QualityBinningScheme.fiveStep.rawValue
        XCTAssertTrue(zip(envelope.argv, envelope.argv.dropFirst()).contains { $0 == "--quality-binning" && $1 == binned },
                      "\(envelope.argv)")
        XCTAssertEqual(envelope.options.defaults["qualityBinning"], .string(binned))
        XCTAssertEqual(envelope.options.resolvedDefaults["qualityBinning"], .string(binned))
    }

    func testCLIImportONTDelegatesToWorkflowProvenance() async throws {
        let sourceURL = try makeONTSource()
        let outputURL = tempDir.appendingPathComponent("project", isDirectory: true)
        let command = try FastqImportONTSubcommand.parse([
            sourceURL.path,
            "--output", outputURL.path,
            "--concurrency", "1",
        ])

        try await command.run()

        let envelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(envelope.workflowName, "lungfish fastq import-ont")
        XCTAssertEqual(envelope.toolName, "lungfish fastq import-ont")
        XCTAssertEqual(envelope.exitStatus, 0)
        XCTAssertEqual(envelope.argv, [
            CLICommandIdentity.executableName, "fastq", "import-ont",
            sourceURL.path, "--output", outputURL.path, "--concurrency", "1", "--quality-binning", "fiveStep",
        ])
        XCTAssertEqual(envelope.options.defaults["includeUnclassified"], .boolean(false))
        XCTAssertEqual(envelope.options.defaults["concurrency"], .integer(4))
        XCTAssertEqual(envelope.options.resolvedDefaults["includeUnclassified"], .boolean(false))
        XCTAssertEqual(envelope.options.resolvedDefaults["concurrency"], .integer(1))
        XCTAssertEqual(envelope.options.resolvedDefaults["caller"], .string("cli"))
        XCTAssertFalse(envelope.runtimeIdentity.executablePath?.isEmpty ?? true)

        let manifestURL = outputURL.appendingPathComponent(DemultiplexManifest.filename)
        let bundleURL = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let copiedChunkURL = outputURL
            .appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
            .appendingPathComponent("chunks")
            .appendingPathComponent("chunk_0.fastq")
        let outputPaths = Set(envelope.outputs.map(\.path))
        XCTAssertTrue(outputPaths.contains(canonicalPath(manifestURL)))
        XCTAssertTrue(outputPaths.contains(canonicalPath(bundleURL)))
        XCTAssertFalse(outputPaths.contains(canonicalPath(copiedChunkURL)))

        let bundleEnvelope = try readEnvelope(bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertTrue(
            bundleEnvelope.outputs.contains { $0.path == canonicalPath(copiedChunkURL) },
            "Missing child bundle output \(canonicalPath(copiedChunkURL)); outputs:\n\(bundleEnvelope.outputs.map(\.path).sorted().joined(separator: "\n"))"
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename).path
        ))
    }

    func testCLIImportONTFlattenedStorageRecordsProvenanceAndSinglePayload() async throws {
        let sourceURL = try makeONTSource()
        let outputURL = tempDir.appendingPathComponent("flattened-project", isDirectory: true)
        let command = try FastqImportONTSubcommand.parse([
            sourceURL.path,
            "--output", outputURL.path,
            "--concurrency", "1",
            "--storage-mode", "flattened",
        ])

        try await command.run()

        let envelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(envelope.options.resolvedDefaults["storageMode"], .string("flattened"))
        XCTAssertEqual(envelope.options.resolvedDefaults["useVirtualConcatenation"], .boolean(false))
        XCTAssertTrue(envelope.argv.contains("--storage-mode"))
        XCTAssertTrue(envelope.argv.contains("flattened"))

        let bundleURL = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let payloadURL = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: payloadURL.path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("source-files.json").path
        ))
    }

    func testCLIImportONTCopiesExistingFASTQBundleAtomically() async throws {
        let sourceBundleURL = try makeExistingChunkedFASTQBundle()
        let outputURL = tempDir.appendingPathComponent("bundle-copy-project", isDirectory: true)
        let command = try FastqImportONTSubcommand.parse([
            sourceBundleURL.path,
            "--output", outputURL.path,
        ])

        try await command.run()

        let copiedBundleURL = outputURL.appendingPathComponent(sourceBundleURL.lastPathComponent, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedBundleURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: copiedBundleURL.appendingPathComponent("source-files.json").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: copiedBundleURL.appendingPathComponent("chunks/chunk_0.fastq").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: copiedBundleURL.appendingPathComponent("chunks/chunk_1.fastq").path
        ))

        let resolvedURLs = try XCTUnwrap(FASTQBundle.resolveAllFASTQURLs(for: copiedBundleURL))
        XCTAssertEqual(resolvedURLs.map(\.lastPathComponent).sorted(), ["chunk_0.fastq", "chunk_1.fastq"])

        let envelope = try readEnvelope(copiedBundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(envelope.workflowName, "lungfish fastq import-ont")
        XCTAssertEqual(envelope.toolName, "lungfish fastq import-ont")
        XCTAssertEqual(envelope.exitStatus, 0)
        XCTAssertEqual(envelope.options.resolvedDefaults["sourceKind"], .string("existing-fastq-bundle"))
        XCTAssertTrue(envelope.argv.contains(sourceBundleURL.path))
        XCTAssertTrue(envelope.argv.contains(outputURL.path))

        let outputPaths = Set(envelope.outputs.map(\.path))
        XCTAssertTrue(outputPaths.contains(canonicalPath(copiedBundleURL.appendingPathComponent("chunks/chunk_0.fastq"))))
        XCTAssertTrue(outputPaths.contains(canonicalPath(copiedBundleURL.appendingPathComponent("chunks/chunk_1.fastq"))))
        XCTAssertTrue(outputPaths.contains(canonicalPath(copiedBundleURL.appendingPathComponent("preview.fastq"))))
        XCTAssertFalse(
            outputPaths.contains {
                $0.hasSuffix("barcode08.lungfishfastq.lungfishfastq/preview.fastq")
            },
            "Existing FASTQ bundles must be copied atomically, not re-imported from preview.fastq"
        )
    }

    func testCLIImportONTOptimizeStorageRequiresFlattenedStorage() async throws {
        let command = try FastqImportONTSubcommand.parse([
            "/tmp/missing-fastq-pass",
            "--output", tempDir.appendingPathComponent("project").path,
            "--optimize-storage",
        ])

        do {
            try await command.run()
            XCTFail("Expected validation error")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("--storage-mode flattened"))
        }
    }

    /// Lane F-TGCLUMP. `--clumping-tool` names the storage tool, as `import fastq --clumping-tool` does, and a tool
    /// that reorders reads needs flattened storage as `--optimize-storage` does.
    func testCLIImportONTClumpingToolParsesAndRequiresFlattenedStorage() async throws {
        let command = try FastqImportONTSubcommand.parse([
            "/tmp/missing-fastq-pass",
            "--output", tempDir.appendingPathComponent("project").path,
            "--clumping-tool", "trim-galore",
        ])
        XCTAssertEqual(command.clumpingTool, .trimGalore)

        do {
            try await command.run()
            XCTFail("Expected validation error")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("--clumping-tool trim-galore"), error.message)
            XCTAssertTrue(error.message.contains("--storage-mode flattened"), error.message)
        }
    }

    /// `--optimize-storage` asks for reordering, so it cannot name `none` as its tool.
    func testCLIImportONTRefusesOptimizeStorageWithClumpingToolNone() async throws {
        let command = try FastqImportONTSubcommand.parse([
            "/tmp/missing-fastq-pass",
            "--output", tempDir.appendingPathComponent("project").path,
            "--storage-mode", "flattened", "--optimize-storage", "--clumping-tool", "none",
        ])

        do {
            try await command.run()
            XCTFail("Expected validation error")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("--clumping-tool none"), error.message)
        }
    }

    /// Fix round 1 (Codex S2). An existing bundle is copied as it is, so a request to reorder its reads is refused in
    /// plain words before anything is copied. At the base the copy ran and the record kept the tool only in its argv.
    func testCLIImportONTRefusesAStorageToolForAnExistingBundle() async throws {
        let sourceBundleURL = try makeExistingChunkedFASTQBundle()
        let outputURL = tempDir.appendingPathComponent("bundle-tool-project", isDirectory: true)
        let command = try FastqImportONTSubcommand.parse([
            sourceBundleURL.path, "--output", outputURL.path,
            "--storage-mode", "flattened", "--clumping-tool", "trim-galore",
        ])

        do {
            try await command.run()
            XCTFail("an existing bundle cannot be stored with Trim Galore")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("existing FASTQ bundle"), error.message)
            XCTAssertTrue(error.message.contains("--clumping-tool"), error.message)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outputURL.appendingPathComponent(sourceBundleURL.lastPathComponent).path
        ))
    }

    /// Fix round 2 (Codex recheck S2). A command saved before lane F-TGCLUMP that copies an existing bundle with
    /// `--optimize-storage` still copies it as it is, as it did when it was saved, and the record says the request
    /// was not applied. Only an explicit `--clumping-tool bbtools` or `trim-galore` is refused. The saved argv below is
    /// the one 07fd279677 recorded for such a copy. At e67de2f41 its replay is refused with "existing FASTQ bundle".
    func testASavedBundleCopyCommandWithOptimizeStorageStillCopies() async throws {
        let sourceBundleURL = try makeExistingChunkedFASTQBundle()
        let outputURL = tempDir.appendingPathComponent("saved-copy-project", isDirectory: true)
        let saved = [
            "lungfish-cli", "fastq", "import-ont", sourceBundleURL.path, "--output", outputURL.path,
            "--storage-mode", "flattened", "--optimize-storage", "--quality-binning", "fiveStep",
        ]

        try await FastqImportONTSubcommand.parse(Array(saved.dropFirst(3))).run()

        let copied = outputURL.appendingPathComponent(sourceBundleURL.lastPathComponent, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.appendingPathComponent("chunks/chunk_1.fastq").path))
        let envelope = try readEnvelope(copied.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(envelope.options.explicit["optimizeStorage"], .boolean(true), "the request as given")
        XCTAssertEqual(envelope.options.resolvedDefaults["optimizeStorage"], .boolean(false), "no read was reordered")
        XCTAssertNotNil(envelope.options.resolvedDefaults["storageOptimizationNotApplied"])
        let replay = try XCTUnwrap(envelope.durableReplayArgv)
        XCTAssertFalse(replay.contains("--clumping-tool"), "the replay names no tool the copy did not run: \(replay)")

        let again = tempDir.appendingPathComponent("saved-copy-again", isDirectory: true)
        var arguments = Array(replay.drop { $0 != "import-ont" }.dropFirst())
        let outputIndex = try XCTUnwrap(arguments.firstIndex(of: "--output"))
        arguments[outputIndex + 1] = again.path
        try await FastqImportONTSubcommand.parse(arguments).run()
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.appendingPathComponent(sourceBundleURL.lastPathComponent).path))

        for tool in ["bbtools", "trim-galore"] {
            let refused = tempDir.appendingPathComponent("refused-\(tool)", isDirectory: true)
            do {
                try await FastqImportONTSubcommand.parse([
                    sourceBundleURL.path, "--output", refused.path, "--storage-mode", "flattened", "--clumping-tool", tool,
                ]).run()
                XCTFail("an explicit \(tool) on an existing bundle is refused")
            } catch let error as ValidationError {
                XCTAssertTrue(error.message.contains("--clumping-tool"), error.message)
            }
        }
    }

    /// Fix round 3 (Codex RECHECK2 D). A chunked bundle copy given `--optimize-storage --clumping-tool auto` is accepted,
    /// since `auto` reorders no ONT reads and needs no flattened storage. Its replay once dropped `auto`, and the bare
    /// flag it kept means BBTools, which needs flattened storage, so the replay was refused. At d0ea3ae24 the replay
    /// fails with "--optimize-storage requires --storage-mode flattened".
    func testAChunkedBundleCopyWithAutoReplaysItsOwnCommand() async throws {
        let sourceBundleURL = try makeExistingChunkedFASTQBundle()
        let first = tempDir.appendingPathComponent("auto-copy", isDirectory: true)
        try await FastqImportONTSubcommand.parse([
            sourceBundleURL.path, "--output", first.path, "--optimize-storage", "--clumping-tool", "auto",
        ]).run()
        let envelope = try readEnvelope(
            first.appendingPathComponent(sourceBundleURL.lastPathComponent).appendingPathComponent(ProvenanceWriter.provenanceFilename)
        )
        let replay = try XCTUnwrap(envelope.durableReplayArgv)

        let again = tempDir.appendingPathComponent("auto-copy-again", isDirectory: true)
        var arguments = Array(replay.drop { $0 != "import-ont" }.dropFirst())
        let outputIndex = try XCTUnwrap(arguments.firstIndex(of: "--output"))
        arguments[outputIndex + 1] = again.path
        try await FastqImportONTSubcommand.parse(arguments).run()
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.appendingPathComponent(sourceBundleURL.lastPathComponent).path))
        XCTAssertTrue(replay.contains("auto"), "the replay keeps the accepted combination: \(replay)")
    }

    /// Fix round 3 (Codex RECHECK2 B). A cancelled import whose rollback left files says what it left, as a failed one
    /// does. At d0ea3ae24 a cancel said "Import cancelled" alone.
    func testACancelledImportThatLeftFilesSaysWhatIsLeft() {
        let left = "/tmp/Project.lungfish/Imports/run/barcode01.lungfishfastq"
        let error = ONTImportWorkflow.ImportError.rollbackIncomplete(original: "The import was cancelled.", paths: [left])
        let words = FastqImportONTSubcommand.failureWords(for: error, cancelled: true)
        XCTAssertTrue(words.hasPrefix(FastqImportONTSubcommand.cancelledMessage), words)
        XCTAssertTrue(words.contains(left), "the cancel names what the rollback left: \(words)")
        XCTAssertEqual(
            FastqImportONTSubcommand.failureWords(for: CancellationError(), cancelled: true),
            FastqImportONTSubcommand.cancelledMessage, "a cancel that left nothing says only that"
        )
    }

    /// Fix round 1 (Codex and SWIFT S3). The replay argv a run records parses back to the storage it ran, for the
    /// old flag alone, Trim Galore, `auto` and `none`. On ONT reads `auto` resolves to no tool, as `none` does, so
    /// neither needs flattened storage and neither replays a reorder.
    func testTheReplayArgvRoundTripsEachStorageChoice() throws {
        let input = URL(fileURLWithPath: "/tmp/run/fastq_pass", isDirectory: true)
        let output = URL(fileURLWithPath: "/tmp/Project.lungfish/Imports/run", isDirectory: true)
        let cases: [(flags: [String], optimize: Bool, tool: ClumpingTool)] = [
            (["--storage-mode", "flattened", "--optimize-storage"], true, .bbtools),
            (["--storage-mode", "flattened", "--clumping-tool", "trim-galore"], true, .trimGalore),
            (["--clumping-tool", "auto"], false, .none),
            (["--clumping-tool", "none"], false, .none),
        ]
        for (flags, optimize, tool) in cases {
            let command = try FastqImportONTSubcommand.parse([input.path, "--output", output.path] + flags)
            XCTAssertEqual(command.storageOptimization.optimizeStorage, optimize, "\(flags)")
            XCTAssertEqual(command.storageOptimization.clumpingTool, tool, "\(flags)")
            let replay = command.replayArguments(inputURL: input, outputURL: output)
            XCTAssertEqual(replay.first, "import-ont")
            let replayed = try FastqImportONTSubcommand.parse(Array(replay.dropFirst()))
            XCTAssertEqual(replayed.storageOptimization.optimizeStorage, optimize, "\(flags) replayed as \(replay)")
            XCTAssertEqual(replayed.storageOptimization.clumpingTool, tool, "\(flags) replayed as \(replay)")
            XCTAssertEqual(replayed.storageMode, command.storageMode, "\(flags)")
            XCTAssertEqual(replayed.qualityBinning, command.qualityBinning, "\(flags)")
        }
    }

    /// Fix round 1. A chunked `--clumping-tool auto` import runs as `none` does, and the record's durable replay argv,
    /// run again, records the same storage.
    func testAnAutoImportOfONTReadsReplaysFromItsRecord() async throws {
        let sourceURL = try makeONTSource()
        let firstOutput = tempDir.appendingPathComponent("auto-first", isDirectory: true)
        try await FastqImportONTSubcommand.parse([
            sourceURL.path, "--output", firstOutput.path, "--clumping-tool", "auto", "--quality-binning", "none",
        ]).run()
        let first = try readEnvelope(firstOutput.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(first.options.resolvedDefaults["resolvedClumpingTool"], .string("none"))
        XCTAssertEqual(first.options.resolvedDefaults["optimizeStorage"], .boolean(false))
        let replayArgv = try XCTUnwrap(first.durableReplayArgv)
        XCTAssertFalse(replayArgv.contains("--optimize-storage"), "\(replayArgv)")

        let secondOutput = tempDir.appendingPathComponent("auto-second", isDirectory: true)
        var arguments = Array(replayArgv.drop { $0 != "import-ont" }.dropFirst())
        let outputIndex = try XCTUnwrap(arguments.firstIndex(of: "--output"))
        arguments[outputIndex + 1] = secondOutput.path
        try await FastqImportONTSubcommand.parse(arguments).run()
        let second = try readEnvelope(secondOutput.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        for key in ["optimizeStorage", "resolvedClumpingTool", "qualityBinning", "qualityBinningApplied", "storageMode"] {
            XCTAssertEqual(second.options.resolvedDefaults[key], first.options.resolvedDefaults[key], key)
        }
    }

    private func makeONTSource() throws -> URL {
        let sourceURL = tempDir.appendingPathComponent("fastq_pass", isDirectory: true)
        let barcodeURL = sourceURL.appendingPathComponent("barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
        try """
        @read1 runid=test flow_cell_id=FLO-MIN sample_id=S1 barcode=barcode01 basecall_model_version_id=dorado-test
        ACGT
        +
        !!!!

        """.write(to: barcodeURL.appendingPathComponent("chunk_0.fastq"), atomically: true, encoding: .utf8)
        return sourceURL
    }

    private func makeExistingChunkedFASTQBundle() throws -> URL {
        let bundleURL = tempDir.appendingPathComponent("barcode08.lungfishfastq", isDirectory: true)
        let chunksURL = bundleURL.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunksURL, withIntermediateDirectories: true)

        let chunk0 = chunksURL.appendingPathComponent("chunk_0.fastq")
        let chunk1 = chunksURL.appendingPathComponent("chunk_1.fastq")
        try """
        @read1 barcode=barcode08
        ACGT
        +
        IIII

        """.write(to: chunk0, atomically: true, encoding: .utf8)
        try """
        @read2 barcode=barcode08
        TGCA
        +
        IIII

        """.write(to: chunk1, atomically: true, encoding: .utf8)
        try """
        @preview-read barcode=barcode08
        ACGT
        +
        IIII

        """.write(to: bundleURL.appendingPathComponent("preview.fastq"), atomically: true, encoding: .utf8)

        let manifest = FASTQSourceFileManifest(files: [
            .init(filename: "chunks/chunk_0.fastq", originalPath: chunk0.path, sizeBytes: fileSize(chunk0), isSymlink: false),
            .init(filename: "chunks/chunk_1.fastq", originalPath: chunk1.path, sizeBytes: fileSize(chunk1), isSymlink: false),
        ])
        try manifest.save(to: bundleURL)
        try writeSourceBundleProvenance(
            bundleURL: bundleURL,
            outputURLs: [
                chunk0,
                chunk1,
                bundleURL.appendingPathComponent("preview.fastq"),
                bundleURL.appendingPathComponent(FASTQSourceFileManifest.filename),
            ]
        )
        return bundleURL
    }

    private func writeSourceBundleProvenance(bundleURL: URL, outputURLs: [URL]) throws {
        let outputs = try outputURLs.map {
            try ProvenanceFileDescriptor.file(url: $0, format: provenanceFormat(for: $0), role: .output)
        }
        let step = ProvenanceStep(
            toolName: "source-fastq-import",
            toolVersion: "1.0",
            argv: ["source-fastq-import", bundleURL.path],
            outputs: outputs,
            exitStatus: 0,
            wallTimeSeconds: 0.1
        )
        let envelope = ProvenanceEnvelope(
            workflowName: "source FASTQ import",
            workflowVersion: "1.0",
            toolName: "source-fastq-import",
            toolVersion: "1.0",
            argv: ["source-fastq-import", bundleURL.path],
            files: outputs,
            output: ProvenanceFileDescriptor(path: bundleURL.path, format: .unknown, role: .output),
            outputs: outputs,
            steps: [step],
            wallTimeSeconds: 0.1,
            exitStatus: 0
        )
        try ProvenanceWriter(signingProvider: nil).write(envelope, to: bundleURL)
    }

    private func provenanceFormat(for url: URL) -> FileFormat {
        if FASTQBundle.isFASTQFileURL(url) {
            return .fastq
        }
        if url.pathExtension.lowercased() == "json" {
            return .json
        }
        return .unknown
    }

    /// Phase 2.10 lane A53 M3, ruling A53-M3 fix 4. The record names the release version, the one
    /// constant a bare lungfish-cli, the app and a test host all read the same. `WorkflowRun.currentAppVersion`
    /// reads the host's bundle, so the same run recorded another version on another route.
    func testTheRecordNamesTheReleaseVersionOnEveryVersionField() async throws {
        let sourceURL = try makeONTSource()
        let outputURL = tempDir.appendingPathComponent("version-project", isDirectory: true)

        try await FastqImportONTSubcommand.parse([sourceURL.path, "--output", outputURL.path, "--concurrency", "1"]).run()

        let envelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertEqual(envelope.workflowVersion, LungfishAppVersion.short)
        XCTAssertEqual(envelope.toolVersion, LungfishAppVersion.short)
        XCTAssertEqual(envelope.runtimeIdentity.appVersion, LungfishAppVersion.short)
        XCTAssertEqual(envelope.steps.map(\.toolVersion), [LungfishAppVersion.short])
    }

    /// Phase 2.10 lane A53 M3 (the L6 family's record names its row's command, BIO's ruling D8 on lane A46).
    /// The window launches the leaf with `--format json`, and the row records that argv. The record names the
    /// command the run was given, so a run with `--format json` records it, and a text run records none.
    func testARunWithJSONEventsRecordsTheFormatItWasGiven() async throws {
        let sourceURL = try makeONTSource()
        let outputURL = tempDir.appendingPathComponent("json-project", isDirectory: true)

        try await FastqImportONTSubcommand.parse([
            sourceURL.path, "--output", outputURL.path, "--concurrency", "1", "--format", "json",
        ]).run()

        let envelope = try readEnvelope(outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let expected = [
            CLICommandIdentity.executableName, "fastq", "import-ont",
            sourceURL.path, "--output", outputURL.path, "--concurrency", "1", "--quality-binning", "fiveStep", "--format", "json",
        ]
        XCTAssertEqual(envelope.argv, expected)
        XCTAssertEqual(envelope.reproducibleCommand, expected.map(shellEscape).joined(separator: " "))
        XCTAssertEqual(envelope.steps.map(\.argv), [expected])
    }

    private func readEnvelope(_ url: URL) throws -> ProvenanceEnvelope {
        let data = try Data(contentsOf: url)
        return try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: data)
    }

    private func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}
