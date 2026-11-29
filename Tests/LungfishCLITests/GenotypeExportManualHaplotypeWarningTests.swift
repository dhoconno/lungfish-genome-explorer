import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishTestSupport
import XCTest
@testable import LungfishCLI

/// GENOTYPE-MANUAL-HAPLOTYPES-NOT-IN-CSV-LABKEY (ruled S3). A person can type
/// manual haplotypes only on a genotype-only result, and only the Excel export
/// carries them. `genotype export` (CSV and TSV, no projection) and
/// `export-labkey` now say so once on standard error. Every file they write
/// and everything they print on standard output stays as it was.
final class GenotypeExportManualHaplotypeWarningTests: XCTestCase {
    typealias Fixtures = GenotypeExportCallFixtures

    static let delimitedLine =
        "This genotype-only result has 2 manual haplotype assignments. "
        + "The CSV/TSV table holds the pipeline's allele calls and leaves them out. "
        + "Use export-xlsx to keep them."
    static let labKeyLine =
        "This genotype-only result has 2 manual haplotype assignments. "
        + "haplotype_calls.csv has no rows without a haplotype analysis, so they are not in this export. "
        + "Use export-xlsx to keep them."

    /// The genotypes of `testGenotypeOnlyDelimitedExportKeepsAlleleNames`, so
    /// `expectedCSV` is that test's table.
    static let genotypes = ["Mafa-G_02:31:01:01|OR823640", "Mafa-DPA1_02:04|OR823641"]
    static let expectedCSV = """
        Sample,MHC-DPA1 H1,MHC-DPA1 H2,MHC-G H1,MHC-G H2
        S1,Mafa-DPA1_02:04|OR823641,,Mafa-G_02:31:01:01|OR823640,
        S2,Mafa-DPA1_02:04|OR823641,,Mafa-G_02:31:01:01|OR823640,

        """

    // MARK: Fixture

    /// Two manual first haplotypes on two samples, at loci the manual
    /// haplotype index knows (`GenotypeManualHaplotypeLocus`).
    static func manualAssignments() -> [ManualHaplotypeAssignment] {
        [
            .init(sample: "S1", locus: "MHC-A", slot: .h1, label: "M1A",
                  colorTokenIndex: 1, diagnosticAlleles: [], notes: ""),
            .init(sample: "S2", locus: "MHC-B", slot: .h1, label: "M9",
                  colorTokenIndex: 2, diagnosticAlleles: [], notes: ""),
        ]
    }

    /// A genotype-only MiSeq bundle of samples S1 and S2 whose sidecar holds
    /// `assignments`.
    static func makeGenotypeOnlyBundle(in root: URL, assignments: [ManualHaplotypeAssignment]) throws -> URL {
        var sidecar = GenotypeAnnotationSidecar.empty(generatedAt: Fixtures.analysisTimestamp)
        sidecar.manualHaplotypeAssignments = assignments
        return try Fixtures.makeBundle(
            in: root,
            shape: .typedMiSeqGenotypeOnly,
            analysis: nil,
            sidecar: sidecar,
            genotypes: genotypes
        )
    }

    // MARK: The line

    func testDelimitedExportSaysOnStderrThatManualHaplotypesAreLeftOut() async throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-delimited")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: Self.manualAssignments())
        for format in ["csv", "tsv"] {
            let output = root.appendingPathComponent("matrix.\(format)")
            let captured = try await Self.capturing(in: root) {
                try await Self.runDelimited(bundle, format: format, output: output)
            }
            XCTAssertEqual(occurrences(of: Self.delimitedLine, in: captured.stderr), 1, "\(format) \(captured.stderr)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        }
    }

    func testLabKeyExportSaysOnStderrThatManualHaplotypesAreLeftOut() async throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-labkey")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: Self.manualAssignments())
        let outputDir = root.appendingPathComponent("labkey", isDirectory: true)

        let captured = try await Self.capturing(in: root) {
            try await Self.runLabKey(bundle, outputDir: outputDir)
        }

        XCTAssertEqual(occurrences(of: Self.labKeyLine, in: captured.stderr), 1, captured.stderr)
    }

    func testNoLineWithoutManualHaplotypes() async throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-none")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: [])
        try await assertNothingSaidAboutManualHaplotypes(bundle: bundle, root: root)
    }

    /// A haplotyped result takes its calls from its analysis, so all three
    /// formats carry any manual assignment its sidecar holds (the MiSeq
    /// scenario's sidecar holds one) and there is nothing to warn about.
    func testNoLineOnAResultWithAHaplotypeAnalysis() async throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-haplotyped")
        defer { TestTempDirectory.cleanup(root) }
        let scenario = Fixtures.miSeqScenario()
        XCTAssertFalse(scenario.sidecar.manualHaplotypeAssignments.isEmpty)
        let bundle = try Fixtures.makeBundle(
            in: root,
            shape: .typedMiSeqHaplotyped,
            analysis: scenario.analysis,
            sidecar: scenario.sidecar
        )
        try await assertNothingSaidAboutManualHaplotypes(bundle: bundle, root: root)
    }

    /// A projection is the GUI's own rendering of its view, so the file holds
    /// what the GUI showed and the warning stays off this route.
    func testNoLineOnTheViewProjectionRoute() async throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-projection")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: Self.manualAssignments())
        let projectionURL = root.appendingPathComponent("view.json")
        try JSONEncoder().encode(
            GenotypeViewProjection(
                lens: "allele",
                sampleColumns: ["S1", "S2"],
                rows: [.init(label: "Visible allele", locus: "Mafa-A", cells: ["39", "20"])]
            )
        ).write(to: projectionURL)
        let output = root.appendingPathComponent("view.csv")

        let captured = try await Self.capturing(in: root) {
            _ = try await GenotypeExportSubcommand.parse([
                "--bundle", bundle.path, "--export-format", "csv", "--output", output.path,
                "--view-projection", projectionURL.path,
            ]).runReturningResolvedColumns(managedPythonResolver: {
                XCTFail("CSV must not resolve the XLSX runtime")
                throw CocoaError(.fileNoSuchFile)
            })
        }

        XCTAssertFalse(captured.stderr.contains("manual haplotype"), captured.stderr)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: Nothing else changes

    /// The same bundle with and without its manual assignments writes the same
    /// CSV, TSV and five LabKey files and prints the same summaries, so the
    /// warning is the whole change. The CSV is the literal table of the
    /// genotype-only delimited test.
    func testManualHaplotypesChangeNoFileAndNoStandardOutput() async throws {
        let withManual = try await exportEverything(
            assignments: Self.manualAssignments(), prefix: "manual-haplotype-pin-with"
        )
        let withoutManual = try await exportEverything(assignments: [], prefix: "manual-haplotype-pin-without")

        XCTAssertEqual(withManual.csv, Self.expectedCSV)
        XCTAssertEqual(withoutManual.csv, Self.expectedCSV)
        XCTAssertEqual(withManual.tsv, Self.expectedCSV.replacingOccurrences(of: ",", with: "\t"))
        XCTAssertEqual(withManual.tsv, withoutManual.tsv)
        XCTAssertEqual(
            Set(withManual.labKeyFiles.keys),
            ["allele_read_counts.csv", "audit_log.csv", "haplotype_calls.csv", "overrides.csv", "smart_cohorts.csv"]
        )
        XCTAssertEqual(withManual.labKeyFiles, withoutManual.labKeyFiles, "the five LabKey files hold no manual haplotype")
        XCTAssertEqual(withManual.exportSummary.text, withoutManual.exportSummary.text)
        XCTAssertEqual(withManual.labKeySummary.text, withoutManual.labKeySummary.text)
        XCTAssertEqual(withManual.exportSummary.keys, ["bundle", "format", "output", "sampleColumns", "usedProjection"])
        XCTAssertEqual(withManual.labKeySummary.keys, ["bundle", "files", "outputDir", "rowCounts"])
        XCTAssertFalse(withManual.exportSummary.text.contains("manual haplotype"))
        XCTAssertFalse(withManual.labKeySummary.text.contains("manual haplotype"))
    }

    /// The workbook carries the assignments the line says it keeps.
    func testTheWorkbookCarriesTheManualHaplotypesTheLineSaysItKeeps() throws {
        let root = try TestTempDirectory.make(prefix: "manual-haplotype-warning-workbook")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: Self.manualAssignments())
        let calls = try Fixtures.workbookCalls(of: bundle)
        XCTAssertEqual(Set(calls.map(\.h1.effective)), ["M1A", "M9"])
    }

    // MARK: Helpers

    private func assertNothingSaidAboutManualHaplotypes(bundle: URL, root: URL) async throws {
        let csv = try await Self.capturing(in: root) {
            try await Self.runDelimited(bundle, format: "csv", output: root.appendingPathComponent("none.csv"))
        }
        let labKey = try await Self.capturing(in: root) {
            try await Self.runLabKey(bundle, outputDir: root.appendingPathComponent("none-labkey", isDirectory: true))
        }
        XCTAssertFalse(csv.stderr.contains("manual haplotype"), csv.stderr)
        XCTAssertFalse(labKey.stderr.contains("manual haplotype"), labKey.stderr)
    }

    private struct Exported {
        let csv: String
        let tsv: String
        let labKeyFiles: [String: Data]
        let exportSummary: (text: String, keys: Set<String>)
        let labKeySummary: (text: String, keys: Set<String>)
    }

    private func exportEverything(assignments: [ManualHaplotypeAssignment], prefix: String) async throws -> Exported {
        let root = try TestTempDirectory.make(prefix: prefix)
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try Self.makeGenotypeOnlyBundle(in: root, assignments: assignments)
        let csv = root.appendingPathComponent("matrix.csv")
        let tsv = root.appendingPathComponent("matrix.tsv")
        let outputDir = root.appendingPathComponent("labkey", isDirectory: true)
        let csvRun = try await Self.capturing(in: root) {
            try await Self.runDelimited(bundle, format: "csv", output: csv)
        }
        _ = try await Self.capturing(in: root) {
            try await Self.runDelimited(bundle, format: "tsv", output: tsv)
        }
        let labKeyRun = try await Self.capturing(in: root) {
            try await Self.runLabKey(bundle, outputDir: outputDir)
        }
        var files: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: outputDir.path) where name.hasSuffix(".csv") {
            files[name] = try Data(contentsOf: outputDir.appendingPathComponent(name))
        }
        return Exported(
            csv: try String(contentsOf: csv, encoding: .utf8),
            tsv: try String(contentsOf: tsv, encoding: .utf8),
            labKeyFiles: files,
            exportSummary: try Self.summary(csvRun.stdout, root: root),
            labKeySummary: try Self.summary(labKeyRun.stdout, root: root)
        )
    }

    /// The summary JSON a run printed, with the temporary folder replaced.
    /// Parsing it fails when anything but the summary reached standard output.
    private static func summary(_ raw: String, root: URL) throws -> (text: String, keys: Set<String>) {
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], raw)
        let printed = try JSONSerialization.data(withJSONObject: parsed, options: [.prettyPrinted, .sortedKeys])
        let escapedRoot = root.path.replacingOccurrences(of: "/", with: "\\/")
        return (
            String(decoding: printed, as: UTF8.self).replacingOccurrences(of: escapedRoot, with: "<root>"),
            Set(parsed.keys)
        )
    }

    private static func runDelimited(_ bundle: URL, format: String, output: URL) async throws {
        _ = try await GenotypeExportSubcommand.parse([
            "--bundle", bundle.path, "--export-format", format, "--output", output.path,
        ]).runReturningResolvedColumns(managedPythonResolver: {
            XCTFail("\(format) must not resolve the XLSX runtime")
            throw CocoaError(.fileNoSuchFile)
        })
    }

    private static func runLabKey(_ bundle: URL, outputDir: URL) async throws {
        try await GenotypeExportLabKeySubcommand.parse([
            "--bundle", bundle.path, "--output-dir", outputDir.path,
        ]).run()
    }

    private func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// Runs `operation` with standard output and standard error written to
    /// files, and returns what it wrote to each.
    private static func capturing(
        in root: URL,
        _ operation: () async throws -> Void
    ) async throws -> (stdout: String, stderr: String) {
        let outURL = root.appendingPathComponent("stdout-\(UUID().uuidString).txt")
        let errURL = root.appendingPathComponent("stderr-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let outFile = try FileHandle(forWritingTo: outURL)
        let errFile = try FileHandle(forWritingTo: errURL)
        fflush(stdout)
        fflush(stderr)
        let savedOut = dup(STDOUT_FILENO)
        let savedErr = dup(STDERR_FILENO)
        dup2(outFile.fileDescriptor, STDOUT_FILENO)
        dup2(errFile.fileDescriptor, STDERR_FILENO)
        var thrown: Error?
        do {
            try await operation()
        } catch {
            thrown = error
        }
        fflush(stdout)
        fflush(stderr)
        dup2(savedOut, STDOUT_FILENO)
        dup2(savedErr, STDERR_FILENO)
        close(savedOut)
        close(savedErr)
        try outFile.close()
        try errFile.close()
        if let thrown {
            throw thrown
        }
        return (
            try String(contentsOf: outURL, encoding: .utf8),
            try String(contentsOf: errURL, encoding: .utf8)
        )
    }
}
