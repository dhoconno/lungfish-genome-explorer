// PrimerSchemeStrandlessBEDTests.swift - A primer scheme whose BED file has no strand column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// PRIMER-BED-NO-STRAND-WRONG-TRIM (ruling PRB5-B, panel decision P5 row P3). iVar matches a primer at either end of a
/// read when the BED file has no strand column, so a 4- or 5-column scheme such as ARTIC's `scheme.bed` cut template
/// bases off reads near primer sites, with no words. The resolver stages a 6-column copy whose strand comes from each
/// primer's name when every strandless line has a name that gives one, and refuses the scheme in words otherwise. The
/// bundle's own `primers.bed` keeps its bytes. `PrimerSchemeStrandlessIVarConformanceTests` trims with the real iVar.
final class PrimerSchemeStrandlessBEDTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeStrandlessBEDTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Fixtures

    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Primers/
        .deletingLastPathComponent()  // LungfishWorkflowTests/
        .deletingLastPathComponent()  // Tests/
        .deletingLastPathComponent()

    /// The 218 lines of LGE's bundled ARTIC V3 scheme, 6 columns each, alternate primers (`_LEFT_alt0`) included.
    static func bundledV3Lines() throws -> [String] {
        let url = repositoryRoot.appendingPathComponent(
            "Sources/LungfishWorkflow/Resources/PrimerSchemes/ARTIC-nCoV-2019-V3.lungfishprimers/primers.bed")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    enum Shape: CaseIterable {
        case bed6, bed5Number, bed5Pool, bed4
    }

    /// `line` cut to `shape`. The pool shape is ARTIC's `scheme.bed`, with `nCoV-2019_<pool>` in column 5.
    static func cut(_ line: String, to shape: Shape) -> String {
        let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        switch shape {
        case .bed6: return line
        case .bed5Number: return columns[0..<5].joined(separator: "\t")
        case .bed5Pool: return (columns[0..<4] + ["nCoV-2019_\(columns[4])"]).joined(separator: "\t")
        case .bed4: return columns[0..<4].joined(separator: "\t")
        }
    }

    /// A bundle whose `primers.bed` is `lines` with "\n" ends, anchored to `canonical` with `equivalents`.
    func makeBundle(
        _ name: String, lines: [String], canonical: String = "MN908947.3", equivalents: [String] = []
    ) throws -> PrimerSchemeBundle {
        try Self.makeBundle(in: tempDir, name, lines: lines, canonical: canonical, equivalents: equivalents)
    }

    static func makeBundle(
        in directory: URL, _ name: String, lines: [String], canonical: String = "MN908947.3", equivalents: [String] = []
    ) throws -> PrimerSchemeBundle {
        let bundleURL = directory.appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let references = ([#"{ "accession": "\#(canonical)", "canonical": true }"#]
            + equivalents.map { #"{ "accession": "\#($0)", "canonical": false, "equivalent": true }"# })
            .joined(separator: ", ")
        let manifest = """
            {
              "schema_version": 1,
              "name": "\(name)",
              "display_name": "\(name) display",
              "reference_accessions": [\(references)],
              "primer_count": \(lines.count),
              "amplicon_count": 1,
              "source": "imported",
              "created": "2026-12-04T00:00:00Z"
            }
            """
        try Data(manifest.utf8).write(to: bundleURL.appendingPathComponent("manifest.json"))
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: bundleURL.appendingPathComponent("primers.bed"))
        try Data("# test scheme\n".utf8).write(to: bundleURL.appendingPathComponent("PROVENANCE.md"))
        return try PrimerSchemeBundle.load(from: bundleURL)
    }

    private func stagedLines(_ resolved: PrimerSchemeResolver.Resolved) throws -> [[String]] {
        try String(contentsOf: resolved.bedURL, encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    private func cleanUp(_ resolved: PrimerSchemeResolver.Resolved, of bundle: PrimerSchemeBundle) {
        if resolved.isRewritten, resolved.bedURL != bundle.bedURL {
            try? FileManager.default.removeItem(at: resolved.bedURL)
        }
    }

    static let refusalLines = [
        "# a scheme with no strand column",
        "MN908947.3\t30\t54\tamp1_LEFT",
        "MN908947.3\t385\t410\tamp1_RIGHT",
        "MN908947.3\t320\t342\tamp2_primer",
        "MN908947.3\t704\t726\tamp2_other",
    ]

    static let refusalWords = "Primer trim did not run. Primer scheme refusal display has no strand column, and primer "
        + "amp2_primer on line 4 has no direction in its name. Add + or - as column 6 of its BED file, import it as a new "
        + "primer scheme, and run the trim again."

    // MARK: - Strand from the name

    /// BIO (b) and SWIFT's unit test: the staged copy of V3 cut to 5 or 4 columns holds the BED6 strand on all 218 lines,
    /// alternate primers included, and a number in column 5. The bundle's own file keeps its bytes.
    func testAFiveOrFourColumnV3StagesEachStrandFromItsName() throws {
        let v3 = try Self.bundledV3Lines()
        XCTAssertEqual(v3.count, 218)
        for shape in [Shape.bed5Number, .bed5Pool, .bed4] {
            let bundle = try makeBundle("v3-\(shape)", lines: v3.map { Self.cut($0, to: shape) })
            let before = try Data(contentsOf: bundle.bedURL)
            let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "MN908947.3")
            defer { cleanUp(resolved, of: bundle) }

            XCTAssertTrue(resolved.isRewritten, "\(shape): a strandless scheme is staged")
            XCTAssertNotEqual(resolved.bedURL, bundle.bedURL, "\(shape)")
            let staged = try stagedLines(resolved)
            XCTAssertEqual(staged.count, 218, "\(shape)")
            for (line, bed6) in zip(staged, v3.map { $0.split(separator: "\t").map(String.init) }) {
                XCTAssertEqual(line.count, 6, "\(shape) \(line)")
                guard line.count == 6 else { continue }
                XCTAssertEqual(Array(line[0..<4]), Array(bed6[0..<4]), "\(shape): columns 1 to 4 kept")
                XCTAssertEqual(line[5], bed6[5], "\(shape): strand of \(bed6[3])")
                XCTAssertNotNil(Double(line[4]), "\(shape): column 5 of \(bed6[3]) is a number")
                if shape == .bed5Number { XCTAssertEqual(line[4], bed6[4], "a numeric column 5 is kept") }
            }
            XCTAssertEqual(try Data(contentsOf: bundle.bedURL), before, "\(shape): the bundle's primers.bed keeps its bytes")
        }
    }

    func testAnEquivalentAccessionAlsoTakesEachStrandFromItsName() throws {
        let v3 = try Self.bundledV3Lines()
        let bundle = try makeBundle("v3-equivalent", lines: v3.map { Self.cut($0, to: .bed4) }, equivalents: ["NC_045512.2"])
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "NC_045512.2")
        defer { cleanUp(resolved, of: bundle) }

        let staged = try stagedLines(resolved)
        XCTAssertEqual(staged.map { $0.first }, Array(repeating: "NC_045512.2", count: 218))
        XCTAssertEqual(staged.map { $0.count > 5 ? $0[5] : "none" }, v3.map { String($0.split(separator: "\t")[5]) })
    }

    /// BIO condition 2: a line with + or - keeps it, even where its name says otherwise. Only strandless lines change.
    func testALineWithAStrandKeepsItAndAStrandlessLineTakesItsName() throws {
        let bundle = try makeBundle("mixed", lines: [
            "MN908947.3\t30\t54\tamp1_RIGHT\t1\t+",
            "MN908947.3\t385\t410\tamp1_RIGHT\t1\t.",
            "MN908947.3\t420\t440\tamp2-fwd",
        ])
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "MN908947.3")
        defer { cleanUp(resolved, of: bundle) }

        XCTAssertTrue(resolved.isRewritten)
        XCTAssertEqual(try stagedLines(resolved), [
            ["MN908947.3", "30", "54", "amp1_RIGHT", "1", "+"],
            ["MN908947.3", "385", "410", "amp1_RIGHT", "1", "-"],
            ["MN908947.3", "420", "440", "amp2-fwd", "1", "+"],
        ])
    }

    /// The parity pin (ARCH 7): a BED6 scheme under its canonical name is the bundle's own file.
    func testASixColumnSchemeUnderItsCanonicalNameIsTheBundlesOwnFile() throws {
        let bundle = try makeBundle("v3-bed6", lines: try Self.bundledV3Lines())
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "MN908947.3")
        XCTAssertFalse(resolved.isRewritten)
        XCTAssertEqual(resolved.bedURL, bundle.bedURL)
    }

    /// The one rule the resolver and Viral Recon share: a direction word after `_` or `-`, then an optional `_<digits>`
    /// or `_alt<digits>` alternate index (BIO :155).
    func testOneRuleReadsTheDirectionAtTheEndOfAPrimerName() {
        let cases: [(String, String?, String?)] = [
            ("nCoV-2019_7_LEFT", "_LEFT", "+"), ("nCoV-2019_7_RIGHT_alt5", "_RIGHT", "-"),
            ("nCoV-2019_7_LEFT_alt0", "_LEFT", "+"), ("SARS-CoV-2_400_1_LEFT_1", "_LEFT", "+"),
            ("amp1-Forward", "-Forward", "+"), ("amp1_REVERSE", "_REVERSE", "-"), ("amp1_fwd", "_fwd", "+"),
            ("amp1-REV-2", "-REV", "-"), ("amp1_F", "_F", "+"), ("amp1_r", "_r", "-"),
            ("amp2_primer", nil, nil), ("LEFT", nil, nil), ("amp1_LEFTY", nil, nil), ("amp1_REF", nil, nil),
            ("amp1_LEFT_alt", nil, nil), ("amp1_LEFT_x1", nil, nil),
        ]
        for (name, suffix, strand) in cases {
            let direction = PrimerSchemeResolver.primerDirection(ofName: name)
            XCTAssertEqual(direction?.suffix, suffix, name)
            XCTAssertEqual(direction?.strand, strand, name)
        }
    }

    func testTheImportLineCountsTheNamesThatGiveNoDirection() throws {
        let bed = tempDir.appendingPathComponent("one.bed")
        try Data("MN908947.3\t1\t20\tamp1_LEFT\nMN908947.3\t30\t50\tamp1\n".utf8).write(to: bed)
        XCTAssertEqual(PrimerSchemeResolver.strandNotice(forBEDAt: bed), "This BED file has no strand column, and 1 primer "
            + "name does not end in a direction such as _LEFT or _RIGHT (first: amp1, line 2). Primer trim and Viral Recon "
            + "will refuse this scheme. Add + or - as column 6 and import the file as a new primer scheme.")
        try Data("MN908947.3\t1\t20\tamp1_LEFT\t1\t+\n".utf8).write(to: bed)
        XCTAssertNil(PrimerSchemeResolver.strandNotice(forBEDAt: bed))
    }

    func testATrimFromAStrandlessSchemeRecordsWhereItsDirectionsCameFrom() throws {
        let bundle = try makeBundle("v3-record", lines: try Self.bundledV3Lines().map { Self.cut($0, to: .bed4) })
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "MN908947.3")
        defer { cleanUp(resolved, of: bundle) }
        XCTAssertTrue(resolved.strandsFromNames)
        XCTAssertEqual(PrimerSchemeResolver.strandsFromNamesNote,
                       "Primer directions came from primer names, because the scheme's BED file has no strand column.")
        let bed6 = try makeBundle("v3-record6", lines: try Self.bundledV3Lines())
        XCTAssertFalse(try PrimerSchemeResolver.resolve(bundle: bed6, targetReferenceName: "MN908947.3").strandsFromNames)
    }

    // MARK: - Refusal

    func testAStrandlessNameWithNoDirectionIsRefusedWithItsLine() throws {
        let bundle = try makeBundle("refusal", lines: Self.refusalLines)
        let before = try Data(contentsOf: bundle.bedURL)
        XCTAssertThrowsError(try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "MN908947.3")) { error in
            XCTAssertEqual(error.localizedDescription, Self.refusalWords)
            if case PrimerSchemeResolver.ResolveError.ioFailure = error { XCTFail("refused as an I/O failure: \(error)") }
        }
        XCTAssertEqual(try Data(contentsOf: bundle.bedURL), before)
    }

    func testViralReconRefusesTheSameSchemeWithTheSameWords() throws {
        let bundle = try makeBundle("refusal", lines: Self.refusalLines)
        let destination = tempDir.appendingPathComponent("viralrecon-inputs", isDirectory: true)
        XCTAssertThrowsError(try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: bundle.url, referenceName: "MN908947.3", destinationDirectory: destination
        )) { error in
            XCTAssertEqual(error.localizedDescription, Self.refusalWords)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("primers/primers.bed").path))
    }

    func testBAMPrimerTrimRefusesTheSchemeBeforeAnyToolRuns() async throws {
        let bundle = try makeBundle("refusal", lines: Self.refusalLines)
        let output = tempDir.appendingPathComponent("trim/trimmed.bam")
        let request = BAMPrimerTrimRequest(
            sourceBAMURL: tempDir.appendingPathComponent("no-such-input.bam"),
            primerSchemeBundle: bundle,
            outputBAMURL: output
        )
        do {
            _ = try await BAMPrimerTrimPipeline.run(request, targetReferenceName: "MN908947.3", runner: NativeToolRunner())
            XCTFail("a strandless scheme whose name gives no direction was trimmed")
        } catch {
            XCTAssertEqual(error.localizedDescription, Self.refusalWords)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: - Viral Recon's primer FASTA

    /// A reference of 29,903 bases named MN908947.3, the same every run.
    private func syntheticReference() throws -> URL {
        var state: UInt64 = 0x2545F4914F6CDD1D
        let bases: [Character] = ["A", "C", "G", "T"]
        var sequence = ""
        sequence.reserveCapacity(29_903)
        for _ in 0..<29_903 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            sequence.append(bases[Int((state >> 33) % 4)])
        }
        let url = tempDir.appendingPathComponent("reference.fasta")
        try Data(">MN908947.3\n\(sequence)\n".utf8).write(to: url)
        return url
    }

    /// BIO (d): the primer FASTA Viral Recon derives from V3 cut to 4 columns equals the one it derives from the BED6, so
    /// each `_RIGHT` primer is reverse-complemented.
    func testViralReconDerivesTheSamePrimerFASTAFromAFourColumnV3() throws {
        let v3 = try Self.bundledV3Lines()
        let reference = try syntheticReference()
        var fastas: [String] = []
        for shape in [Shape.bed6, .bed4] {
            let bundle = try makeBundle("v3-fasta-\(shape)", lines: v3.map { Self.cut($0, to: shape) })
            let destination = tempDir.appendingPathComponent("inputs-\(shape)", isDirectory: true)
            let selection = try ViralReconPrimerStager.stage(
                primerBundleURL: bundle.url, referenceFASTAURL: reference, referenceName: "MN908947.3",
                destinationDirectory: destination)
            XCTAssertEqual(selection.leftSuffix, "_LEFT")
            XCTAssertEqual(selection.rightSuffix, "_RIGHT")
            fastas.append(try String(contentsOf: try XCTUnwrap(selection.fastaURL), encoding: .utf8))
        }
        XCTAssertEqual(fastas[1], fastas[0])
    }
}
