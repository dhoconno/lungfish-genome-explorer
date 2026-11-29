// AffectedResultsSharedNameSingleIndexTests.swift - The shared-name gzip row for a single-index definition with a repeated name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog DEMUX-SHARED-NAME-ROUTES-NOT-NAMED (ruling BIO-a, lane W8-2 row 3). The single-index writer names each Cutadapt line
// by its row's id, so a Custom Definition of one sequence a row whose kept copy gives two rows one name wrote two lines of
// that name. Up to Preview 2026.11.12 (13764) Cutadapt then wrote `{name}.fastq.gz`, and the other writer of the name broke
// the shared gzip output past about 202 KB, as for a built-in dual kit (DEMUX-SHARED-NAME-GZIP). PROBE-T row 2 found no ONT
// or PacBio case, so a long-read definition is not such a run. The kind is read by its raw value.

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class AffectedResultsSharedNameSingleIndexTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-shared-name-single-\(UUID().uuidString).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func shared() throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexSharedNameGzip"), "the kind of DEMUX-SHARED-NAME-GZIP")
    }

    /// A definition file of `rows` under `name`, with the `# kit:` line `kitLine`.
    private func definition(_ rows: [String], name: String, kitLine: String? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let header = (kitLine.map { ["# kit: \($0)"] } ?? []) + ["id,sequence"]
        try (header + rows).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private let repeatedRows = ["A01,TGGGCGAA", "A01,AGTGGGCG", "A03,GAAGTTGC"]
    private let distinctRows = ["A01,TGGGCGAA", "A02,AGTGGGCG", "A03,GAAGTTGC"]

    /// A record of a Cutadapt run of `lungfish fastq demultiplex` as `FastqCommand.swift` records it, with its Cutadapt step
    /// whose `-o` names `outputName`, or no step when it is nil, written into the project and read back from its folder.
    private func record(
        kit: String, kept: URL?, engine: String? = "cutadapt", location: String = "5prime", fivePrime: Int = 0,
        outputName: String? = "{name}.fastq.gz", appVersion: String = "Lungfish 2026.11.12 (13764)"
    ) throws -> ProvenanceEnvelope {
        var explicit: [String: ParameterValue] = [
            "kit": .string(kit), "resolvedKit": .string(kit), "customBarcodeKit": kept.map(ParameterValue.file) ?? .null,
            "location": .string(location), "maxDistanceFrom5Prime": .integer(fivePrime), "maxDistanceFrom3Prime": .integer(0),
            "errorRate": .number(0.15), "overlap": .integer(3),
            "chanceFloor": .dictionary(["null": .string("random-bases"), "kitTail": .number(0.01)]),
        ]
        if let engine { explicit["engine"] = .string(engine) }
        let output = folder.appendingPathComponent("demultiplex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manifest = output.appendingPathComponent("manifest.json")
        try Data("{}\n".utf8).write(to: manifest)
        let work = folder.appendingPathComponent(".tmp/lungfish-demux-1", isDirectory: true)
        let now = Date()
        var builder = try ProvenanceRunBuilder(
            workflowName: AffectedResults.RecordName.fastqDemultiplex, workflowVersion: "2026.11.12",
            toolName: "cutadapt", toolVersion: "5.2"
        )
        .argv(["lungfish-cli", "fastq", "demultiplex", "reads.fastq", "--kit", kit])
        .runtime(ProvenanceRuntimeIdentity(appVersion: appVersion))
        .options(explicit: explicit, defaults: ["location": .string("bothends")], resolved: [:])
        .output(manifest, role: .output)
        if let outputName {
            let demux = work.appendingPathComponent("demux-output", isDirectory: true)
            builder = builder.step(ProvenanceStep(toolName: "cutadapt", toolVersion: "5.2", argv: [
                "-g", "file:\(work.appendingPathComponent("adapters.fasta").path)", "-e", "0.15", "--overlap", "3",
                "--action", "trim", "-o", demux.appendingPathComponent(outputName).path,
                "--untrimmed-output", demux.appendingPathComponent("unassigned.fastq.gz").path, "reads.fastq",
            ], exitStatus: 0))
        }
        let built = try builder.complete(exitStatus: 0, status: .completed, startedAt: now, endedAt: now)
        let sidecar = try ProvenanceWriter().write(built, to: output)
        return try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: sidecar.deletingLastPathComponent()))
    }

    /// A single-index definition whose kept copy gives two rows one name, with Cutadapt writing `{name}.fastq.gz`, names the
    /// kind at each location, with no engine field and with a `# kit:` line of a single-index kit, and the kept copy is read
    /// before the file the record names.
    func testASingleIndexDefinitionWhoseRowsShareANameNamesTheKind() throws {
        let shared = try shared()
        let path = try definition(repeatedRows, name: "single.csv")
        for location in ["5prime", "3prime", "bothends"] {
            XCTAssertEqual(AffectedResults.kind(of: try record(kit: path.path, kept: path, location: location)), shared, location)
        }
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: path.path, kept: path, engine: nil)), shared, "no engine field")
        let moved = folder.appendingPathComponent("moved.csv").path
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: moved, kept: path)), shared, "the kept copy is read first")
        let onTruSeq = try definition(["D701,ATTACTCG", "D701,TCCGGAGA"], name: "on-truseq.csv", kitLine: "truseq-single-a")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: onTruSeq.path, kept: onTruSeq)), shared, "on TruSeq Set A")
    }

    /// The record of Preview 2026.11.12 (13764) shows DEMUX-SHARED-NAME-GZIP, and that of Preview 2026.11.13 (13924) none.
    func testTheRecordOfPreview20261112ShowsTheRowAndPreview20261113ShowsNone() throws {
        func shown(_ record: ProvenanceEnvelope) throws -> [String] {
            AffectedResults.rows(for: record, kind: try XCTUnwrap(AffectedResults.kind(of: record))).map(\.backlogID)
        }
        let path = try definition(repeatedRows, name: "single.csv")
        XCTAssertTrue(try shown(record(kit: path.path, kept: path)).contains("DEMUX-SHARED-NAME-GZIP"), "13764")
        let fixed = try record(kit: path.path, kept: path, appVersion: "Lungfish 2026.11.13 (13924)")
        XCTAssertFalse(try shown(fixed).contains("DEMUX-SHARED-NAME-GZIP"), "13924")
    }

    /// Distinct names, plain outputs, no Cutadapt `-o`, another engine and a long-read definition name no such run, and a
    /// run at a 5' Distance above 0 keeps the kind of DEMUX-SINGLE-OFFSET-SHIFT, whose row says a sample can lose its reads.
    func testOtherSingleIndexRecordsDoNotNameTheKind() throws {
        let repeated = try definition(repeatedRows, name: "single.csv")
        let distinct = try definition(distinctRows, name: "distinct.csv")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: distinct.path, kept: distinct)), .fastqDemultiplex, "distinct")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: repeated.path, kept: repeated, outputName: "{name}.fastq")),
                       .fastqDemultiplex, "plain outputs")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: repeated.path, kept: repeated, outputName: nil)),
                       .fastqDemultiplex, "no Cutadapt -o")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: repeated.path, kept: repeated, engine: "exact-bare")),
                       .fastqDemultiplex, "another engine")
        let onONT = try definition(["RB01,AAGAAAGTTGTCGGTGTCTTTGTG", "RB01,TCGATTCCGTTTGTAGTCGTCTGT"], name: "on-ont.csv",
                                   kitLine: "ont-rbk114-24")
        XCTAssertNotEqual(AffectedResults.kind(of: try record(kit: onONT.path, kept: onONT)), try shared(), "a rapid kit")
        XCTAssertEqual(AffectedResults.kind(of: try record(kit: repeated.path, kept: repeated, fivePrime: 3)),
                       try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexSingleOffset")), "at a 5' Distance")
    }
}
