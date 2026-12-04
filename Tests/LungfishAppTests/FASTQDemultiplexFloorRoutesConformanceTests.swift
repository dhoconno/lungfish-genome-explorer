// FASTQDemultiplexFloorRoutesConformanceTests.swift - The floor's words on every route of a real Cutadapt demultiplex
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Trust session lane FIX-FLOOR, backlog FLOOR-WINDOW-ROUTES-UNPROVEN (ruling BIO-PROBES-ASIF item 2). The window says the
// floor's two lines, the within-chance line and the not-in-pool limit (`FASTQDemultiplexChanceNotice+Floor.swift`), and
// they are the words that make DEMUX-FLOOR-DECOY-MAX and DEMUX-FLOOR-SATURATED-KIT Known limits. This runs the dialog's
// request through `FASTQOperationExecutionService` and the built `lungfish-cli` with managed cutadapt, the way the window
// runs it (`MainSplitViewController+GenomicsDisplay.swift`), on each route the dialog reaches: a FASTQ and a FASTA bundle,
// one input and two, in each output mode the dialog offers (per input and grouped). Each result must give both lines.
// `FASTQDemultiplexFloorRoutesTests` is its stand-in, which needs no tool.
//
// It skips when cutadapt or the built CLI is missing, and fails then under LUNGFISH_REQUIRE_TOOLS=1.

import Foundation
import Synchronization
import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class FASTQDemultiplexFloorRoutesConformanceTests: XCTestCase {
    private var root: URL!
    private var cli: URL!

    override func setUpWithError() throws {
        guard let built = CLISIGTERMHarness.cliBinaryURL(for: Self.self) else {
            try ToolAvailability.skipOrFail("no lungfish-cli is built beside the test bundle")
        }
        cli = built
        root = try TestTempDirectory.make(prefix: "floor-routes")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
    }

    /// The two barcodes of the sheet and their reverse complements.
    private static let (s1, s1RC, s2, s2RC) = ("GTATCGTCGT", "ACGACGATAC", "ACGTTGCAAC", "GTTGCAACGT")

    /// 3,000 reads of 60 bases in `format`. 200 carry S1 at the 5' end and its reverse complement at the 3' end, so a
    /// 5', 3' or both-ends search finds them and S1 beats the floor. 2 carry S2 the same way, a count within chance that
    /// the floor names. The rest are random bases from a fixed seed.
    ///
    /// `counted` names the reads as `CountedFASTQMaterializer` does, `u000001;size=N`, which the reads of a Fluidigm bundle
    /// built from the counts of a FASTA carry with a written `I` on every base (FLUIDIGM-CUTADAPT-ROUTES-UNTESTED).
    private func writeReads(_ format: SequenceFormat, seed: UInt64, paired: Bool = false, counted: Bool = false, to url: URL) throws {
        var state = seed
        var text = ""
        for index in 0..<3_000 {
            let (head, tail) = index < 200 ? (Self.s1, Self.s1RC) : (index < 202 ? (Self.s2, Self.s2RC) : ("", ""))
            var read = head
            while read.count < 60 - tail.count {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                read += ["A", "C", "G", "T"][Int((state >> 33) % 4)]
            }
            read += tail
            let quality = String(repeating: "I", count: 60)
            let readName = counted ? String(format: "u%06d;size=%d", index + 1, 1 + index % 7) : "r\(index)"
            if paired {
                // An interleaved pair: the read as mate 1 and again as mate 2, so both mates carry the barcode at each end.
                text += "@r\(index)/1\n\(read)\n+\n\(quality)\n@r\(index)/2\n\(read)\n+\n\(quality)\n"
            } else {
                text += format == .fasta ? ">\(readName)\n\(read)\n" : "@\(readName)\n\(read)\n+\n\(quality)\n"
            }
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// A reads bundle in `project` that holds one file of `format`, as the sidebar hands it to the dialog.
    private func makeInput(
        _ name: String, _ format: SequenceFormat, seed: UInt64, counted: Bool = false, in project: URL,
        paired: Bool = false, derived: Bool = false
    ) throws -> URL {
        let bundle = project.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        guard derived else {
            try writeReads(
                format, seed: seed, paired: paired, counted: counted,
                to: bundle.appendingPathComponent(format == .fasta ? "reads.fasta" : "reads.fastq")
            )
            return bundle
        }
        // A virtual derivative, as the sidebar offers it: no reads of its own, only the IDs of the reads it keeps (all 3,000)
        // and a preview, with the bundle that holds the reads as its root.
        let source = project.appendingPathComponent("\(name)-source.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let sourceReads = source.appendingPathComponent("reads.fastq")
        try writeReads(.fastq, seed: seed, paired: paired, to: sourceReads)
        try (0..<3_000).map { "r\($0)" }.joined(separator: "\n").appending("\n")
            .write(to: bundle.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        let head = try String(contentsOf: sourceReads, encoding: .utf8).split(separator: "\n").prefix(40).joined(separator: "\n")
        try (head + "\n").write(to: bundle.appendingPathComponent("preview.fastq"), atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .searchText, query: "r")
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name,
                parentBundleRelativePath: "@/\(source.lastPathComponent)",
                rootBundleRelativePath: "@/\(source.lastPathComponent)",
                rootFASTQFilename: "reads.fastq",
                payload: .subset(readIDListFilename: "read-ids.txt"),
                lineage: [operation],
                operation: operation,
                cachedStatistics: .countsOnlyFixture(readCount: 3_000, baseCount: 180_000),
                pairingMode: .singleEnd,
                sequenceFormat: .fastq
            ),
            in: bundle
        )
        return bundle
    }

    /// `paired` writes each input as an interleaved FASTQ of mates, `derived` makes each a virtual derivative of a bundle that
    /// holds the reads. Both are off for the routes above them.
    private struct Route {
        let label: String
        let inputs: [(name: String, format: SequenceFormat)]
        let mode: FASTQOperationOutputMode
        var paired = false
        var derived = false
    }

    /// Every route the dialog reaches for Demultiplex Barcodes. Its output picker offers per input and grouped
    /// (`FASTQOperationDialogState.outputStrategyOptions`), and it offers the tool on FASTA (`supportsFASTA`).
    private static let routes: [Route] = [
        Route(label: "FASTQ per input", inputs: [("pool", .fastq)], mode: .perInput),
        Route(label: "FASTQ grouped", inputs: [("pool", .fastq)], mode: .groupedResult),
        Route(label: "FASTA per input", inputs: [("pool", .fasta)], mode: .perInput),
        Route(label: "FASTA grouped", inputs: [("pool", .fasta)], mode: .groupedResult),
        Route(label: "two FASTQ per input", inputs: [("poolA", .fastq), ("poolB", .fastq)], mode: .perInput),
        Route(label: "two FASTQ grouped", inputs: [("poolA", .fastq), ("poolB", .fastq)], mode: .groupedResult),
        Route(label: "FASTQ and FASTA grouped", inputs: [("poolA", .fastq), ("poolB", .fasta)], mode: .groupedResult),
        // The routes of DEMUX-GROUPED-FLOOR-TEST-GAPS: two FASTA inputs, a FASTA input ahead of a FASTQ one, a paired input
        // and a virtual derived bundle, each per input and grouped where the dialog offers both.
        Route(label: "two FASTA per input", inputs: [("poolA", .fasta), ("poolB", .fasta)], mode: .perInput),
        Route(label: "two FASTA grouped", inputs: [("poolA", .fasta), ("poolB", .fasta)], mode: .groupedResult),
        Route(label: "FASTA and FASTQ grouped", inputs: [("poolA", .fasta), ("poolB", .fastq)], mode: .groupedResult),
        Route(label: "paired FASTQ per input", inputs: [("pool", .fastq)], mode: .perInput, paired: true),
        Route(label: "paired FASTQ grouped", inputs: [("pool", .fastq)], mode: .groupedResult, paired: true),
        Route(label: "derived bundle per input", inputs: [("pool", .fastq)], mode: .perInput, derived: true),
        Route(label: "derived bundle grouped", inputs: [("pool", .fastq)], mode: .groupedResult, derived: true),
    ]

    func testEveryRouteOfARealCutadaptDemultiplexGivesTheFloorsWords() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let cli = try XCTUnwrap(cli)
        var missed: [String] = []
        for (index, route) in Self.routes.enumerated() {
            let project = root.appendingPathComponent("route-\(index).lungfish", isDirectory: true)
            let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
            try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
            let inputs = try route.inputs.enumerated().map { offset, input in
                try makeInput(
                    input.name, input.format, seed: UInt64(7 + offset), in: project, paired: route.paired, derived: route.derived
                )
            }
            let sheet = project.appendingPathComponent("sheet.csv")
            try "id,sequence\nS1,\(Self.s1)\nS2,\(Self.s2)\n".write(to: sheet, atomically: true, encoding: .utf8)
            let request = FASTQOperationLaunchRequest.derivative(
                request: .demultiplex(
                    kitID: "sheet", customCSVPath: sheet.path, location: "bothends", symmetryMode: nil,
                    maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                    trimBarcodes: true, sampleAssignments: nil, kitOverride: nil
                ),
                inputURLs: inputs, outputMode: route.mode
            )
            let log = Mutex<[String]>([])
            let service = FASTQOperationExecutionService(
                commandRunner: LungfishCLIProcessRunner(cliURLProvider: { cli }),
                directImporter: BundleFASTQOperationImporter(destinationDirectory: analyses)
            )
            let result: FASTQOperationExecutionResult
            do {
                result = try await service.execute(
                    request: request,
                    workingDirectory: analyses.appendingPathComponent("demultiplex-run", isDirectory: true),
                    logHandler: { _, message in log.withLock { $0.append(message) } }
                )
            } catch {
                missed.append("\(route.label): the run failed: \(error.localizedDescription)")
                continue
            }
            let floorLine = FASTQDemultiplexChanceNotice.floorNotice(for: result)
            let limitLine = FASTQDemultiplexChanceNotice.floorLimitLine(for: result)
            let logSaysChance = log.withLock { $0.contains { $0.contains("chance") || $0.contains("not in your pool") } }
            let argvInputs = inputs.filter { input in result.executedInvocations.contains { $0.arguments.contains(input.path) } }
            print(
                "FLOOR-ROUTE \(route.label): invocations=\(result.executedInvocations.count) "
                    + "inputsInArgv=\(argvInputs.count)/\(inputs.count) "
                    + "imported=\(result.importedURLs.map(\.lastPathComponent)) "
                    + "container=\(result.groupedContainerURL?.lastPathComponent ?? "nil") "
                    + "floorLine=\(floorLine != nil) limitLine=\(limitLine != nil) logSaysChance=\(logSaysChance)"
            )
            if floorLine == nil { missed.append("\(route.label): no floor line") }
            if limitLine == nil { missed.append("\(route.label): no limit line") }
            // DEMUX-GROUPED-DROPS-INPUTS: every input is in a command. A grouped run of two datasets of one format
            // ran one command that named the first.
            if argvInputs.count != inputs.count {
                missed.append("\(route.label): the commands name \(argvInputs.count) of \(inputs.count) inputs")
            }
            // The paired routes read their file as pairs (W6-5 review SF1). The command's argv names no layout, since the CLI reads
            // the mates by name, so the check is the run's own record: its manifest counts the pairs the mate rule placed, 3,000
            // for a file of 3,000 interleaved pairs, and counts none (nil) when the file ran as single reads.
            if route.paired {
                let pairs = FASTQDemultiplexChanceNotice.runFolders(for: result).compactMap { DemultiplexManifest.load(from: $0)?.mateCalls?.pairs }
                if pairs != [3_000] { missed.append("\(route.label): the command did not read the file as pairs (the record counts \(pairs))") }
            }
            // A run of several commands names the input of each line, and a run of one command names none
            // (BIO review of FIX-FLOOR, fold 2): the line is a fact about the run, not a guess at the words.
            if let floorLine {
                let several = result.executedInvocations.count > 1
                if several && !floorLine.contains("S2 in pool") { missed.append("\(route.label): the line names no input") }
                if !several && floorLine.contains("S2 in ") { missed.append("\(route.label): one command names an input") }
            }
        }
        XCTAssertEqual(missed, [], "a route of the dialog misses the floor's words")
    }

    /// W14-2, FLUIDIGM-CUTADAPT-ROUTES-UNTESTED. The cutadapt route of Demultiplex Barcodes (`DemultiplexingPipeline`,
    /// `.demuxedVirtual` children) marks a child of reads built from sequence counts and stores its statistics without
    /// quality figures, and leaves a child of other reads unmarked. The Swift-native routes have stand-in cases
    /// (`DemultiplexingPipelineTests.testAChildOfPlaceholderReadsIsMarked`), and no case ran this route with the tool. The
    /// input is the reads of a Fluidigm sample, `u000001;size=N` with `I` on every base, in a derived bundle whose manifest
    /// holds no mark, so the reader tells it by its own records. The ONT demultiplex has a cutadapt route too (`ONTPacBioBarcodeDemuxMaterializer`),
    /// which no run reaches, since every barcode sheet it loads has sample assignments and takes the exact route.
    func testARealCutadaptDemultiplexMarksTheChildrenOfCountedReadsAndStoresNoQualityFigures() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let cli = try XCTUnwrap(cli)
        for (label, counted) in [("counted reads", true), ("measured reads", false)] {
            let project = root.appendingPathComponent("\(counted ? "counted" : "measured").lungfish", isDirectory: true)
            let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
            try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
            let input = try makeInput("pool", .fastq, seed: 7, counted: counted, in: project)
            // A bundle that holds a derived manifest, with no mark on it. The pipeline writes the manifest of each child, and so
            // its mark, only for such a source (`FASTQDerivedPayloadRoot.childRoot`). The children of a plain bundle are files.
            let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 3_000)
            try FASTQBundle.saveDerivedManifest(
                FASTQDerivedBundleManifest(
                    name: "pool", parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "reads.fastq",
                    payload: .full(fastqFilename: "reads.fastq"), lineage: [operation], operation: operation,
                    cachedStatistics: .empty, pairingMode: .singleEnd, qualityScoresArePlaceholders: nil
                ),
                in: input
            )
            let sheet = project.appendingPathComponent("sheet.csv")
            try "id,sequence\nS1,\(Self.s1)\nS2,\(Self.s2)\n".write(to: sheet, atomically: true, encoding: .utf8)
            let request = FASTQOperationLaunchRequest.derivative(
                request: .demultiplex(
                    kitID: "sheet", customCSVPath: sheet.path, location: "bothends", symmetryMode: nil,
                    maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                    trimBarcodes: true, sampleAssignments: nil, kitOverride: nil
                ),
                inputURLs: [input], outputMode: .perInput
            )
            let service = FASTQOperationExecutionService(
                commandRunner: LungfishCLIProcessRunner(cliURLProvider: { cli }),
                directImporter: BundleFASTQOperationImporter(destinationDirectory: analyses)
            )
            let result = try await service.execute(
                request: request,
                workingDirectory: analyses.appendingPathComponent("demultiplex-run", isDirectory: true),
                logHandler: { _, _ in }
            )

            // Every bundle under the project, wherever the run put it, whose manifest names a barcode of the sheet.
            var bundles: [URL] = []
            let inside = FileManager.default.enumerator(at: project, includingPropertiesForKeys: nil)
            while let next = inside?.nextObject() as? URL {
                if FASTQBundle.isBundleURL(next) { bundles.append(next) }
            }
            let children = bundles.compactMap { bundle -> (barcode: String, bundle: URL, manifest: FASTQDerivedBundleManifest?)? in
                let barcode = bundle.deletingPathExtension().lastPathComponent
                guard ["S1", "S2"].contains(barcode) else { return nil }
                return (barcode, bundle, FASTQBundle.loadDerivedManifest(in: bundle))
            }
            print(
                "PLACEHOLDER-ROUTE \(label): "
                    + children.map { "\($0.barcode) mark=\(String(describing: $0.manifest?.qualityScoresArePlaceholders))" }
                        .joined(separator: " ")
            )
            XCTAssertEqual(children.map(\.barcode).sorted(), ["S1", "S2"], "\(label): the run made a child of each barcode")
            XCTAssertTrue(
                children.contains { $0.barcode == "S1" && ($0.manifest?.cachedStatistics.readCount ?? 0) > 0 },
                "\(label): the run made no child of barcode S1 that holds reads"
            )
            for (barcode, _, found) in children {
                let manifest = try XCTUnwrap(found, "\(label), \(barcode): the child holds a derived manifest")
                let statistics = manifest.cachedStatistics
                if counted {
                    XCTAssertEqual(manifest.qualityScoresArePlaceholders, true, "\(label), \(barcode): the child carries the mark")
                    XCTAssertEqual(statistics.meanQuality, 0, "\(label), \(barcode): Mean Q of reads no instrument scored")
                    XCTAssertEqual(statistics.q30Percentage, 0, "\(label), \(barcode): Q30")
                    XCTAssertTrue(statistics.qualityScoreHistogram.isEmpty, "\(label), \(barcode): score histogram")
                    XCTAssertTrue(statistics.perPositionQuality.isEmpty, "\(label), \(barcode): per-position quality")
                } else {
                    XCTAssertNil(manifest.qualityScoresArePlaceholders, "\(label), \(barcode): a child of other reads carries no mark")
                }
            }
        }
    }

    /// X10-8 probe, DEMUX-TRIMBARCODES-PLAIN-CHILD-NO-MARK (tsv:314, review X7-3 R2). The same run on a plain bundle, one with
    /// no derived manifest, whose children hold no manifest and so no stored mark. Their display rests on the reader's own-reads
    /// test (`FASTQQualityScoreOrigin`) and `FASTQStatisticsDisplayRules.statisticsToShow(_:readsAt:)`. A third barcode's reads
    /// are the barcode alone, so trimming leaves them no bases.
    func testARealCutadaptDemultiplexOfAPlainBundleOfCountedReadsShowsNoQualityFiguresForItsChildren() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let cli = try XCTUnwrap(cli)
        let (s3, s3RC) = ("TTGGCCAATG", "CATTGGCCAA")
        let q40 = FASTQDatasetStatistics(
            readCount: 3, baseCount: 30, meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
            medianReadLength: 10, n50ReadLength: 10, meanQuality: 40, q20Percentage: 100, q30Percentage: 100,
            gcContent: 0.5, readLengthHistogram: [10: 3], qualityScoreHistogram: [40: 30], perPositionQuality: []
        )
        for (label, counted) in [("counted reads", true), ("measured reads", false)] {
            let project = root.appendingPathComponent("plain-\(counted ? "counted" : "measured").lungfish", isDirectory: true)
            let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
            try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
            let input = try makeInput("pool", .fastq, seed: 7, counted: counted, in: project)
            let reads = input.appendingPathComponent("reads.fastq")
            let alone = (0..<20).map { index in
                let name = counted ? String(format: "u%06d;size=1", 3_001 + index) : "r\(3_000 + index)"
                return "@\(name)\n\(s3)\(s3RC)\n+\n\(String(repeating: "I", count: 20))\n"
            }.joined()
            try (String(contentsOf: reads, encoding: .utf8) + alone).write(to: reads, atomically: true, encoding: .utf8)
            XCTAssertNil(FASTQBundle.loadDerivedManifest(in: input), "\(label): the input is a plain bundle")
            let sheet = project.appendingPathComponent("sheet.csv")
            try "id,sequence\nS1,\(Self.s1)\nS2,\(Self.s2)\nS3,\(s3)\n".write(to: sheet, atomically: true, encoding: .utf8)
            let request = FASTQOperationLaunchRequest.derivative(
                request: .demultiplex(
                    kitID: "sheet", customCSVPath: sheet.path, location: "bothends", symmetryMode: nil,
                    maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                    trimBarcodes: true, sampleAssignments: nil, kitOverride: nil
                ),
                inputURLs: [input], outputMode: .perInput
            )
            let service = FASTQOperationExecutionService(
                commandRunner: LungfishCLIProcessRunner(cliURLProvider: { cli }),
                directImporter: BundleFASTQOperationImporter(destinationDirectory: analyses)
            )
            _ = try await service.execute(
                request: request,
                workingDirectory: analyses.appendingPathComponent("demultiplex-run", isDirectory: true),
                logHandler: { _, _ in }
            )

            var children: [(barcode: String, bundle: URL)] = []
            var named: [String] = []
            let inside = FileManager.default.enumerator(at: project, includingPropertiesForKeys: nil)
            while let next = inside?.nextObject() as? URL {
                guard ["S1", "S2", "S3"].contains(where: { next.lastPathComponent.hasPrefix($0) }) else { continue }
                named.append(String(next.path.dropFirst(project.path.count + 1)))
                let barcode = next.deletingPathExtension().lastPathComponent
                if FASTQBundle.isBundleURL(next), ["S1", "S2", "S3"].contains(barcode) { children.append((barcode, next)) }
            }
            print("PLAIN-CHILD \(label): " + named.sorted().joined(separator: " "))
            XCTAssertTrue(children.contains { $0.barcode == "S1" }, "\(label): the run made a child bundle of barcode S1")
            for (barcode, child) in children {
                let file = FASTQBundle.resolvePrimaryFASTQURL(for: child)
                let bytes = file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
                let placeholder = FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: child)
                let shown = FASTQStatisticsDisplayRules.meanQualityText(
                    FASTQStatisticsDisplayRules.statisticsToShow(q40, readsAt: child)
                )
                print(
                    "PLAIN-CHILD \(label) \(barcode): manifest=\(FASTQBundle.loadDerivedManifest(in: child) != nil) "
                        + "file=\(file?.lastPathComponent ?? "none") bytes=\(bytes) placeholder=\(placeholder) meanQ=\(shown)"
                )
                guard bytes > 0 else { continue }
                if counted {
                    XCTAssertTrue(placeholder, "\(label), \(barcode): the reader does not know the child's counted reads")
                    XCTAssertEqual(shown, FASTQStatisticsDisplayRules.noQualityScores, "\(label), \(barcode): the cards")
                    let stored = file.flatMap { FASTQMetadataStore.load(for: $0)?.computedStatistics }
                    let storedText = stored.map { "\($0.meanQuality)" } ?? "none"
                    print("PLAIN-CHILD \(label) \(barcode): stored meanQ=\(storedText)")
                    if let stored {
                        XCTAssertEqual(stored.meanQuality, 0, "\(label), \(barcode): the stored mean Q")
                        XCTAssertEqual(stored.q30Percentage, 0, "\(label), \(barcode): the stored Q30")
                    }
                } else {
                    XCTAssertFalse(placeholder, "\(label), \(barcode): a child of other reads reads as counted")
                    XCTAssertEqual(shown, "40.0", "\(label), \(barcode): the cards keep the figure")
                }
            }
        }
    }
}
