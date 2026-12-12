import XCTest
@testable import LungfishApp
@testable import LungfishWorkflow

/// BIO-PROBES 5b and BIO 3: the FASTQ Operations dialog records
/// `--min-support` from its field, so on the ONT Fluidigm sample-bundle route
/// the field must start at the route's floor of 2 unique reads. The value shown
/// is the value the run records.
@MainActor
final class ONTFluidigmGenotypeFloorDialogTests: XCTestCase {
    private func state(inputs: [URL]) -> FASTQOperationDialogState {
        FASTQOperationDialogState(
            initialCategory: FASTQOperationToolID.ontGenotyping.categoryID,
            selectedInputURLs: inputs,
            availableToolIDs: [.ontGenotyping]
        )
    }

    func testTwoPreparedSampleBundlesStartAtTwoReads() {
        let state = state(inputs: [
            URL(fileURLWithPath: "/tmp/fld-floor/FLD0030.lungfishfastq"),
            URL(fileURLWithPath: "/tmp/fld-floor/FLD0023.lungfishfastq"),
        ])
        XCTAssertEqual(state.ontGenotypingMinSupport, 2)
    }

    func testOneBarcodedRunKeepsOneRead() {
        let state = state(inputs: [URL(fileURLWithPath: "/tmp/fld-floor/run.lungfishfastq")])
        XCTAssertEqual(state.ontGenotypingMinSupport, 1)
    }
}
