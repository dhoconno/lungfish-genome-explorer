import XCTest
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

    func testTheRecordOfACallThatIsNotIvarDropsTheIvarOptionsTheUserTyped() async throws {
        let record = try await recordOfCall(
            caller: "lofreq",
            extra: [
                "--ivar-consensus-af", "0.9",
                "--ivar-merge-af-threshold", "0.1",
                "--ivar-bad-quality-threshold", "30",
                "--ivar-no-ignore-strand-bias",
            ]
        )

        for option in Self.ivarOptions {
            XCTAssertFalse(record.command.contains(option), "LoFreq ignored \(option). \(record.command)")
        }
        for key in Self.ivarParameters {
            XCTAssertEqual(record.parameters[key], "not-applicable", "LoFreq has no \(key)")
        }
    }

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

    // MARK: - Helpers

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
