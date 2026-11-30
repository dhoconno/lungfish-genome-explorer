import Foundation
import XCTest
@testable import LungfishWorkflow

/// GENEIOUS-REPEAT-NUMBERING-QUADRATIC. A repeat of a sequence name takes `_2`, `_3` and so on. The number restarted at
/// 2 for each repeat, so n sequences of one name made about n squared over two probes and a large export took minutes.
/// The numbering now goes on from the last number a name was given.
final class GeneiousSequenceNumberingTests: XCTestCase {
    private func records(_ names: [String]) -> [GeneiousDecodedSequenceRecord] {
        names.map {
            GeneiousDecodedSequenceRecord(name: $0, sequence: "ACGT", sidecarRelativePath: "fileData.0", annotations: [])
        }
    }

    /// The numbers did not change. A repeat goes on from the last number its name was given, and it never takes a name
    /// another sequence has, whether that sequence comes before it or after it.
    func testRepeatsAreNumberedInOrderAndSkipANameAnotherSequenceHas() {
        let names = GeneiousImportCollectionService.uniqueSequenceNames(records(["A", "A", "A_3", "A", "B", "A_5", "A", "A"]))

        XCTAssertEqual(names, ["A", "A_2", "A_3", "A_4", "B", "A_5", "A_6", "A_7"])
    }

    /// n sequences of one name must cost about what n distinct names cost. The old numbering cost n squared over two
    /// probes, which is hundreds of times the distinct case at this size, and the new one costs about the same.
    func testNumberingManySequencesOfOneNameCostsAboutWhatDistinctNamesCost() {
        let count = 6_000
        let same = records(Array(repeating: "Same", count: count))
        let distinct = records((0..<count).map { "Name\($0)" })

        let sameNames = GeneiousImportCollectionService.uniqueSequenceNames(same)
        XCTAssertEqual(sameNames.count, count)
        XCTAssertEqual(Set(sameNames).count, count, "Every sequence must keep its own name.")
        XCTAssertEqual(sameNames.first, "Same")
        XCTAssertEqual(sameNames.last, "Same_\(count)")

        let sameSeconds = bestSeconds(runs: 2) { _ = GeneiousImportCollectionService.uniqueSequenceNames(same) }
        let distinctSeconds = bestSeconds(runs: 3) { _ = GeneiousImportCollectionService.uniqueSequenceNames(distinct) }
        XCTAssertLessThan(
            sameSeconds,
            20 * max(distinctSeconds, 0.005),
            "\(count) sequences of one name took \(sameSeconds) s, and \(count) distinct names took \(distinctSeconds) s."
        )
    }

    private func bestSeconds(runs: Int, _ work: () -> Void) -> Double {
        (0..<runs).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            work()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
        }.min() ?? 0
    }
}
