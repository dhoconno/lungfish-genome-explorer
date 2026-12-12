import XCTest
@testable import LungfishCLI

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

    func testAnExplicitMinSupportWins() throws {
        let command = try FastqGenotypingSubcommand.parse(
            arguments(mode: "ont-sample-bundles", extra: ["--min-support", "1"])
        )
        XCTAssertEqual(command.minSupport, 1)
    }
}
