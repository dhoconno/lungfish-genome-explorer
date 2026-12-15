// FASTQBatchExportNameTests.swift - A batch FASTQ export keeps every file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BIO ruling 2026-12-14, Fault 1 (S1, silent data loss). A selection of several FASTQ datasets exported to one folder
// named each file from its own bundle only, so the amplicon children of two samples and `barcode01` of two
// demultiplex runs wrote one file each, and `--force` replaced any file already in the folder with no question. This
// class runs the batch on real files and on the runner the row tests use. The leaf is a stand-in shell script that
// keeps the real leaf's contract (it refuses an existing output unless `--force` is passed, it copies the bundle's
// reads to the output and it ends with the complete event). FASTQBundleExportCLIGUIParityReplayTests runs the built CLI.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishKit
import LungfishKitTestSupport
import LungfishWorkflow

@MainActor
final class FASTQBatchExportNameTests: XCTestCase {
    private var root: URL!
    private var folder: URL!
    private var leaf: URL!

    private let oldName = "S1-amplicon-cap-n1000.fastq.gz"
    private let oldContent = "an old file that is not reads\n"
    private let expectedNames = [
        "S1-amplicon-cap-n1000.fastq.gz", "S2-amplicon-cap-n1000.fastq.gz",
        "RunA-barcode01.fastq.gz", "RunB-barcode01.fastq.gz",
    ]

    /// The leaf's contract, as a shell script. Its argv is `fastq export reads <bundle> [--materialize-derived]
    /// --output <file> [--force] --format json`.
    private static let leafScript = #"""
    #!/bin/sh
    bundle="$4"
    shift 4
    out=""
    force=0
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --output) out="$2"; shift 2 ;;
        --force) force=1; shift ;;
        *) shift ;;
      esac
    done
    if [ -e "$out" ] && [ "$force" != 1 ]; then
      printf '%s\n' "{\"error\":\"$out already exists. Pass --force to replace it.\",\"event\":\"failed\",\"schemaVersion\":2}"
      exit 1
    fi
    if [ -f "$bundle/full.fastq" ]; then cp "$bundle/full.fastq" "$out"; else cp "$bundle/reads.fastq" "$out"; fi
    printf '%s\n' "{\"event\":\"complete\",\"outputs\":[\"$out\"],\"progress\":1,\"schemaVersion\":2}"
    exit 0
    """#

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastq-batch-export-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        leaf = root.appendingPathComponent("stand-in-leaf.sh")
        try Data(Self.leafScript.utf8).write(to: leaf)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leaf.path)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixture

    /// A derived bundle of `readCount` reads at `<sample>.lungfishfastq/<container>/<child>.lungfishfastq`.
    private func makeChild(sample: String, container: String, child: String, readCount: Int) throws -> URL {
        let staging = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let made = try FASTQBundleExportFixtures.makeDerivedBundle(in: staging)
        let parent = root.appendingPathComponent("project/\(sample).lungfishfastq/\(container)", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let destination = parent.appendingPathComponent("\(child).lungfishfastq", isDirectory: true)
        try FileManager.default.moveItem(at: made, to: destination)
        try FileManager.default.removeItem(at: staging)
        let reads = (0..<readCount).map { "@\(sample)-\(child)-\($0)\nACGT\n+\nIIII\n" }.joined()
        try Data(reads.utf8).write(to: destination.appendingPathComponent("full.fastq"))
        return destination
    }

    /// Two samples that each hold an amplicon child, and two demultiplex runs that each hold `barcode01`. The read
    /// counts are 1, 2, 3 and 4, so a file written from the wrong source shows.
    private func makeSources() throws -> [AppDelegate.FASTQBatchExportSource] {
        let specs: [(sample: String, container: String, child: String, reads: Int)] = [
            ("S1", "derivatives", "amplicon-cap-n1000", 1),
            ("S2", "derivatives", "amplicon-cap-n1000", 2),
            ("RunA", "demux", "barcode01", 3),
            ("RunB", "demux", "barcode01", 4),
        ]
        return try specs.map { spec in
            AppDelegate.FASTQBatchExportSource(
                bundleURL: try makeChild(sample: spec.sample, container: spec.container, child: spec.child, readCount: spec.reads),
                isDerived: true,
                title: "\(spec.sample) \(spec.child)"
            )
        }
    }

    private struct Run {
        let results: [AppDelegate.FASTQBundleExportResult]?
        let questions: [AppDelegate.FASTQBatchExportQuestion]
        let reporter: RecordingOperationReporter
    }

    /// Runs the batch into the folder on the stand-in leaf, answering the question with `answer`.
    /// `afterTheQuestion` runs once the answer is applied, just before the second export begins, as another program
    /// could make a file appear then.
    private func runBatch(
        _ sources: [AppDelegate.FASTQBatchExportSource],
        answer: AppDelegate.FASTQBatchExportAnswer,
        afterTheQuestion: (() -> Void)? = nil
    ) async -> Run {
        let reporter = RecordingOperationReporter()
        var questions: [AppDelegate.FASTQBatchExportQuestion] = []
        var exportsBegun = 0
        let leafURL = leaf!
        let results = await AppDelegate.runFASTQBatchExport(
            sources: sources,
            folderURL: folder,
            ask: { question in
                questions.append(question)
                return answer
            },
            runner: {
                if exportsBegun == 1 { afterTheQuestion?() }
                exportsBegun += 1
                return CLIViewerExportRunner(cliURLOverride: leafURL)
            },
            reporter: reporter
        )
        return Run(results: results, questions: questions, reporter: reporter)
    }

    private func folderFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func text(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    private func readCount(_ name: String) throws -> Int {
        try text(name).split(separator: "\n").count / 4
    }

    /// Whether each row's recorded argv carries `--force`, by the name of the file the row writes.
    private func forceByFile(_ reporter: RecordingOperationReporter) throws -> [String: Bool] {
        var forces: [String: Bool] = [:]
        for item in reporter.items {
            let command = try RecordedCLICommand.parse(item.cliCommand, as: FastqExportReadsSubcommand.self)
            forces[URL(fileURLWithPath: command.output.path).lastPathComponent] = command.output.force
        }
        return forces
    }

    /// The number the alert says it exported.
    private func alertCount(_ results: [AppDelegate.FASTQBundleExportResult]) throws -> Int {
        let summary = try XCTUnwrap(AppDelegate.fastqExportSummary(for: results))
        XCTAssertEqual(summary.title, "Export Complete")
        let words = summary.message.components(separatedBy: " ")
        return try XCTUnwrap(Int(words[2]), "the alert counts the files: \(summary.message)")
    }

    // MARK: - The names

    func testTheNamesFollowTheRuleAndNoNameRepeats() throws {
        let sources = try makeSources()
        XCTAssertEqual(AppDelegate.fastqBatchExportFilenames(for: sources), expectedNames)

        let repeated = [sources[0], sources[0], sources[0], sources[1]]
        XCTAssertEqual(AppDelegate.fastqBatchExportFilenames(for: repeated), [
            "S1-amplicon-cap-n1000.fastq.gz", "S1-amplicon-cap-n1000-2.fastq.gz",
            "S1-amplicon-cap-n1000-3.fastq.gz", "S2-amplicon-cap-n1000.fastq.gz",
        ], "a name still repeated gets -2 and -3 in selection order")

        XCTAssertEqual(
            AppDelegate.fastqExportSuggestedFilename(bundleURL: sources[0].bundleURL, isDerived: true),
            "amplicon-cap-n1000.fastq.gz", "a single export keeps the name the save panel suggests"
        )
    }

    /// The nested Subsample children of two samples (lane L10) export to two files named `<sample>-<child>.fastq.gz`, each
    /// with its own reads. Each child sits where the planner puts the result of a Subsample of one sample.
    func testTheNestedSubsampleChildrenOfTwoSamplesExportToTwoFiles() async throws {
        var sources: [AppDelegate.FASTQBatchExportSource] = []
        for (index, sample) in ["S1", "S2"].enumerated() {
            let sampleURL = root.appendingPathComponent("project/\(sample).lungfishfastq", isDirectory: true)
            try FileManager.default.createDirectory(at: sampleURL, withIntermediateDirectories: true)
            let launch = FASTQOperationLaunchRequest.derivative(
                request: .subsampleCount(index + 1), inputURLs: [sampleURL], outputMode: .perInput
            )
            let planned = try XCTUnwrap(FASTQOperationPlanner.nestedResultBundleURL(for: launch))
            let child = try makeChild(sample: sample, container: "derivatives",
                                      child: planned.deletingPathExtension().lastPathComponent, readCount: index + 1)
            XCTAssertEqual(child.standardizedFileURL.path, planned.standardizedFileURL.path)
            sources.append(AppDelegate.FASTQBatchExportSource(bundleURL: child, isDerived: true, title: "Subsample by count"))
        }
        let names = ["S1-subsampleCount.fastq.gz", "S2-subsampleCount.fastq.gz"]
        XCTAssertEqual(AppDelegate.fastqBatchExportFilenames(for: sources), names)

        let run = await runBatch(sources, answer: .keepBoth)
        XCTAssertTrue(run.questions.isEmpty, "the folder holds neither name, so nothing is asked")
        XCTAssertEqual(try folderFiles(), names)
        XCTAssertEqual(try readCount(names[0]), 1)
        XCTAssertEqual(try readCount(names[1]), 2)
        XCTAssertEqual(try alertCount(XCTUnwrap(run.results)), 2)
    }

    /// Several-file and single-file bundles are not derived, so each keeps the name a single export suggests, and a
    /// bundle of the same name in a second folder takes `-2`. Each source keeps its own file.
    func testSameNamedPhysicalBundlesInTwoFoldersGetDistinctNames() throws {
        let copyA = root.appendingPathComponent("copy-a", isDirectory: true)
        let copyB = root.appendingPathComponent("copy-b", isDirectory: true)
        for copy in [copyA, copyB] {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        }
        let bundles = [
            try FASTQBundleExportFixtures.makeChunkedBundle(in: copyA),
            try FASTQBundleExportFixtures.makeChunkedBundle(in: copyB),
            try FASTQBundleExportFixtures.makePlainBundle(in: copyA),
            try FASTQBundleExportFixtures.makePlainBundle(in: copyB),
        ]
        let sources = bundles.map {
            AppDelegate.FASTQBatchExportSource(bundleURL: $0, isDerived: false, title: $0.lastPathComponent)
        }
        XCTAssertEqual(
            AppDelegate.fastqBatchExportFilenames(for: sources),
            ["chunked.fastq", "chunked-2.fastq", "reads.fastq", "reads-2.fastq"],
            "bundles of one name in two folders each keep a file, the repeat numbered in selection order"
        )
    }

    func testTheQuestionNamesTheFirstFiveFiles() {
        let names = (1...7).map { "f\($0).fastq.gz" }
        let question = AppDelegate.FASTQBatchExportQuestion(existingNames: names, folderName: "exports")
        XCTAssertEqual(question.title, "Replace Existing Files?")
        XCTAssertEqual(question.buttonTitles, ["Keep Both", "Cancel", "Replace"], "Keep Both is first, so Return picks it")
        typealias Question = AppDelegate.FASTQBatchExportQuestion
        XCTAssertEqual(Question.answer(forButtonIndex: 0), .keepBoth)
        XCTAssertEqual(Question.answer(forButtonIndex: 1), .cancel)
        XCTAssertEqual(Question.answer(forButtonIndex: 2), .replace)
        XCTAssertEqual(Question.answer(forButtonIndex: 3), .cancel, "a response past the last button cancels")
        XCTAssertEqual(
            question.message,
            "7 of the files to export already exist in \u{201C}exports\u{201D}: f1.fastq.gz, f2.fastq.gz, f3.fastq.gz, "
                + "f4.fastq.gz, f5.fastq.gz and 2 more. Replace overwrites them. "
                + "Keep Both saves the new files with a number added to the name."
        )
        XCTAssertEqual(
            AppDelegate.FASTQBatchExportQuestion(existingNames: ["a.fastq.gz"], folderName: "out").message,
            "1 of the files to export already exists in \u{201C}out\u{201D}: a.fastq.gz. Replace overwrites it. "
                + "Keep Both saves the new file with a number added to the name."
        )
    }

    // MARK: - The batch on real files

    func testKeepBothSavesEverySourceUnderItsOwnNameAndLeavesTheOldFile() async throws {
        let sources = try makeSources()
        try Data(oldContent.utf8).write(to: folder.appendingPathComponent(oldName))

        let run = await runBatch(sources, answer: .keepBoth)

        XCTAssertEqual(run.questions.count, 1, "the question is asked once")
        XCTAssertEqual(run.questions.first?.existingNames, [oldName])
        XCTAssertEqual(run.questions.first?.folderName, "exports")
        let results = try XCTUnwrap(run.results)
        XCTAssertEqual(results.map(\.end), Array(repeating: AppDelegate.FASTQBundleExportResult.End.completed, count: 4))

        let files = try folderFiles()
        let expected = [
            oldName, "RunA-barcode01.fastq.gz", "RunB-barcode01.fastq.gz",
            "S1-amplicon-cap-n1000-2.fastq.gz", "S2-amplicon-cap-n1000.fastq.gz",
        ]
        XCTAssertEqual(files, expected.sorted(), "every source has its own file and the old file stays")
        XCTAssertEqual(try text(oldName), oldContent, "Keep Both leaves the old file as it was")
        XCTAssertEqual(try readCount("S1-amplicon-cap-n1000-2.fastq.gz"), 1)
        XCTAssertEqual(try readCount("S2-amplicon-cap-n1000.fastq.gz"), 2)
        XCTAssertEqual(try readCount("RunA-barcode01.fastq.gz"), 3)
        XCTAssertEqual(try readCount("RunB-barcode01.fastq.gz"), 4)

        let forces = try forceByFile(run.reporter)
        XCTAssertEqual(forces.count, 4)
        XCTAssertFalse(forces.values.contains(true), "Keep Both passes --force for no file")
        XCTAssertEqual(try alertCount(results), files.count - 1, "the alert counts the files written, the old file apart")
    }

    func testReplaceOverwritesOnlyTheFileTheUserChoseAndPassesForceForIt() async throws {
        let sources = try makeSources()
        try Data(oldContent.utf8).write(to: folder.appendingPathComponent(oldName))

        let run = await runBatch(sources, answer: .replace)

        XCTAssertEqual(run.questions.count, 1, "the question is asked once")
        let results = try XCTUnwrap(run.results)
        XCTAssertEqual(results.map(\.end), Array(repeating: AppDelegate.FASTQBundleExportResult.End.completed, count: 4))

        let files = try folderFiles()
        XCTAssertEqual(files, expectedNames.sorted(), "every source has its own file and no extra file appears")
        XCTAssertEqual(try readCount(oldName), 1, "Replace writes the first sample's child over the old file")
        XCTAssertEqual(try readCount("S2-amplicon-cap-n1000.fastq.gz"), 2)
        XCTAssertEqual(try readCount("RunA-barcode01.fastq.gz"), 3)
        XCTAssertEqual(try readCount("RunB-barcode01.fastq.gz"), 4)

        let forces = try forceByFile(run.reporter)
        XCTAssertEqual(forces.filter(\.value).map(\.key), [oldName], "--force is passed only for the file chosen for Replace")
        XCTAssertEqual(forces.count, 4)
        XCTAssertEqual(try alertCount(results), files.count, "the alert counts the files written")
    }

    func testCancelExportsNothing() async throws {
        let sources = try makeSources()
        try Data(oldContent.utf8).write(to: folder.appendingPathComponent(oldName))

        let run = await runBatch(sources, answer: .cancel)

        XCTAssertEqual(run.questions.count, 1)
        XCTAssertNil(run.results, "a cancelled question ends the batch")
        XCTAssertEqual(run.reporter.items.count, 0, "no Operations row begins")
        XCTAssertEqual(try folderFiles(), [oldName])
        XCTAssertEqual(try text(oldName), oldContent)
    }

    func testNoQuestionIsAskedWhenTheFolderHoldsNoTargetName() async throws {
        let sources = try makeSources()
        try Data(oldContent.utf8).write(to: folder.appendingPathComponent("unrelated.fastq.gz"))

        let run = await runBatch(sources, answer: .cancel)

        XCTAssertEqual(run.questions.count, 0, "no target name exists, so nothing is asked")
        let results = try XCTUnwrap(run.results)
        XCTAssertEqual(try folderFiles(), (expectedNames + ["unrelated.fastq.gz"]).sorted())
        XCTAssertFalse(try forceByFile(run.reporter).values.contains(true))
        XCTAssertEqual(try alertCount(results), 4)
    }

    func testAFileThatAppearsAfterTheQuestionFailsItsRowAndIsNotReplaced() async throws {
        let sources = try makeSources()
        try Data(oldContent.utf8).write(to: folder.appendingPathComponent(oldName))
        let late = folder.appendingPathComponent("S2-amplicon-cap-n1000.fastq.gz")
        let lateContent = oldContent

        let run = await runBatch(sources, answer: .keepBoth) {
            try? Data(lateContent.utf8).write(to: late)
        }

        let results = try XCTUnwrap(run.results)
        XCTAssertEqual(results.count, 4)
        guard case .failed(let message) = results[1].end else {
            return XCTFail("the second sample's row fails, found \(results[1].end)")
        }
        XCTAssertTrue(message.contains("already exists"), "the row fails with the leaf's words, found \(message)")
        XCTAssertEqual(try text("S2-amplicon-cap-n1000.fastq.gz"), oldContent, "the late file is not replaced")
        XCTAssertFalse(try forceByFile(run.reporter).values.contains(true))
        let summary = try XCTUnwrap(AppDelegate.fastqExportSummary(for: results))
        XCTAssertEqual(summary.title, "Export Partially Complete")
        XCTAssertTrue(summary.message.hasPrefix("3 succeeded, 1 failed."), summary.message)
        XCTAssertTrue(
            summary.message.contains("\n\nS2-amplicon-cap-n1000.fastq.gz: "),
            "the failed line names the file, since two sidebar titles can be alike: \(summary.message)"
        )
    }
}
