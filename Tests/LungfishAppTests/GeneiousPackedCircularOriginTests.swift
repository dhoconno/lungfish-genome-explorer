// GeneiousPackedCircularOriginTests.swift - a packed circular Geneious sequence keeps a feature across its origin
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE (S1, BIO). A Geneious sequence list that keeps its residues packed in
/// `fileData.N` files gave its records no topology, so a feature across the origin of a circular sequence, which Geneious
/// writes with a `maximumIndex` past the sequence's end, was cut at the end by the bundle with no words. A packed record
/// keeps its circular flag where an inline one does, in the sequence's own `fields/isCircular`, and the `fileData.N`
/// header holds only the encoding, the length and the bases. The import now reads that flag, cuts such a feature at the
/// origin into two parts by the rule lane C-CLIP gives a GFF3 or BED feature, and warns, naming the feature, when it cuts
/// a feature at the end of a sequence that is not marked circular or that it cannot place across the origin.
///
/// The bundle step is a stand-in that writes the manifest with each record's length and no tools, and the annotation
/// step is the real one (`ReferenceBundleAnnotationImportService`), so each test reads back the rows the bundle stores.
final class GeneiousPackedCircularOriginTests: XCTestCase {
    static let bases = "ATGCCCAAAGGGTTTCCCGA"  // 20 bp, the circular plasmid of GeneiousInlineSequenceImportTests

    // MARK: - A packed circular sequence

    func testAPackedCircularSequenceStoresAFeatureAcrossTheOriginAsTwoPartsOfOneFeature() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "CDS", name: "codon", intervals: [(1, 3)], direction: "leftToRight"),
                Feature(type: "promoter", name: "T7", intervals: [(18, 23)], direction: "leftToRight"),
            ]),
        ])

        XCTAssertEqual(imported.rows, [
            ["pCirc", "CDS", "1", "3", "+"],
            ["pCirc", "promoter", "18", "20", "+"],
            ["pCirc", "promoter", "1", "3", "+"],
        ], "The promoter 18..23 on 20 bases runs 18..20 and then 1..3, as one feature in two parts.")
        XCTAssertEqual(imported.warnings, [], "Nothing was cut, so nothing warns.")
        XCTAssertEqual(imported.topology, ["pCirc": "circular"])
        XCTAssertEqual(imported.recordTopology, "circular")

        let stored = try record("T7", in: imported.bundleURL)
        XCTAssertEqual([stored.start, stored.end], [0, 20])
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["3,3", "0,17"], "two parts, 1..3 and 18..20")
        let codon = try record("codon", in: imported.bundleURL)
        XCTAssertEqual([codon.start, codon.end], [0, 3])

        let manifest = try BundleManifest.load(from: imported.bundleURL)
        let extracted = try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(
                for: stored.toAnnotation(),
                isCircular: manifest.isCircularRecord(named: "pCirc", inBundleAt: imported.bundleURL)
            ),
            sequenceProvider: Self.provider,
            chromosomeLength: Self.bases.count
        )
        XCTAssertEqual(extracted.nucleotideSequence, "CGAATG", "bases 18..20 and then 1..3, across the origin")
    }

    /// A minus-strand feature across the origin is written in two parts on the minus strand, stored as one row of two blocks,
    /// and reads as the reverse complement of its bases across the origin.
    func testAMinusStrandFeatureAcrossTheOriginReadsAsTheReverseComplementAcrossIt() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "promoter", name: "T7r", intervals: [(18, 23)], direction: "rightToLeft"),
            ]),
        ])

        XCTAssertEqual(imported.rows, [["pCirc", "promoter", "18", "20", "-"], ["pCirc", "promoter", "1", "3", "-"]])
        let stored = try record("T7r", in: imported.bundleURL)
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["3,3", "0,17"])
        let manifest = try BundleManifest.load(from: imported.bundleURL)
        let extracted = try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(
                for: stored.toAnnotation(),
                isCircular: manifest.isCircularRecord(named: "pCirc", inBundleAt: imported.bundleURL)
            ),
            sequenceProvider: Self.provider,
            chromosomeLength: Self.bases.count
        )
        XCTAssertEqual(extracted.nucleotideSequence, "CATTCG", "the reverse complement of bases 18..20 and then 1..3, CGAATG")
    }

    /// C-CLIP's rule: a feature whose part moved across the origin would reach the part that stays has no reading across
    /// the origin, so the bundle cuts it at the end and the import says so.
    func testAFeatureThatCannotBePlacedAcrossTheOriginOfACircularSequenceIsCutWithWordsThatNameIt() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "misc_feature", name: "long", intervals: [(5, 30)], direction: "leftToRight"),
            ]),
        ])

        XCTAssertEqual(imported.rows, [["pCirc", "misc_feature", "5", "30", "+"]])
        XCTAssertEqual(imported.warnings, [
            "Feature \"long\" (misc_feature) on pCirc ends at base 30, past the end of the sequence at base 20, so its "
                + "last 10 bases were left out. The sequence is circular, but the feature does not fit once around it, or its "
                + "parts do not meet at the origin, so it cannot run across the origin. Check the feature's position in Geneious.",
        ])
        let stored = try record("long", in: imported.bundleURL)
        XCTAssertEqual([stored.start, stored.end], [4, 20])
    }

    /// C-CLIP's review B1. Parts that stay and parts that move across the origin must meet there, the moved ones from base 1
    /// and the staying ones to the last base, since the stored parts keep no order across it and the topology reader takes
    /// them ascending. A spliced feature with the origin inside its intron has no such reading, so it is kept as written, cut
    /// by the bundle and named in the words. A spliced feature whose parts do meet is still placed across the origin.
    func testASplicedFeatureWhosePartsDoNotMeetAtTheOriginIsCutWithWordsAndOneWhosePartsMeetIsPlaced() async throws {
        let apart = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "CDS", name: "intron", intervals: [(10, 15), (22, 24)], direction: "leftToRight"),
            ]),
        ])
        XCTAssertEqual(apart.rows, [["pCirc", "CDS", "10", "15", "+"], ["pCirc", "CDS", "22", "24", "+"]], "kept as written")
        XCTAssertEqual(apart.warnings, [
            "Feature \"intron\" (CDS) on pCirc ends at base 24, past the end of the sequence at base 20, so its last 3 bases "
                + "were left out. The sequence is circular, but the feature does not fit once around it, or its parts do not "
                + "meet at the origin, so it cannot run across the origin. Check the feature's position in Geneious.",
        ])

        let met = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "CDS", name: "joined", intervals: [(15, 20), (21, 23)], direction: "leftToRight"),
            ]),
        ])
        XCTAssertEqual(met.rows, [["pCirc", "CDS", "15", "20", "+"], ["pCirc", "CDS", "1", "3", "+"]], "parts that meet are placed")
        XCTAssertEqual(met.warnings, [])
    }

    // MARK: - A packed sequence that is not marked circular

    func testAPackedSequenceWithNoCircularFlagWarnsThatTheFeaturePastItsEndMayMissItsPartAcrossTheOrigin() async throws {
        let imported = try await importPacked([
            Packed(name: "pNone", circular: nil, features: [
                Feature(type: "promoter", name: "T7", intervals: [(18, 23)], direction: "leftToRight"),
            ]),
        ])

        XCTAssertEqual(imported.rows, [["pNone", "promoter", "18", "23", "+"]], "kept as written")
        XCTAssertEqual(imported.topology, [:], "A record with no flag has no known topology.")
        XCTAssertNil(imported.recordTopology)
        XCTAssertEqual(imported.warnings, [Self.notMarkedCircularWords("T7", "promoter", "pNone", end: 23, leftOut: 3)])
        let stored = try record("T7", in: imported.bundleURL)
        XCTAssertEqual([stored.start, stored.end], [17, 20], "The bundle cut it at the end of the sequence.")
    }

    /// As C-CLIP's bundle warnings do, the words name the first five features and count the rest.
    func testTheWordsNameFiveFeaturesPastTheEndAndCountTheRest() async throws {
        let features = (1...7).map { index in
            Feature(type: "misc_feature", name: "f\(index)", intervals: [(19, 20 + index)], direction: "none")
        }
        let imported = try await importPacked([Packed(name: "pLin", circular: false, features: features)])

        XCTAssertEqual(imported.topology, ["pLin": "linear"], "A packed record marked linear says so.")
        XCTAssertEqual(imported.recordTopology, "linear")
        XCTAssertEqual(imported.warnings, (1...5).map { index in
            Self.notMarkedCircularWords("f\(index)", "misc_feature", "pLin", end: 20 + index, leftOut: index)
        } + ["For 2 more features that end past the end of their sequence, the bases past the end were left out too."],
            "The import lists its warnings sorted, and the count sorts after the five it names.")
    }

    static func notMarkedCircularWords(_ name: String, _ type: String, _ sequence: String, end: Int, leftOut: Int) -> String {
        let lost = leftOut == 1 ? "its last base was" : "its last \(leftOut) bases were"
        return "Feature \"\(name)\" (\(type)) on \(sequence) ends at base \(end), past the end of the sequence at base 20, "
            + "so \(lost) left out. The Geneious export does not mark this sequence as circular. If it is circular, those "
            + "bases lie across the origin. Export the sequence from Geneious as GenBank and import that file to keep them."
    }

    // MARK: - Rows that do not cross the end stay as they were

    /// Guard, green at the base: the GFF3 of linear records, of a record with no flag and of features inside a circular
    /// record is byte-equal to the text the import wrote before this change.
    func testTheRowsOfLinearRecordsAndOfFeaturesInsideTheRecordAreUnchanged() async throws {
        let imported = try await importPacked([
            Packed(name: "pLin", circular: false, features: [
                Feature(type: "CDS", name: "start", intervals: [(5, 7)], direction: "leftToRight"),
                Feature(type: "gene", name: "split", intervals: [(1, 2), (9, 12)], direction: "rightToLeft"),
            ]),
            Packed(name: "pNone", circular: nil, features: [
                Feature(type: "misc_feature", name: "inside", intervals: [(2, 20)], direction: "none"),
            ]),
            Packed(name: "pCirc", circular: true, features: [
                Feature(type: "CDS", name: "codon", intervals: [(1, 3)], direction: "leftToRight"),
                Feature(type: "rep_origin", name: "ori", intervals: [(1, 4), (17, 20)], direction: "none"),
            ]),
        ])

        XCTAssertEqual(imported.gff3, """
        ##gff-version 3
        pLin\tGeneious\tCDS\t5\t7\t.\t+\t.\tID=geneious-1;Name=start;modified_by=lab
        pLin\tGeneious\tgene\t1\t2\t.\t-\t.\tID=geneious-2;part=1;Name=split;modified_by=lab
        pLin\tGeneious\tgene\t9\t12\t.\t-\t.\tID=geneious-2;part=2;Name=split;modified_by=lab
        pNone\tGeneious\tmisc_feature\t2\t20\t.\t.\t.\tID=geneious-3;Name=inside;modified_by=lab
        pCirc\tGeneious\tCDS\t1\t3\t.\t+\t.\tID=geneious-4;Name=codon;modified_by=lab
        pCirc\tGeneious\trep_origin\t1\t4\t.\t.\t.\tID=geneious-5;part=1;Name=ori;modified_by=lab
        pCirc\tGeneious\trep_origin\t17\t20\t.\t.\t.\tID=geneious-5;part=2;Name=ori;modified_by=lab

        """)
        XCTAssertEqual(imported.warnings, [])
    }

    // MARK: - A bundle of several sequences keeps each sequence's topology in the group `Sequence topology`

    /// GENEIOUS-MULTI-RECORD-TOPOLOGY-UNREAD (S1, BIO). `BundleManifest.isCircularRecord`, the one reader of a record's
    /// topology for every extraction route, took the Record group of a bundle of one record and then a GenBank record
    /// store. A Geneious bundle of several sequences has neither, so it read every record as linear and gave a feature
    /// stored across the origin as the whole record. The import keeps each known topology in the group `Sequence
    /// topology`, one item to a sequence labelled by the sequence's name in the bundle, and the reader now reads it.
    func testTwoCircularSequencesEachExtractAFeatureAcrossTheOriginOfTheirOwn() async throws {
        let imported = try await importPacked([
            Packed(name: "pCircA", circular: true, features: [Self.t7("T7a")]),
            Packed(name: "pCircB", circular: true, features: [Self.t7("T7b")]),
        ])

        XCTAssertEqual(imported.topology, ["pCircA": "circular", "pCircB": "circular"])
        XCTAssertEqual(imported.warnings, [])
        XCTAssertEqual(try extract("T7a", onRecord: "pCircA", in: imported.bundleURL), "CGAATG", "bases 18..20, then 1..3")
        XCTAssertEqual(try extract("T7b", onRecord: "pCircB", in: imported.bundleURL), "CGAATG", "the second record too")
    }

    /// Review C-GENEIOUS-2 Q4 (a). Two circular records of one packed list, one named with a space and one repeating that
    /// name, so the bundle holds `pCirc_two` and `pCirc_two_2`. The group's labels are the names of the bundle's chromosomes,
    /// and the feature of each record extracts across the origin through the one reader.
    func testTwoCircularRecordsOfASpacedAndARepeatedNameAreReadUnderTheNamesOfTheBundle() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc two", circular: true, features: [Self.t7("T7a")]),
            Packed(name: "pCirc two", circular: true, features: [Self.t7("T7b")]),
        ])

        XCTAssertEqual(imported.topology, ["pCirc_two": "circular", "pCirc_two_2": "circular"],
                       "A name with a space is made one word, and a repeat of it takes a number.")
        XCTAssertFalse(imported.warnings.contains { $0.hasPrefix("Feature ") }, "Nothing was cut.")
        let manifest = try BundleManifest.load(from: imported.bundleURL)
        let chromosomes = try XCTUnwrap(manifest.genome).chromosomes.map(\.name)
        XCTAssertEqual(chromosomes, ["pCirc_two", "pCirc_two_2"])
        XCTAssertEqual(
            try XCTUnwrap(manifest.metadata?.first { $0.name == "Sequence topology" }).items.map(\.label), chromosomes,
            "The group's labels are the names of the bundle's chromosomes."
        )
        XCTAssertEqual(try extract("T7a", onRecord: "pCirc_two", in: imported.bundleURL), "CGAATG", "bases 18..20, then 1..3")
        XCTAssertEqual(try extract("T7b", onRecord: "pCirc_two_2", in: imported.bundleURL), "CGAATG", "the repeat of the name")
    }

    /// One circular and one linear record: each is read by its own flag, so the linear record's two parts at its ends
    /// still span the record (`ExtractTopologyAllRoutesTests`) while the circular record's promoter crosses its origin.
    func testAMixedPairReadsTheCircularRecordAsCircularAndTheLinearRecordAsLinear() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [Self.t7("T7")]),
            Packed(name: "pLin", circular: false, features: [
                Feature(type: "gene", name: "ends", intervals: [(1, 4), (17, 20)], direction: "none"),
            ]),
        ])

        XCTAssertEqual(imported.topology, ["pCirc": "circular", "pLin": "linear"])
        XCTAssertNil(imported.recordTopology, "The two differ, so the Record group is left out.")
        XCTAssertEqual(try extract("T7", onRecord: "pCirc", in: imported.bundleURL), "CGAATG")
        XCTAssertEqual(try extract("ends", onRecord: "pLin", in: imported.bundleURL), Self.bases,
                       "On a linear record the two parts at its ends span the record.")
    }

    /// A record the group has no item for reads linear: a sequence whose export carries no flag, and a name the bundle
    /// does not have, which no item can name either.
    func testARecordWithNoItemInTheGroupReadsLinear() async throws {
        let imported = try await importPacked([
            Packed(name: "pCirc", circular: true, features: [Self.t7("T7")]),
            Packed(name: "pNone", circular: nil, features: [Self.t7("T7none")]),
        ])

        XCTAssertEqual(imported.topology, ["pCirc": "circular"], "A sequence with no flag has no item.")
        let manifest = try BundleManifest.load(from: imported.bundleURL)
        XCTAssertTrue(manifest.isCircularRecord(named: "pCirc", inBundleAt: imported.bundleURL))
        XCTAssertFalse(manifest.isCircularRecord(named: "pNone", inBundleAt: imported.bundleURL), "no item, so linear")
        XCTAssertFalse(manifest.isCircularRecord(named: "absent", inBundleAt: imported.bundleURL), "a name the bundle lacks")
    }

    /// A repeated Geneious name is imported under a numbered one (`uniqueSequenceNames`), and the group's labels are those
    /// names. Here the bundle's names come from the FASTA headers as written, which `testTheTopologyLabelsAreTheChromosome
    /// NamesOfABundleTheRealBuilderMakes` checks against the real builder's.
    func testASequenceRenamedForARepeatedNameIsReadUnderItsNewName() async throws {
        let imported = try await importPacked([
            Packed(name: "pRep", circular: false, features: []),
            Packed(name: "pRep", circular: true, features: [Self.t7("T7")]),
        ])

        XCTAssertEqual(imported.topology, ["pRep": "linear", "pRep_2": "circular"])
        let manifest = try BundleManifest.load(from: imported.bundleURL)
        XCTAssertEqual(try XCTUnwrap(manifest.genome).chromosomes.map(\.name), ["pRep", "pRep_2"])
        XCTAssertFalse(manifest.isCircularRecord(named: "pRep", inBundleAt: imported.bundleURL))
        XCTAssertTrue(manifest.isCircularRecord(named: "pRep_2", inBundleAt: imported.bundleURL))
        XCTAssertEqual(try extract("T7", onRecord: "pRep_2", in: imported.bundleURL), "CGAATG")
    }

    /// The labels the import writes are `uniqueSequenceNames`, and the reader matches a label to a chromosome name, so
    /// the two must be one set of names. This runs the real reference import (skipped without the native bundle tools)
    /// on names with spaces and on repeats, where a repeat skips the number a later name already holds (`A_b_2`).
    func testTheTopologyLabelsAreTheChromosomeNamesOfABundleTheRealBuilderMakes() async throws {
        if let missingInfo = await NativeBundleBuilder().checkRequiredTools() {
            throw XCTSkip("Native reference bundle tools are unavailable: \(missingInfo.description)")
        }
        let flagged: [(name: String, circular: Bool)] = [
            ("HBB region", false), ("HBB region", true), ("A b", true), ("A_b", false), ("A  b", true), ("A_b_2", false),
        ]
        let imported = try await importPacked(flagged.enumerated().map { index, entry in
            Packed(name: entry.name, circular: entry.circular, features: [
                Feature(type: "gene", name: "g\(index)", intervals: [(2, 5)], direction: "none"),
            ])
        }, realTools: true)

        let manifest = try BundleManifest.load(from: imported.bundleURL)
        let chromosomes = try XCTUnwrap(manifest.genome).chromosomes.map(\.name)
        XCTAssertEqual(
            chromosomes, ["HBB_region", "HBB_region_2", "A_b", "A_b_3", "A_b_4", "A_b_2"], "the names the real builder gives"
        )
        let items = try XCTUnwrap(manifest.metadata?.first { $0.name == "Sequence topology" }).items
        XCTAssertEqual(items.map(\.label), chromosomes, "each label is a chromosome name of the bundle's genome, in order")
        XCTAssertEqual(items.map(\.value), flagged.map { $0.circular ? "circular" : "linear" })
        for (chromosome, entry) in zip(chromosomes, flagged) {
            XCTAssertEqual(
                manifest.isCircularRecord(named: chromosome, inBundleAt: imported.bundleURL), entry.circular,
                "\(chromosome) is flagged \(entry.circular ? "circular" : "linear")"
            )
        }
    }

    static func t7(_ name: String) -> Feature {
        Feature(type: "promoter", name: name, intervals: [(18, 23)], direction: "leftToRight")
    }

    /// The bases every extraction route gives for the stored feature `name` of the record `chromosome`, with the topology
    /// the one shared reader reports for that record.
    func extract(_ name: String, onRecord chromosome: String, in bundle: URL) throws -> String {
        let manifest = try BundleManifest.load(from: bundle)
        let stored = try self.record(name, in: bundle)
        return try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(
                for: stored.toAnnotation(), isCircular: manifest.isCircularRecord(named: chromosome, inBundleAt: bundle)
            ),
            sequenceProvider: Self.provider,
            chromosomeLength: Self.bases.count
        ).nucleotideSequence
    }

    // MARK: - The import, with the bundle step as a stand-in and the real annotation step

    struct Feature {
        var type: String
        var name: String
        var intervals: [(Int, Int)]
        var direction: String
    }

    struct Packed {
        var name: String
        var circular: Bool?
        var features: [Feature]
    }

    struct Imported {
        var bundleURL: URL
        var gff3: String
        var rows: [[String]]
        var warnings: [String]
        var topology: [String: String]
        var recordTopology: String?
    }

    static var provider: SequenceExtractor.SequenceProvider {
        { _, start, end in
            let from = max(0, start), to = min(bases.count, end)
            guard from < to else { return nil }
            return String(Array(bases)[from..<to])
        }
    }

    func record(_ name: String, in bundle: URL) throws -> AnnotationDatabaseRecord {
        let manifest = try BundleManifest.load(from: bundle)
        let path = try XCTUnwrap(manifest.annotations.first?.databasePath, "no annotation track")
        let database = try AnnotationDatabase(url: bundle.appendingPathComponent(path))
        return try XCTUnwrap(database.query(nameFilter: name).first { $0.name == name }, "no row named \(name)")
    }

    /// `realTools` swaps the bundle step's stand-in for the real reference import, which needs the native bundle tools.
    func importPacked(_ sequences: [Packed], realTools: Bool = false) async throws -> Imported {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("geneious-packed-origin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let source = root.appendingPathComponent("Packed", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Self.packedExport(sequences).write(
            to: source.appendingPathComponent("Packed Plasmids.geneious"), atomically: true, encoding: .utf8
        )
        for index in sequences.indices {
            try Self.packed(Self.bases).write(to: source.appendingPathComponent("fileData.\(index)"))
        }

        let recorder = PackedImportRecorder()
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: realTools ? Self.realReferenceImporter : Self.manifestWithLengths,
            annotationImporter: { gffURL, bundleURL in
                await recorder.add((try? String(contentsOf: gffURL, encoding: .utf8)) ?? "")
                return try await ReferenceBundleAnnotationImportService(
                    toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
                ).attachAnnotationTrack(sourceURL: gffURL, bundleURL: bundleURL)
            }
        )
        let result = try await service.importGeneiousExport(sourceURL: source, projectURL: project)
        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let manifest = try BundleManifest.load(from: bundleURL)
        var topology: [String: String] = [:]
        for item in manifest.metadata?.first(where: { $0.name == "Sequence topology" })?.items ?? [] {
            topology[item.label] = item.value
        }
        let gff3 = await recorder.texts.joined()
        return Imported(
            bundleURL: bundleURL,
            gff3: gff3,
            rows: gff3.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { line in
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                return [fields[0], fields[2], fields[3], fields[4], fields[6]]
            },
            warnings: result.warnings,
            topology: topology,
            recordTopology: manifest.metadata?.first { $0.name == "Record" }?.items.first { $0.label == "Topology" }?.value
        )
    }

    /// The app's own reference import: the native bundle builder, which names each sequence by its FASTA header's first word.
    static let realReferenceImporter: GeneiousReferenceImporter = { sourceURL, outputDirectory, preferredName in
        try await ReferenceBundleImportService.shared.importAsReferenceBundle(
            sourceURL: sourceURL, outputDirectory: outputDirectory, preferredBundleName: preferredName
        )
    }

    /// The bundle step without tools: a bundle whose manifest lists each FASTA record with its length, which the real
    /// annotation step needs, and a provenance sidecar.
    static let manifestWithLengths: GeneiousReferenceImporter = { sourceURL, outputDirectory, preferredName in
        var records: [(name: String, length: Int64)] = []
        for line in try String(contentsOf: sourceURL, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix(">") {
                records.append((String(line.dropFirst()), 0))
            } else if !records.isEmpty {
                records[records.count - 1].length += Int64(line.count)
            }
        }
        let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            name: preferredName,
            identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
            source: SourceInfo(organism: "Synthetic", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: records.reduce(0) { $0 + $1.length },
                chromosomes: records.map {
                    ChromosomeInfo(name: $0.name, length: $0.length, offset: 0, lineBases: 80, lineWidth: 81)
                }
            )
        )
        try manifest.save(to: bundle)
        try writeStageTestBundleProvenance(bundleURL: bundle, sourceURL: sourceURL, outputDirectory: outputDirectory)
        return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
    }
}

private actor PackedImportRecorder {
    private(set) var texts: [String] = []
    func add(_ text: String) { texts.append(text) }
}

/// The packed layout: one DefaultSequenceListDocument whose `nucleotideSequence` elements keep their name, their circular
/// flag in `fields/isCircular` (as an inline sequence does in its root's `fields`), their features inline and their
/// residues in `fileData.N`, the element shape of `GeneiousImportCollectionServiceTests.writePackedGeneiousSequenceXML`.
private extension GeneiousPackedCircularOriginTests {
    static func packedExport(_ sequences: [Packed]) -> String {
        let elements = sequences.enumerated().map { index, sequence -> String in
            let flag = sequence.circular.map { "<isCircular>\($0)</isCircular>" } ?? ""
            let annotations = sequence.features.map { feature -> String in
                let intervals = feature.intervals.map { interval in
                    "<interval><minimumIndex>\(interval.0)</minimumIndex><maximumIndex>\(interval.1)</maximumIndex>"
                        + "<direction>\(feature.direction)</direction></interval>"
                }.joined()
                return "<annotation><description>\(feature.name)</description><type>\(feature.type)</type>"
                    + "<intervals>\(intervals)</intervals><qualifiers><qualifier><name>modified by</name>"
                    + "<value>lab</value></qualifier></qualifiers></annotation>"
            }.joined()
            return """
                    <nucleotideSequence type="DefaultNucleotideSequence">
                      <fields><cache_name>\(sequence.name)</cache_name>\(flag)<sequence_length type="int">\(bases.count)</sequence_length></fields>
                      <name>\(sequence.name)</name>
                      <sequenceAnnotations>\(annotations)</sequenceAnnotations>
                      <charSequence xmlFileData="fileData.\(index)" fileSize="12" length="\(bases.count)" />
                    </nucleotideSequence>
            """
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2026.0.2" minimumVersion="2025.2">
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
            <hiddenFields><override_cache_name>Packed Plasmids</override_cache_name></hiddenFields>
            <originalElement><XMLSerialisableRootElement>
        \(elements)
            </XMLSerialisableRootElement></originalElement>
          </geneiousDocument>
        </geneious>
        """
    }

    /// A `fileData.N` file: a Java serialization stream of one block whose payload is the 2-bit encoding byte 0x20, the
    /// packed length (4 bytes, big-endian) and four bases a byte.
    static func packed(_ sequence: String) -> Data {
        let values: [UInt8] = sequence.map { base in
            switch base {
            case "C": return 1
            case "G": return 2
            case "T": return 3
            default: return 0
            }
        }
        var bytes: [UInt8] = []
        for start in stride(from: 0, to: values.count, by: 4) {
            var byte: UInt8 = 0
            for offset in 0..<4 where start + offset < values.count {
                byte |= values[start + offset] << UInt8(6 - offset * 2)
            }
            bytes.append(byte)
        }
        let count = UInt32(bytes.count)
        let payload: [UInt8] = [0x20, UInt8(count >> 24), UInt8((count >> 16) & 0xFF), UInt8((count >> 8) & 0xFF),
                                UInt8(count & 0xFF)] + bytes
        return Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)] + payload)
    }
}
