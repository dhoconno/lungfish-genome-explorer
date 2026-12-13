import Foundation
import XCTest
@testable import LungfishApp

final class SRAArchiveSectionStateTests: XCTestCase {
    func testReadFailureNeverClaimsNoDesign() {
        let id = UUID()
        XCTAssertFalse(ArchiveSelectionState.loading.mayReportAbsence(for: id))
        XCTAssertFalse(ArchiveSelectionState.failed(id, "Damaged file").mayReportAbsence(for: id))
        XCTAssertFalse(ArchiveSelectionState.loaded(UUID()).mayReportAbsence(for: id))
        XCTAssertTrue(ArchiveSelectionState.loaded(id).mayReportAbsence(for: id))
    }

    func testOlderSnapshotCarriesHistoricalLine() {
        let latest = UUID()
        let old = UUID()
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertNil(ArchiveSelectionState.caption(selected: latest, latest: latest, retrieved: date))
        XCTAssertEqual(ArchiveSelectionState.caption(selected: old, latest: latest, retrieved: date),
                       "Earlier lookup from \(date.formatted())")
    }
}
