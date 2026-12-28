import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishOperations

final class FASTQAutoBundleWorkflowTests: XCTestCase {
    func testWrapNakedFASTQWritesBundleAndPayloadProvenance() throws {
        let temp = try makeTemporaryDirectory(prefix: "fastq-auto-bundle-")
        defer { try? FileManager.default.removeItem(at: temp) }

        let sourceURL = temp.appendingPathComponent("sample.fastq")
        try fastqText.write(to: sourceURL, atomically: true, encoding: .utf8)
        let metadataURL = FASTQMetadataStore.metadataURL(for: sourceURL)
        try #"{"sample":"sample"}"#.write(to: metadataURL, atomically: true, encoding: .utf8)

        let bundleURL = temp.appendingPathComponent("sample.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let result = try FASTQAutoBundleWorkflow.wrapNakedFASTQ(
            sourceURL: sourceURL,
            bundleURL: bundleURL,
            runtimeIdentity: .fixture()
        )

        XCTAssertEqual(result.bundleURL.standardizedFileURL, bundleURL.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: metadataURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.payloadURL.path))

        let finalMetadataURL = bundleURL.appendingPathComponent(metadataURL.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalMetadataURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.provenanceURL.path))

        let rollupURL = bundleURL
            .appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName, isDirectory: true)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rollupURL.path))
        let payloadSidecarURL = try XCTUnwrap(
            ProvenanceWriter.bundleOutputSidecarURL(for: result.payloadURL, inBundle: bundleURL)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: payloadSidecarURL.path))

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(envelope.workflowName, "FASTQ Auto-Bundle")
        XCTAssertEqual(envelope.toolName, LungfishAppIdentity.recordedToolName)
        XCTAssertEqual(envelope.tool.kind, LungfishAppIdentity.recordedToolKind)
        XCTAssertEqual(envelope.output?.path, bundleURL.path)
        XCTAssertTrue(envelope.outputs.contains { $0.path == result.payloadURL.path && $0.checksumSHA256 != nil })
        XCTAssertTrue(envelope.outputs.contains { $0.path == finalMetadataURL.path && $0.fileSize != nil })
        XCTAssertEqual(envelope.options.explicit["moveMode"]?.stringValue, "in-place-auto-bundle")
        XCTAssertTrue(envelope.steps.last?.argv.contains(sourceURL.path) == true)
        XCTAssertTrue(envelope.steps.last?.durableReplayArgv?.contains(result.payloadURL.path) == true)
    }

    func testWrapNakedFASTQPreservesExistingCLIProvenanceWithFinalPayloadPath() throws {
        let temp = try makeTemporaryDirectory(prefix: "fastq-auto-bundle-cli-")
        defer { try? FileManager.default.removeItem(at: temp) }

        let sourceURL = temp.appendingPathComponent("cli-output.fastq")
        try fastqText.write(to: sourceURL, atomically: true, encoding: .utf8)
        let cliEnvelope = try ProvenanceRunBuilder(
            workflowName: "CLI FASTQ Materialize",
            workflowVersion: "2026.05",
            toolName: "lungfish-cli",
            toolVersion: "2026.05"
        )
        .argv(["lungfish-cli", "fetch", "ncbi", "SRR123", "--output", sourceURL.path])
        .output(sourceURL, format: .fastq, role: .output)
        .step(
            ProvenanceStep(
                toolName: "lungfish-cli",
                toolVersion: "2026.05",
                argv: ["lungfish-cli", "fetch", "ncbi", "SRR123", "--output", sourceURL.path],
                outputs: [try ProvenanceFileDescriptor.file(url: sourceURL, format: .fastq, role: .output)],
                exitStatus: 0,
                wallTimeSeconds: 1
            )
        )
        .runtime(.fixture())
        .complete(
            exitStatus: 0,
            startedAt: Date(timeIntervalSince1970: 10),
            endedAt: Date(timeIntervalSince1970: 11)
        )
        let sourceSidecarURL = ProvenanceRecorder.fileSidecarURL(for: sourceURL)
        try ProvenanceWriter(signingProvider: nil).write(cliEnvelope, toSidecar: sourceSidecarURL)

        let bundleURL = temp.appendingPathComponent("cli-output.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let result = try FASTQAutoBundleWorkflow.wrapNakedFASTQ(
            sourceURL: sourceURL,
            bundleURL: bundleURL,
            runtimeIdentity: .fixture()
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceSidecarURL.path))

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(envelope.steps.map(\.toolName), ["lungfish-cli", LungfishAppIdentity.recordedToolName])
        XCTAssertTrue(envelope.steps[0].outputs.contains { $0.path == result.payloadURL.path })
        XCTAssertTrue(envelope.steps[0].durableReplayArgv?.contains(result.payloadURL.path) == true)
        XCTAssertTrue(envelope.steps[1].outputs.contains { $0.path == bundleURL.path })
        XCTAssertFalse(envelope.outputs.contains { $0.path == sourceURL.path })
        XCTAssertFalse(envelope.steps.flatMap(\.outputs).contains { $0.path == sourceURL.path })
    }

    private var fastqText: String {
        """
        @read-1
        ACGT
        +
        IIII

        """
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension FASTQAutoBundleWorkflowTests {
    func testRecordedFASTQMatchingBytesKeepOriginalStep() throws {
        try checkRecordedFASTQ(.matching)
    }

    func testRecordedFASTQRefusesSameSizeReplacement() throws {
        try checkRecordedFASTQ(.replaced)
    }

    func testRecordedFASTQRefusesMissingOutputChecksum() throws {
        try checkRecordedFASTQ(.missingChecksum)
    }

    func testRecordedFASTQRefusesRecordNamingAnotherFile() throws {
        try checkRecordedFASTQ(.differentName)
    }

    func testRecordedFASTQRefusesMultipleOutputs() throws {
        try checkRecordedFASTQ(.multipleOutputs)
    }

    func testRecordedFASTQRefusesSigningCompanion() throws {
        try checkRecordedFASTQ(.signingCompanion)
    }

    func testRecordedFASTQRefusesHardLinkedSource() throws {
        try checkRecordedFASTQ(.hardLinkedSource)
    }

    private enum RecordedInput {
        case matching, replaced, missingChecksum, differentName, multipleOutputs, signingCompanion, hardLinkedSource
    }

    private func checkRecordedFASTQ(_ scenario: RecordedInput) throws {
        let manager = FileManager.default
        let temp = try makeTemporaryDirectory(prefix: "fastq-claimed-output-")
        defer { try? manager.removeItem(at: temp) }
        let folder = temp.resolvingSymlinksInPath().appendingPathComponent("Practice.lungfish/Exports", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let loose = folder.appendingPathComponent("A.fastq")
        let original = scenario == .differentName ? folder.appendingPathComponent("Earlier.fastq") : loose
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: loose)
        let metadata = FASTQMetadataStore.metadataURL(for: loose)
        let bundle = folder.appendingPathComponent("A.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let first = Data("@S1\nAAAA\n+\n!!!!\n".utf8)
        let second = Data("@S2\nTTTT\n+\n!!!!\n".utf8)
        XCTAssertEqual(first.count, second.count)
        try first.write(to: original, options: .withoutOverwriting)
        let measured = try ProvenanceFileDescriptor.file(url: original, format: .fastq, role: .output)
        let firstSHA = try XCTUnwrap(measured.checksumSHA256)
        let claim = ProvenanceFileDescriptor(
            path: original.path, checksumSHA256: scenario == .missingChecksum ? nil : firstSHA,
            fileSize: UInt64(first.count), format: .fastq, role: .output
        )
        var argv = ["synthetic-only", "--sample", "S1", "--output", original.path]
        var outputs = [claim]
        let other = folder.appendingPathComponent("B.fastq")
        var preserved: [URL: Data] = [:]
        if scenario == .multipleOutputs {
            try second.write(to: other, options: .withoutOverwriting)
            outputs.append(try ProvenanceFileDescriptor.file(url: other, format: .fastq, role: .output))
            argv += ["--second-output", other.path]
            preserved[other] = second
        }
        let step = ProvenanceStep(
            toolName: "synthetic-only", toolVersion: "1", argv: argv, runtimeIdentity: .fixture(),
            outputs: outputs, exitStatus: 0, wallTimeSeconds: 1
        )
        let record = ProvenanceEnvelope(
            workflowName: "Synthetic S1", toolName: step.toolName, toolVersion: "1",
            argv: argv, runtimeIdentity: .fixture(), files: outputs, output: claim, outputs: outputs,
            steps: [step], wallTimeSeconds: 1, exitStatus: 0
        )
        let writer = ProvenanceWriter(signingProvider: nil)
        let recordedAt = ProvenanceRecorder.fileSidecarURL(for: original)
        try writer.write(record, toSidecar: recordedAt)
        if scenario == .differentName {
            try manager.moveItem(at: original, to: loose)
            try manager.moveItem(at: recordedAt, to: sidecar)
        }
        if scenario == .replaced { try second.write(to: loose, options: .atomic) }
        let meta = Data(#"{"sample":"synthetic"}"#.utf8)
        try meta.write(to: metadata, options: .withoutOverwriting)
        let before = try Data(contentsOf: sidecar)
        let saved = try ProvenanceEnvelopeReader.decodeCanonical(before, sidecarURL: sidecar)
        XCTAssertEqual(saved.steps.first?.id, step.id)
        XCTAssertEqual(saved.steps.first?.argv, argv)
        XCTAssertEqual(saved.steps.first?.outputs, outputs)
        XCTAssertEqual(saved.output, claim)
        XCTAssertEqual(saved.outputs, outputs)
        XCTAssertEqual(saved.files, outputs)
        let current = scenario == .replaced ? second : first
        XCTAssertEqual(try Data(contentsOf: loose), current)
        let file = try ProvenanceFileDescriptor.file(url: loose, format: .fastq, role: .output)
        let currentSHA = try XCTUnwrap(file.checksumSHA256)
        XCTAssertEqual(file.fileSize, claim.fileSize)
        XCTAssertEqual(currentSHA == firstSHA, scenario != .replaced)
        if scenario == .signingCompanion {
            // Only the companion path matters. Keep the envelope unsigned.
            let signature = ProvenanceSigningConfiguration.signatureURL(for: sidecar)
            let marker = Data("synthetic companion".utf8)
            try marker.write(to: signature, options: .withoutOverwriting)
            preserved[signature] = marker
        }
        if scenario == .hardLinkedSource {
            try manager.linkItem(at: loose, to: other)
            XCTAssertEqual(try FileSystemObjectIdentity.noFollow(loose), try FileSystemObjectIdentity.noFollow(other))
            preserved[other] = first
        }
        let originals = [loose, metadata, sidecar] + Array(preserved.keys)
        let identities = try originals.map(FileSystemObjectIdentity.noFollow)
        let names = try manager.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertFalse(manager.fileExists(atPath: bundle.path))

        let result: FASTQAutoBundleResult?
        do {
            result = try FASTQAutoBundleWorkflow.wrapNakedFASTQ(
                sourceURL: loose, bundleURL: bundle, runtimeIdentity: .fixture(), provenanceWriter: writer
            )
        } catch {
            guard scenario != .matching else { throw error }
            if !preserved.isEmpty {
                XCTAssertEqual(error as? FASTQAutoBundleError, .sourceProvenanceDoesNotDescribeSource(loose.path))
            }
            result = nil
        }

        if scenario != .matching {
            if result != nil { XCTFail("Accepted unverified historical output for \(scenario)") }
            XCTAssertEqual(try? Data(contentsOf: loose), current, "Loose payload was moved or altered")
            XCTAssertEqual(try? Data(contentsOf: metadata), meta, "Loose metadata was moved or altered")
            XCTAssertEqual(try? Data(contentsOf: sidecar), before, "Original record was removed or altered")
            XCTAssertFalse(manager.fileExists(atPath: bundle.path))
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), names)
            for (url, bytes) in preserved {
                XCTAssertEqual(try Data(contentsOf: url), bytes)
            }
            XCTAssertEqual(try originals.map(FileSystemObjectIdentity.noFollow), identities)
            if result == nil { return }
        }

        // Diagnose an unexpected success from the durable record, without executing any recorded command.
        let completed = try XCTUnwrap(result)
        XCTAssertEqual(try Data(contentsOf: completed.payloadURL), current)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent(metadata.lastPathComponent)), meta)
        let published = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundle))
        let historical = try XCTUnwrap(published.steps.first { $0.id == step.id })
        XCTAssertEqual(historical.argv, argv)
        XCTAssertEqual(historical.outputs.count, 1)
        let rewritten = try XCTUnwrap(historical.outputs.first)
        XCTAssertEqual(rewritten.path, completed.payloadURL.path)
        XCTAssertEqual(rewritten.checksumSHA256, currentSHA, "The published output must describe the actual payload")
        XCTAssertEqual(rewritten.checksumSHA256, claim.checksumSHA256,
                       "Rewrote the original S1 step with the current payload digest for \(scenario)")
        XCTAssertTrue(historical.durableReplayArgv?.contains(completed.payloadURL.path) == true)
    }
}
