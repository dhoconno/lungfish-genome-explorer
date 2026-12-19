// SPDX-License-Identifier: MIT
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
import XCTest

final class PangenomeReadMappingTests: XCTestCase {
    func testDefaultShortReadIndexUsesSpelledSizeAndPowerOfTwoTable() throws {
        XCTAssertNoThrow(try PanGiraffeIndex.checkShortReadBuild(bases: 50_000_000, memory: 8 << 30))
        XCTAssertThrowsError(try PanGiraffeIndex.checkShortReadBuild(bases: 10_000_000_000, memory: 64 << 30)) {
            XCTAssertTrue($0.localizedDescription.contains("83 GiB"))
        }
        XCTAssertNoThrow(try PanGiraffeIndex.checkShortReadBuild(bases: 10_000_000_000, memory: 192 << 30))
    }

    private let files = FileManager.default

    /// Always import into a new project. The only inputs are the public teaching
    /// files, so the native test needs no network or existing managed installation.
    private func fixture(in area: URL) throws -> PangenomeReadMapping {
        let practice = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/user-manual/fixtures/pangenomes")
        let project = area.appendingPathComponent("Graph Δ.lungfish", isDirectory: true)
        try files.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Graph Δ"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let graph = try PangenomeImport.run(source: practice.appendingPathComponent("Practice.gbz"), project: project)
        let reads = project.appendingPathComponent("Example reads.fastq")
        try files.copyItem(at: practice.appendingPathComponent("examples.fastq"), to: reads)
        return PangenomeReadMapping(project: project, graph: graph, reads: [reads],
                                    sample: nil, paired: false, preset: "short", threads: 1)
    }

    func testProjectMembershipReadLayoutAndReplayArguments() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let reads = run.reads[0]
        let mate = run.project.appendingPathComponent("Mate.fastq")
        try files.copyItem(at: reads, to: mate)
        func request(_ inputs: [URL], paired: Bool = false, preset: String = "short",
                     threads: Int = 1, sample: String? = nil) -> PangenomeReadMapping {
            .init(project: run.project, graph: run.graph, reads: inputs, sample: sample,
                  paired: paired, preset: preset, threads: threads)
        }
        XCTAssertNoThrow(try run.validate())
        XCTAssertEqual(run.sample, "Example reads")
        XCTAssertEqual(run.arguments, [
            "map-pangenome", reads.path, "--project", run.project.path, "--graph", run.graph.path,
            "--sample", run.sample, "--preset", "short", "--threads", "1", "--format", "json"
        ])
        let pair = request([reads, mate], paired: true)
        XCTAssertNoThrow(try pair.validate())
        XCTAssertEqual(pair.arguments.last, "--paired")
        for preset in ["ont", "hifi"] {
            XCTAssertNoThrow(try request([reads], preset: preset).validate())
            XCTAssertThrowsError(try request([reads], paired: true, preset: preset).validate())
            XCTAssertThrowsError(try request([reads, mate], paired: true, preset: preset).validate())
        }
        XCTAssertNoThrow(try request([reads], paired: true).validate())
        XCTAssertThrowsError(try request([], paired: true).validate())
        XCTAssertThrowsError(try request([reads, mate, reads], paired: true).validate())
        XCTAssertThrowsError(try request([reads, mate]).validate())
        XCTAssertThrowsError(try request([], paired: false).validate())
        XCTAssertThrowsError(try request([reads], preset: "unknown").validate())
        XCTAssertThrowsError(try request([reads], threads: 0).validate())
        XCTAssertThrowsError(try request([reads], threads: 257).validate())
        XCTAssertThrowsError(try request([reads], sample: "   ").validate())
        XCTAssertThrowsError(try request([reads], sample: "bad\tname").validate())

        let outside = area.appendingPathComponent("Outside.fastq")
        let link = run.project.appendingPathComponent("Linked.fastq")
        try files.copyItem(at: reads, to: outside)
        try files.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try request([outside]).validate())
        XCTAssertThrowsError(try request([link]).validate())
        XCTAssertThrowsError(try request([run.graph]).validate())
        let another = area.appendingPathComponent("Elsewhere.lungfish")
        try files.createDirectory(at: another, withIntermediateDirectories: false)
        try Data(#"{"name":"Elsewhere"}"#.utf8).write(to: another.appendingPathComponent("metadata.json"))
        let foreign = PangenomeReadMapping(project: another, graph: run.graph, reads: [reads],
                                           sample: nil, paired: false, preset: "short", threads: 1)
        XCTAssertThrowsError(try foreign.validate())
    }

    private func assertNoPublishedRun(_ run: PangenomeReadMapping, file: StaticString = #filePath,
                                      line: UInt = #line) throws {
        let results = run.project.appendingPathComponent("Analyses")
        if files.fileExists(atPath: results.path) {
            let members = try files.contentsOfDirectory(atPath: results.path)
            XCTAssertTrue(members.filter { $0.hasPrefix(".mapping-") || $0.hasPrefix("Pangenome-") }.isEmpty,
                          "Unexpected analysis or staging folder \(members)", file: file, line: line)
        }
    }

    private func rejected(_ run: PangenomeReadMapping, tool: URL,
                          file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        do {
            _ = try await run.runVerified(tool: tool) { _, _ in }
            XCTFail("Unexpectedly published mapping result", file: file, line: line)
            return ""
        } catch {
            try assertNoPublishedRun(run, file: file, line: line)
            return error.localizedDescription
        }
    }

    func testInvalidInputsFailBeforeLaunchingTheTool() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = area.appendingPathComponent("does-not-exist")
        let gfa = area.appendingPathComponent("Plain.gfa")
        try Data("S\t1\tACTG\n".utf8).write(to: gfa)
        let plain = try PangenomeImport.run(source: gfa, project: run.project)
        let plainRun = PangenomeReadMapping(project: run.project, graph: plain, reads: run.reads,
                                            sample: nil, paired: false, preset: "short", threads: 1)
        let message = try await rejected(plainRun, tool: tool)
        XCTAssertTrue(message.contains("GBZ"), message)

        let interleaved = PangenomeReadMapping(project: run.project, graph: run.graph, reads: run.reads,
                                               sample: nil, paired: true, preset: "short", threads: 1)
        let badPair = try await rejected(interleaved, tool: tool)
        XCTAssertTrue(badPair.contains("matching R2"), badPair)

        let mate = run.project.appendingPathComponent("Mate.fastq")
        let paired = PangenomeReadMapping(project: run.project, graph: run.graph, reads: [run.reads[0], mate],
                                          sample: nil, paired: true, preset: "short", threads: 1)
        try Data("@one/1\nACGT\n+\nIIII\n".utf8).write(to: run.reads[0])
        try Data("@two/2\nACGT\n+\nIIII\n".utf8).write(to: mate)
        let mismatch = try await rejected(paired, tool: tool)
        XCTAssertTrue(mismatch.localizedCaseInsensitiveContains("mate") || mismatch.localizedCaseInsensitiveContains("pair"), mismatch)
        for bad in ["", "@one\nACGT\n+\nIII\n", "@one\nACGT\n+\n"] {
            try Data(bad.utf8).write(to: run.reads[0])
            let diagnostic = try await rejected(run, tool: tool)
            XCTAssertTrue(diagnostic.contains("FASTQ"), diagnostic)
        }
    }

    func testCapacityRefusalPrecedesReadingMalformedFASTQAndStartingTool() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let original = try fixture(in: area)
        try Data("invalid FASTQ".utf8).write(to: original.reads[0])
        for preset in ["short", "ont", "hifi"] {
            let job = PangenomeReadMapping(project: original.project, graph: original.graph, reads: original.reads,
                                           sample: nil, paired: false, preset: preset, threads: 1)
            for lowMemory in [true, false] {
                let capacity = PangenomeReadMapping.Capacity(memory: lowMemory ? 1 : UInt64.max, freeSpace: { _ in 0 })
                do {
                    _ = try await job.runVerified(tool: area.appendingPathComponent("missing"), capacity: capacity) { _, _ in }
                    XCTFail("Expected capacity refusal")
                } catch {
                    let text = error.localizedDescription
                    XCTAssertTrue(text.contains(lowMemory ? "memory" : "free disk"), text)
                    if !lowMemory { XCTAssertTrue(text.contains("Analyses"), text) }
                }
            }
        }
        try assertNoPublishedRun(original)
    }

    func testDerivedPairedMixedAndChunkedBundlesCannotResolveToOneMember() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let child = run.project.appendingPathComponent("child.lungfishfastq", isDirectory: true)
        try files.createDirectory(at: child, withIntermediateDirectories: false)
        let request = PangenomeReadMapping(project: run.project, graph: run.graph, reads: [child],
                                           sample: nil, paired: false, preset: "short", threads: 1)
        let chunks = child.appendingPathComponent("source-files.json")
        try Data("{}".utf8).write(to: chunks)
        XCTAssertThrowsError(try request.validate()) {
            XCTAssertTrue($0.localizedDescription.contains("one file per sample"))
        }
        try files.removeItem(at: chunks)
        let operation = FASTQDerivativeOperation(kind: .deduplicate)
        let payloads: [FASTQDerivativePayload] = [
            .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"),
            .fullMixed(ReadClassification(files: [
                .init(filename: "merged.fastq", role: .merged, readCount: 1),
                .init(filename: "R1.fastq", role: .pairedR1, readCount: 1),
                .init(filename: "R2.fastq", role: .pairedR2, readCount: 1)
            ]))
        ]
        for payload in payloads {
            try FASTQBundle.saveDerivedManifest(
                FASTQDerivedBundleManifest(name: "child", parentBundleRelativePath: "@/root.lungfishfastq",
                    rootBundleRelativePath: "@/root.lungfishfastq", rootFASTQFilename: "reads.fastq",
                    payload: payload, lineage: [operation], operation: operation,
                    cachedStatistics: .countsOnlyFixture(readCount: 3, baseCount: 12),
                    pairingMode: .interleaved, sequenceFormat: .fastq), in: child)
            XCTAssertThrowsError(try request.validate()) {
                XCTAssertTrue($0.localizedDescription.contains("--paired"))
            }
        }
    }

    func testMateNamesAcrossMultipleSpoolChunks() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let pair = [1, 2].map { area.appendingPathComponent("lane_R\($0).fastq") }
        for (i, file) in pair.enumerated() {
            let text = (0..<9000).map { "@long-name-spanning-chunk-\($0)/\(i + 1)\nAC\n+\nII\n" }.joined()
            try Data(text.utf8).write(to: file)
        }
        XCTAssertEqual(try PangenomeReadMapping.checkFASTQ(pair, in: area), 18_000)
        let second = try String(contentsOf: pair[1], encoding: .utf8)
        try Data(second.replacingOccurrences(of: "8999/2", with: "9999/2").utf8).write(to: pair[1])
        XCTAssertThrowsError(try PangenomeReadMapping.checkFASTQ(pair, in: area))
    }

    /// Match the four primary records in the synthetic vg 1.79.0 run. The
    /// stand-in makes publication and replay tests independent of a vg install.
    private func standIn(in area: URL, script: String? = nil) throws -> URL {
        let tool = area.appendingPathComponent("vg")
        let body = script ?? """
        test "$1" = giraffe
        test "$OPENSSL_CONF" = /etc/ssl/openssl.cnf
        while [ "$1" != --index-basename ]; do shift; done
        prefix="$2"
        if [ ! -e "$prefix.dist" ]; then
            printf 'distance' > "$prefix.dist"
            printf 'minimizers' > "$prefix.shortread.withzip.min"
            printf 'zipcodes' > "$prefix.shortread.zipcodes"
        fi
        echo 'Mapping reads' >&2
        cat <<'GAF'
        @HD\tVN:Z:1.0
        shared\t150\t0\t150\t+\t>3\t200\t0\t150\t150\t150\t60\ttp:A:P
        skipping\t150\t0\t150\t+\t>160>206\t400\t125\t275\t150\t150\t60\ttp:A:P
        nohit\t150\t0\t150\t*\t*\t*\t*\t*\t*\t*\t0\ttp:A:P
        match\t150\t0\t150\t+\t>160>161\t400\t125\t275\t150\t150\t60\ttp:A:P
        GAF
        """
        try Data(("#!/bin/sh\nset -eu\n" + body + "\n").utf8).write(to: tool)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        return tool
    }

    func testToolFailureTruncatedOutputAndCancellationLeaveNoAnalysis() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let broken = try standIn(in: area, script: "echo 'synthetic failure' >&2\nexit 7")
        let failure = try await rejected(run, tool: broken)
        XCTAssertTrue(failure.contains("synthetic failure"), failure)

        let incomplete = try standIn(in: area, script: "printf 'nohit\\t150\\t0\\t150\\t*\\t*\\t*\\t*\\t*\\t*\\t*\\t0\\n'")
        let truncated = try await rejected(run, tool: incomplete)
        XCTAssertTrue(truncated.contains("Expected 4"), truncated)

        let tool = try standIn(in: area)
        let task = Task {
            try await run.runVerified(tool: tool) { fraction, _ in
                if fraction >= 0.73 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled operation published a result.")
        } catch is CancellationError {}
        try assertNoPublishedRun(run)
    }

    func testChangedInputAfterMappingCannotReceiveAReceipt() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = try standIn(in: area)
        do {
            _ = try await run.runVerified(tool: tool) { fraction, _ in
                if fraction >= 0.90 {
                    try? Data("@replacement\nAC\n+\nII\n".utf8).write(to: run.reads[0])
                }
            }
            XCTFail("Published a result after the reads changed.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("FASTQ changed"), error.localizedDescription)
        }
        try assertNoPublishedRun(run)
    }

    private func checkResult(_ output: URL, for run: PangenomeReadMapping, tool: URL,
                             reused: Bool = false) throws -> PanReadMappingRecord {
        XCTAssertTrue(output.lastPathComponent.hasPrefix("Pangenome-"))
        XCTAssertEqual(output.deletingLastPathComponent().path, run.project.appendingPathComponent("Analyses").path)
        XCTAssertFalse(files.fileExists(atPath: output.appendingPathComponent(".work").path))
        let record = try PanReadMappingRecord.load(from: output)
        let graph = try PangenomeBundle.read(run.graph)
        XCTAssertEqual(record.graphSHA256, graph.digest)
        XCTAssertEqual(record.sample, run.sample)
        XCTAssertEqual(record.preset, run.preset)
        XCTAssertEqual(record.vgVersion, "1.79.0")
        let summary = record.summary
        XCTAssertEqual(summary.alignments, 4)
        XCTAssertEqual(summary.mapped, 3)
        XCTAssertEqual(summary.unmapped, 1)
        XCTAssertEqual(summary.singleAssembly, 1)
        XCTAssertEqual(summary.multipleAssemblies, 2)
        XCTAssertEqual(summary.assemblies.count, 12)
        XCTAssertEqual(summary.assemblies.filter { $0.exclusive > 0 },
                       [.init(sample: "Birch", phase: 0, exclusive: 1, shared: 1)])
        let tsv = try String(contentsOf: output.appendingPathComponent("evidence.tsv"), encoding: .utf8)
        let rows = tsv.split(separator: "\n").dropFirst().map { $0.components(separatedBy: "\t") }
        XCTAssertEqual(rows.count, 4)
        for (query, count) in ["shared": "12", "skipping": "1", "nohit": "0", "match": "9"] {
            let row = try XCTUnwrap(rows.first { $0.first == query })
            XCTAssertEqual(row.count, 16)
            if row.count == 16 { XCTAssertEqual(row[14], count, query) }
        }

        let receipt = try Data(contentsOf: output.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let envelope = try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: receipt)
        XCTAssertEqual(envelope.exitStatus, 0)
        let replay = PortablePath.sanitize(argv: ["lungfish-cli"] + run.arguments, context: .init(projectURL: run.project))
        XCTAssertEqual(envelope.durableReplayArgv, replay)
        XCTAssertEqual(envelope.steps.count, 2)
        let step = try XCTUnwrap(envelope.steps.first { $0.argv.contains("giraffe") })
        XCTAssertTrue(step.argv.contains("gaf"))
        XCTAssertEqual(step.exitStatus, 0)
        XCTAssertEqual(step.toolName, "vg")
        XCTAssertEqual(step.resolvedOptions["indexReused"], .boolean(reused))
        XCTAssertEqual(step.resolvedOptions["graphSHA256"], .string(record.graphSHA256))
        XCTAssertEqual(step.resolvedOptions["vgSHA256"], .string(try ProvenanceFileHasher.sha256(of: tool)))
        for source in [graph.location] + run.reads {
            let input = try XCTUnwrap(step.inputs.first { $0.path.hasSuffix("/" + source.lastPathComponent) })
            XCTAssertEqual(input.checksumSHA256, try ProvenanceFileHasher.sha256(of: source))
        }
        for name in ["alignments.gaf", "evidence.tsv", "mapping.json", "giraffe.log", "pileup.bin"] {
            let url = output.appendingPathComponent(name)
            let artifact = try XCTUnwrap(envelope.outputs.first { $0.path.hasSuffix("/" + name) })
            XCTAssertFalse(artifact.path.contains(".mapping-"))
            XCTAssertEqual(artifact.fileSize, try ProvenanceFileHasher.fileSize(of: url))
            XCTAssertEqual(artifact.checksumSHA256, try ProvenanceFileHasher.sha256(of: url))
        }
        let evidence = try XCTUnwrap(envelope.steps.last)
        XCTAssertEqual(evidence.resolvedOptions["pileupIndexed"], .boolean(true))
        let gaf = try XCTUnwrap(step.outputs.first { $0.path.hasSuffix("/alignments.gaf") })
        XCTAssertTrue(evidence.inputs.contains { $0.checksumSHA256 == gaf.checksumSHA256 })
        XCTAssertEqual(Set(evidence.outputs.map { URL(fileURLWithPath: $0.path).lastPathComponent }),
                       ["evidence.tsv", "mapping.json", "pileup.bin"])
        return record
    }

    func testOrdinaryMappingLoadsCompactIndexAndRejectsSubstitutedBytes() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let output = try await run.runVerified(tool: standIn(in: area)) { _, _ in }
        guard case .gbz(let archive) = try PangenomeBundle.read(run.graph).content else {
            return XCTFail("Expected the teaching GBZ")
        }
        let record = try PanReadMappingRecord.load(from: output)
        XCTAssertNil(record.omittedUnmapped)
        XCTAssertEqual(record.pileupIndexed, true)
        XCTAssertEqual(record.summary.unmapped, 1)
        let loaded = try await PanPileupIndex.load(folder: output, record: record, archive: archive)
        XCTAssertEqual(loaded.reads.map(\.name), ["shared", "skipping", "match"])
        XCTAssertEqual(loaded.reads.map { $0.compatible?.count }, [12, 1, 9])
        // The unchanged full GAF can be replayed in memory. A bad sidecar must
        // still fail here, proving this path used the saved index and receipt.
        let index = output.appendingPathComponent("pileup.bin")
        var bytes = try Data(contentsOf: index)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: index)
        do {
            _ = try await PanPileupIndex.load(folder: output, record: record, archive: archive)
            XCTFail("Ignored an altered compact index.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
    }

    func testOversizedResultRecordsUnindexedStateAndSkipsReplay() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = try standIn(in: area)
        let script = try String(contentsOf: tool, encoding: .utf8)
        let oversized = script.replacingOccurrences(of: "shared\t150\t", with: "shared\t4294967296\t")
        try oversized.write(to: tool, atomically: false, encoding: .utf8)
        let output = try await run.runVerified(tool: tool) { _, _ in }
        let record = try PanReadMappingRecord.load(from: output)
        XCTAssertEqual(record.pileupIndexed, false)
        XCTAssertEqual(record.summary.mapped, 3)
        XCTAssertEqual(record.summary.unmapped, 1)
        let receipt = try Data(contentsOf: output.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let envelope = try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: receipt)
        XCTAssertFalse(envelope.outputs.contains { $0.path.hasSuffix("/pileup.bin") })
        XCTAssertEqual(envelope.steps.last?.resolvedOptions["pileupIndexed"], .boolean(false))
        guard case .gbz(let archive) = try PangenomeBundle.read(run.graph).content else {
            return XCTFail("Expected the teaching GBZ")
        }
        // The GAF could be replayed for these four synthetic records. The
        // explicit capacity refusal must reach the viewer before opening it.
        do {
            _ = try await PanPileupIndex.load(folder: output, record: record, archive: archive)
            XCTFail("Attempted to index an oversized result again")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("smaller read set"), error.localizedDescription)
        }
    }

    func testNativeGiraffeOnTeachingGraph() async throws {
        guard let path = ProcessInfo.processInfo.environment["LGE_TEST_VG"], !path.isEmpty else {
            throw XCTSkip("Set LGE_TEST_VG to a local vg 1.79.0 executable for this offline test.")
        }
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = URL(fileURLWithPath: path)
        let output = try await run.runVerified(tool: tool) { _, _ in }
        let record = try checkResult(output, for: run, tool: tool)
        guard case .gbz(let archive) = try PangenomeBundle.read(run.graph).content else {
            return XCTFail("Expected the teaching GBZ")
        }
        let index = try await PanPileupIndex.load(folder: output, record: record, archive: archive)
        XCTAssertEqual(index.reads.count, record.summary.mapped)
    }

    func testNativeGiraffeMapsInterleavedProjectBundle() async throws {
        guard let path = ProcessInfo.processInfo.environment["LGE_TEST_VG"], !path.isEmpty else {
            throw XCTSkip("Set LGE_TEST_VG to a local vg 1.79.0 executable for this offline test.")
        }
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let source = try fixture(in: area)
        let lines = try String(contentsOf: source.reads[0], encoding: .utf8).split(separator: "\n")
        let sequence = lines[1]
        let complement: [Character: Character] = ["A": "T", "T": "A", "C": "G", "G": "C"]
        let mate = String(sequence.reversed().compactMap { complement[$0] })
        let bundle = source.project.appendingPathComponent("Pairs.lungfishfastq", isDirectory: true)
        try files.createDirectory(at: bundle, withIntermediateDirectories: false)
        let text = ["first", "second"].map { name in
            "@\(name)/1\n\(sequence)\n+\n\(lines[3])\n@\(name)/2\n\(mate)\n+\n\(lines[3])\n"
        }.joined()
        try Data(text.utf8).write(to: bundle.appendingPathComponent("reads.fastq"))
        let run = PangenomeReadMapping(project: source.project, graph: source.graph, reads: [bundle],
                                       sample: nil, paired: true, preset: "short", threads: 1)
        let output = try await run.runVerified(tool: URL(fileURLWithPath: path)) { _, _ in }
        let record = try PanReadMappingRecord.load(from: output)
        XCTAssertEqual(record.pairing, .pairedInput)
        XCTAssertEqual(record.summary.mapped, 4)
        XCTAssertEqual(record.summary.unmapped, 0)
        let bytes = try Data(contentsOf: output.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let receipt = try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: bytes)
        let step = try XCTUnwrap(receipt.steps.first { $0.argv.contains("giraffe") })
        XCTAssertTrue(step.argv.contains("-i"))
        XCTAssertEqual(step.argv.filter { $0 == "-f" }.count, 1)
        XCTAssertTrue(try XCTUnwrap(receipt.durableReplayArgv).contains("--paired"))
    }

    func testInterleavedChecksEveryMateInOrderAndCountsReadEnds() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let input = area.appendingPathComponent("paired.fastq")
        func inspect(_ names: [String]) throws -> Int {
            let text = names.map { "@\($0)\nACTG\n+\nIIII\n" }.joined()
            try Data(text.utf8).write(to: input)
            return try PangenomeReadMapping.checkFASTQ([input], in: area, interleaved: true)
        }
        XCTAssertEqual(try inspect(["a/1", "a/2", "b 1:N:0:1", "b 2:N:0:1", "SRR1.4.1", "SRR1.4.2"]), 6)
        XCTAssertThrowsError(try PangenomeReadMapping.checkFASTQ([input], in: area))
        for names in [["a/1"], ["a/2", "a/1"], ["a/1", "b/2"], ["a/1", "a/2", "b/1"],
                      ["a/1", "a/2", "b/1", "c/2"], ["a/1", "a/2", "b/2", "b/1"]] {
            XCTAssertThrowsError(try inspect(names), names.description)
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: area.path), [input.lastPathComponent])
    }

    func testPairedFallbackSurvivesReopening() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let original = try fixture(in: area)
        let reads = ["R1.fastq", "R2.fastq"].map { original.project.appendingPathComponent($0) }
        for (i, file) in reads.enumerated() {
            let text = ["a", "b"].map { "@\($0)/\(i + 1)\nAC\n+\nII\n" }.joined()
            try Data(text.utf8).write(to: file)
        }
        let tool = try standIn(in: area)
        let script = try String(contentsOf: tool, encoding: .utf8)
        let warning = """
        echo 'warning[vg::giraffe]: Falling back on single-end mapping' >&2
        awk 'BEGIN { for (i = 0; i < 400; i++) printf "%01024d\\n", i }' >&2
        """
        try script.replacingOccurrences(of: "cat <<'GAF'", with: warning + "\ncat <<'GAF'")
            .write(to: tool, atomically: false, encoding: .utf8)
        let run = PangenomeReadMapping(project: original.project, graph: original.graph, reads: reads, sample: "pair",
                                       paired: true, preset: "short", threads: 1)
        let result = try await run.runVerified(tool: tool) { _, _ in }
        let record = try PanReadMappingRecord.load(from: result)
        XCTAssertEqual(record.pairing, .singleEndFallback)
        let log = try String(contentsOf: result.appendingPathComponent("giraffe.log"), encoding: .utf8)
        XCTAssertTrue(log.contains("Earlier log lines omitted"))
        XCTAssertTrue(log.contains("Falling back on single-end mapping"))
        XCTAssertEqual(record.summary.alignments, 4)
        let bytes = try Data(contentsOf: result.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let receipt = try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: bytes)
        let step = try XCTUnwrap(receipt.steps.first { $0.argv.contains("giraffe") })
        XCTAssertFalse(step.argv.contains("-i"))
        XCTAssertEqual(step.argv.filter { $0 == "-f" }.count, 2)
    }

    func testPhysicalBundleKeepsBothMatesAndRejectsDuplicatesAndPreview() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let source = try fixture(in: area)
        let bundle = source.project.appendingPathComponent("Sample.lungfishfastq", isDirectory: true)
        try files.createDirectory(at: bundle, withIntermediateDirectories: false)
        let mates = ["sample_R1.fastq", "sample_R2.fastq"].map { bundle.appendingPathComponent($0) }
        let preview = bundle.appendingPathComponent("preview.fastq")
        for file in mates + [preview] { try files.copyItem(at: source.reads[0], to: file) }
        func request(_ reads: [URL]) -> PangenomeReadMapping {
            .init(project: source.project, graph: source.graph, reads: reads, sample: nil,
                  paired: true, preset: "short", threads: 1)
        }
        let resolved = try await request(mates).resolvedReadFiles(in: area) { _, _ in }
        XCTAssertEqual(resolved.map(\.path), mates.map(\.path))
        for second in [mates[0], preview] {
            do {
                _ = try await request([mates[0], second]).resolvedReadFiles(in: area) { _, _ in }
                XCTFail("Expected a rejected mate")
            } catch is PanError {}
        }
    }

    func testMateValidationCountsEndsAndRemovesTemporaryNames() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let left = area.appendingPathComponent("reads_R1.fastq")
        let right = area.appendingPathComponent("reads_R2.fastq")
        let r1 = "@a/1\nACGT\n+\nIIII\n@b/1\nTTTT\n+\nIIII\n"
        let r2 = "@a/2\nACGT\n+\nIIII\n@b/2\nAAAA\n+\nIIII\n"
        try Data(r1.utf8).write(to: left)
        try Data(r2.utf8).write(to: right)
        XCTAssertEqual(try PangenomeReadMapping.checkFASTQ([left, right], in: area), 4)
        XCTAssertThrowsError(try PangenomeReadMapping.checkFASTQ([left, left], in: area))
        try Data("@a/2\nACGT\n+\nIIII\n".utf8).write(to: right)
        XCTAssertThrowsError(try PangenomeReadMapping.checkFASTQ([left, right], in: area))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: area.path).sorted(),
                       [left.lastPathComponent, right.lastPathComponent])
    }

    func testMappingPublishesIndependentRunsAndRejectsDamagedOrLinkedSummaries() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = try standIn(in: area)
        let first = try await run.runVerified(tool: tool) { _, _ in }
        let original = try checkResult(first, for: run, tool: tool)
        let second = try await run.runVerified(tool: tool) { _, _ in }
        XCTAssertNotEqual(second, first)
        let repeated = try checkResult(second, for: run, tool: tool, reused: true)
        XCTAssertEqual(repeated.summary, original.summary)
        let json = second.appendingPathComponent("mapping.json")
        let data = try Data(contentsOf: json)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var summary = try XCTUnwrap(object["summary"] as? [String: Any])
        summary["mapped"] = 100
        object["summary"] = summary
        try JSONSerialization.data(withJSONObject: object).write(to: json)
        XCTAssertThrowsError(try PanReadMappingRecord.load(from: second))
        try files.removeItem(at: json)
        try files.createSymbolicLink(at: json, withDestinationURL: first.appendingPathComponent("mapping.json"))
        XCTAssertThrowsError(try PanReadMappingRecord.load(from: second))
        XCTAssertEqual(try PanReadMappingRecord.load(from: first).summary, original.summary)
    }

    func testLinkedAnalysisDirectoryCannotPublishOutsideProject() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let outside = area.appendingPathComponent("Other")
        try files.createDirectory(at: outside, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: run.project.appendingPathComponent("Analyses"), withDestinationURL: outside)
        let failure = try await rejected(run, tool: standIn(in: area))
        XCTAssertTrue(failure.localizedCaseInsensitiveContains("link"), failure)
        XCTAssertTrue(try files.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    func testIndexReuseBindsGraphVersionAndReadTypeAndRejectsModifiedBytes() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let run = try fixture(in: area)
        let tool = try standIn(in: area)
        let output = try await run.runVerified(tool: tool) { _, _ in }
        let record = try PanReadMappingRecord.load(from: output)
        let digest = try ProvenanceFileHasher.sha256(of: tool)
        let parent = run.project.appendingPathComponent("Analyses", isDirectory: true)
        func index(graph: String, binary: String, long: Bool = false) throws -> PanGiraffeIndex {
            let work = area.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: work, withIntermediateDirectories: false)
            return try PanGiraffeIndex(graph: graph, tool: binary, long: long, parent: parent, scratch: work)
        }
        let hit = try index(graph: record.graphSHA256, binary: digest)
        XCTAssertTrue(hit.reused)
        let different = String(repeating: "e", count: 64)
        XCTAssertFalse(try index(graph: different, binary: digest).reused)
        // The persisted index is portable between builds of the same pinned vg version.
        XCTAssertTrue(try index(graph: record.graphSHA256, binary: different).reused)
        let manifest = try JSONDecoder().decode(PanGiraffeIndex.Manifest.self, from: Data(contentsOf: hit.manifest))
        XCTAssertEqual(manifest.vgVersion, record.vgVersion)
        XCTAssertFalse(try index(graph: record.graphSHA256, binary: digest, long: true).reused)
        let distance = hit.prefix.appendingPathExtension("dist")
        var data = try Data(contentsOf: distance)
        data[0] ^= 1
        try data.write(to: distance)
        XCTAssertThrowsError(try index(graph: record.graphSHA256, binary: digest))
        XCTAssertEqual(try PanReadMappingRecord.load(from: output).summary, record.summary)
    }
}
