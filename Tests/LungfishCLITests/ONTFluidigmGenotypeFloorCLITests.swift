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

    func testAnExplicitMinSupportWins() throws {
        let command = try FastqGenotypingSubcommand.parse(
            arguments(mode: "ont-sample-bundles", extra: ["--min-support", "1"])
        )
        XCTAssertEqual(command.minSupport, 1)
    }
}
