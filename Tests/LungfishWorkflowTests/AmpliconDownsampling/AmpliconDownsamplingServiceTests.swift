// AmpliconDownsamplingServiceTests.swift - The writer, the record and the words, with a stand-in binner
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// The stand-in binner: each unit joins the amplicon its truth.tsv names, so these tests need no vsearch.
struct AmpliconTruthBinner: AmpliconBinningStage {
    let truthByIDHash: [UInt64: String]

    init(truth: [String: String]) {
        var map: [UInt64: String] = [:]
        for (id, amplicon) in truth where amplicon.hasPrefix("A41_") {
            map[AmpliconUnitKey.idHash(of: id)] = amplicon
        }
        truthByIDHash = map
    }

    var name: String { "truth" }
    var isEnabled: Bool { true }

    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        var groups: [String: Int32] = [:]
        for unit in 0..<state.table.count {
            guard let amplicon = truthByIDHash[state.table.idHashes[unit]] else { continue }
            if let group = groups[amplicon] {
                state.groupOfUnit[unit] = group
            } else {
                let group = state.addGroup(named: amplicon)
                groups[amplicon] = group
                state.groupOfUnit[unit] = group
            }
        }
    }
}

/// A stage that fails, as a tool that exits 1 does.
struct AmpliconFailingStage: AmpliconBinningStage {
    var name: String { "failing" }
    var isEnabled: Bool { true }
    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        throw AmpliconDownsampleError.failed("vsearch exited with status 1")
    }
}

final class AmpliconDownsamplingServiceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-service")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// A parent bundle holding copies of `files`, as an imported FASTQ bundle does.
    private func parentBundle(_ files: [URL], name: String = "parent.lungfishfastq") throws -> (URL, [URL]) {
        let bundle = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let copies = files.map { bundle.appendingPathComponent($0.lastPathComponent) }
        for (file, copy) in zip(files, copies) { try FileManager.default.copyItem(at: file, to: copy) }
        return (bundle, copies)
    }

    private func run(
        _ reads: AmpliconDownsampleInput.Reads, parent: URL?, cap: Int, binner: any AmpliconBinningStage,
        output: String = "child.lungfishfastq", events: (@Sendable (AmpliconDownsampleEvent) -> Void)? = nil
    ) async throws -> AmpliconDownsampleResult {
        var options = AmpliconDownsampleOptions()
        options.cap = cap
        options.threads = 1
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: reads, parentBundle: parent),
            output: folder.appendingPathComponent(output, isDirectory: true),
            options: options,
            argv: ["lungfish-cli", "fastq", "amplicon-downsample", "--cap", String(cap)]
        )
        return try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner()).run(
            request, binning: .stages(name: "test", [binner]), events: events ?? { _ in }
        )
    }

    private func headers(_ url: URL) throws -> [String] {
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 4 == 0 && !$0.element.isEmpty }.map { String($0.element.dropFirst()) }
    }

    func testPairedChildKeepsTheCapPerAmpliconInTheParentsOrderWithMembersAndRecord() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try parentBundle([AmpliconFixtures.url("\(set)/R1.fastq"), AmpliconFixtures.url("\(set)/R2.fastq")])
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)))
        XCTAssertEqual(result.inputUnits, 251)
        XCTAssertEqual(result.keptUnits, 171)
        XCTAssertEqual(result.amplicons, 5)
        XCTAssertEqual(result.completionMessage,
                       "Kept 171 of 251 read pairs in 5 amplicons. 2 amplicons had fewer than 50 and kept every read pair.")

        let child = result.output
        let r1 = child.appendingPathComponent("R1.fastq")
        let r2 = child.appendingPathComponent("R2.fastq")
        let keptR1 = try headers(r1)
        let keptR2 = try headers(r2)
        XCTAssertEqual(keptR1.count, 171)
        XCTAssertEqual(keptR1.count, keptR2.count)
        for (first, second) in zip(keptR1, keptR2) {
            XCTAssertNotNil(AmpliconUnitID.pairUnitID(first, second), "every kept R1 has its R2: \(first)")
        }
        let parentOrder = try headers(copies[0])
        let positions = keptR1.compactMap { parentOrder.firstIndex(of: $0) }
        XCTAssertEqual(positions, positions.sorted(), "the child keeps the parent's order")

        let table = try String(contentsOf: child.appendingPathComponent("amplicons.tsv"), encoding: .utf8)
        let rows = table.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
        XCTAssertEqual(rows.first?.map(String.init), [
            "group", "unit", "name", "units_in", "dropped_by_quality", "dropped_by_length", "topped_up", "kept", "result",
        ])
        let first = try XCTUnwrap(rows.first { $0.count > 2 && $0[2] == "A41_001" })
        XCTAssertEqual(first[1], "pair")
        XCTAssertEqual(first[3], "120")
        XCTAssertEqual(first[7], "50")
        XCTAssertEqual(first[8], "Capped")
        XCTAssertEqual(rows.first { $0.count > 2 && $0[2] == "A41_004" }?[8], "All kept")

        let keptIDs = try String(contentsOf: child.appendingPathComponent("kept-ids.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        XCTAssertEqual(keptIDs.count, 171)
        XCTAssertEqual(keptIDs, keptIDs.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) })

        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child))
        XCTAssertEqual(manifest.operation.kind, .ampliconDownsample)
        XCTAssertEqual(manifest.payload, .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"))
        XCTAssertEqual(manifest.parentBundleRelativePath, "../parent.lungfishfastq")
        XCTAssertEqual(manifest.operation.randomSeed, 1)
        XCTAssertEqual(manifest.operation.ampliconDownsample?.cap, 50)
        XCTAssertEqual(manifest.operation.ampliconDownsample?.unit, .pair)
        XCTAssertEqual(manifest.operation.displaySummary, "Up to 50 read pairs per amplicon")
        XCTAssertEqual(manifest.operation.shortLabel, "amplicon-cap-n50")
        XCTAssertEqual(manifest.cachedStatistics.readCount, 342)

        let record = try String(contentsOf: try XCTUnwrap(result.recordURL), encoding: .utf8)
        XCTAssertTrue(record.contains("amplicon-unit-key-v1"))
        XCTAssertTrue(record.contains("unassignedShare"))
        XCTAssertTrue(record.contains("discoverySampleUnits"))
        // R-BIO-4 item 6 and SEED-MIXED-BIN: the unit search and grouping constants are in the record.
        for key in ["assignMaxAccepts", "partialHitTargetShare", "tiedUnitPolicy", "pool-unassigned", "chimeraHalfShare",
                    "tiedUnitSkipsPooledSpans", "poolRescue", "poolRescueEndTolerance", "poolRescueMaxRounds",
                    "poolRescueClusterPasses", "poolRescueSpanPartnerPieceShare", "poolRescuePieceMaxGroupRatio",
                    "poolRescueSpanPartnerMinUnitRatio", "poolRescueMinCandidateLength"] {
            XCTAssertTrue(record.contains(key), key)
        }
        // F4-6: the whole-centroid span guard is gone, so the record never names it.
        XCTAssertFalse(record.contains("spanNeedsJoinedCentroid"))
        XCTAssertFalse(record.lowercased().contains("rss"), "peak RSS goes only in the stage-end events")
        XCTAssertTrue(record.contains(try sha256(child.appendingPathComponent("kept-ids.txt"))))
    }

    func testGzipParentGivesAGzipChild() async throws {
        let base = "set8_degenerate/gzip_and_plain"
        let (parent, copies) = try parentBundle([AmpliconFixtures.url("\(base)/R1.fastq.gz"), AmpliconFixtures.url("\(base)/R2.fastq.gz")])
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(base)))
        let r1 = result.output.appendingPathComponent("R1.fastq.gz")
        let magic = try FileHandle(forReadingFrom: r1).read(upToCount: 2)
        XCTAssertEqual(magic.map(Array.init), [0x1F, 0x8B])
        XCTAssertGreaterThan(result.keptUnits, 0)
    }

    func testShuffledOntInputKeepsTheSameIDs() async throws {
        let reads = AmpliconFixtures.url("set3_ont/reads.fastq")
        let truth = try AmpliconFixtures.truth("set3_ont")
        let text = try String(contentsOf: reads, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        let records = stride(from: 0, to: lines.count, by: 4).map { lines[$0..<($0 + 4)].joined(separator: "\n") }
        let shuffled = folder.appendingPathComponent("shuffled.fastq")
        try Data((records.reversed().joined(separator: "\n") + "\n").utf8).write(to: shuffled)

        let first = try await run(.single(reads), parent: nil, cap: 50, binner: AmpliconTruthBinner(truth: truth), output: "a.lungfishfastq")
        let second = try await run(.single(shuffled), parent: nil, cap: 50, binner: AmpliconTruthBinner(truth: truth), output: "b.lungfishfastq")
        XCTAssertEqual(
            try Data(contentsOf: first.output.appendingPathComponent("kept-ids.txt")),
            try Data(contentsOf: second.output.appendingPathComponent("kept-ids.txt"))
        )
        XCTAssertEqual(first.completionMessage.hasPrefix("Kept "), true)
        XCTAssertFalse(first.completionMessage.contains("pair"))
    }

    func testAFailedStageLeavesTheFailureRecordAndNoManifest() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try parentBundle([AmpliconFixtures.url("\(set)/R1.fastq"), AmpliconFixtures.url("\(set)/R2.fastq")])
        let child = folder.appendingPathComponent("child.lungfishfastq")
        do {
            _ = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50, binner: AmpliconFailingStage())
            XCTFail("a failed stage must fail the run")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 1)
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: child.path)
        XCTAssertFalse(left.isEmpty, "the failure record stays")
        XCTAssertTrue(left.allSatisfy { $0.contains("provenance") }, "only the failure record stays: \(left)")
        XCTAssertNil(FASTQBundle.loadDerivedManifest(in: child))
        let scratch = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".amplicon-downsample-") }
        XCTAssertEqual(scratch, [])
    }

    func testStageEndEventsCarryUnitsAndPeakMemory() async throws {
        let collected = EventBox()
        let set = "set1a_ill2x150"
        _ = try await run(.paired(r1: AmpliconFixtures.url("\(set)/R1.fastq"), r2: AmpliconFixtures.url("\(set)/R2.fastq")),
                          parent: nil, cap: 50, binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                          events: { collected.append($0) })
        let ends = collected.events.compactMap { event -> AmpliconStageEnd? in
            if case .stageEnded(let end) = event { return end }
            return nil
        }
        XCTAssertTrue(ends.contains { $0.name == "read units" && $0.unitsOut == 251 })
        XCTAssertTrue(ends.contains { $0.name == "select" && $0.unitsOut == 171 })
        XCTAssertTrue(ends.allSatisfy { $0.peakRSSBytes > 0 })
    }

    func testNoGroupFormedIsTheOneWarning() async throws {
        struct NoGroups: AmpliconBinningStage {
            var name: String { "none" }
            var isEnabled: Bool { true }
            func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {}
        }
        let result = try await run(.single(AmpliconFixtures.url("set3_ont/reads.fastq")), parent: nil, cap: 50, binner: NoGroups())
        XCTAssertEqual(result.warning, "No amplicon groups formed. Check that these reads are amplicons, or choose a primer scheme.")
    }

    /// SF1 of reviews/L1.md: a step outside ``NativeTool`` carries its own name and version into the record.
    func testTheRecordNamesAStepOutsideNativeToolWithItsOwnVersion() async throws {
        struct AlignerStep: AmpliconBinningStage {
            let name = "aligner"
            var isEnabled: Bool { true }
            func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
                state.toolSteps.append(AmpliconToolStep(toolName: "minimap2", toolVersion: "2.28-test",
                                                        argv: ["minimap2", "-ax", "sr"], exitStatus: 0, stderr: "",
                                                        startedAt: Date(), completedAt: Date()))
            }
        }
        let result = try await run(.single(AmpliconFixtures.url("set3_ont/reads.fastq")), parent: nil, cap: 50,
                                   binner: AlignerStep())
        let record = try String(contentsOf: try XCTUnwrap(result.recordURL), encoding: .utf8)
        XCTAssertTrue(record.contains("2.28-test"), "the step's own version is recorded")
        XCTAssertTrue(record.contains("minimap2"))
    }

    func testCompletionWordsUseTheSingularAndDropAnEmptySecondSentence() {
        XCTAssertEqual(AmpliconDownsampleMessages.completion(kept: 1, total: 1, amplicons: 1, underCap: 0, cap: 1000, unit: .read),
                       "Kept 1 of 1 read in 1 amplicon.")
        XCTAssertEqual(AmpliconDownsampleMessages.completion(kept: 2000, total: 9000, amplicons: 3, underCap: 1, cap: 1000, unit: .pair),
                       "Kept 2,000 of 9,000 read pairs in 3 amplicons. 1 amplicon had fewer than 1,000 and kept every read pair.")
    }

    func testTheCentroidMergeShipsOnAndTheIdentityMergeOff() {
        XCTAssertTrue(AmpliconDownsamplingDefaults.productEndGrouping, "A3's centroid merge is on (brief L1b item 4)")
        XCTAssertNil(AmpliconDownsamplingDefaults.centroidMergeIdentity)
        XCTAssertFalse(AmpliconCentroidMergeStage(identity: AmpliconDownsamplingDefaults.centroidMergeIdentity).isEnabled)
    }

    /// A child written inside a project names its parent from the project root, as the demultiplex writers do, so the
    /// path still resolves after the App moves the child into the parent's `derivatives/` folder (Q-A5).
    func testAChildInAProjectNamesItsParentFromTheProjectRoot() async throws {
        let set = "set1a_ill2x150"
        let project = folder.appendingPathComponent("study.lungfish", isDirectory: true)
        let parent = project.appendingPathComponent("parent.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let copies = ["R1.fastq", "R2.fastq"].map { parent.appendingPathComponent($0) }
        for copy in copies {
            try FileManager.default.copyItem(at: AmpliconFixtures.url("\(set)/\(copy.lastPathComponent)"), to: copy)
        }
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                                   output: "\(project.lastPathComponent)/child.lungfishfastq")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertEqual(manifest.parentBundleRelativePath, "@/parent.lungfishfastq")
        XCTAssertEqual(manifest.rootBundleRelativePath, "@/parent.lungfishfastq")
        XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.parentBundleRelativePath, from: result.output).path,
                       parent.standardizedFileURL.path)
    }

    /// `bundle` made inside `study.lungfish` holding copies of the set's FASTQ files, as an imported FASTQ bundle does.
    private func projectBundle(_ name: String, set: String) throws -> (bundle: URL, reads: [URL]) {
        let bundle = folder.appendingPathComponent("study.lungfish/\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let copies = ["R1.fastq", "R2.fastq"].map { bundle.appendingPathComponent($0) }
        for copy in copies {
            try FileManager.default.copyItem(at: AmpliconFixtures.url("\(set)/\(copy.lastPathComponent)"), to: copy)
        }
        return (bundle, copies)
    }

    /// B1 of reviews/L1b.md (b): `@/` resolves only from a child that sits in a project, so a child written outside one
    /// keeps the `..` path to its parent, even when the parent sits in a project.
    func testAChildOutsideAProjectKeepsTheDotPathToItsParent() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try projectBundle("parent", set: set)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("elsewhere", isDirectory: true),
                                                withIntermediateDirectories: true)
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                                   output: "elsewhere/child.lungfishfastq")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertTrue(manifest.parentBundleRelativePath.hasPrefix(".."), manifest.parentBundleRelativePath)
        XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.parentBundleRelativePath, from: result.output).path,
                       parent.standardizedFileURL.path)
    }

    /// B1 of reviews/L1b.md (a): a derived parent in a project stores its root as `@/...`, so the child names that root,
    /// not `<parent>/@/...`.
    func testAChildOfADerivedParentInAProjectNamesTheRealRoot() async throws {
        let set = "set1a_ill2x150"
        let (root, _) = try projectBundle("root", set: set)
        let (parent, copies) = try projectBundle("parent", set: set)
        let earlier = FASTQDerivativeOperation(kind: .lengthFilter)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "parent", parentBundleRelativePath: "@/root.lungfishfastq", rootBundleRelativePath: "@/root.lungfishfastq",
                rootFASTQFilename: "R1.fastq", payload: .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"),
                lineage: [earlier], operation: earlier,
                cachedStatistics: .countsOnlyFixture(readCount: 251, baseCount: 0), pairingMode: .pairedEnd, sequenceFormat: .fastq
            ),
            in: parent
        )
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                                   output: "study.lungfish/child.lungfishfastq")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertEqual(manifest.parentBundleRelativePath, "@/parent.lungfishfastq")
        XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.rootBundleRelativePath, from: result.output).path,
                       root.standardizedFileURL.path, manifest.rootBundleRelativePath)
        XCTAssertEqual(manifest.rootFASTQFilename, "R1.fastq")
        XCTAssertEqual(manifest.lineage.count, 2, "the child's lineage continues the parent's")
    }

    /// R-BIO-1 item 4: the 1% whole share is off, so `unassigned` is capped as one amplicon at any share.
    func testUnassignedHasNoWholeShare() {
        XCTAssertEqual(AmpliconDownsamplingDefaults.unassignedWholeShare, 0)
    }

    /// The "capped as one amplicon" line is true only when `unassigned` was capped: never under `--unassigned keep`.
    func testTheCappedUnassignedLineFollowsThePolicy() async throws {
        struct HalfBinner: AmpliconBinningStage {
            var name: String { "half" }
            var isEnabled: Bool { true }
            func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
                let group = state.addGroup(named: "G")
                for unit in stride(from: 0, to: state.table.count, by: 2) { state.groupOfUnit[unit] = group }
            }
        }
        func infos(_ policy: AmpliconUnassignedPolicy, output: String) async throws -> [String] {
            let collected = EventBox()
            var options = AmpliconDownsampleOptions()
            options.cap = 50
            options.threads = 1
            options.unassigned = policy
            let request = AmpliconDownsampleRequest(
                input: AmpliconDownsampleInput(reads: .single(AmpliconFixtures.url("set3_ont/reads.fastq"))),
                output: folder.appendingPathComponent(output, isDirectory: true), options: options
            )
            _ = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner()).run(
                request, binning: .stages(name: "test", [HalfBinner()]), events: { collected.append($0) }
            )
            return collected.events.compactMap { event -> String? in
                if case .info(let text) = event { return text }
                return nil
            }
        }
        let kept = try await infos(.keep, output: "keep.lungfishfastq")
        XCTAssertFalse(kept.contains { $0.contains("capped as one amplicon") }, "\(kept)")
        let capped = try await infos(.cap, output: "cap.lungfishfastq")
        XCTAssertTrue(capped.contains { $0.contains("capped as one amplicon") }, "\(capped)")
    }

    /// SF2 of reviews/L2.md: `--assignments-out` never replaces a file, and a missing folder or a path inside the child
    /// is a usage error before the run reads a read.
    func testAssignmentsOutRefusesAnExistingFileAMissingFolderAndAPathInsideTheChild() async throws {
        let existing = folder.appendingPathComponent("a.tsv")
        try Data("keep me\n".utf8).write(to: existing)
        let child = folder.appendingPathComponent("child.lungfishfastq", isDirectory: true)
        let set = "set1a_ill2x150"
        for (index, target) in [existing, folder.appendingPathComponent("missing/b.tsv"),
                                child.appendingPathComponent("c.tsv")].enumerated() {
            var options = AmpliconDownsampleOptions()
            options.cap = 50
            options.threads = 1
            options.assignmentsOut = target
            let request = AmpliconDownsampleRequest(
                input: AmpliconDownsampleInput(reads: .paired(r1: AmpliconFixtures.url("\(set)/R1.fastq"),
                                                              r2: AmpliconFixtures.url("\(set)/R2.fastq"))),
                output: child, options: options
            )
            do {
                _ = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner()).run(
                    request, binning: .stages(name: "test", [AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set))])
                )
                XCTFail("case \(index): \(target.path) must be refused")
            } catch let error as AmpliconDownsampleError {
                XCTAssertEqual(error.exitCode, 64, "case \(index): \(error.localizedDescription)")
            }
            try? FileManager.default.removeItem(at: child)
        }
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "keep me\n", "the existing file keeps its bytes")
    }

    /// R-BIO-2 items 1 and 3: de novo bins are not validated for ONT reads, so ONT with no primer BED is refused with
    /// the ruling's words and exit 65, before any tool runs and before the child folder exists.
    func testOntWithoutAPrimerBEDIsRefusedBeforeAnyToolRuns() async throws {
        for platform in [AmpliconPlatform.ont, nil] {
            let counter = AmpliconToolCallCounter()
            var options = AmpliconDownsampleOptions()
            options.cap = 50
            options.threads = 1
            options.platform = platform
            let child = folder.appendingPathComponent("ont.lungfishfastq", isDirectory: true)
            let request = AmpliconDownsampleRequest(
                input: AmpliconDownsampleInput(reads: .single(AmpliconFixtures.url("set3_ont/reads.fastq"))),
                output: child, options: options
            )
            do {
                _ = try await AmpliconDownsamplingService(toolRunner: AmpliconCountingRunner(counter: counter)).run(request)
                XCTFail("ONT de novo must be refused (platform \(String(describing: platform)))")
            } catch let error as AmpliconDownsampleError {
                XCTAssertEqual(error.exitCode, 65)
                XCTAssertEqual(error.localizedDescription,
                               "De novo amplicon bins are not validated for Oxford Nanopore reads: in tests they mixed "
                                   + "unrelated amplicons. Give the primer scheme (--primer-bed and the reference) to "
                                   + "downsample ONT reads.")
            }
            XCTAssertEqual(counter.calls, 0, "no tool runs")
            XCTAssertFalse(FileManager.default.fileExists(atPath: child.path), "no child folder")
            let scratch = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".amplicon-downsample-") }
            XCTAssertEqual(scratch, [])
            try? FileManager.default.removeItem(at: child)
        }
    }

    /// R-BIO-2 item 1 as a table: de novo is validated for Illumina only. A5 allows SUP de novo by changing
    /// `deNovoONTSuperAccuracy` and the `.ontSuperAccuracy` entry here.
    func testDeNovoIsValidatedForIlluminaOnlyToday() {
        let table = Dictionary(uniqueKeysWithValues: AmpliconAccuracyMode.allCases.map {
            ($0, AmpliconDownsamplingDefaults.deNovoValidation(for: $0))
        })
        XCTAssertEqual(table, [.illumina: .validated, .ont: .notValidated, .ontSuperAccuracy: .notValidated])
        XCTAssertEqual(AmpliconAccuracyMode.of(.illumina), .illumina)
        XCTAssertEqual(AmpliconAccuracyMode.of(.ont), .ont)
    }

    /// Placeholder quality: reads whose bases all carry one score (SRA Lite) skip the quality floor, the record says so,
    /// and one info line tells the caller. Illumina pairs and ONT reads alike.
    func testConstantScoresSkipTheQualityFloorAndTheRecordSaysSo() async throws {
        for set in ["set1a_ill2x150", "set3_ont"] {
            let sources = set == "set3_ont" ? ["reads.fastq"] : ["R1.fastq", "R2.fastq"]
            let flattened = try sources.map { name -> URL in
                let text = try String(contentsOf: AmpliconFixtures.url("\(set)/\(name)"), encoding: .utf8)
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { offset, line in
                    offset % 4 == 3 ? String(repeating: "+", count: line.count) : String(line)
                }
                let url = folder.appendingPathComponent("\(set)-\(name)")
                try Data(lines.joined(separator: "\n").utf8).write(to: url)
                return url
            }
            let (parent, copies) = try parentBundle(flattened, name: "\(set)-lite.lungfishfastq")
            let reads: AmpliconDownsampleInput.Reads = copies.count == 2 ? .paired(r1: copies[0], r2: copies[1]) : .single(copies[0])
            let collected = EventBox()
            let result = try await run(reads, parent: parent, cap: 50,
                                       binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                                       output: "\(set)-cap.lungfishfastq", events: { collected.append($0) })
            let infos = collected.events.compactMap { event -> String? in
                if case .info(let text) = event { return text }
                return nil
            }
            let line = "These reads carry placeholder quality scores, one value on every base as SRA Lite writes them, "
                + "so the quality floor was not applied."
            XCTAssertEqual(infos.filter { $0 == line }.count, 1, "\(set): \(infos)")
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output), set)
            XCTAssertNil(manifest.operation.ampliconDownsample?.minMeanQuality, "\(set): no floor was applied")
            let record = try String(contentsOf: try XCTUnwrap(result.recordURL), encoding: .utf8)
            XCTAssertTrue(record.contains("qualityScoresArePlaceholders"), set)
            XCTAssertTrue(record.contains("qualityFloorApplied"), set)
        }
    }

    /// The other half of the placeholder check (review F2, SF2): a bundle whose manifest marks its scores as placeholders
    /// skips the quality floor though its reads carry varied scores, so the scan of the first reads cannot be what decides
    /// it. The mark is the one way a bundle that LGE wrote with invented scores is known.
    func testABundleMarkedAsPlaceholderScoresSkipsTheFloorWhateverTheScoresSay() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try parentBundle([AmpliconFixtures.url("\(set)/R1.fastq"), AmpliconFixtures.url("\(set)/R2.fastq")])
        let varied = try String(contentsOf: copies[0], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated().filter { $0.offset % 4 == 3 }.contains { Set($0.element).count > 1 }
        XCTAssertTrue(varied, "the reads carry varied scores, so only the mark can skip the floor")
        let earlier = FASTQDerivativeOperation(kind: .demultiplex)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "parent", parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "R1.fastq",
                payload: .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"), lineage: [earlier], operation: earlier,
                cachedStatistics: .countsOnlyFixture(readCount: 251, baseCount: 0), pairingMode: .pairedEnd,
                qualityScoresArePlaceholders: true
            ),
            in: parent
        )
        let collected = EventBox()
        let result = try await run(.paired(r1: copies[0], r2: copies[1]), parent: parent, cap: 50,
                                   binner: AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set)),
                                   output: "marked-cap.lungfishfastq", events: { collected.append($0) })
        let infos = collected.events.compactMap { event -> String? in
            if case .info(let text) = event { return text }
            return nil
        }
        let line = "These reads carry placeholder quality scores, one value on every base as SRA Lite writes them, "
            + "so the quality floor was not applied."
        XCTAssertEqual(infos.filter { $0 == line }.count, 1, "\(infos)")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertEqual(manifest.operation.ampliconDownsample?.cap, 50)
        XCTAssertNil(manifest.operation.ampliconDownsample?.minMeanQuality, "the mark skips the floor")
    }

    private func sha256(_ url: URL) throws -> String {
        try ProvenanceFileHasher.sha256(of: url)
    }
}

/// Counts the tool runs of ``AmpliconCountingRunner``.
final class AmpliconToolCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
}

/// A tool runner that counts its runs and fails each one, for tests that no tool may reach.
struct AmpliconCountingRunner: AmpliconToolRunning {
    let counter: AmpliconToolCallCounter

    func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult {
        counter.increment()
        return NativeToolResult(exitCode: 1, stdout: "", stderr: "stand-in", arguments: [tool.executableName] + arguments)
    }

    func version(of tool: NativeTool) async -> String? { nil }
}

final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [AmpliconDownsampleEvent] = []
    func append(_ event: AmpliconDownsampleEvent) { lock.lock(); stored.append(event); lock.unlock() }
    var events: [AmpliconDownsampleEvent] { lock.lock(); defer { lock.unlock() }; return stored }
}
