// DemultiplexCaseFoldNamesTests.swift - Two samples whose names differ only in capital letters are refused before any file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero 2026-11-29 lane F1, backlog DEMUX-SHARED-NAME-CASE-FOLD (probe PROBE-S row 3). Each sample's output is a file
// and a bundle named after it, and a Mac disk does not tell `S1` from `s1`. A definition with the barcodes S1 and s1 on 13
// reads ran with exit 0 and made one bundle S1 that held s1's 7 reads, so S1's 6 reads were lost and the summary said
// "Input reads: 7". Preflight now refuses such names before the run writes anything, in words that name both samples.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexCaseFoldNamesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-case-fold-names")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
    }

    /// The probe's barcodes: S1 is ACGTACGTAC and s1 is TGCATGCATG.
    static let upperBarcode = "ACGTACGTAC"
    static let lowerBarcode = "TGCATGCATG"

    /// A Custom Definition of `rows`, read the way `lungfish-cli fastq demultiplex --kit <file>` and the dialog read it.
    static func definitionKit(_ rows: [String], name: String = "Case names") throws -> BarcodeKitDefinition {
        try BarcodeKitRegistry.loadCustomKit(text: (["id,sequence"] + rows).joined(separator: "\n") + "\n", name: name)
    }

    /// The probe's definition `case-names.csv`.
    static func probeKit() throws -> BarcodeKitDefinition {
        try definitionKit(["S1,\(upperBarcode)", "s1,\(lowerBarcode)"])
    }

    /// The probe's 13 reads in a project: 6 reads `upper1` to `upper6` that start with S1's barcode and 7 reads `lower1` to
    /// `lower7` that start with s1's. The output folder is inside the project, as the probe's `-o` was.
    private func project() throws -> (input: URL, output: URL) {
        let project = root.appendingPathComponent("proj.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let insert = String(repeating: "GGCCAATT", count: 5)
        var text = ""
        for (name, barcode, count) in [("upper", Self.upperBarcode, 6), ("lower", Self.lowerBarcode, 7)] {
            for index in 1...count {
                let sequence = barcode + insert
                text += "@\(name)\(index)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
            }
        }
        let input = project.appendingPathComponent("reads.fastq")
        try text.write(to: input, atomically: true, encoding: .utf8)
        return (input, project.appendingPathComponent("demux-case", isDirectory: true))
    }

    private func bundles(in output: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? [])
            .filter { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
    }

    /// The refusal names `first` and `second` in the words the CLI prints and the dialog shows.
    private func assertRefusal(_ error: any Error, first: String, second: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(String(describing: error).hasPrefix("sampleNamesDifferOnlyInCase("), "\(error)", file: file, line: line)
        let words = error.localizedDescription
        XCTAssertTrue(words.contains("\"\(first)\" and \"\(second)\""), words, file: file, line: line)
        XCTAssertTrue(words.contains("differ only in capital letters"), words, file: file, line: line)
        XCTAssertTrue(words.contains("Nothing was run"), words, file: file, line: line)
        XCTAssertTrue(words.contains("Rename one of the two samples"), words, file: file, line: line)
    }

    // MARK: - The red tests (PROBE-S row 3)

    /// The probe's run, with no engine named as the CLI ran it. At the base preflight passed, and the run wrote S1's and s1's
    /// reads to one file on the Mac disk and kept s1's 7. It must refuse before the run writes anything.
    func testTheProbesSamplesS1AndLowercaseS1AreRefusedBeforeAnyFile() async throws {
        let files = try project()
        let config = DemultiplexConfig(
            inputURL: files.input, barcodeKit: try Self.probeKit(), outputDirectory: files.output, barcodeLocation: .fivePrime
        )
        do {
            let route = try await DemultiplexingPipeline().preflight(config: config)
            XCTFail("preflight passed S1 and s1 on the route \(route), so one sample's reads are lost with exit 0")
        } catch {
            assertRefusal(error, first: "S1", second: "s1")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.output.path), "a refusal writes nothing")
    }

    /// Exact Bare Barcode names each bundle and its file after the barcode too, and runs no tool. At the base the run made
    /// the bundles S1 and s1 in one folder. The run must refuse before it writes any bundle.
    func testAnExactBareRunOfTheProbesSamplesIsRefusedBeforeAnyBundle() async throws {
        let files = try project()
        let config = DemultiplexConfig(
            inputURL: files.input, barcodeKit: try Self.probeKit(), outputDirectory: files.output, barcodeLocation: .fivePrime,
            threads: 1, engine: .exactBareBarcode
        )
        do {
            let result = try await DemultiplexingPipeline().run(config: config, progress: { _, _ in })
            let counts = result.manifest.barcodes.map { "\($0.barcodeID): \($0.readCount)" }
            XCTFail("the run of S1 and s1 published \(counts) from 13 reads")
        } catch {
            assertRefusal(error, first: "S1", second: "s1")
        }
        XCTAssertEqual(bundles(in: files.output), [], "a refusal writes no bundle")
    }

    /// A sample sheet names the outputs after its samples, so two samples A and a of one sheet share one file the same way.
    /// The chance check refuses this sheet's unanchored lines first unless the person keeps the unchecked samples, and the
    /// opt-in must not let the two names through.
    func testSampleSheetNamesThatDifferOnlyInCaseAreRefused() async throws {
        let files = try project()
        let kit = try Self.definitionKit(["BC01,\(Self.upperBarcode)", "BC02,\(Self.lowerBarcode)"])
        let config = DemultiplexConfig(
            inputURL: files.input, barcodeKit: kit, outputDirectory: files.output, barcodeLocation: .fivePrime,
            engine: .cutadapt,
            sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "A", forwardBarcodeID: "BC01"),
                FASTQSampleBarcodeAssignment(sampleID: "a", forwardBarcodeID: "BC02"),
            ],
            keepsUncheckedSamples: true
        )
        do {
            let route = try await DemultiplexingPipeline().preflight(config: config)
            XCTFail("preflight passed the samples A and a on the route \(route)")
        } catch {
            assertRefusal(error, first: "A", second: "a")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.output.path), "a refusal writes nothing")
    }

    // MARK: - What still runs

    /// Names that differ beyond case pass, and a sheet may give one sample two barcodes, which is one name and one output.
    func testNamesThatDifferBeyondCaseAndOneSampleWithTwoBarcodesStillPass() async throws {
        let files = try project()
        let apart = DemultiplexConfig(
            inputURL: files.input, barcodeKit: try Self.definitionKit(["S1,\(Self.upperBarcode)", "S2,\(Self.lowerBarcode)"]),
            outputDirectory: files.output, barcodeLocation: .fivePrime
        )
        try await DemultiplexingPipeline().preflight(config: apart)
        let kit = try Self.definitionKit(["BC01,\(Self.upperBarcode)", "BC02,\(Self.lowerBarcode)"])
        let oneSample = DemultiplexConfig(
            inputURL: files.input, barcodeKit: kit, outputDirectory: files.output, barcodeLocation: .fivePrime,
            engine: .cutadapt,
            sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "A", forwardBarcodeID: "BC01"),
                FASTQSampleBarcodeAssignment(sampleID: "A", forwardBarcodeID: "BC02"),
            ],
            keepsUncheckedSamples: true
        )
        try await DemultiplexingPipeline().preflight(config: oneSample)
    }

    /// No built-in kit holds two barcode ids that differ only in case, so the refusal takes none of them.
    func testNoBuiltInKitHoldsIdsThatDifferOnlyInCase() {
        for kit in BarcodeKitRegistry.builtinKits() {
            let ids = kit.barcodes.map(\.id)
            XCTAssertEqual(Set(ids.map { $0.lowercased() }).count, Set(ids).count, kit.id)
        }
    }
}
