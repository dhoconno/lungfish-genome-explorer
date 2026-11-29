// DemultiplexScoutOutsideProjectTests.swift - Detect on a FASTQ file outside a project stops with ProjectTempError
//
// W2-8-UX SF2. The Detect alert has an arm for ProjectTempError (ViewerFailureReports+Drawers.swift). The arm fixes the
// wrong advice only if the scout itself throws that error and nothing wraps it. This pins the premise of the arm, so it
// is green at the base: a pin, not a red test.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Detect on a FASTQ file outside a project stops with ProjectTempError, the error the Detect alert words.
final class DemultiplexScoutOutsideProjectTests: XCTestCase {
    func testScoutOnAFastqFileOutsideAProjectThrowsProjectTempError() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("scout-outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fastq = folder.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIII\n".write(to: fastq, atomically: true, encoding: .utf8)
        // A kit the scout does not count from read names (not Illumina, not Element), so the work folder is made.
        let kit = BarcodeKitRegistry.ontNativeBarcoding24
        XCTAssertEqual(kit.platform, .oxfordNanopore)
        do {
            _ = try await DemultiplexingPipeline().scout(inputURL: fastq, kit: kit, progress: { _, _ in })
            XCTFail("a FASTQ file outside a project must stop the scout")
        } catch {
            XCTAssertTrue(error is ProjectTempError, "the Detect alert catches ProjectTempError, got \(error)")
        }
    }
}
