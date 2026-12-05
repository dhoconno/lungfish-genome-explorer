// SalmonTx2GeneNAGeneTests.swift - a tx2gene line whose gene is NA or empty is refused (backlog-zero lane X2-3, SALMON-TX2GENE-NA-GENE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// SALMON-TX2GENE-NA-GENE: R writes a missing gene as `NA`, unquoted, so a table from R can hold a line such as
/// `ENST0001<TAB>NA`. The reader took NA for a gene, so every such transcript went into one gene named NA, and the gene
/// counts summed unrelated transcripts with no word.
final class SalmonTx2GeneNAGeneTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-tx2gene-na") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func write(_ text: String, as name: String = "tx2gene.tsv") throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static let steps = "NA is R's missing value, and a gene named NA would sum unrelated transcripts. "
        + "A gene really named NA, such as influenza's neuraminidase, needs another id, for example NA_gene. "

    /// SALMON-TX2GENE-NA-REFUSAL-WORDS: an influenza table whose neuraminidase gene is NA is refused too, and the words read
    /// as if the gene were missing unless they say how to keep a gene that is really named NA.
    func testTheRefusalSaysHowToKeepAGeneReallyNamedNA() throws {
        let url = try write("transcript_id\tgene_id\nT1\tPB2\nT6\tNA\n")
        XCTAssertThrowsError(try SalmonTx2Gene.read(url, refusingNAGenes: true)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "tx2gene.tsv could not be read, because line 3 has NA or no gene_id. "
                    + "NA is R's missing value, and a gene named NA would sum unrelated transcripts. "
                    + "A gene really named NA, such as influenza's neuraminidase, needs another id, for example NA_gene. "
                    + "Name a gene for this transcript, such as its own id when no gene is known, and import again.")
        }
    }

    /// Two NA genes among four lines. The refusal names the file, the first such line and how many there are, and no table
    /// that holds a gene named NA is made.
    func testATx2GeneWithTwoNAGenesIsRefusedAndNoGeneNamedNAIsMade() throws {
        let url = try write("transcript_id\tgene_id\nT1\tG1\nT2\tNA\nT3\tG3\nT4\tNA\n")
        XCTAssertThrowsError(try SalmonTx2Gene.read(url, refusingNAGenes: true)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "tx2gene.tsv could not be read, because 2 lines have NA or no gene_id, the first on line 3. " + Self.steps
                    + "Name a gene for each of these transcripts, such as its own id when no gene is known, and import again.")
        }
    }

    /// One line says its place without a count, and R's quoted table still holds the gene as a bare NA.
    func testOneNAGeneInATableThatRQuotedIsRefusedAtItsLine() throws {
        let url = try write("\"transcript_id\"\t\"gene_id\"\n\"T1\"\t\"G1\"\n\"T2\"\tNA\n")
        XCTAssertThrowsError(try SalmonTx2Gene.read(url, refusingNAGenes: true)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "tx2gene.tsv could not be read, because line 3 has NA or no gene_id. " + Self.steps
                    + "Name a gene for this transcript, such as its own id when no gene is known, and import again.")
        }
    }

    /// An empty gene is counted with the NA genes, and the first of them is named whichever kind it is.
    func testAnEmptyGeneIsCountedWithTheNAGenes() throws {
        let url = try write("transcript_id\tgene_id\nT1\tG1\nT2\t\nT3\tNA\n")
        XCTAssertThrowsError(try SalmonTx2Gene.read(url, refusingNAGenes: true)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "tx2gene.tsv could not be read, because 2 lines have NA or no gene_id, the first on line 3. " + Self.steps
                    + "Name a gene for each of these transcripts, such as its own id when no gene is known, and import again.")
        }
    }

    /// A gene whose id only starts with NA is a gene, so the refusal takes the whole id and nothing shorter.
    func testGenesThatOnlyStartWithNAAreStillGenes() throws {
        let url = try write("transcript_id\tgene_id\nT1\tNAT1\nT2\tNA2\n")
        XCTAssertEqual(try SalmonTx2Gene.read(url, refusingNAGenes: true).geneByTranscript, ["T1": "NAT1", "T2": "NA2"])
    }

    /// A reference set's own table, read after `rnaseq quant` or on `import rnaseq --adopt`, may name a real gene NA, such as
    /// influenza's neuraminidase, since LGE wrote it and R's missing value is no risk there. An empty gene is still refused.
    func testATableLGEWroteMayNameAGeneNA() throws {
        let url = try write("transcript_id\tgene_id\nT1\tPB2\nT6\tNA\n")
        XCTAssertEqual(try SalmonTx2Gene.read(url).geneByTranscript, ["T1": "PB2", "T6": "NA"])

        let empty = try write("transcript_id\tgene_id\nT1\tPB2\nT7\t\n")
        XCTAssertThrowsError(try SalmonTx2Gene.read(empty)) { error in
            XCTAssertTrue(
                error.localizedDescription.hasPrefix("tx2gene.tsv could not be read, because line 3 has NA or no gene_id."),
                error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("really named NA"), error.localizedDescription)
        }
    }
}
