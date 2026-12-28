// CzIdDataConverterTests.swift - Tests for CZ-ID classification import conversion
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class CzIdDataConverterTests: XCTestCase {
    func testParsesMinimalTaxonReportAndMetadata() throws {
        let fixture = fixtureURL("minimal_taxon_report.tsv")

        let parsed = try CzIdDataConverter.parseTaxonReport(at: fixture)

        XCTAssertEqual(parsed.metadata.sampleName, "Sample-CZ-001")
        XCTAssertEqual(parsed.metadata.projectId, "Project-42")
        XCTAssertEqual(parsed.metadata.pipelineVersion, "8.4")
        XCTAssertEqual(parsed.metadata.ntDatabaseVersion, "nt_2025_12_01")
        XCTAssertEqual(parsed.metadata.nrDatabaseVersion, "nr_2025_12_01")
        XCTAssertEqual(parsed.rows.count, 3)

        let sarsCoV2 = try XCTUnwrap(parsed.rows.first { $0.taxId == 2697049 })
        XCTAssertEqual(sarsCoV2.name, "Severe acute respiratory syndrome coronavirus 2")
        XCTAssertEqual(sarsCoV2.rank, "species")
        XCTAssertEqual(sarsCoV2.ntReadCount, 42)
        XCTAssertEqual(sarsCoV2.ntRpm, 35000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sarsCoV2.ntPercentIdentity), 97.8, accuracy: 0.001)
        XCTAssertEqual(sarsCoV2.ntAlignmentLength, 151)
        XCTAssertEqual(try XCTUnwrap(sarsCoV2.ntEValue), 2e-50, accuracy: 1e-60)
        XCTAssertEqual(sarsCoV2.nrReadCount, 5)
    }

    func testCancellationDuringReportConstructionStopsBeforeWritingTheFirstFile() throws {
        let output = try TestTempDirectory.make(prefix: "czid-cancel")
        defer { TestTempDirectory.cleanup(output) }
        let bundle = output.appendingPathComponent("cancel.lungfishtax", isDirectory: true)
        var checksDuringConversion = 0
        XCTAssertThrowsError(try CzIdDataConverter.convertTaxonReport(
            at: fixtureURL("minimal_taxon_report.tsv"),
            outputDirectory: bundle,
            checkCancellation: {
                guard FileManager.default.fileExists(atPath: bundle.path) else { return }
                checksDuringConversion += 1
                if checksDuringConversion == 2 { throw CancellationError() }
            }
        )) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checksDuringConversion, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bundle.path), [])
    }

    func testCancellationAfterWritingTheReportStopsBeforeCopyingTheInput() throws {
        try assertCancellationAtFile("classification.kreport", expectedFiles: ["classification.kreport"])
    }

    func testCancellationAfterSavingTheResultStopsBeforeRecordingSuccess() throws {
        try assertCancellationAtFile("classification-result.json", expectedFiles: [
            "classification.kreport", "classification.czid.tsv", "cz-id-manifest.json", "classification-result.json",
        ])
    }

    // Exercise the real writer on its importing task. Only the CLI owns removal of an interrupted bundle.
    private func assertCancellationAtFile(_ filename: String, expectedFiles: Set<String>) throws {
        let root = try TestTempDirectory.make(prefix: "czid-late-cancel")
        defer { TestTempDirectory.cleanup(root) }
        let source = root.appendingPathComponent("report.tsv")
        let input = Data("tax_id\tname\trank\tnt_count\n2\tExample\tspecies\t5\n".utf8)
        try input.write(to: source, options: .withoutOverwriting)
        let bundle = root.appendingPathComponent("output.lungfishtax", isDirectory: true)
        let marker = bundle.appendingPathComponent(filename)
        let files = FileManager.default
        var cancellationCount = 0

        XCTAssertThrowsError(try CzIdDataConverter.convertTaxonReport(
            at: source,
            outputDirectory: bundle,
            sourceInputURL: source,
            checkCancellation: {
                guard files.fileExists(atPath: marker.path) else { return }
                cancellationCount += 1
                throw CancellationError()
            }
        )) { XCTAssertTrue($0 is CancellationError) }

        XCTAssertEqual(cancellationCount, 1)
        XCTAssertEqual(try Data(contentsOf: source), input)
        XCTAssertEqual(Set(try files.contentsOfDirectory(atPath: bundle.path)), expectedFiles)
        let report = try String(contentsOf: bundle.appendingPathComponent("classification.kreport"), encoding: .utf8)
        XCTAssertEqual(report, "100.00\t5\t0\tR\t1\troot\n100.00\t5\t5\tS\t2\t  Example\n")
        if expectedFiles.contains("classification-result.json") {
            XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("classification.czid.tsv")), input)
            let result = try ClassificationResult.load(from: bundle)
            XCTAssertEqual(result.tree.totalReads, 5)
            XCTAssertEqual(result.tree.node(taxId: 2)?.readsDirect, 5)
        }
    }

    func testConvertsTaxonReportToClassificationResult() throws {
        let fixture = fixtureURL("minimal_taxon_report.tsv")
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("czid-converter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: fixture,
            outputDirectory: outputDirectory
        )

        XCTAssertEqual(converted.result.config.databaseName, "CZ-ID")
        XCTAssertEqual(converted.result.config.databaseVersion, "nt=nt_2025_12_01; nr=nr_2025_12_01")
        XCTAssertEqual(converted.result.toolVersion, "8.4")
        XCTAssertEqual(converted.result.tree.totalReads, 1200)
        XCTAssertEqual(converted.result.tree.node(taxId: 2697049)?.readsDirect, 42)
        XCTAssertTrue(FileManager.default.fileExists(atPath: converted.result.reportURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: converted.result.outputURL.path))

        let manifest = try XCTUnwrap(converted.manifest)
        XCTAssertEqual(manifest.sampleName, "Sample-CZ-001")
        XCTAssertEqual(manifest.sourceFiles.map(\.lastPathComponent), ["minimal_taxon_report.tsv"])
    }

    // The taxonomy table's Sample column reads the recorded
    // `sampleDisplayName` and otherwise falls back to the input file's stem.
    // The converter recorded no name, so every CZ-ID import showed the copied
    // payload's stem, "classification.czid", instead of the CZ-ID sample.
    func testConvertedResultRecordsTheSampleNameForDisplay() throws {
        let fixture = fixtureURL("minimal_taxon_report.tsv")
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("czid-sample-name-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: fixture,
            outputDirectory: outputDirectory,
            sourceInputURL: fixture
        )
        XCTAssertEqual(converted.result.config.sampleDisplayName, "Sample-CZ-001")
        let reloaded = try ClassificationResult.load(from: outputDirectory)
        XCTAssertEqual(reloaded.config.sampleDisplayName, "Sample-CZ-001")

        let renamedDirectory = outputDirectory.appendingPathComponent("renamed", isDirectory: true)
        let renamed = try CzIdDataConverter.convertTaxonReport(
            at: fixture,
            outputDirectory: renamedDirectory,
            sampleNameOverride: "Patient-7"
        )
        XCTAssertEqual(renamed.result.config.sampleDisplayName, "Patient-7")
    }

    // MARK: - CZ-ID's own taxon reports (CZID-REAL-EXPORT-FORMAT, S1)

    /// The kreport of `Tests/Fixtures/czid/sample_report.csv`, which has czid-web's `report_csv` shape: comma CSV,
    /// the 35 short-read columns, a numeric `tax_level` (2 genus, 1 species), `nt_count` and `nt_rpm`. A genus row's
    /// count is its clade count, so the genus direct count is what its species leave. The file has no root row, so
    /// the root is the total that `nt_count` / `nt_rpm` gives (1790 / 895.0 per million = 2,000,000).
    static let reportTableKreport = [
        "100.00\t2000000\t1997365\tR\t1\troot",
        "0.09\t1790\t60\tG\t1279\t  Staphylococcus",
        "0.08\t1520\t1520\tS\t1280\t    Staphylococcus aureus",
        "0.01\t210\t210\tS\t1282\t    Staphylococcus epidermidis",
        "0.04\t845\t5\tG\t694002\t  Betacoronavirus",
        "0.04\t840\t840\tS\t2697049\t    Severe acute respiratory syndrome coronavirus 2",
    ]

    func testReportTableCSVGivesCladeCountsAndTheRootFromRPM() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-csv")
        defer { TestTempDirectory.cleanup(root) }

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: sharedFixtureURL("sample_report.csv"),
            outputDirectory: root.appendingPathComponent("imported", isDirectory: true)
        )

        XCTAssertEqual(try kreportLines(converted.result.reportURL), Self.reportTableKreport)
        XCTAssertEqual(converted.result.tree.totalReads, 2_000_000)
        XCTAssertEqual(converted.parsed.rows.map(\.rank), ["genus", "species", "species", "genus", "species"])
        XCTAssertEqual(converted.parsed.rows.map(\.nrReadCount), [1550, 1310, 180, 702, 700])
    }

    func testTabCopyOfTheReportTableGivesTheSameKreport() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-tsv")
        defer { TestTempDirectory.cleanup(root) }

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: sharedFixtureURL("sample_report.tsv"),
            outputDirectory: root.appendingPathComponent("imported", isDirectory: true)
        )

        XCTAssertEqual(try kreportLines(converted.result.reportURL), Self.reportTableKreport)
    }

    /// A tab copy that quotes every field, as Python's `csv.QUOTE_ALL` writes one with a tab delimiter and CRLF line
    /// ends, reads like the plain tab copy. The tab path split on tabs alone and kept the quotes, so it refused row 2
    /// with "has no tax_id value" (FIX-CZID BIO SF1).
    func testFullyQuotedTabCopyOfTheReportTableGivesTheSameKreport() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-quote-all-tsv")
        defer { TestTempDirectory.cleanup(root) }
        let plain = try String(contentsOf: sharedFixtureURL("sample_report.tsv"), encoding: .utf8)
        let quotedLines = plain.split(whereSeparator: \.isNewline).map { (line: Substring) -> String in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { field -> String in
                let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\""
            }
            return fields.joined(separator: "\t")
        }
        let reportURL = root.appendingPathComponent("quote_all_report.tsv")
        try (quotedLines.joined(separator: "\r\n") + "\r\n").write(to: reportURL, atomically: true, encoding: .utf8)

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: root.appendingPathComponent("imported", isDirectory: true)
        )

        XCTAssertEqual(try kreportLines(converted.result.reportURL), Self.reportTableKreport)
    }

    /// czid-web's 25 long-read (Nanopore) columns have `nt_count` and `nr_count` but no rPM column, so the root is
    /// the sum of the genus clades.
    func testLongReadReportTableParsesItsCounts() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-long-read")
        defer { TestTempDirectory.cleanup(root) }
        let header = "tax_id,tax_level,genus_tax_id,name,common_name,category,is_phage,nt_bpm,nt_base_count,nt_count,"
            + "nt_contigs,nt_contig_b,nt_percent_identity,nt_alignment_length,nt_e_value,nr_bpm,nr_base_count,nr_count,"
            + "nr_contigs,nr_contig_b,nr_percent_identity,nr_alignment_length,nr_e_value,species_tax_ids,known_pathogen"
        let rows = [
            "1279,2,1279,Staphylococcus,,bacteria,0,447500.0,895000,1790,0,0,98.9,502.0,10^-62.4,387500.0,775000,1550,0,0,96.4,160.0,10^-25.1,\"[1280, 1282]\",1",
            "1280,1,1279,Staphylococcus aureus,,bacteria,0,380000.0,760000,1520,0,0,98.9,502.0,10^-65.0,327500.0,655000,1310,0,0,96.4,160.0,10^-26.3,,1",
            "1282,1,1279,Staphylococcus epidermidis,,bacteria,0,52500.0,105000,210,0,0,98.9,502.0,10^-55.2,45000.0,90000,180,0,0,96.4,160.0,10^-22.8,,0",
            "694002,2,694002,Betacoronavirus,,viruses,0,211250.0,422500,845,0,0,98.9,502.0,10^-70.1,175500.0,351000,702,0,0,96.4,160.0,10^-28.0,[2697049],1",
            "2697049,1,694002,Severe acute respiratory syndrome coronavirus 2,SARS-CoV-2,viruses,0,210000.0,420000,840,0,0,98.9,502.0,10^-70.3,175000.0,350000,700,0,0,96.4,160.0,10^-28.1,,1",
        ]
        let reportURL = root.appendingPathComponent("long_read_report.csv")
        try ([header] + rows).joined(separator: "\n").appending("\n").write(to: reportURL, atomically: true, encoding: .utf8)

        let parsed = try CzIdDataConverter.parseTaxonReport(at: reportURL)
        XCTAssertEqual(parsed.rows.map(\.ntReadCount), [1790, 1520, 210, 845, 840])
        XCTAssertEqual(parsed.rows.map(\.nrReadCount), [1550, 1310, 180, 702, 700])
        XCTAssertEqual(parsed.rows.map(\.rank), ["genus", "species", "species", "genus", "species"])
        XCTAssertEqual(CzIdDataConverter.kreportText(from: parsed.rows).components(separatedBy: "\n").dropLast(), [
            "100.00\t2635\t0\tR\t1\troot",
            "67.93\t1790\t60\tG\t1279\t  Staphylococcus",
            "57.69\t1520\t1520\tS\t1280\t    Staphylococcus aureus",
            "7.97\t210\t210\tS\t1282\t    Staphylococcus epidermidis",
            "32.07\t845\t5\tG\t694002\t  Betacoronavirus",
            "31.88\t840\t840\tS\t2697049\t    Severe acute respiratory syndrome coronavirus 2",
        ])
    }

    /// czid-web writes its CSV through CSVSafe, which puts `'` before a text cell that starts with `-`, `+`, `=` or
    /// `@`, so a negative tax_id written as text reads `'-100001279`. The row imports as -100001279 with its reads
    /// under the genus, and is not refused as having no tax_id (FIX-CZID BIO item 5).
    func testCSVSafePrefixOnANegativeTaxIdIsDropped() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-csvsafe")
        defer { TestTempDirectory.cleanup(root) }
        let lines = try String(contentsOf: sharedFixtureURL("sample_report.csv"), encoding: .utf8)
            .split(whereSeparator: \.isNewline).map(String.init)
        let nonSpecific = "'-100001279,1,1279,Non-species-specific reads in genus Staphylococcus,,bacteria,0,,,,30.0,60,0,0,"
            + "98.9,147.6,10^-50.0,,,,,,25.0,50,0,0,96.4,48.7,10^-20.0,,,,,,0"
        // The header, the genus and its two species, the non-specific species row, then the coronavirus rows.
        let text = (Array(lines[0...3]) + [nonSpecific] + Array(lines[4...])).joined(separator: "\n") + "\n"
        let reportURL = root.appendingPathComponent("csvsafe_report.csv")
        try text.write(to: reportURL, atomically: true, encoding: .utf8)

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: root.appendingPathComponent("imported", isDirectory: true)
        )

        XCTAssertEqual(converted.parsed.rows.map(\.taxId), [1279, 1280, 1282, -100001279, 694002, 2697049])
        XCTAssertEqual(converted.parsed.rows.map(\.ntReadCount), [1790, 1520, 210, 60, 845, 840])
        XCTAssertEqual(converted.result.tree.node(taxId: -100001279)?.readsClade, 60)
        XCTAssertEqual(converted.result.tree.node(taxId: 1279)?.readsClade, 1790)
        XCTAssertEqual(converted.result.tree.totalReads, 2_000_000)
        XCTAssertEqual(try kreportLines(converted.result.reportURL).sorted(), [
            "100.00\t2000000\t1997365\tR\t1\troot",
            "0.09\t1790\t0\tG\t1279\t  Staphylococcus",
            "0.08\t1520\t1520\tS\t1280\t    Staphylococcus aureus",
            "0.01\t210\t210\tS\t1282\t    Staphylococcus epidermidis",
            "0.00\t60\t60\tS\t-100001279\t    Non-species-specific reads in genus Staphylococcus",
            "0.04\t845\t5\tG\t694002\t  Betacoronavirus",
            "0.04\t840\t840\tS\t2697049\t    Severe acute respiratory syndrome coronavirus 2",
        ].sorted())
    }

    /// A report the converter cannot count is refused in Sol's words (FIX-CZID Z1, Z2 and Z9), never imported with 0
    /// reads.
    func testReportsThatCannotBeCountedAreRefused() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-refusals")
        defer { TestTempDirectory.cleanup(root) }

        XCTAssertEqual(
            try refusal(in: root, "no-counts.csv", "tax_id,tax_level,genus_tax_id,name,nt_rpm\n1279,2,1279,Staphylococcus,895.0\n"),
            "no-counts.csv has no read count column (nt_count or nr_count), so counts cannot be assigned to taxa. Nothing was imported."
        )
        XCTAssertEqual(
            try refusal(in: root, "no-tax-id.csv", "tax_level,genus_tax_id,name,nt_rpm,nt_count\n2,1279,Staphylococcus,895.0,1790\n"),
            "no-tax-id.csv is missing the tax_id column required for CZ-ID taxon reports. Nothing was imported."
        )
        XCTAssertEqual(
            try refusal(in: root, "no-name.csv", "tax_id,tax_level,genus_tax_id,nt_rpm,nt_count\n1279,2,1279,895.0,1790\n"),
            "no-name.csv is missing the name column required for CZ-ID taxon reports. Nothing was imported."
        )
        XCTAssertEqual(
            try refusal(
                in: root,
                "empty-name.csv",
                "tax_id,tax_level,genus_tax_id,name,nt_rpm,nt_count\n1279,2,1279,Staphylococcus,895.0,1790\n1280,1,1279,,760.0,1520\n"
            ),
            "Row 3 of empty-name.csv has no name value. Nothing was imported."
        )
    }

    /// A comma report with CRLF line ends, a doubled quote and a quoted comma reads as RFC 4180 says (FIX-CZID SWIFT SF1).
    func testCommaReportReadsCRLFLineEndsDoubledQuotesAndQuotedCommas() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-rfc4180")
        defer { TestTempDirectory.cleanup(root) }
        let reportURL = root.appendingPathComponent("rfc4180_report.csv")
        let text = "tax_id,tax_level,genus_tax_id,name,nt_rpm,nt_count\r\n"
            + "1279,2,1279,\"Staphylococcus \"\"Group A\"\", strain 1\",895.0,1790\r\n"
            + "1280,1,1279,Staphylococcus aureus,760.0,1520\r\n"
        try text.write(to: reportURL, atomically: true, encoding: .utf8)

        let parsed = try CzIdDataConverter.parseTaxonReport(at: reportURL)

        XCTAssertEqual(parsed.rows.map(\.name), ["Staphylococcus \"Group A\", strain 1", "Staphylococcus aureus"])
        XCTAssertEqual(parsed.rows.map(\.ntReadCount), [1790, 1520])
        XCTAssertEqual(parsed.rows.map(\.rank), ["genus", "species"])
    }

    /// A quoted field that runs past its line is refused in the words of a report that cannot be read (FIX-CZID SWIFT SF1).
    func testQuotedFieldThatRunsPastItsLineIsRefused() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-open-quote")
        defer { TestTempDirectory.cleanup(root) }
        let url = root.appendingPathComponent("open-quote.csv")

        XCTAssertEqual(
            try refusal(in: root, "open-quote.csv", "tax_id,tax_level,genus_tax_id,name,nt_count\n1279,2,1279,\"Staphylococcus\nGroup A\",1790\n"),
            "No parseable CZ-ID taxon report was found in \(url.path)"
        )
    }

    /// A named taxon with no rank, or a rank word the converter does not know, is a no-rank taxon (Kraken's `-`)
    /// that keeps its reads. It was written as `U`, and the kreport parser keeps one unclassified line, so every such
    /// row but the last lost its reads and the total counted them again.
    func testRowsWithNoRankKeepTheirReadsInTheTree() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-no-rank")
        defer { TestTempDirectory.cleanup(root) }
        let reportURL = root.appendingPathComponent("no_rank_report.tsv")
        try """
        sample_name\ttax_id\ttaxon_name\trank\tnt_read_count\tnt_rpm
        Sample-CZ-001\t1\troot\troot\t1200\t1000000
        Sample-CZ-001\t10239\tViruses\tno rank\t88\t73333
        Sample-CZ-001\t2697049\tSevere acute respiratory syndrome coronavirus 2\t\t42\t35000

        """.write(to: reportURL, atomically: true, encoding: .utf8)

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: root.appendingPathComponent("imported", isDirectory: true)
        )

        XCTAssertEqual(try kreportLines(converted.result.reportURL), [
            "100.00\t1200\t1200\tR\t1\troot",
            "7.33\t88\t88\t-\t10239\t  Viruses",
            "3.50\t42\t42\t-\t2697049\t  Severe acute respiratory syndrome coronavirus 2",
        ])
        XCTAssertEqual(converted.result.tree.node(taxId: 10239)?.readsClade, 88)
        XCTAssertEqual(converted.result.tree.node(taxId: 2697049)?.readsClade, 42)
        XCTAssertEqual(converted.result.tree.totalReads, 1200)
        XCTAssertEqual(converted.result.tree.unclassifiedReads, 0)
    }

    /// A report with NR count columns only is counted by them (FIX-CZID SWIFT SF2). Total 1000 / 500.0 rPM is 2,000,000
    /// reads, the genus direct count is 1000 - 400, and the root direct count is 2,000,000 - 1000.
    func testReportWithNRCountsOnlyIsCountedByThem() throws {
        let root = try TestTempDirectory.make(prefix: "czid-report-nr-only")
        defer { TestTempDirectory.cleanup(root) }
        let reportURL = root.appendingPathComponent("nr-only.csv")
        try "tax_id,tax_level,genus_tax_id,name,nr_rpm,nr_count\n1279,2,1279,Staphylococcus,500.0,1000\n1280,1,1279,Staphylococcus aureus,200.0,400\n"
            .write(to: reportURL, atomically: true, encoding: .utf8)

        let parsed = try CzIdDataConverter.parseTaxonReport(at: reportURL)

        XCTAssertEqual(parsed.rows.map(\.ntReadCount), [1000, 400])
        XCTAssertEqual(parsed.rows.map(\.nrReadCount), [1000, 400])
        XCTAssertEqual(CzIdDataConverter.kreportText(from: parsed.rows).components(separatedBy: "\n").dropLast(), [
            "100.00\t2000000\t1999000\tR\t1\troot",
            "0.05\t1000\t600\tG\t1279\t  Staphylococcus",
            "0.02\t400\t400\tS\t1280\t    Staphylococcus aureus",
        ])
    }

    /// Every CZ-ID fixture in Tests/ still parses.
    func testEveryCzIdFixtureParses() throws {
        for name in ["minimal_taxon_report.tsv", "sample_report.csv", "sample_report.tsv"] {
            XCTAssertEqual(try CzIdDataConverter.parseTaxonReport(at: sharedFixtureURL(name)).rows.isEmpty, false, name)
        }
        XCTAssertEqual(try CzIdDataConverter.parseTaxonReport(at: fixtureURL("minimal_taxon_report.tsv")).rows.count, 3)
    }

    private func refusal(in root: URL, _ name: String, _ text: String) throws -> String? {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        do {
            _ = try CzIdDataConverter.parseTaxonReport(at: url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func kreportLines(_ url: URL) throws -> [String] {
        Array(try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").dropLast())
    }

    /// `Tests/Fixtures/czid`, which the CLI suites share.
    private func sharedFixtureURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/czid", isDirectory: true)
            .appendingPathComponent(name)
    }

    private func fixtureURL(_ name: String) -> URL {
        Bundle.module.resourceURL!
            .appendingPathComponent("Fixtures/CzId", isDirectory: true)
            .appendingPathComponent(name)
    }
}
