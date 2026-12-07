// AffectedResultsOriginExtractionTests.swift - The affected row of an extraction of a feature across the origin (C-TOPO-AFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane C-TOPO-AFF (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), ruling R-BIO Q-B4 and binds 6 and 7.
/// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX: up to 18076 a feature of ascending parts, one at the first base and one at the last
/// base of a circular record, which a GFF3 or BED import stores with no location text, was read as the box from its lowest
/// to its highest base (Concatenate off) or as its parts in the stored order (Concatenate on). The region alone does not
/// name the fault, since the same words read right on a linear record. A record shows the row when it names a feature of a
/// source bundle, its region parts ascend in the listed order and touch the first and the last base of the source record,
/// and that record reads circular through `BundleManifest.isCircularRecord`. Parts that go back in the listed order were
/// read in order or refused with words by those builds, so they match nothing.
///
/// The new kind is read through the rows of `.sequenceExtractionBundle`, so these tests build where it does not exist yet.
final class AffectedResultsOriginExtractionTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let rowID = "CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX"
    private let bundleRowID = "EXTRACT-SAME-SITE-DEDUP"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("topoaff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A source bundle of one record `topo` of 5,000 bases. Its Record group keeps `topology`, as a GenBank download writes
    /// it, or none when `topology` is nil. The reader needs the manifest only.
    private func makeSource(_ topology: String?, name: String = "Source") throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try BundleManifest(
            formatVersion: "1.0", name: name, identifier: "org.lungfish.tests.\(name)",
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 5000,
                chromosomes: [ChromosomeInfo(name: "topo", length: 5000, offset: 6, lineBases: 5000, lineWidth: 5001)]
            ),
            metadata: topology.map { [MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: $0)])] },
            recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    /// The record of `lungfish extract sequence --bundle` from `source` for `region`, with the build `app`. `feature` holds
    /// the words after `--bundle` that name the feature, as the typed command writes them.
    private func record(
        source: URL, region: String, feature: [String] = ["--feature-name", "geneA", "--feature-type", "gene"],
        app: String = "Lungfish 2026.11.25 (18076)", workflow: String = Name.extractSequence
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: ["source_bundle": .file(source)])
        envelope.argv = ["lungfish-cli", "extract", "sequence", source.path, region, "--bundle"] + feature
            + ["-o", root.appendingPathComponent("Out.lungfishref").path]
        return envelope
    }

    /// The ids of the rows the record shows under the kind it names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testAnOldExtractionOfAFeatureAcrossTheOriginShowsTheRow() throws {
        let source = try makeSource("circular")
        let ids = shown(record(source: source, region: "topo:1-10,4990-5000"))
        XCTAssertTrue(ids.contains(rowID), "ascending parts at both ends of a circular source: \(ids)")
        // EXTRACT-SAME-SITE-DEDUP ends at 14223, so a record of that build holds both rows.
        let older = shown(record(source: source, region: "topo:1-10,4990-5000", app: "Lungfish 2026.11.16 (14223)"))
        XCTAssertTrue(older.contains(rowID) && older.contains(bundleRowID), "the bundle's rows still show beside it: \(older)")
    }

    /// The app's New Bundle runs the command (`ViewerViewController+Extraction.swift:522`), so its record is the command's
    /// own, with the argv `SequenceExtractionPipeline.cliArguments` writes: one `--feature-name=` word and the JSON events.
    func testTheAppsNewBundleRecordOfAFeatureAcrossTheOriginShowsTheRow() throws {
        let source = try makeSource("circular")
        let appArgv = SequenceExtractionPipeline.cliArguments(
            source: .annotation(SequenceAnnotation(
                type: .gene, name: "geneA", chromosome: "topo",
                intervals: [AnnotationInterval(start: 0, end: 10), AnnotationInterval(start: 4989, end: 5000)], strand: .forward
            )),
            flank5Prime: 0, flank3Prime: 0, reverseComplement: false, concatenateExons: true, sourceBundleURL: source,
            bundleName: nil, sampleFilter: nil, outputBundleURL: root.appendingPathComponent("Out.lungfishref")
        )
        var envelope = record(source: source, region: "topo:1-10,4990-5000")
        envelope.argv = ["/Applications/Lungfish.app/Contents/MacOS/lungfish-cli"] + appArgv
        XCTAssertTrue(appArgv.contains("--feature-name=geneA"), "the app writes the feature as one word")
        XCTAssertTrue(shown(envelope).contains(rowID), "the app's record: \(shown(envelope))")
    }

    func testThreePartsAndAMinusStrandFeatureShowTheRowToo() throws {
        let source = try makeSource("circular")
        let three = shown(record(source: source, region: "topo:1-10,100-200,4990-5000"))
        XCTAssertTrue(three.contains(rowID), "three ascending parts were read wrong too, and the fixed build refuses them")
        let minus = shown(record(
            source: source, region: "topo:1-10,4990-5000",
            feature: ["--feature-name", "geneA", "--feature-type", "gene", "--strand", "-", "--concatenate-exons"]
        ))
        XCTAssertTrue(minus.contains(rowID), "a minus-strand feature of ascending parts was read as the box too")
    }

    func testAnOldExtractionFromALinearSourceShowsNoRow() throws {
        let region = "topo:1-10,4990-5000"
        for (name, topology) in [("a linear record", "linear"), ("a bundle that keeps no topology", nil)] as [(String, String?)] {
            let source = try makeSource(topology, name: "Linear")
            XCTAssertFalse(shown(record(source: source, region: region)).contains(rowID), name)
            // A record of 14223, which EXTRACT-SAME-SITE-DEDUP holds, keeps that row and shows no new one.
            let ids = shown(record(source: source, region: region, app: "Lungfish 2026.11.16 (14223)"))
            XCTAssertFalse(ids.contains(rowID), "\(name) at 14223: \(ids)")
            XCTAssertTrue(ids.contains(bundleRowID), "\(name) keeps the rows of the extraction bundle: \(ids)")
        }
        let gone = root.appendingPathComponent("Gone.lungfishref", isDirectory: true)
        XCTAssertFalse(shown(record(source: gone, region: region)).contains(rowID), "a source that cannot be read shows no row")
    }

    func testOnlyAscendingPartsAtBothEndsOfACircularSourceMatch() throws {
        let source = try makeSource("circular")
        let none: [(String, String)] = [
            ("parts that go back, which those builds read in order", "topo:4990-5000,1-10"),
            ("a first part that starts after base 1", "topo:2-10,4990-5000"),
            ("no part at the last base", "topo:1-10,4980-4999"),
            ("one part", "topo:1-5000"),
            ("a part that is not a pair of numbers", "topo:1-10,4990"),
        ]
        for (name, region) in none {
            XCTAssertFalse(shown(record(source: source, region: region)).contains(rowID), name)
        }
        XCTAssertFalse(
            shown(record(source: source, region: "topo:1-10,4990-5000", feature: [])).contains(rowID),
            "a record that names no feature holds only a region, which the same words read right on a linear record"
        )
        var window = record(source: source, region: "topo:1-10,4990-5000", workflow: Name.guiSequenceExtraction)
        window.argv = ["lungfish-cli", "sequence", "extract-bundle", "--source-bundle", source.path, "--chromosome", "topo",
                       "--start", "0", "--end", "5000"]
        XCTAssertFalse(shown(window).contains(rowID), "the window's own route names no feature and no part")
    }

    func testAnExtractionMadeAfterTheFixShowsNoRow() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertNil(row.firstBuild, "every older build read ascending parts as the box")
        XCTAssertEqual(row.lastBuild, 18076, "Preview 2026.11.25 is the last published build without the fix")
        XCTAssertEqual(row.fixCommit, "b5c66d33b")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["b5c66d33b"], 18114)
        XCTAssertTrue(row.holds(build: 18076))
        XCTAssertFalse(row.holds(build: 18077))
        XCTAssertTrue(row.mayHold(build: 18113), "a candidate packaged before the fix still lacks it")
        XCTAssertFalse(row.mayHold(build: 18114), "the build of the fix commit holds it")
        let source = try makeSource("circular")
        XCTAssertFalse(
            shown(record(source: source, region: "topo:1-10,4990-5000", app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
            "a build after the last published release"
        )
        XCTAssertTrue(
            shown(record(source: source, region: "topo:1-10,4990-5000", app: "Lungfish 2026.11.16 (14223)")).contains(rowID),
            "firstBuild is nil, so an older build shows it too"
        )
    }

    func testTheRowNamesItsWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.sentence, "If this result holds a feature that crosses the origin of a circular sequence, with its parts "
            + "stored in order from the first base to the last as a GFF3 or BED file keeps them, the version that made it took "
            + "the bases from the feature's lowest to its highest coordinate, or its parts in the wrong order, instead of "
            + "across the origin.")
        XCTAssertEqual(row.whatToDo, "Extract the feature again with this version, which reads it across the origin, or stops "
            + "with words when the file does not say which of three or more parts comes first.")
    }
}
