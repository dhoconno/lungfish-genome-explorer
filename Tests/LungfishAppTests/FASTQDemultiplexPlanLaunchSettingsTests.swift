// FASTQDemultiplexPlanLaunchSettingsTests.swift - The Demux tab's settings and typed sequences reach Demultiplex Barcodes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// S1 sweep lane DEMUX, row DEMUXPLAN-LIMITS-S3-GROUP (known limits K2 and K5 of the plan landing, Phase 3.2 land-46).
// K2: Demultiplex… set the plan's location, error rate, distances and trim in the dialog, and left Min Overlap, Allow
// Indels and Search reverse complement at the dialog's defaults. K5: the plan's definition wrote the kit's sequence of a
// row's barcode, not the 5' or 3' sequence the person typed in the row.

import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class FASTQDemultiplexPlanLaunchSettingsTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var dataset: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-plan-settings")
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        dataset = project.appendingPathComponent("reads.fastq")
        try "@r1\nGATTACAGATTACA\n+\nIIIIIIIIIIIIII\n".write(to: dataset, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    // MARK: - Fixtures

    private func kit(_ id: String) throws -> BarcodeKitDefinition {
        try XCTUnwrap(BarcodeKitRegistry.kit(byID: id), "no built-in kit \(id)")
    }

    /// A sequence of `length` bases that is no barcode of `kit`, so a row that holds it was typed by the person.
    private func typedSequence(notIn kit: BarcodeKitDefinition, length: Int, skipping: Set<String> = []) throws -> String {
        let used = skipping.union(kit.barcodes.flatMap { [$0.i7Sequence.uppercased(), $0.i5Sequence?.uppercased()].compactMap { $0 } })
        let candidates = ["GGTTCCAA", "CCAAGGTT", "GTGTCACA", "ACACTGTG"].map { String(repeating: $0, count: 3).prefix(length) }
        return try XCTUnwrap(candidates.map(String.init).first { !used.contains($0) }, "every candidate is a barcode of \(kit.id)")
    }

    private func step(
        _ kit: BarcodeKitDefinition, rows: [FASTQSampleBarcodeAssignment],
        minimumOverlap: Int = 20, searchReverseComplement: Bool = true, allowIndels: Bool = true
    ) -> DemultiplexStep {
        DemultiplexStep(
            label: "Plan", barcodeKitID: kit.id, minimumOverlap: minimumOverlap,
            searchReverseComplement: searchReverseComplement, allowIndels: allowIndels, sampleAssignments: rows
        )
    }

    private func launch(_ step: DemultiplexStep) throws -> FASTQDemultiplexPlanLaunch {
        try FASTQDemultiplexPlanLaunch.make(
            plan: DemultiplexPlan(steps: [step]), kits: BarcodeKitRegistry.builtinKits(), datasetURL: dataset,
            projectURL: project
        )
    }

    /// The dialog as Demultiplex… opens it, through the presenter's own order of `selectTool` and `configure`.
    private func dialogState(_ launch: FASTQDemultiplexPlanLaunch) -> FASTQOperationDialogState {
        FASTQOperationsDialogPresenter.makeState(
            selectedInputURLs: launch.inputURLs,
            initialCategory: FASTQOperationToolID.demultiplexBarcodes.categoryID,
            initialToolID: .demultiplexBarcodes,
            projectURL: project,
            configure: launch.configure
        )
    }

    /// The definition's rows, without its `# kit:` line and its header.
    private func definitionRows(_ launch: FASTQDemultiplexPlanLaunch) throws -> [String] {
        let lines = try String(contentsOf: launch.definitionURL, encoding: .utf8).split(separator: "\n").map(String.init)
        return Array(lines.filter { !$0.hasPrefix("#") }.dropFirst())
    }

    // MARK: - K2

    /// The plan step's Min Overlap 5 and Allow Indels off are the dialog's after Demultiplex… opens it. At the base the
    /// dialog had no such settings, so a run took the command's defaults.
    func testPlanStepOverlapAndIndelsReachTheDialog() throws {
        let kit = try kit("truseq-single-a")
        let barcode = kit.barcodes[0]
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: barcode.i7Sequence,
            reverseBarcodeID: barcode.id, reverseSequence: barcode.i7Sequence
        )
        let state = dialogState(try launch(step(
            kit, rows: [row], minimumOverlap: 5, searchReverseComplement: true, allowIndels: false
        )))
        XCTAssertEqual(state.demultiplexMinimumOverlap, 5, "the plan's Min Overlap did not reach the dialog")
        XCTAssertEqual(state.demultiplexAllowIndels, false, "the plan's Allow Indels did not reach the dialog")
    }

    /// The request of a plan run lists the plan's Min Overlap and Allow indels beside its other settings, as the CLI's
    /// record holds them, and lists neither for a run that set neither. At the base the map held neither, so the app's
    /// grouped record and the batch manifest of a plan run lacked them (DEMUX-REQUEST-PARAMETERS-NO-OVERLAP).
    func testRequestParametersListThePlansMinOverlapAndAllowIndels() {
        func request(overlap: Int?, indels: Bool?) -> FASTQDerivativeRequest {
            .demultiplex(
                kitID: "truseq-single-a", customCSVPath: nil, location: "bothends", symmetryMode: nil,
                maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                trimBarcodes: true, minimumOverlap: overlap, allowIndels: indels, sampleAssignments: nil, kitOverride: nil
            )
        }
        let unset = [
            "kitID": "truseq-single-a", "location": "bothends", "errorRate": "0.15", "engine": "cutadapt",
            "trimBarcodes": "true",
        ]
        XCTAssertEqual(request(overlap: nil, indels: nil).batchParameters, unset)
        XCTAssertEqual(
            request(overlap: 5, indels: false).batchParameters,
            unset.merging(["minimumOverlap": "5", "allowIndels": "false"]) { $1 }
        )
    }

    // MARK: - Location

    /// A plan at 5' End or 3' End opens the dialog on the Location picker's own tags, "fiveprime" and "threeprime". At the
    /// base the plan launch set the CLI's spellings "5prime" and "3prime", which neither the picker nor the chance caption
    /// knows (DEMUX-PLAN-LAUNCH-LOCATION-TAG-MISMATCH).
    func testPlanLocationReachesTheDialogAsThePickersTags() throws {
        let kit = try kit("truseq-single-a")
        let barcode = kit.barcodes[0]
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: barcode.i7Sequence,
            reverseBarcodeID: barcode.id, reverseSequence: barcode.i7Sequence
        )
        let tags: [(location: BarcodeLocation, tag: String)] = [
            (.fivePrime, "fiveprime"), (.threePrime, "threeprime"), (.bothEnds, "bothends"),
        ]
        for (location, tag) in tags {
            let plan = DemultiplexStep(label: "Plan", barcodeKitID: kit.id, barcodeLocation: location, sampleAssignments: [row])
            XCTAssertEqual(
                dialogState(try launch(plan)).demultiplexLocation, tag, "a plan at \(location) did not open the picker on \(tag)"
            )
        }
    }

    // MARK: - K5

    /// A 5' sequence typed in a kit row is the definition's sequence. At the base the definition held the kit's.
    func testTypedFivePrimeSequenceOfAKitRowIsTheDefinitions() throws {
        let kit = try kit("truseq-single-a")
        let barcode = kit.barcodes[0]
        let typed = try typedSequence(notIn: kit, length: barcode.i7Sequence.count)
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: typed,
            reverseBarcodeID: barcode.id, reverseSequence: barcode.i7Sequence
        )
        let rows = try definitionRows(try launch(step(kit, rows: [row])))
        XCTAssertEqual(rows, ["S1,\(typed),S1"], "the definition does not hold the typed 5' sequence \(typed)")
    }

    /// A 3' sequence typed in a dual kit's row is the definition's second index, and its 5' stays the kit's.
    func testTypedThreePrimeSequenceOfADualKitRowIsTheDefinitionsSecondIndex() throws {
        let kit = try kit("truseq-ht-dual")
        let barcode = kit.barcodes[0]
        let i5 = try XCTUnwrap(barcode.i5Sequence, "\(kit.id) has no second index")
        let typed = try typedSequence(notIn: kit, length: i5.count)
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: barcode.i7Sequence,
            reverseBarcodeID: barcode.id, reverseSequence: typed
        )
        let rows = try definitionRows(try launch(step(kit, rows: [row])))
        XCTAssertEqual(rows, ["S1,\(barcode.i7Sequence),\(typed),S1"], "the definition does not hold the typed 3' sequence")
    }

    /// A row whose barcode ID was changed keeps the sequence of its earlier barcode in the table, since the drawer does
    /// not refill the cell, and a person may also type another barcode's sequence on purpose. The definition cannot
    /// tell the two apart, so a cell that holds another barcode's sequence of the kit refuses in words and writes no
    /// file (ruling BIO-DEMUX item 10, K5). At `7627eb48d` the definition took the kit's sequence of the row's barcode,
    /// so the table showed one sequence and the run searched another.
    func testAnotherBarcodesSequenceInAFivePrimeCellRefusesInWords() throws {
        let kit = try kit("truseq-single-a")
        let (chosen, earlier) = (kit.barcodes[1], kit.barcodes[0])
        let row = FASTQSampleBarcodeAssignment(
            sampleID: chosen.id, sampleName: "S1", forwardBarcodeID: chosen.id, forwardSequence: earlier.i7Sequence,
            reverseBarcodeID: chosen.id, reverseSequence: earlier.i7Sequence
        )
        XCTAssertThrowsError(try launch(step(kit, rows: [row]))) { error in
            XCTAssertEqual(
                (error as? DemultiplexPlanRefusal)?.words,
                "The sample name S1 has the barcode \(chosen.id), and its 5' Sequence cell holds \(earlier.i7Sequence), "
                    + "the sequence of \(earlier.id). Choose \(earlier.id) as its barcode, or clear the cell to use "
                    + "\(chosen.id)'s sequence."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Barcode Definitions").path))
    }

    /// The 3' cell of a dual kit's row that holds another barcode's second index refuses the same way.
    func testAnotherBarcodesSecondIndexInAThreePrimeCellRefusesInWords() throws {
        let kit = try kit("truseq-ht-dual")
        let chosen = kit.barcodes[0]
        let i5 = try XCTUnwrap(chosen.i5Sequence, "\(kit.id) has no second index")
        let earlier = try XCTUnwrap(
            kit.barcodes.first { $0.i5Sequence != nil && $0.i5Sequence?.uppercased() != i5.uppercased() },
            "\(kit.id) has one second index"
        )
        let other = try XCTUnwrap(earlier.i5Sequence)
        // TruSeq HT Dual gives each second index to 12 barcodes, so the refusal names the first and counts the rest
        // (DEMUX-K5-WORDS-NAME-FIRST-OF-SHARED-INDEX).
        let rest = kit.barcodes.filter { $0.i5Sequence?.uppercased() == other.uppercased() }.count - 1
        XCTAssertEqual(rest, 11, "a TruSeq HT Dual second index is shared by 12 barcodes")
        let row = FASTQSampleBarcodeAssignment(
            sampleID: chosen.id, sampleName: nil, forwardBarcodeID: chosen.id, forwardSequence: chosen.i7Sequence,
            reverseBarcodeID: chosen.id, reverseSequence: other
        )
        XCTAssertThrowsError(try launch(step(kit, rows: [row]))) { error in
            XCTAssertEqual(
                (error as? DemultiplexPlanRefusal)?.words,
                "The unnamed sample of barcode \(chosen.id) has the barcode \(chosen.id), and its 3' Sequence cell holds "
                    + "\(other), the sequence of \(earlier.id) and \(rest) other barcodes. Choose the barcode with your "
                    + "pair of indexes, or clear the cell to use \(chosen.id)'s sequence."
            )
        }
    }

    /// An empty cell, or a cell that holds the kit's own sequence of the row's barcode, is not typed and runs the kit's.
    func testEmptyOrOwnSequenceCellsRunTheKitsSequence() throws {
        let kit = try kit("truseq-single-a")
        let barcode = kit.barcodes[1]
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: "",
            reverseBarcodeID: barcode.id, reverseSequence: barcode.i7Sequence.lowercased()
        )
        let rows = try definitionRows(try launch(step(kit, rows: [row])))
        XCTAssertEqual(rows, ["S1,\(barcode.i7Sequence),S1"])
    }

    /// A one-index kit's definition holds one sequence a row, so two different typed sequences refuse in words and
    /// write no file.
    func testTwoDifferentTypedSequencesOfAOneIndexKitRowRefuse() throws {
        let kit = try kit("truseq-single-a")
        let barcode = kit.barcodes[0]
        let five = try typedSequence(notIn: kit, length: barcode.i7Sequence.count)
        let three = try typedSequence(notIn: kit, length: barcode.i7Sequence.count, skipping: [five])
        let row = FASTQSampleBarcodeAssignment(
            sampleID: barcode.id, sampleName: "S1", forwardBarcodeID: barcode.id, forwardSequence: five,
            reverseBarcodeID: barcode.id, reverseSequence: three
        )
        XCTAssertThrowsError(try launch(step(kit, rows: [row]))) { error in
            let words = (error as? DemultiplexPlanRefusal)?.words ?? "\(error)"
            XCTAssertTrue(words.contains(five) && words.contains(three), words)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Barcode Definitions").path))
    }

    // MARK: - K5, a barcode with no second index

    /// A custom definition of dual indexes whose rows do not all carry a second index: barcode A has one and B has none.
    private func mixedDualKit() -> BarcodeKitDefinition {
        BarcodeKitDefinition(
            id: "mixed-dual", displayName: "Mixed dual", isDualIndexed: true,
            barcodes: [
                BarcodeEntry(id: "A", i7Sequence: "ACGTACGTAC", i5Sequence: "GTCAGTCAGT"),
                BarcodeEntry(id: "B", i7Sequence: "TTTTGGGGCC"),
            ]
        )
    }

    /// The drawer fills the 3' cell with `i5Sequence ?? i7Sequence`, so the row of a barcode with no second index holds its
    /// first index there. That is no second index the person typed, so the plan refuses as it does for a row with no 3'
    /// sequence. At the base the cell ran as the second index, and the definition searched the first index twice
    /// (DEMUX-PLAN-TYPED-CELL-NO-I5).
    func testAThreePrimeCellFilledWithTheFirstIndexOfABarcodeWithNoSecondIndexRefuses() throws {
        let kit = mixedDualKit()
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "B", sampleName: "S1", forwardBarcodeID: "B", forwardSequence: "TTTTGGGGCC",
            reverseBarcodeID: "B", reverseSequence: "TTTTGGGGCC"
        )
        XCTAssertThrowsError(try DemultiplexPlanDefinition(step: step(kit, rows: [row]), kit: kit)) { error in
            let words = (error as? DemultiplexPlanRefusal)?.words ?? "\(error)"
            XCTAssertTrue(words.contains("has no second index"), words)
        }
    }

    /// A sequence typed in that cell is not the barcode's first index, so it is the definition's second index.
    func testATypedThreePrimeSequenceOfABarcodeWithNoSecondIndexIsTheDefinitionsSecondIndex() throws {
        let kit = mixedDualKit()
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "B", sampleName: "S1", forwardBarcodeID: "B", forwardSequence: "TTTTGGGGCC",
            reverseBarcodeID: "B", reverseSequence: "ccaaccaacc"
        )
        let definition = try DemultiplexPlanDefinition(step: step(kit, rows: [row]), kit: kit)
        XCTAssertEqual(definition.csvText, "id,sequence,secondary_sequence,sample_name\nS1,TTTTGGGGCC,CCAACCAACC,S1\n")
    }

    /// A 3' cell that holds another barcode's second index is no sequence the person typed for a barcode with no second
    /// index. The drawer once kept a cell when the person changed the row's barcode, so barcode A's second index could sit
    /// beside barcode B, and the definition paired B's first index with A's second index and searched it with no word
    /// (DEMUX-NO-I5-STALE-3PRIME-CELL-TYPED, ruling 6 of the W3-3 review).
    func testAThreePrimeCellHoldingAnotherBarcodesSecondIndexOfABarcodeWithNoSecondIndexRefuses() throws {
        let kit = mixedDualKit()
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "B", sampleName: "S1", forwardBarcodeID: "B", forwardSequence: "TTTTGGGGCC",
            reverseBarcodeID: "B", reverseSequence: "gtcagtcagt"
        )
        XCTAssertThrowsError(try DemultiplexPlanDefinition(step: step(kit, rows: [row]), kit: kit)) { error in
            XCTAssertEqual(
                (error as? DemultiplexPlanRefusal)?.words,
                "The sample name S1 has the barcode B, which has no second index in the kit, and its 3' Sequence cell holds "
                    + "GTCAGTCAGT, the second index of another barcode. Type the second index this sample's reads carry in that "
                    + "cell, or choose a barcode with a second index in the table."
            )
        }
    }

    /// A kit where barcodes A and B have no second index and C has one.
    private func mixedKitWithTwoSingleBarcodes() -> BarcodeKitDefinition {
        BarcodeKitDefinition(
            id: "mixed-two-single", displayName: "Mixed two single", isDualIndexed: true,
            barcodes: [
                BarcodeEntry(id: "A", i7Sequence: "ACGTACGTAC"),
                BarcodeEntry(id: "B", i7Sequence: "TTTTGGGGCC"),
                BarcodeEntry(id: "C", i7Sequence: "CCAACCAACC", i5Sequence: "GTCAGTCAGT"),
            ]
        )
    }

    /// The drawer fills a no-i5 row's 3' cell with its first index, so a saved or imported plan can hold B's first index in
    /// row A's 3' cell. At the base the definition wrote `S1,<A's first index>,<B's first index>`, a pair of indexes almost
    /// no read carries, and the sample came out nearly empty with no word. The launch refuses before it writes a
    /// definition (DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX).
    func testAThreePrimeCellHoldingTheFirstIndexOfAnotherBarcodeWithNoSecondIndexRefusesAtLaunch() throws {
        let kit = mixedKitWithTwoSingleBarcodes()
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "A", sampleName: "S1", forwardBarcodeID: "A", forwardSequence: "ACGTACGTAC",
            reverseBarcodeID: "A", reverseSequence: "ttttggggcc"
        )
        XCTAssertThrowsError(try FASTQDemultiplexPlanLaunch.make(
            plan: DemultiplexPlan(steps: [step(kit, rows: [row])]), kits: [kit], datasetURL: dataset, projectURL: project
        )) { error in
            XCTAssertEqual(
                (error as? DemultiplexPlanRefusal)?.words,
                "The sample name S1 has the barcode A, which has no second index in the kit, and its 3' Sequence cell holds "
                    + "TTTTGGGGCC, the first index of barcode B, which has no second index either. Type the second index this "
                    + "sample's reads carry in that cell, or choose a barcode with a second index in the table. To pair A with "
                    + "TTTTGGGGCC on purpose, give A that sequence as its second index in the kit."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Barcode Definitions").path))
    }

    /// The new check reaches only a barcode with no second index. Barcode C has one, so its 3' cell that holds B's first
    /// index is a second index the person typed, and the definition writes it as before.
    func testAThreePrimeCellOfABarcodeWithASecondIndexHoldingAnotherBarcodesFirstIndexIsUnchanged() throws {
        let kit = mixedKitWithTwoSingleBarcodes()
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "C", sampleName: "S1", forwardBarcodeID: "C", forwardSequence: "CCAACCAACC",
            reverseBarcodeID: "C", reverseSequence: "TTTTGGGGCC"
        )
        let definition = try DemultiplexPlanDefinition(step: step(kit, rows: [row]), kit: kit)
        XCTAssertEqual(definition.csvText, "id,sequence,secondary_sequence,sample_name\nS1,CCAACCAACC,TTTTGGGGCC,S1\n")
    }

    // MARK: - K5, an index that several barcodes share

    /// On TruSeq HT Dual a first index is shared by 8 barcodes, so naming one of them gives advice that is one of 8, and a
    /// wrong choice is refused again. The refusal names the first, counts the rest and says which barcode to choose
    /// (DEMUX-K5-WORDS-NAME-FIRST-OF-SHARED-INDEX).
    func testASharedIndexInAFivePrimeCellRefusesNamingTheFirstBarcodeAndCountingTheRest() throws {
        let kit = try kit("truseq-ht-dual")
        let first = kit.barcodes[0]
        let chosen = try XCTUnwrap(kit.barcodes.first { $0.i7Sequence != first.i7Sequence }, "\(kit.id) has one first index")
        XCTAssertEqual(kit.barcodes.filter { $0.i7Sequence == first.i7Sequence }.count, 8, "a first index is shared by 8")
        let row = FASTQSampleBarcodeAssignment(
            sampleID: chosen.id, sampleName: "S1", forwardBarcodeID: chosen.id, forwardSequence: first.i7Sequence,
            reverseBarcodeID: chosen.id, reverseSequence: chosen.i5Sequence
        )
        XCTAssertThrowsError(try launch(step(kit, rows: [row]))) { error in
            XCTAssertEqual(
                (error as? DemultiplexPlanRefusal)?.words,
                "The sample name S1 has the barcode \(chosen.id), and its 5' Sequence cell holds \(first.i7Sequence), "
                    + "the sequence of \(first.id) and 7 other barcodes. Choose the barcode with your pair of indexes, "
                    + "or clear the cell to use \(chosen.id)'s sequence."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Barcode Definitions").path))
    }

    /// A second barcode that shares the index reads "1 other barcode", and a barcode with another index is not counted.
    func testTwoBarcodesSharingAFivePrimeIndexReadOneOtherBarcode() throws {
        let kit = BarcodeKitDefinition(
            id: "shared-i7", displayName: "Shared i7", isDualIndexed: true,
            barcodes: [
                BarcodeEntry(id: "A", i7Sequence: "ACGTACGTAC", i5Sequence: "GTCAGTCAGT"),
                BarcodeEntry(id: "B", i7Sequence: "ACGTACGTAC", i5Sequence: "CCAACCAACC"),
                BarcodeEntry(id: "C", i7Sequence: "TTTTGGGGCC", i5Sequence: "AAGGAAGGAA"),
            ]
        )
        let row = FASTQSampleBarcodeAssignment(
            sampleID: "C", sampleName: "S1", forwardBarcodeID: "C", forwardSequence: "ACGTACGTAC",
            reverseBarcodeID: "C", reverseSequence: "AAGGAAGGAA"
        )
        XCTAssertThrowsError(try DemultiplexPlanDefinition(step: step(kit, rows: [row]), kit: kit)) { error in
            let words = (error as? DemultiplexPlanRefusal)?.words ?? "\(error)"
            XCTAssertTrue(words.contains("the sequence of A and 1 other barcode. Choose"), words)
        }
    }
}
