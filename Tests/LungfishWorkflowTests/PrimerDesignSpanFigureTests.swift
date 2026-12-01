import Foundation
import XCTest
@testable import LungfishWorkflow

/// PRIMALSCHEME3-SPAN-FIGURE. The card headlined the span of whole amplicons with primers included, while the tool's
/// qc.json coverage is primer-trimmed, and the shared-pool warning read the higher figure.
final class PrimerDesignSpanFigureTests: XCTestCase {
  private func display(_ id: Int, _ reference: String, _ start: Int, _ end: Int, _ name: String, pool: Int,
                       strand: String, length: Int) -> PrimalSchemeDisplayPrimer {
    .init(id: id, reference: reference, referenceLabel: reference, start: start, end: end, name: name, pool: pool,
          strand: strand, sequence: "ACGT", referenceLength: length)
  }

  /// NC_002020.1 of the 8-segment PR8 panel, 890 bp. Two amplicons span 0 to 834 with their primers, which is 834 bp
  /// (93.7%). Between the primers they cover 21 to 813, which is 792 bp (88.99%), the figure qc.json holds.
  /// A second, well covered reference makes the pair a combined panel.
  private func panel() throws -> [PrimerTargetDesignReview] {
    let a = "NC_002020.1", b = "NC_002016.1"
    let reference = ">\(a)\n\(String(repeating: "A", count: 890))\n>\(b)\n\(String(repeating: "A", count: 100))\n"
    let bed = "\(a)\t0\t440\tscheme_1\t1\n\(a)\t390\t834\tscheme_2\t2\n\(b)\t0\t100\tother_1\t1\n"
    let primers = [
      display(0, a, 0, 21, "scheme_1_LEFT_1", pool: 1, strand: "+", length: 890),
      display(1, a, 418, 440, "scheme_1_RIGHT_1", pool: 1, strand: "-", length: 890),
      display(2, a, 390, 412, "scheme_2_LEFT_1", pool: 2, strand: "+", length: 890),
      display(3, a, 813, 834, "scheme_2_RIGHT_1", pool: 2, strand: "-", length: 890),
      display(4, b, 0, 4, "other_1_LEFT_1", pool: 1, strand: "+", length: 100),
      display(5, b, 96, 100, "other_1_RIGHT_1", pool: 1, strand: "-", length: 100),
    ]
    return try PrimerDesignReview.primalScheme(id: "run", label: "PR8 panel", reference: Data(reference.utf8),
      amplicons: Data(bed.utf8), primers: primers, labels: [:])
  }

  func testHeadlineIsTheFigureBetweenPrimersAndTheSpanWithPrimersSitsBesideIt() throws {
    let review = try XCTUnwrap(panel().first)
    XCTAssertEqual(try XCTUnwrap(review.coveragePercent), 792.0 * 100 / 890, accuracy: 0.001,
                   "the headline is the primer-trimmed 88.99%, not the 93.7% span")
    let note = try XCTUnwrap(review.notes.first)
    XCTAssertTrue(note.contains("834 of 890"), note)
    XCTAssertTrue(note.contains("93.7%"), note)
  }

  func testSharedPoolWarningReadsTheFigureBetweenPrimers() throws {
    let reviews = try panel()
    let warning = try XCTUnwrap(reviews[0].advisories.first, "88.99% is under 90%, so the warning must fire")
    XCTAssertEqual(warning.severity, .warning)
    XCTAssertTrue(warning.message.contains("88%"), warning.message)
    XCTAssertTrue(reviews[1].advisories.isEmpty, "the second reference sits above the threshold")
  }

  func testAReferenceWhoseAmpliconsHaveNoLinkedPrimersKeepsTheSpanFigure() throws {
    let reviews = try PrimerDesignReview.primalScheme(id: "run", label: "Scheme",
      reference: Data(">a\nAAAAAAAAAA\n".utf8), amplicons: Data("a\t0\t5\tA\t1\n".utf8), primers: [], labels: [:])
    XCTAssertEqual(reviews.first?.coveragePercent, 50)
    XCTAssertEqual(reviews.first?.coverageLabel, "Reference spanned by amplicons")
  }
}
