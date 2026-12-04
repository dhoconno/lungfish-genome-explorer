import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishTestSupport
@testable import LungfishCLI

/// LABKEY-READS-SUPPORTING-SUBSTRING (S1, BIO, ruling PRB5-D). `reads_supporting`
/// in `haplotype_calls.csv` summed the reads of every call of the sample, at
/// every locus, whose genotype string held the haplotype name as a substring.
/// On real MCM data that is 0 under the run's own definition (`M1A` is in no
/// reference header) and up to 2,853 times the same-locus reads under the
/// shipped one (`M1` is in headers at every locus).
///
/// The right sum counts only calls at the row's own locus, and a call counts
/// when it names the haplotype as a whole entry. The fixtures are MCM-style
/// reference headers (`haplotype_groups=` names the locus, `haplotypes=` the
/// haplotypes the allele belongs to), and each matched haplotype's
/// `observedDiagnosticAlleles` name the same alleles, so the expected sums
/// hold under either source the BIO seat picks. The sums are by hand.
final class GenotypeExportLabKeyReadsSupportingTests: XCTestCase {

    // MARK: (a) M1 at MHC-A and M1 alleles at MHC-B

    /// One animal calls M1 at MHC-A and M1 at MHC-B. The MHC-A row counts its
    /// own two M1 alleles, 100 + 40 = 140, never MHC-B's 300 (the old code
    /// wrote 440 on both rows), and the MHC-B row counts only its 300.
    func testARowCountsOnlyTheCallsAtItsOwnLocus() throws {
        let calls = [
            call("MCM_0001", groups: "MHC-A", haplotypes: "M1,M4", reads: 100),
            call("MCM_0002", groups: "MHC-A", haplotypes: "M1", reads: 40),
            call("MCM_0003", groups: "MHC-A", haplotypes: "M4", reads: 25),
            call("MCM_0101", groups: "MHC-B", haplotypes: "M1", reads: 300),
            call("MCM_0102", groups: "MHC-B", haplotypes: "M2", reads: 7),
        ]
        let reads = try readsSupporting(calls: calls, loci: [
            locusCall("MHC-A", h1: "M1", h2: "M4", matched: [
                ("M1", ["MCM_0001", "MCM_0002"]), ("M4", ["MCM_0001", "MCM_0003"]),
            ]),
            locusCall("MHC-B", h1: "M1", h2: "M2", matched: [("M1", ["MCM_0101"]), ("M2", ["MCM_0102"])]),
        ])

        XCTAssertEqual(reads["MHC-A h1"], "M1 140", "100 + 40 at MHC-A, not MHC-B's 300")
        XCTAssertEqual(reads["MHC-A h2"], "M4 125", "100 + 25")
        XCTAssertEqual(reads["MHC-B h1"], "M1 300", "MHC-B's own M1 allele only")
        XCTAssertEqual(reads["MHC-B h2"], "M2 7")
    }

    // MARK: (b) M1A and M1DP on haplotypes=M1 headers

    /// The run's own definition names the haplotypes `M1A` and `M1DP`, while the
    /// reference headers say `haplotypes=M1`. The old code found `M1A` in no
    /// header and wrote 0. The MHC-A row holds 60 and the MHC-DP row
    /// 80 + 15 = 95.
    func testALocusQualifiedNameOnARepertoireHeaderDoesNotReadZero() throws {
        let calls = [
            call("MCM_0201", groups: "MHC-A", haplotypes: "M1", reads: 60),
            call("MCM_0301", groups: "MHC-DP", haplotypes: "M1", reads: 80),
            call("MCM_0302", groups: "MHC-DP", haplotypes: "M1,M2", reads: 15),
        ]
        let reads = try readsSupporting(calls: calls, loci: [
            locusCall("MHC-A", h1: "M1A", h2: "?", status: .unresolvedSecondHaplotype, matched: [("M1A", ["MCM_0201"])]),
            locusCall("MHC-DP", h1: "M1DP", h2: "?", status: .unresolvedSecondHaplotype, matched: [
                ("M1DP", ["MCM_0301", "MCM_0302"]),
            ]),
        ])

        XCTAssertEqual(reads["MHC-A h1"], "M1A 60")
        XCTAssertEqual(reads["MHC-DP h1"], "M1DP 95", "80 + 15")
        XCTAssertEqual(reads["MHC-A h2"], "? 0", "an unresolved slot names no haplotype")
        XCTAssertEqual(reads["MHC-DP h2"], "? 0")
    }

    // MARK: (c) M1 beside M10 and M1A

    /// `M1` is a substring of `M10` and `M1A`. The M1 row counts only the call
    /// that lists M1 itself, 20 (the old code wrote 500 + 70 + 20 = 590), and
    /// the M10 row counts 500 + 20 = 520.
    func testATokenBesideALongerNameCountsOnlyItsOwnEntry() throws {
        let calls = [
            call("MCM_0401", groups: "MHC-A", haplotypes: "M10", reads: 500),
            call("MCM_0402", groups: "MHC-A", haplotypes: "M1A", reads: 70),
            call("MCM_0403", groups: "MHC-A", haplotypes: "M1,M10", reads: 20),
        ]
        let reads = try readsSupporting(calls: calls, loci: [
            locusCall("MHC-A", h1: "M1", h2: "M10", matched: [("M1", ["MCM_0403"]), ("M10", ["MCM_0401", "MCM_0403"])]),
        ])

        XCTAssertEqual(reads["MHC-A h1"], "M1 20", "not M10's 500 or M1A's 70")
        XCTAssertEqual(reads["MHC-A h2"], "M10 520", "500 + 20")
    }

    // MARK: (d) a value the analysis did not match

    /// The A1_063 special case (`GenotypeHaplotypeAnalyzer.swift:708-712`) calls a name with no matched
    /// definition, as an analyst's override does. The analysis holds no count for it, so the cell is empty, not 0.
    func testAValueTheAnalysisDidNotMatchWritesAnEmptyCell() throws {
        let calls = [call("MCM_0501", groups: "MHC-A", haplotypes: "M1", reads: 90)]
        let reads = try readsSupporting(calls: calls, loci: [
            locusCall("MHC-A", h1: "A1_063", h2: "-", status: .specialCase, matched: []),
        ])

        XCTAssertEqual(reads["MHC-A h1"], "A1_063 ", "no matched definition, so no count")
        XCTAssertEqual(reads["MHC-A h2"], "A1_063 ", "the workbook's effective H2 repeats the single call, so no count either")
    }

    // MARK: - Fixture

    private let sample = "CG017"

    /// A call on an MCM-style reference header, as the shipped MiSeq reference
    /// writes it (`MCM_MHC_MiSeq_0004|source_loci=MHC-G|haplotype_groups=MHC-A|haplotypes=M1,M4,...`).
    private func call(_ allele: String, groups: String, haplotypes: String, reads: Int) -> ONTGenotypeCall {
        GenotypeTestFixtures.makeCall(
            sample: sample,
            genotype: "\(allele)|source_loci=\(groups)|haplotype_groups=\(groups)|haplotypes=\(haplotypes)",
            reads: reads
        )
    }

    private func locusCall(
        _ locus: String,
        h1: String,
        h2: String,
        status: GenotypeHaplotypeCallStatus = .called,
        matched: [(name: String, observed: [String])]
    ) -> GenotypeHaplotypeLocusCall {
        GenotypeHaplotypeLocusCall(
            locus: locus,
            sourceLocus: locus,
            haplotype1: h1,
            haplotype2: h2,
            status: status,
            matchedHaplotypes: matched.map {
                GenotypeHaplotypeMatchedDefinition(
                    name: $0.name, diagnosticAlleles: $0.observed, observedDiagnosticAlleles: $0.observed
                )
            },
            observedGenotypeCount: 0,
            observedGenotypes: []
        )
    }

    /// The exported `called_haplotype` and `reads_supporting` of each row,
    /// keyed by `"<locus> <slot>"`.
    private func readsSupporting(
        calls: [ONTGenotypeCall],
        loci: [GenotypeHaplotypeLocusCall]
    ) throws -> [String: String] {
        let root = try TestTempDirectory.make(prefix: "labkey-reads-supporting")
        defer { TestTempDirectory.cleanup(root) }
        let bundleURL = root.appendingPathComponent("lkrs.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let analysis = GenotypeHaplotypeAnalysis(
            assayID: "lkrs-assay",
            definitionSetID: "lkrs.unregistered.definition",
            definitionSetName: "LKRS",
            speciesName: "Macaca fascicularis",
            samples: [GenotypeHaplotypeSampleAnalysis(sample: sample, calls: loci)]
        )
        let result = ONTGenotypeResultBundleData(
            bundleURL: bundleURL,
            manifest: ONTGenotypeResultBundleManifest(
                outputName: "lkrs",
                analysisName: "LKRS",
                primaryWorkbookPath: "lkrs.xlsx",
                longSummaryCSVPath: "lkrs.retained-demux-genotypes.csv",
                sampleSummaryCSVPath: "lkrs.retained-demux-samples.csv",
                statsJSONPath: "lkrs.retained-demux-stats.json",
                provenancePath: "retained-demux-genotyping-provenance.json"
            ),
            artifacts: ONTGenotypeResultArtifacts(
                workbookURL: bundleURL.appendingPathComponent("lkrs.xlsx"),
                longSummaryCSVURL: bundleURL.appendingPathComponent("lkrs.retained-demux-genotypes.csv"),
                sampleSummaryCSVURL: bundleURL.appendingPathComponent("lkrs.retained-demux-samples.csv"),
                statsJSONURL: bundleURL.appendingPathComponent("lkrs.retained-demux-stats.json"),
                provenanceURL: bundleURL.appendingPathComponent("retained-demux-genotyping-provenance.json")
            ),
            stats: ONTGenotypeRunStats(totalInputReads: 1000, retainedUniqueReads: 1000),
            calls: calls,
            samples: [
                ONTGenotypeSampleResult(
                    sample: sample,
                    passedAlignments: 1000,
                    passedUniqueReads: 1000,
                    sampleTotalReads: nil,
                    sampleUniqueRetainedPercent: nil,
                    calls: calls
                )
            ],
            haplotypeAnalysis: analysis
        )
        let exporter = LabKeyExporter(
            outputDir: root.appendingPathComponent("labkey", isDirectory: true),
            bundleURL: bundleURL,
            result: result,
            sidecar: .empty(generatedAt: "2026-12-04T00:00:00Z")
        )
        var values: [String: String] = [:]
        for row in try exporter.buildHaplotypeRows() {
            values["\(row[2]) \(row[3])"] = "\(row[4]) \(row[6])"
        }
        return values
    }
}
