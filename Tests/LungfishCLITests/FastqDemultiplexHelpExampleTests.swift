// FastqDemultiplexHelpExampleTests.swift - the Demultiplex help does not offer Exact Bare for the Fluidigm kit
//
// FLD-BIO SF2 (reviews/FLD-BIO.md). Exact Bare Barcode refuses reads that carry the Fluidigm CS1 or CS2 tags, so the
// example in the help must not show it as the Fluidigm kit's route.

import ArgumentParser
import XCTest
@testable import LungfishCLI

final class FastqDemultiplexHelpExampleTests: XCTestCase {
    func testTheExactBareExampleNamesACustomKitNotTheFluidigmKit() {
        let help = FastqDemultiplexSubcommand.helpMessage(columns: 1000)
        let examples = help.split(separator: "\n").filter {
            $0.contains("lungfish-cli fastq demultiplex") && $0.contains("--engine exact-bare")
        }
        XCTAssertEqual(examples.count, 1, "the help gives one Exact Bare example: \(help)")
        for example in examples {
            XCTAssertFalse(
                example.contains("fluidigm-access-array"),
                "Exact Bare refuses reads that carry the Fluidigm tags, so the example must not offer it for that kit: \(example)"
            )
            XCTAssertTrue(example.contains("--kit custom.csv"), "\(example)")
        }
    }
}
