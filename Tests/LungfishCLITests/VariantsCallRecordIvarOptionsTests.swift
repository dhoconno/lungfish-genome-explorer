import XCTest
import ArgumentParser
@testable import LungfishCLI
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

/// VARIANT-RECORD-IVAR-OPTIONS. The record of a `variants call` run names the iVar options only
/// when the run was an iVar run. LoFreq, bcftools, Medaka and Clair3 never read them, so a record
/// that lists an allele frequency threshold for one of them states a setting that run never had.
/// The record is the command line and the parameter map that the run hands to its attachment.
final class VariantsCallRecordIvarOptionsTests: XCTestCase {
    private static let ivarOptions = [
        "--ivar-consensus-af",
        "--ivar-merge-af-threshold",
        "--ivar-bad-quality-threshold",
        "--ivar-no-ignore-strand-bias",
    ]
    private static let ivarParameters = [
        "ivarConsensusAF",
        "ivarMergeAFThreshold",
        "ivarBadQualityThreshold",
        "ivarIgnoreStrandBias",
    ]
    private static let notIvar = ["lofreq", "bcftools", "medaka", "clair3"]

    private var tempDir: URL!
    private var bundleURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VariantsCallRecordIvarOptionsTests-\(UUID().uuidString)", isDirectory: true)
        bundleURL = tempDir.appendingPathComponent("Call.lungfishref", isDirectory: true)
        let bamURL = bundleURL.appendingPathComponent("alignments/sample.sorted.bam")
        try FileManager.default.createDirectory(at: bamURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("bam".utf8).write(to: bamURL)
        try Self.manifest(withGenome: false).save(to: bundleURL)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testTheRecordOfACallThatIsNotIvarNamesNoIvarOption() async throws {
        for caller in Self.notIvar {
            let record = try await recordOfCall(caller: caller)
            for option in Self.ivarOptions {
                XCTAssertFalse(record.command.contains(option), "\(caller) never reads \(option). \(record.command)")
            }
            for key in Self.ivarParameters {
                XCTAssertEqual(record.parameters[key], "not-applicable", "\(caller) has no \(key)")
            }
        }
    }

    // A call that is not iVar no longer takes an iVar option the user typed, so its record never holds one. The refusal tests
    // below hold that (VARIANTS-IVAR-OPTIONS-ACCEPTED-SILENTLY), in place of the test that checked the typed options were dropped.

    func testTheRecordOfAnIvarCallKeepsItsDefaultIvarOptions() async throws {
        let record = try await recordOfCall(caller: "ivar")

        XCTAssertEqual(value(after: "--ivar-consensus-af", in: record.command), "0.75")
        XCTAssertEqual(value(after: "--ivar-merge-af-threshold", in: record.command), "0.25")
        XCTAssertEqual(value(after: "--ivar-bad-quality-threshold", in: record.command), "20")
        XCTAssertFalse(record.command.contains("--ivar-no-ignore-strand-bias"), "Strand bias is ignored unless asked for")
        XCTAssertEqual(record.parameters["ivarConsensusAF"], "0.75")
        XCTAssertEqual(record.parameters["ivarMergeAFThreshold"], "0.25")
        XCTAssertEqual(record.parameters["ivarBadQualityThreshold"], "20")
        XCTAssertEqual(record.parameters["ivarIgnoreStrandBias"], "true")
    }

    func testTheRecordOfAnIvarCallKeepsTheIvarOptionsTheUserTyped() async throws {
        let record = try await recordOfCall(
            caller: "ivar",
            extra: [
                "--ivar-consensus-af", "0.8",
                "--ivar-merge-af-threshold", "0.2",
                "--ivar-bad-quality-threshold", "25",
                "--ivar-no-ignore-strand-bias",
            ]
        )

        XCTAssertEqual(value(after: "--ivar-consensus-af", in: record.command), "0.8")
        XCTAssertEqual(value(after: "--ivar-merge-af-threshold", in: record.command), "0.2")
        XCTAssertEqual(value(after: "--ivar-bad-quality-threshold", in: record.command), "25")
        XCTAssertTrue(record.command.contains("--ivar-no-ignore-strand-bias"))
        XCTAssertEqual(record.parameters["ivarConsensusAF"], "0.8")
        XCTAssertEqual(record.parameters["ivarMergeAFThreshold"], "0.2")
        XCTAssertEqual(record.parameters["ivarBadQualityThreshold"], "25")
        XCTAssertEqual(record.parameters["ivarIgnoreStrandBias"], "false")
    }

    // MARK: - An iVar option with a caller that never reads it is refused

    /// VARIANTS-IVAR-OPTIONS-ACCEPTED-SILENTLY (lane X4-7). `--ploidy` and `--platform` are refused for a caller that does not
    /// read them. The four iVar options were not, so a script that set one for LoFreq, bcftools, Medaka or Clair3 got no sign
    /// that the value did nothing. Each is now refused, in words that name the option and the caller, with the usage exit.
    private static let ivarOptionCases: [(option: String, arguments: [String])] = [
        ("--ivar-consensus-af", ["--ivar-consensus-af", "0.9"]),
        ("--ivar-merge-af-threshold", ["--ivar-merge-af-threshold", "0.1"]),
        ("--ivar-bad-quality-threshold", ["--ivar-bad-quality-threshold", "30"]),
        ("--ivar-no-ignore-strand-bias", ["--ivar-no-ignore-strand-bias"]),
    ]

    func testEachIvarOptionIsRefusedForEachCallerThatNeverReadsIt() async throws {
        for caller in Self.notIvar {
            for entry in Self.ivarOptionCases {
                await assertRefused(caller: caller, options: [entry.option], arguments: entry.arguments)
            }
        }
    }

    /// The value need not differ from the default. A script that sets `--ivar-consensus-af 0.75` for LoFreq is told too.
    func testAnIvarOptionTypedAtItsDefaultIsRefusedForACallerThatNeverReadsIt() async throws {
        await assertRefused(caller: "lofreq", options: ["--ivar-consensus-af"], arguments: ["--ivar-consensus-af", "0.75"])
        await assertRefused(caller: "bcftools", options: ["--ivar-merge-af-threshold"], arguments: ["--ivar-merge-af-threshold", "0.25"])
        await assertRefused(caller: "medaka", options: ["--ivar-bad-quality-threshold"], arguments: ["--ivar-bad-quality-threshold", "20"])
    }

    /// One refusal names every option typed, so a script is fixed in one run.
    func testTheRefusalNamesEveryIvarOptionTyped() async throws {
        await assertRefused(
            caller: "lofreq",
            options: ["--ivar-consensus-af", "--ivar-bad-quality-threshold", "--ivar-no-ignore-strand-bias"],
            arguments: ["--ivar-consensus-af", "0.9", "--ivar-bad-quality-threshold", "30", "--ivar-no-ignore-strand-bias"]
        )
    }

    /// The words of the refusal, quoted.
    func testTheRefusalSaysWhichCallerReadsTheOptionAndWhatToDo() async throws {
        do {
            _ = try await recordOfCall(caller: "lofreq", extra: ["--ivar-consensus-af", "0.9"])
            XCTFail("lofreq never takes --ivar-consensus-af, so it must be refused")
        } catch let error as ValidationError {
            XCTAssertEqual(
                error.message,
                "Only --caller ivar takes --ivar-consensus-af. LoFreq does not, so remove it or choose --caller ivar.")
        }
        // X4-7 review SF1. Nothing reads --ivar-merge-af-threshold (its help says so), and "reads" would disagree with
        // that help. "takes" is true for all four options: iVar accepts and records each of them.
        do {
            _ = try await recordOfCall(caller: "lofreq", extra: ["--ivar-merge-af-threshold", "0.1"])
            XCTFail("lofreq never takes --ivar-merge-af-threshold, so it must be refused")
        } catch let error as ValidationError {
            XCTAssertEqual(
                error.message,
                "Only --caller ivar takes --ivar-merge-af-threshold. LoFreq does not, so remove it or choose --caller ivar.")
        }
    }

    /// Guard. An iVar call still takes every one of its options, and a call that is not iVar still runs with none.
    func testAnIvarCallTakesTheIvarOptionsAndOtherCallersRunWithNone() async throws {
        for entry in Self.ivarOptionCases {
            _ = try await recordOfCall(caller: "ivar", extra: entry.arguments)
        }
        for caller in Self.notIvar {
            _ = try await recordOfCall(caller: caller)
        }
    }

    /// Checks that `variants call` with `--caller <caller>` and `arguments` is refused with the usage exit, and that the words
    /// name each of `options` and the caller.
    private func assertRefused(caller: String, options: [String], arguments: [String], line: UInt = #line) async {
        do {
            _ = try await recordOfCall(caller: caller, extra: arguments)
            XCTFail("\(caller) never reads \(options.joined(separator: ", ")), so it must be refused", line: line)
        } catch let error as ValidationError {
            XCTAssertEqual(VariantsCommand.CallSubcommand.exitCode(for: error), .validationFailure, "exit 64", line: line)
            for option in options {
                XCTAssertTrue(error.message.contains(option), "the words name \(option): \(error.message)", line: line)
            }
            let name = ViralVariantCaller(rawValue: caller)?.displayName ?? caller
            XCTAssertTrue(error.message.contains(name), "the words name \(name): \(error.message)", line: line)
        } catch {
            XCTFail("\(caller) with \(arguments): \(error)", line: line)
        }
    }

    // MARK: - LOFREQ-SINGLE-THREAD (X5-4 row 5)

    // `lofreq call` has no thread option, so a LoFreq call runs on one core whatever `--threads` says. The record names
    // the one thread that ran and not the thread count the person typed, which stays in the command line, and standard
    // error says so once. The calls do not change.

    func testTheRecordOfALoFreqCallNamesTheOneThreadItRanOn() async throws {
        let record = try await recordOfCall(caller: "lofreq", extra: ["--threads", "8"])

        XCTAssertEqual(record.parameters["threads"], "1", "lofreq call has no thread option")
        XCTAssertEqual(value(after: "--threads", in: record.command), "8", "the command line stays as the person typed it")
    }

    func testTheRecordOfABcftoolsCallNamesTheThreadsItWasGiven() async throws {
        let record = try await recordOfCall(caller: "bcftools", extra: ["--threads", "8"])

        XCTAssertEqual(record.parameters["threads"], "8")
    }

    func testALoFreqCallSaysOnStandardErrorThatItRunsOnOneThread() async throws {
        let stderr = try await captureStandardError {
            _ = try await self.recordOfCall(caller: "lofreq", extra: ["--threads", "8"])
        }

        XCTAssertTrue(
            stderr.contains(
                "Note: LoFreq calls variants on one thread, whatever --threads says, because lofreq call has no thread "
                    + "option. The record names one thread.\n"
            ),
            stderr
        )
    }

    func testALoFreqCallThatAskedForOneThreadSaysNothingOfThreads() async throws {
        let stderr = try await captureStandardError {
            _ = try await self.recordOfCall(caller: "lofreq", extra: ["--threads", "1"])
        }

        XCTAssertFalse(stderr.contains("thread"), stderr)
    }

    func testACallThatIsNotLoFreqSaysNothingOfOneThread() async throws {
        let stderr = try await captureStandardError {
            _ = try await self.recordOfCall(caller: "bcftools", extra: ["--threads", "8"])
        }

        XCTAssertFalse(stderr.contains("one thread"), stderr)
    }

    // MARK: - Helpers

    /// Runs `operation` and returns what it wrote to standard error.
    private func captureStandardError(_ operation: () async throws -> Void) async throws -> String {
        let file = tempDir.appendingPathComponent("stderr-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        let saved = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        var failure: Error?
        do { try await operation() } catch { failure = error }
        dup2(saved, STDERR_FILENO)
        close(saved)
        try handle.close()
        if let failure { throw failure }
        return try String(contentsOf: file, encoding: .utf8)
    }

    /// Runs `variants call` against stand-in steps and returns the record the run hands to its attachment.
    private func recordOfCall(caller: String, extra: [String] = []) async throws -> VariantCallingWorkflowProvenance {
        let command = try VariantsCommand.CallSubcommand.parse(
            ["call", "--bundle", bundleURL.path, "--alignment-track", "aln-1", "--caller", caller, "--format", "json"] + extra
        )
        let capture = CapturedAttachmentRequest()

        _ = try await command.executeForTesting(runtime: try makeRuntime(capture: capture)) { _ in }

        let request = try XCTUnwrap(capture.request, "\(caller) reaches its attachment")
        return try XCTUnwrap(request.workflowProvenance, "\(caller) hands its record to the attachment")
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static func manifest(withGenome: Bool) -> BundleManifest {
        BundleManifest(
            formatVersion: "1.0",
            name: "Call",
            identifier: "bundle.call",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            genome: withGenome
                ? GenomeInfo(
                    path: "genome/sequence.fa.gz",
                    indexPath: "genome/sequence.fa.gz.fai",
                    totalLength: 20,
                    chromosomes: [
                        ChromosomeInfo(name: "chr1", length: 20, offset: 6, lineBases: 20, lineWidth: 21, aliases: [])
                    ],
                    md5Checksum: nil
                )
                : nil,
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1",
                    name: "Sample BAM",
                    format: .bam,
                    sourcePath: "alignments/sample.sorted.bam",
                    indexPath: "alignments/sample.sorted.bam.bai"
                )
            ]
        )
    }

    private func makeRuntime(capture: CapturedAttachmentRequest) throws -> VariantsCommand.Runtime {
        let finalVCFURL = tempDir.appendingPathComponent("variants.vcf.gz")
        let finalTBIURL = tempDir.appendingPathComponent("variants.vcf.gz.tbi")
        let finalDBURL = tempDir.appendingPathComponent("variants.db")
        try Data("vcf".utf8).write(to: finalVCFURL)
        try Data("tbi".utf8).write(to: finalTBIURL)
        try Data("db".utf8).write(to: finalDBURL)

        let manifest = Self.manifest(withGenome: true)
        let preflight = BAMVariantCallingPreflightResult(
            manifest: manifest,
            alignmentTrack: manifest.alignments[0],
            genome: try XCTUnwrap(manifest.genome),
            alignmentURL: tempDir.appendingPathComponent("sample.sorted.bam"),
            alignmentIndexURL: tempDir.appendingPathComponent("sample.sorted.bam.bai"),
            referenceFASTAURL: tempDir.appendingPathComponent("reference.fa"),
            referenceFAIURL: tempDir.appendingPathComponent("reference.fa.fai"),
            bamReferenceSequences: [
                SAMParser.ReferenceSequence(name: "chr1", length: 20, md5: nil, assembly: nil, uri: nil, species: nil)
            ],
            referenceNameMap: ["chr1": "chr1"],
            contigValidation: .exactMatch
        )
        let pipelineResult = ViralVariantCallingPipelineResult(
            normalizedVCFURL: tempDir.appendingPathComponent("normalized.vcf"),
            stagedVCFGZURL: finalVCFURL,
            stagedTabixURL: finalTBIURL,
            referenceFASTAURL: tempDir.appendingPathComponent("reference.fa"),
            referenceFASTASHA256: "reference-sha",
            callerVersion: "1.0.0",
            callerParametersJSON: "{}"
        )
        let trackInfo = VariantTrackInfo(
            id: "vc-1",
            name: "Sample BAM",
            description: "Variants from Sample BAM",
            path: "variants/vc-1.vcf.gz",
            indexPath: "variants/vc-1.vcf.gz.tbi",
            databasePath: "variants/vc-1.db",
            variantType: .mixed,
            variantCount: 2,
            source: "Test",
            version: "1.0.0"
        )

        return VariantsCommand.Runtime(
            preflight: { _ in preflight },
            runPipeline: { _, _, _ in pipelineResult },
            importSQLite: { _, _ in
                VariantSQLiteImportResult(
                    databaseURL: finalDBURL,
                    variantCount: 2,
                    didResumeIndexBuild: false,
                    didResumeMaterialization: false
                )
            },
            attachTrack: { request in
                capture.request = request
                return BundleVariantTrackAttachmentResult(
                    trackInfo: trackInfo,
                    finalVCFGZURL: finalVCFURL,
                    finalTabixURL: finalTBIURL,
                    finalDatabaseURL: finalDBURL
                )
            }
        )
    }
}

private final class CapturedAttachmentRequest: @unchecked Sendable {
    var request: BundleVariantTrackAttachmentRequest?
}
