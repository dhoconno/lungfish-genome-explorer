import XCTest
@testable import LungfishCLI
import LungfishWorkflow

/// BIO-PROBES 5b: `fastq genotype --mode ont-sample-bundles` and
/// `fastq genotype-cohort --mode ont-sample-bundles` (the command the app
/// records for prepared ONT sample bundles) count a genotype row as a call only
/// at 2 or more unique reads unless `--min-support` says otherwise. Every other
/// mode keeps 1.
final class ONTFluidigmGenotypeFloorCLITests: XCTestCase {
    private func arguments(mode: String, extra: [String] = []) -> [String] {
        [
            "/tmp/FLD0030.lungfishfastq", "/tmp/FLD0023.lungfishfastq",
            "--mode", mode,
            "--reference", "/tmp/ref-trim20.fasta",
            "--genotype-only",
            "--output-dir", "/tmp/geno",
        ] + extra
    }

    func testGenotypeOnSampleBundlesDefaultsToTwoReads() throws {
        let command = try FastqGenotypingSubcommand.parse(arguments(mode: "ont-sample-bundles"))
        XCTAssertEqual(command.minSupport, 2)
    }

    func testGenotypeCohortOnSampleBundlesDefaultsToTwoReads() throws {
        let command = try FastqGenotypingCohortSubcommand.parse(arguments(mode: "ont-sample-bundles"))
        XCTAssertEqual(command.minSupport, 2)
    }

    func testOtherModesKeepOneRead() throws {
        XCTAssertEqual(try FastqGenotypingSubcommand.parse(arguments(mode: "illumina-paired")).minSupport, 1)
        XCTAssertEqual(try FastqGenotypingSubcommand.parse(arguments(mode: "auto")).minSupport, 1)
        XCTAssertEqual(try FastqGenotypingCohortSubcommand.parse(arguments(mode: "illumina-paired")).minSupport, 1)
    }

    /// FLDFIX2 F3: `--mode auto` is resolved at run time. When it resolves to
    /// the sample-bundle route the run takes 2 reads, and the recorded
    /// command names `--min-support 2`. A given value is kept.
    func testAutoModeTakesTheFloorOfTheRouteItRuns() throws {
        let make = { (floor: Int) in
            ONTBarcodeDemuxGenotypingRunRequest(
                inputFASTQURLs: [URL(fileURLWithPath: "/tmp/FLD0030.lungfishfastq"), URL(fileURLWithPath: "/tmp/FLD0023.lungfishfastq")],
                referenceSourceURL: URL(fileURLWithPath: "/tmp/ref-trim20.fasta"),
                outputDirectory: URL(fileURLWithPath: "/tmp/geno", isDirectory: true),
                minSupport: floor,
                mode: .auto
            )
        }
        let sampleBundles = FastqGenotypingSubcommand.runRequest(
            given: nil, parsedFloor: 1, resolve: { _ in .ontSampleBundles }, make: make
        )
        XCTAssertEqual(sampleBundles.minSupport, 2)
        let argv = sampleBundles.argv
        let index = try XCTUnwrap(argv.firstIndex(of: "--min-support"))
        XCTAssertEqual(argv[index + 1], "2")
        XCTAssertEqual(
            FastqGenotypingSubcommand.runRequest(given: nil, parsedFloor: 1, resolve: { _ in .illuminaPaired }, make: make).minSupport,
            1
        )
        XCTAssertEqual(
            FastqGenotypingSubcommand.runRequest(given: 1, parsedFloor: 1, resolve: { _ in .ontSampleBundles }, make: make).minSupport,
            1
        )
    }

    /// FLDFIX review backlog 1: `fastq genotype` on two ONT sample bundles
    /// with `--mode auto --read-type auto` ran the Illumina paired route at
    /// 1 read. It now reads the bundles, runs the sample-bundle route and
    /// records `--min-support 2`. Two Illumina bundles keep 1.
    func testAutoModeOnTwoONTSampleBundlesRecordsTwoReads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fld-route-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ name: String, header: (Int) -> String) throws -> URL {
            let url = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let sequence = "ACGTTGCAAGCTTCGAGGATCCAGTCAGTA"
            let text = (1...2).map { "@\(header($0))\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n" }.joined()
            try text.write(to: url.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
            return url
        }
        let ont = { (read: Int) in
            "0b1f6a52-3c7d-4e2a-9f10-5d8e7c6b4a0\(read) runid=7f3e2d1c read=\(read) ch=10\(read) start_time=2026-12-01T10:00:0\(read)Z flow_cell_id=FAX00001"
        }
        let illumina = { (read: Int) in "M00123:45:000000000-ABCDE:1:1101:15589:1331 \(read):N:0:1" }
        func request(_ inputs: [URL]) -> ONTBarcodeDemuxGenotypingRunRequest {
            FastqGenotypingSubcommand.runRequest(given: nil, parsedFloor: 1, make: { floor in
                ONTBarcodeDemuxGenotypingRunRequest(
                    inputFASTQURLs: inputs,
                    referenceSourceURL: root.appendingPathComponent("ref-trim20.fasta"),
                    outputDirectory: root.appendingPathComponent("geno", isDirectory: true),
                    minSupport: floor,
                    mode: .auto,
                    readType: .auto
                )
            })
        }

        let sampleBundles = request([try bundle("FLD0030", header: ont), try bundle("FLD0023", header: ont)])
        XCTAssertEqual(sampleBundles.minSupport, 2)
        let argv = sampleBundles.argv
        let index = try XCTUnwrap(argv.firstIndex(of: "--min-support"))
        XCTAssertEqual(argv[index + 1], "2", "the recorded command names the floor the run used: \(argv)")
        XCTAssertEqual(request([try bundle("DW001", header: illumina), try bundle("DW002", header: illumina)]).minSupport, 1)
    }

    func testAnExplicitMinSupportWins() throws {
        let command = try FastqGenotypingSubcommand.parse(
            arguments(mode: "ont-sample-bundles", extra: ["--min-support", "1"])
        )
        XCTAssertEqual(command.minSupport, 1)
    }
}
