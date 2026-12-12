import XCTest
@testable import LungfishApp
import LungfishTestSupport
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

    // MARK: Workflow Operations dialog

    /// The Workflow Operations dialog runs ONT reads, and reads it cannot tell
    /// apart, on the sample-bundle route (`effectiveGenotypingMode`), so its
    /// "Minimum supporting reads" field starts at that route's floor of 2.
    private func workflowState(prefix: String) -> WorkflowOperationDialogState {
        let defaults = makeTestDefaultsSuite(prefix: prefix).defaults
        return WorkflowOperationDialogState(
            projectURL: nil,
            enablementStore: WorkflowLibraryEnablementStore(userDefaults: defaults),
            packageStore: WorkflowLibraryImportedPackageStore(userDefaults: defaults)
        )
    }

    func testTheWorkflowDialogStartsONTReadsAtTwoReads() {
        let state = workflowState(prefix: "ONTFluidigmFloorWorkflowStart")
        XCTAssertEqual(state.effectiveGenotypingMode, .ontSampleBundles)
        XCTAssertEqual(state.minSupport, 2)
    }

    /// Illumina runs keep the floor of 1 read, and the field follows the route
    /// while it still shows the last default.
    func testTheWorkflowDialogMovesToOneReadForIlluminaRuns() {
        let state = workflowState(prefix: "ONTFluidigmFloorWorkflowIllumina")
        state.selectedGenotypingReadType = .illumina
        state.setReads([])
        XCTAssertEqual(state.effectiveGenotypingMode, .illuminaPaired)
        XCTAssertEqual(state.minSupport, 1)
        state.selectedGenotypingReadType = .ont
        state.setReads([])
        XCTAssertEqual(state.minSupport, 2)
    }

    /// A value the person typed is theirs: a route change leaves it alone.
    func testTheWorkflowDialogKeepsATypedValue() {
        let state = workflowState(prefix: "ONTFluidigmFloorWorkflowTyped")
        state.minSupport = 5
        state.selectedGenotypingReadType = .illumina
        state.setReads([])
        XCTAssertEqual(state.minSupport, 5)
    }
}
