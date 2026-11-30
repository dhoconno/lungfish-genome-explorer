import XCTest
import LungfishCore
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastqMergeProvenanceTests: XCTestCase {
    func testCompressedMergeRecordsGzipAsSeparateStep() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fastq-merge-provenance-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let inputURL = tempDir.appendingPathComponent("interleaved.fastq")
        let mergedURL = tempDir.appendingPathComponent("merged.fastq")
        let unmergedURL = tempDir.appendingPathComponent("unmerged.fastq")
        let concatenatedURL = tempDir.appendingPathComponent("merged-and-unmerged.fastq")
        let outputURL = tempDir.appendingPathComponent("merged.fastq.gz")

        try "@r1\nACGT\n+\nIIII\n".write(to: inputURL, atomically: true, encoding: .utf8)
        try "@r1\nACGT\n+\nIIII\n".write(to: mergedURL, atomically: true, encoding: .utf8)
        try Data().write(to: unmergedURL)
        try "@r1\nACGT\n+\nIIII\n".write(to: concatenatedURL, atomically: true, encoding: .utf8)
        try Data([0x1f, 0x8b, 0x08]).write(to: outputURL)

        let bbmergeArguments = [
            "in=\(inputURL.path)",
            "out=\(mergedURL.path)",
            "outu=\(unmergedURL.path)",
            "minoverlap=12",
        ]
        let bbmergeResult = NativeToolResult(
            exitCode: 0,
            stdout: "",
            stderr: "bbmerge summary",
            arguments: ["/tools/bbmerge.sh"] + bbmergeArguments
        )
        let gzipResult = FASTQGzipProvenanceResult(
            command: ["/usr/bin/gzip", "-c", concatenatedURL.path],
            inputURL: concatenatedURL,
            outputURL: outputURL,
            exitCode: 0,
            wallTime: 0.25,
            stderr: ""
        )

        let envelope = try await recordFASTQMergeProvenance(
            cliArguments: ["merge", inputURL.path, "--output", outputURL.path, "--compress"],
            nativeArguments: bbmergeArguments,
            bbmergeResult: bbmergeResult,
            gzipResult: gzipResult,
            inputURL: inputURL,
            bbmergeOutputURLs: [mergedURL, unmergedURL],
            finalOutputURL: outputURL,
            parameters: [
                "input": .file(inputURL),
                "output": .file(outputURL),
                "compress": .boolean(true),
            ],
            defaults: ["compress": .boolean(false)],
            runClock: ProvenanceRunClock()
        )

        XCTAssertEqual(envelope.workflowName, "lungfish fastq merge")
        XCTAssertEqual(envelope.output?.path, outputURL.path)
        XCTAssertTrue(envelope.outputs.contains { $0.path == outputURL.path })
        XCTAssertEqual(envelope.steps.count, 3)

        let bbmergeStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "bbmerge" })
        // bbmerge's two files and the joined file stand in a scratch folder the command removes (MERGE-RECORD-TEMP-OUTPUTS),
        // so no list names them and the command lines still do.
        XCTAssertEqual(bbmergeStep.outputs.map(\.path), [])
        XCTAssertFalse(bbmergeStep.outputs.contains { $0.path == outputURL.path })
        XCTAssertEqual(bbmergeStep.stderr, "bbmerge summary")

        let concatenateStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish fastq merge concatenate" })
        XCTAssertEqual(concatenateStep.inputs.map(\.path), [])
        XCTAssertEqual(concatenateStep.outputs.map(\.path), [])
        XCTAssertTrue(concatenateStep.argv.joined(separator: " ").contains(mergedURL.path))
        XCTAssertTrue(concatenateStep.argv.joined(separator: " ").contains(unmergedURL.path))
        XCTAssertEqual(concatenateStep.exitStatus, 0)

        let gzipStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "/usr/bin/gzip" })
        XCTAssertEqual(gzipStep.argv, ["/usr/bin/gzip", "-c", concatenatedURL.path])
        XCTAssertEqual(gzipStep.inputs.map(\.path), [])
        XCTAssertEqual(gzipStep.outputs.map(\.path), [outputURL.path])
        XCTAssertEqual(gzipStep.exitStatus, 0)
        XCTAssertEqual(gzipStep.wallTimeSeconds, 0.25)

        let directoryEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: tempDir))
        XCTAssertEqual(directoryEnvelope.steps.map(\.toolName), [
            "bbmerge",
            "lungfish fastq merge concatenate",
            "/usr/bin/gzip",
        ])
        XCTAssertEqual(directoryEnvelope.output?.path, outputURL.path)

        let fileEnvelope = try XCTUnwrap(
            ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: outputURL))
        )
        // A step that lists no file stays in the sidecar of every output (`focusedOnOutput`), so since bbmerge and the join
        // list none, the sidecar of the published file holds all three steps. It held the gzip step only while the two
        // scratch files made the other steps list files the output is not.
        XCTAssertEqual(fileEnvelope.steps.map(\.toolName), ["bbmerge", "lungfish fastq merge concatenate", "/usr/bin/gzip"])
        XCTAssertEqual(fileEnvelope.output?.path, outputURL.path)
    }

    func testCompressedCountedMergeRecordsCountingAndGzipSteps() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fastq-counted-merge-provenance-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let inputURL = tempDir.appendingPathComponent("interleaved.fastq")
        let mergedURL = tempDir.appendingPathComponent("merged.fastq")
        let unmergedURL = tempDir.appendingPathComponent("unmerged.fastq")
        let countedRawURL = tempDir.appendingPathComponent(".counted.fastq")
        let outputURL = tempDir.appendingPathComponent("counted.fastq.gz")

        try "@r1\nACGT\n+\nIIII\n".write(to: inputURL, atomically: true, encoding: .utf8)
        try "@r1\nACGT\n+\nIIII\n".write(to: mergedURL, atomically: true, encoding: .utf8)
        try "@r2\nTTTT\n+\nIIII\n".write(to: unmergedURL, atomically: true, encoding: .utf8)
        try "@u000001;size=2\nACGT\n+\nIIII\n".write(to: countedRawURL, atomically: true, encoding: .utf8)
        try Data([0x1f, 0x8b, 0x08]).write(to: outputURL)

        let bbmergeArguments = [
            "in=\(inputURL.path)",
            "out=\(mergedURL.path)",
            "outu=\(unmergedURL.path)",
            "minoverlap=12",
        ]
        let bbmergeResult = NativeToolResult(
            exitCode: 0,
            stdout: "",
            stderr: "bbmerge summary",
            arguments: ["/tools/bbmerge.sh"] + bbmergeArguments
        )
        let countedRawRecord = ProvenanceRecorder.fileRecord(url: countedRawURL, format: .fastq, role: .output)
        let outputRecord = ProvenanceRecorder.fileRecord(url: outputURL, format: .fastq, role: .output)
        let countedResult = CountedFASTQMaterializationResult(
            outputURL: outputURL,
            inputRecordCount: 2,
            totalReadCount: 2,
            uniqueSequenceCount: 2,
            uniqueBaseCount: 8,
            weightedBaseCount: 8,
            materializedOutput: countedRawRecord,
            compression: CountedFASTQCompressionProvenance(
                command: ["/usr/bin/gzip", "-1", "-c", countedRawURL.path],
                input: countedRawRecord,
                output: outputRecord,
                exitCode: 0,
                wallTime: 0.2,
                stderr: ""
            )
        )

        let envelope = try await recordFASTQCountedMergeProvenance(
            cliArguments: ["merge", inputURL.path, "--count-duplicates", "--output", outputURL.path, "--compress"],
            nativeArguments: bbmergeArguments,
            bbmergeResult: bbmergeResult,
            inputURL: inputURL,
            bbmergeOutputURLs: [mergedURL, unmergedURL],
            countedResult: countedResult,
            finalOutputURL: outputURL,
            parameters: [
                "input": .file(inputURL),
                "output": .file(outputURL),
                "countDuplicatesAfterMerge": .boolean(true),
                "compress": .boolean(true),
            ],
            defaults: [
                "countDuplicatesAfterMerge": .boolean(false),
                "compress": .boolean(false),
            ],
            runClock: ProvenanceRunClock()
        )

        XCTAssertEqual(envelope.workflowName, "lungfish fastq merge")
        XCTAssertEqual(envelope.output?.path, outputURL.path)
        XCTAssertEqual(envelope.steps.count, 3)

        let bbmergeStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "bbmerge" })
        // bbmerge's two files and the hidden counted file stand in places the command removes (MERGE-RECORD-TEMP-OUTPUTS).
        XCTAssertEqual(bbmergeStep.outputs.map(\.path), [])
        XCTAssertFalse(bbmergeStep.outputs.contains { $0.path == outputURL.path })

        let countedStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish fastq merge count-duplicates" })
        XCTAssertEqual(countedStep.inputs.map(\.path), [])
        XCTAssertEqual(countedStep.outputs.map(\.path), [])

        let gzipStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "/usr/bin/gzip" })
        XCTAssertEqual(gzipStep.argv, ["/usr/bin/gzip", "-1", "-c", countedRawURL.path])
        XCTAssertEqual(gzipStep.inputs.map(\.path), [])
        XCTAssertEqual(gzipStep.outputs.map(\.path), [outputURL.path])

        let fileEnvelope = try XCTUnwrap(
            ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: outputURL))
        )
        // As above, the steps that list no file stay in the sidecar of the published file.
        XCTAssertEqual(
            fileEnvelope.steps.map(\.toolName), ["bbmerge", "lungfish fastq merge count-duplicates", "/usr/bin/gzip"]
        )
        XCTAssertEqual(fileEnvelope.output?.path, outputURL.path)
    }
}
