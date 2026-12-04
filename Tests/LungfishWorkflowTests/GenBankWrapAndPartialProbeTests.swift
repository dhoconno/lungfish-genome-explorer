// GenBankWrapAndPartialProbeTests.swift - probes of lane PA1 (backlog zero 2026-11-29)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// The GenBank probes of lane PA1: GENBANK-COMPLEMENT-WRAP-ACCESSOR-ORDER (a minus span written `complement(16..5)` on a
/// circular record) and GENBANK-EXPORT-DROPS-PARTIAL-MARKS (a bundle's GenBank export of partial and `order()` features).
///
/// Expected bases follow the INSDC reading (`docs/formats/genbank-locations.md`): on a circular record of 20 bases the
/// span `16..5` is `join(16..20,1..5)`, so `complement(16..5)` is `complement(join(16..20,1..5))`, whose reading order
/// is c1..5 then c16..20.
final class GenBankWrapAndPartialProbeTests: XCTestCase {
    /// Lane STR's 20-base circular record (`GenBankLocationModelTests.circular`): 1..5 is TTTCA and 16..20 is TACCA.
    private static let circular = "TTTCATGGGGGGGGTTACCA"
    /// A 30-base linear record (`GenBankLocationModelTests.linear`).
    private static let linear = "ACGGATCCTTAGCATGCAAGTCCGATTGCA"

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-wrap-partial-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - GENBANK-COMPLEMENT-WRAP-ACCESSOR-ORDER

    /// `complement(16..5)` is `complement(join(16..20,1..5))`: its parts read c1..5 then c16..20, and Copy as FASTA gives
    /// RC(1..5) TGAAA then RC(16..20) TGGTA, as case 1 gives for the join form.
    func testAMinusReversedSpanAcrossTheOriginReadsFivePrimeToThreePrime() throws {
        let joined = try readFeatures([("mRNA", "complement(join(16..20,1..5))", [])], circular: true)[0]
        XCTAssertEqual(copyAsFASTA(joined, from: Self.circular), "TGAAATGGTA")

        let feature = try readFeatures([("mRNA", "complement(16..5)", [])], circular: true)[0]
        XCTAssertEqual(feature.readingOrderIntervals.map(\.start), [0, 15])
        XCTAssertEqual(copyAsFASTA(feature, from: Self.circular), "TGAAATGGTA")
    }

    /// The minus CDS `complement(16..5)` with `/codon_start=1` codes TGAAATGGTA from its 5' part 1..5: TGA AAT GGT, `*NG`.
    /// Read from 16..20 first it would give TGG TAT GAA, `WYE`.
    func testAMinusReversedSpanCDSAcrossTheOriginTranslatesFromItsFivePrimePart() throws {
        let cds = try readFeatures([("CDS", "complement(16..5)", ["/codon_start=1"])], circular: true)[0]
        XCTAssertEqual(translate(cds, from: Self.circular), "*NG")
    }

    /// On a bundle the database row of `complement(16..5)` reloads in stored order and reads as the record read from
    /// GenBank does.
    @MainActor
    func testAReloadedMinusReversedSpanAcrossTheOriginReadsFivePrimeToThreePrime() async throws {
        let url = try writeRecord([("CDS", "complement(16..5)", ["/codon_start=1"])], circular: true)
        let reloaded = try await databaseAnnotations(of: url)
        XCTAssertEqual(reloaded.count, 1)
        let cds = try XCTUnwrap(reloaded.first)
        XCTAssertEqual(copyAsFASTA(cds, from: Self.circular), "TGAAATGGTA")
        XCTAssertEqual(translate(cds, from: Self.circular), "*NG")
    }

    /// A plus `16..5` keeps its stored order, 16..20 then 1..5 (TACCA TTTCA), and a minus join that does not wrap reads
    /// c8..14 then c2..5 (CCCCCCC TGAA), as before the reversed-span fix.
    func testAPlusReversedSpanAndANonWrappingMinusJoinKeepTheirReadingOrder() throws {
        let plus = try readFeatures([("mRNA", "16..5", [])], circular: true)[0]
        XCTAssertEqual(plus.readingOrderIntervals.map(\.start), [15, 0])
        XCTAssertEqual(copyAsFASTA(plus, from: Self.circular), "TACCATTTCA")
        let minus = try readFeatures([("mRNA", "complement(join(2..5,8..14))", [])], circular: true)[0]
        XCTAssertEqual(minus.readingOrderIntervals.map(\.start), [7, 1])
        XCTAssertEqual(copyAsFASTA(minus, from: Self.circular), "CCCCCCCTGAA")
    }

    // MARK: - GENBANK-EXPORT-DROPS-PARTIAL-MARKS

    /// A CDS partial at its 5' end, a two-part CDS partial at both ends, a minus CDS partial at its 5' end, and an
    /// `order()` feature, each on the linear record.
    private static let partialFeatures: [(String, String, [String])] = [
        ("CDS", "<1..12", ["/codon_start=1"]),
        ("CDS", "join(<2..5,8..>14)", ["/codon_start=1"]),
        ("CDS", "complement(18..>27)", ["/codon_start=1"]),
        ("misc_feature", "order(2..5,8..14)", []),
    ]

    /// The control: a record read from GenBank and written back keeps each location text.
    func testAGenBankRecordWrittenBackKeepsItsPartialMarksAndOrder() throws {
        let read = try readFeatures(Self.partialFeatures, circular: false)
        XCTAssertEqual(try exportedLocations(read), Self.partialFeatures.map(\.1).sorted())
    }

    /// The probe: a reference bundle's GenBank export (`lungfish-cli convert <bundle> --to-format genbank
    /// --include-annotations`, which the app's Export Sequences runs) writes the features its annotation database
    /// reloads. Each keeps its location text: a partial CDS stays partial and `order()` stays `order()`.
    @MainActor
    func testABundleGenBankExportKeepsPartialMarksAndOrder() async throws {
        let url = try writeRecord(Self.partialFeatures, circular: false)
        let reloaded = try await databaseAnnotations(of: url)
        XCTAssertEqual(reloaded.count, Self.partialFeatures.count)
        XCTAssertEqual(try exportedLocations(reloaded), Self.partialFeatures.map(\.1).sorted())
    }

    // MARK: - Helpers

    /// The location of each feature line other than the source that `GenBankWriter` prints for `annotations` on the
    /// linear record, as `ConvertCommand` builds the record, sorted.
    private func exportedLocations(_ annotations: [SequenceAnnotation]) throws -> [String] {
        let record = GenBankRecord(
            sequence: try Sequence(name: "LIN", alphabet: .dna, bases: Self.linear),
            annotations: annotations,
            locus: LocusInfo(name: "LIN", length: Self.linear.count, moleculeType: .dna, topology: .linear, date: "01-JAN-2024")
        )
        let text = GenBankWriter(url: URL(fileURLWithPath: "/dev/null")).format(record)
        return text.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("     "), line.count > 21, line.dropFirst(5).first != " ",
                  line.dropFirst(5).prefix(16).trimmingCharacters(in: .whitespaces) != "source" else { return nil }
            return String(line.dropFirst(21))
        }.sorted()
    }

    private static func bases(_ sequence: String, _ start: Int, _ end: Int) -> String? {
        guard start >= 0, start <= end, end <= sequence.count else { return nil }
        return String(sequence.dropFirst(start).prefix(end - start))
    }

    /// The bases of the request the app's Copy as FASTA builds for a circular bundle.
    private func copyAsFASTA(_ feature: SequenceAnnotation, from sequence: String) -> String? {
        let request = ExtractionRequest.defaultAnnotationRequest(for: feature)
        return try? SequenceExtractor.extract(
            request: ExtractionRequest(
                source: request.source, flank5Prime: request.flank5Prime, flank3Prime: request.flank3Prime,
                reverseComplement: request.reverseComplement, concatenateExons: request.concatenateExons, isCircular: true
            ),
            sequenceProvider: { _, start, end in Self.bases(sequence, start, end) },
            chromosomeLength: sequence.count
        ).nucleotideSequence
    }

    private func translate(_ cds: SequenceAnnotation, from sequence: String) -> String? {
        TranslationEngine.translateCDS(
            annotation: cds, sequenceProvider: { start, end in Self.bases(sequence, start, end) }
        )?.protein
    }

    /// Writes a GenBank record of `features` (key, location, qualifier lines) over `circular` or `linear`.
    private func writeRecord(_ features: [(String, String, [String])], circular: Bool) throws -> URL {
        let sequence = circular ? Self.circular : Self.linear
        let name = circular ? "CIRC" : "LIN"
        let topology = circular ? "circular" : "linear  "
        var lines = [
            "LOCUS       \(name)                    \(sequence.count) bp    DNA     \(topology) UNK 01-JAN-2024",
            "DEFINITION  GenBank probe fixture.",
            "ACCESSION   \(name)",
            "VERSION     \(name).1",
            "FEATURES             Location/Qualifiers",
            "     source          1..\(sequence.count)",
            "                     /organism=\"synthetic construct\"",
        ]
        for (index, feature) in features.enumerated() {
            lines.append("     " + feature.0.padding(toLength: 16, withPad: " ", startingAt: 0) + feature.1)
            lines.append("                     /gene=\"part\(index + 1)\"")
            lines += feature.2.map { "                     " + $0 }
        }
        lines += ["ORIGIN", "        1 \(sequence.lowercased())", "//", ""]
        let url = folder.appendingPathComponent("\(UUID().uuidString).gb")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The features other than the source, as `GenBankReader` reads them from the file.
    private func readFeatures(_ features: [(String, String, [String])], circular: Bool) throws -> [SequenceAnnotation] {
        let url = try writeRecord(features, circular: circular)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        return record.annotations.filter { $0.type != .source }
    }

    /// The features other than the source as a reference bundle reloads them: the bundle import's BED12 rows, its
    /// annotation database, and `AnnotationDatabaseRecord.toAnnotation()`, in file order.
    @MainActor
    private func databaseAnnotations(of genBank: URL) async throws -> [SequenceAnnotation] {
        let bed = folder.appendingPathComponent("\(UUID().uuidString).bed")
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: genBank, to: bed)
        let databaseURL = folder.appendingPathComponent("\(UUID().uuidString).db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL).query(limit: Int.max)
            .map { $0.toAnnotation() }
            .filter { $0.type != .source }
            .sorted { ($0.qualifier("gene") ?? "") < ($1.qualifier("gene") ?? "") }
    }
}
