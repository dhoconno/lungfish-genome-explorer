// DemultiplexTwoFileRootServiceTests.swift - Demultiplex Barcodes of a root bundle of separate R1 and R2 files, through the app's service
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// R-DUAL-2FILE item 4 (lane C-DUAL-FIX). A root bundle that holds two FASTQ files and no `source-files.json` is the R1 and
// R2 of one sample (`FASTQCLIMaterializer.swift:67-75`, BIO-PAIRED-ROOT-DERIVATIVES). The question was whether the app's
// Demultiplex Barcodes reaches a guard for it, or reads R1 alone and writes samples with no R2 and no word.
//
// The app's service hands a demultiplex the bundle the person picked and stages nothing (`resolvesInputsBeforeCLI` is false,
// `FASTQOperationExecutionService.execute` and DEMUX-STAGED-INPUT), so the two resolvers of the service that reach
// `materializeDatasetFASTQ` (`FASTQOperationExecutionService.swift:675`, `:737`) are not on this path. The CLI it runs,
// `lungfish-cli fastq demultiplex`, resolves its input first (`FastqCommand.swift:253`, `FASTQSubcommandInput.resolve`),
// before `DemultiplexingPipeline.run` reads a read. This test drives the service with the real `fastq demultiplex` subcommand
// in this process (`DialogRowInProcessCLIRunner`, as the shipped binary parses it), on a project and a kit whose barcodes
// sit at the start of read 1, so that read 1 alone WOULD write samples. The control runs the same request on a bundle of
// read 1 alone and shows that it does.

import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class DemultiplexTwoFileRootServiceTests: XCTestCase {
    private static let barcodes: [(id: String, sequence: String)] = [("A", "ACGATCGTAG"), ("B", "TGCTAGCATC")]

    private struct Seeded {
        var state: UInt64 = 20_261_206
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        mutating func bases(_ count: Int) -> String { String((0..<count).map { _ in Array("ACGT")[next(4)] }) }
    }

    private struct Project {
        let project: URL
        /// A root bundle of `pdual_R1.fastq` and `pdual_R2.fastq` and no `source-files.json`: 200 pairs with barcode A or
        /// B at the start of read 1, and 200 with none. Read 2 never carries a barcode.
        let twoFile: URL
        /// The same read 1 alone, one file in its bundle.
        let r1Only: URL
        let kitCSV: URL
    }

    private func makeProject() throws -> Project {
        // The physical path (/private/var, not /var), which the resolvers and the CLI use.
        let made = try TestTempDirectory.make(prefix: "demux-two-file-root")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        let scratch = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        addTeardownBlock { TestTempDirectory.cleanup(scratch) }
        let project = scratch.appendingPathComponent("Project.lungfish", isDirectory: true)
        let fileManager = FileManager.default

        var rng = Seeded()
        var read1 = "", read2 = ""
        var index = 0
        func add(_ label: String, _ first: String, _ second: String) {
            read1 += "@p\(index)_\(label)/1\n\(first)\n+\n\(String(repeating: "I", count: first.count))\n"
            read2 += "@p\(index)_\(label)/2\n\(second)\n+\n\(String(repeating: "I", count: second.count))\n"
            index += 1
        }
        for barcode in Self.barcodes { for _ in 0..<100 { add(barcode.id, barcode.sequence + rng.bases(90), rng.bases(100)) } }
        for _ in 0..<200 { add("free", rng.bases(100), rng.bases(100)) }

        let twoFile = project.appendingPathComponent("Imports/pdual.lungfishfastq", isDirectory: true)
        try fileManager.createDirectory(at: twoFile, withIntermediateDirectories: true)
        try read1.write(to: twoFile.appendingPathComponent("pdual_R1.fastq"), atomically: true, encoding: .utf8)
        try read2.write(to: twoFile.appendingPathComponent("pdual_R2.fastq"), atomically: true, encoding: .utf8)
        let r1Only = project.appendingPathComponent("Imports/pdual-r1.lungfishfastq", isDirectory: true)
        try fileManager.createDirectory(at: r1Only, withIntermediateDirectories: true)
        try read1.write(to: r1Only.appendingPathComponent("pdual_R1.fastq"), atomically: true, encoding: .utf8)
        XCTAssertFalse(fileManager.fileExists(atPath: twoFile.appendingPathComponent("source-files.json").path))

        let kitCSV = project.appendingPathComponent("kit.csv")
        try ("id,sequence\n" + Self.barcodes.map { "\($0.id),\($0.sequence)\n" }.joined())
            .write(to: kitCSV, atomically: true, encoding: .utf8)
        return Project(project: project, twoFile: twoFile, r1Only: r1Only, kitCSV: kitCSV)
    }

    private struct Observed {
        let error: Error?
        let result: FASTQOperationExecutionResult?
        let working: URL
        let destinationRoot: URL

        /// Every barcode bundle the run left in the project.
        var bundles: [String] {
            let found = FileManager.default.enumerator(at: destinationRoot, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == FASTQBundle.directoryExtension } ?? []
            return found.map(\.lastPathComponent).sorted()
        }
    }

    /// Demultiplex Barcodes on `input`, as the dialog's launch does: the service, the real `fastq demultiplex` subcommand in
    /// this process and the bundle importer, a custom kit with its barcodes at the 5' end.
    private func demultiplex(_ input: URL, in project: Project) async -> Observed {
        let destinationRoot = project.project.appendingPathComponent("Analyses", isDirectory: true)
        try? FileManager.default.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        let working = destinationRoot.appendingPathComponent("demultiplex-\(UUID().uuidString)", isDirectory: true)
        let launch = FASTQOperationLaunchRequest.derivative(
            request: .demultiplex(
                kitID: "custom", customCSVPath: project.kitCSV.path, location: "5prime", symmetryMode: nil,
                maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                trimBarcodes: true, sampleAssignments: nil, kitOverride: nil
            ),
            inputURLs: [input],
            outputMode: .groupedResult
        )
        XCTAssertFalse(launch.resolvesInputsBeforeCLI, "a demultiplex stages nothing, so the service's resolvers are not on its path")
        let service = FASTQOperationExecutionService(
            commandRunner: DialogRowInProcessCLIRunner(),
            directImporter: BundleFASTQOperationImporter(destinationDirectory: destinationRoot)
        )
        do {
            let result = try await service.execute(request: launch, workingDirectory: working)
            return Observed(error: nil, result: result, working: working, destinationRoot: destinationRoot)
        } catch {
            return Observed(error: error, result: nil, working: working, destinationRoot: destinationRoot)
        }
    }

    private func requireCutadapt() async throws {
        if !(await NativeToolRunner.shared.isToolAvailable(.cutadapt)) {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
    }

    /// The pin: the two-file root is refused with the words that name the two files and the way out, before any read is
    /// read, and no sample is written. The run does not read R1 alone.
    func testDemultiplexBarcodesOnSeparateR1AndR2RootRefusesWithWordsAndWritesNoSample() async throws {
        try await requireCutadapt()
        let project = try makeProject()
        let observed = await demultiplex(project.twoFile, in: project)
        let words = observed.error?.localizedDescription ?? ""
        print("C-DUAL-FIX item 4, two-file root: error type \(observed.error.map { String(describing: type(of: $0)) } ?? "none"); "
              + "words: \(words); bundles left: \(observed.bundles); manifest: \(DemultiplexManifest.load(from: observed.working) != nil)")
        XCTAssertNotNil(observed.error, "the run must stop: it finished with \(observed.bundles)")
        XCTAssertNil(observed.result)
        XCTAssertTrue(words.contains("pdual_R1.fastq, pdual_R2.fastq"), "names both files: \(words)")
        XCTAssertTrue(words.contains("no source-files.json, so they are the R1 and R2 of one sample"), words)
        XCTAssertTrue(words.contains("it would read R1 alone and leave R2 out, and nothing was run"), words)
        XCTAssertTrue(words.contains("Make one interleaved FASTQ file of the pair (lungfish-cli fastq interleave)"), words)
        XCTAssertEqual(observed.bundles, [], "no sample bundle is written from R1")
        XCTAssertNil(DemultiplexManifest.load(from: observed.working), "no demultiplex manifest is written")
    }

    /// The control: the same service, kit and reads with R1 alone in the bundle write samples A and B, so a run of the
    /// two-file root that read R1 alone would have written them with no R2 and no word.
    func testTheSameRequestOnReadOneAloneWritesSamplesAAndB() async throws {
        try await requireCutadapt()
        let project = try makeProject()
        let observed = await demultiplex(project.r1Only, in: project)
        XCTAssertNil(observed.error, "\(String(describing: observed.error))")
        let manifest = try XCTUnwrap(DemultiplexManifest.load(from: observed.working), "a demultiplex manifest")
        let counts = Dictionary(uniqueKeysWithValues: manifest.barcodes.map { ($0.barcodeID, $0.readCount) })
        print("C-DUAL-FIX item 4, control (R1 alone): samples \(counts) unassigned \(manifest.unassigned.readCount) input reads \(manifest.inputReadCount)")
        XCTAssertEqual(counts, ["A": 100, "B": 100])
        XCTAssertEqual(manifest.unassigned.readCount, 200)
    }
}
