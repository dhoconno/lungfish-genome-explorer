import XCTest
@testable import LungfishApp

@MainActor
final class CoverageMappingLabelTests: XCTestCase {
    func testRepeatedFilenamesHaveDistinctPickerLabelsAndKeepTheirTrackIDs() {
        let options = [
            AlignmentFilterTrackOption(id: "a", name: "reads.bam"),
            AlignmentFilterTrackOption(id: "b", name: "other.bam"),
            AlignmentFilterTrackOption(id: "c", name: "reads.bam")
        ]
        let choices = CoverageRegionControls.mappingOptions(options)
        XCTAssertEqual(choices.map(\.id), options.map(\.id))
        XCTAssertEqual(choices.map(\.name), ["reads.bam (a)", "other.bam", "reads.bam (c)"])
    }
}
