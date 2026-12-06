// PersistedOperationRecordTests.swift - The saved Operations row of a project, its log file and the row it loads as
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishKit
import LungfishKitTestSupport

/// The record of `.lungfish/operations/` (docs/formats/operations-history.md). These are not the CLI's
/// `.lungfish-operation-history` records, which `ProjectOperationHistoryWriterTests` covers.
@MainActor
final class PersistedOperationRecordTests: XCTestCase {
    private var scratchURL: URL!
    private var projectURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        scratchURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PersistedOperationRecordTests-\(UUID().uuidString)", isDirectory: true)
        projectURL = scratchURL.appendingPathComponent("P.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(
            at: projectURL.appendingPathComponent("Analyses/classify-run", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        if let scratchURL { try? FileManager.default.removeItem(at: scratchURL) }
        scratchURL = nil
        projectURL = nil
        try super.tearDownWithError()
    }

    private var context: PortablePath.Context { PortablePath.Context(projectURL: projectURL) }

    /// The path rewriter that exists at the base. The app passes the one sanitizer of lane H-SAN.
    private func portableSanitizer(_ context: PortablePath.Context) -> (String) -> String {
        { PortablePath.sanitize(text: $0, context: context) }
    }

    private var homeInput: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/reads.fastq").path
    }

    private var outputURL: URL { projectURL.appendingPathComponent("Analyses/classify-run", isDirectory: true) }

    /// A failed row whose CLI command reads a file in the home folder and whose output sits in the project.
    private func failedItem() throws -> OperationCenter.Item {
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let id = center.begin(
            title: "Classify Reads (Kraken2): sample",
            detail: "Starting",
            operationType: .classification,
            cliCommand: "lungfish-cli classify \(homeInput) --output \(outputURL.path)"
        ).rowID
        center.log(id: id, level: .warning, message: "Reading \(homeInput)")
        XCTAssertTrue(center.fail(
            id: id,
            detail: "Kraken2 failed",
            errorMessage: "Kraken2 exited with status 1",
            errorDetail: "stderr: cannot open \(homeInput)"
        ))
        var item = try XCTUnwrap(center.items.first { $0.id == id })
        item.outputURLs = [outputURL]
        return item
    }

    func testAFailedItemRoundTripsToPortablePathsAndAReportFileName() throws {
        let item = try failedItem()
        let reportURL = try XCTUnwrap(item.failureReportURL, "the temporary store writes a report for a failed row")
        let record = PersistedOperationRecord(
            fields: PersistedOperationRecord.Fields(item: item, recordID: UUID()),
            context: context,
            sanitize: portableSanitizer(context)
        )
        let data = try record.encodedJSON()
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(json.contains("\"@/Analyses/classify-run\""), json)
        XCTAssertTrue(json.contains("<external>/reads.fastq"), json)
        XCTAssertTrue(json.contains("\"\(reportURL.lastPathComponent)\""), json)
        XCTAssertFalse(json.contains(reportURL.deletingLastPathComponent().path), "only the report's file name is kept")
        XCTAssertFalse(json.contains(projectURL.path), json)
        XCTAssertFalse(json.contains(FileManager.default.homeDirectoryForCurrentUser.path), json)
        let account = NSUserName()
        if account.count >= 3 {
            XCTAssertFalse(json.contains(account), "the account name stays out of the project")
        }

        let decoded = try PersistedOperationRecord.decode(data)
        XCTAssertEqual(decoded, record)
        let restored = decoded.makeItem(
            projectContext: context,
            reportsDirectory: reportURL.deletingLastPathComponent()
        )
        XCTAssertEqual(restored.state, .failed)
        XCTAssertEqual(restored.title, "Classify Reads (Kraken2): sample")
        XCTAssertEqual(restored.outputURLs.map(\.standardizedFileURL.path), [outputURL.standardizedFileURL.path])
        XCTAssertEqual(restored.failureReportURL?.standardizedFileURL.path, reportURL.standardizedFileURL.path)
        XCTAssertEqual(restored.errorMessage, "Kraken2 exited with status 1")
        XCTAssertEqual(restored.cliCommand, "lungfish-cli classify <external>/reads.fastq --output @/Analyses/classify-run")
        XCTAssertNotEqual(restored.id, item.id, "a restored row gets a fresh live id")
    }

    // MARK: - Rows that no process runs any more

    private func row(_ state: OperationCenter.Item.State, detail: String = "Running") -> OperationCenter.Item {
        OperationCenter.Item(
            title: "Assemble Reads (SPAdes): sample",
            detail: detail,
            progress: 0.4,
            state: state,
            operationType: .assembly,
            startedAt: Date(timeIntervalSince1970: 1_765_029_787),
            outputURLs: [outputURL],
            cliCommand: nil
        )
    }

    /// The record of `item` written and read back, then loaded in this project.
    private func reloaded(_ fields: PersistedOperationRecord.Fields) throws -> OperationCenter.Item {
        let record = PersistedOperationRecord(fields: fields, context: context, sanitize: portableSanitizer(context))
        let decoded = try PersistedOperationRecord.decode(try record.encodedJSON())
        XCTAssertEqual(decoded, record)
        return decoded.makeItem(projectContext: context, reportsDirectory: scratchURL)
    }

    func testRunningCancellingAndQuitCancelledRowsLoadAsInterrupted() throws {
        let quitTime = Date(timeIntervalSince1970: 1_765_030_000)
        var running = PersistedOperationRecord.Fields(item: row(.running), recordID: UUID())
        running.stampStop(.quit, at: quitTime)
        let cancelling = PersistedOperationRecord.Fields(item: row(.cancelling, detail: "Cancelling..."), recordID: UUID())

        // A quit's cancel of all marks its rows (OperationCenter.cancelAll), and the row then settles Cancelled.
        let quitCancelled = row(.cancelled, detail: "Cancelled by user")
        OperationCenter.noteCancelledByAQuit([quitCancelled.id])
        let quitCancelledFields = PersistedOperationRecord.Fields(item: quitCancelled, recordID: UUID())
        XCTAssertEqual(quitCancelledFields.stopMark, .quit)

        for fields in [running, cancelling, quitCancelledFields] {
            let item = try reloaded(fields)
            XCTAssertEqual(item.state, .interrupted, "\(fields.state) row")
            XCTAssertEqual(item.detail, "Stopped when Lungfish quit", "\(fields.state) row")
            XCTAssertNotEqual(item.detail, "Cancelled by user")
            XCTAssertNil(item.onCancel)
            XCTAssertFalse(item.state.isActive)
        }
        XCTAssertEqual(try reloaded(running).finishedAt, quitTime, "the quit flush's time is the finish time")

        let personCancelled = PersistedOperationRecord.Fields(item: row(.cancelled, detail: "Cancelled by user"), recordID: UUID())
        XCTAssertNil(personCancelled.stopMark)
        let item = try reloaded(personCancelled)
        XCTAssertEqual(item.state, .cancelled, "a person's Stop stays Cancelled")
        XCTAssertEqual(item.detail, "Cancelled by user")
    }

    func testARunningRowWithNoFlushMarkReadsQuitUnexpectedly() throws {
        let item = try reloaded(PersistedOperationRecord.Fields(item: row(.running), recordID: UUID()))
        XCTAssertEqual(item.state, .interrupted)
        XCTAssertEqual(item.detail, "Stopped when Lungfish quit unexpectedly")
        XCTAssertNil(item.finishedAt, "a crash leaves no finish time")
    }

    func testACloseMarkedRowReadsStoppedWhenTheProjectClosed() throws {
        let closeTime = Date(timeIntervalSince1970: 1_765_031_000)
        for state in [OperationCenter.Item.State.running, .cancelling] {
            var fields = PersistedOperationRecord.Fields(item: row(state), recordID: UUID())
            fields.stampStop(.projectClose, at: closeTime)
            let item = try reloaded(fields)
            XCTAssertEqual(item.state, .interrupted)
            XCTAssertEqual(item.detail, "Stopped when the project closed")
            XCTAssertEqual(item.finishedAt, closeTime)
            XCTAssertEqual(try XCTUnwrap(item.wallTimeSeconds), closeTime.timeIntervalSince1970 - 1_765_029_787, accuracy: 0.001)
        }

        var completed = row(.completed, detail: "Assembled 12 contigs")
        completed.finishedAt = Date(timeIntervalSince1970: 1_765_029_900)
        var fields = PersistedOperationRecord.Fields(item: completed, recordID: UUID())
        fields.stampStop(.projectClose, at: closeTime)
        XCTAssertNil(fields.stopMark, "a row that has ended keeps its own end")
        let item = try reloaded(fields)
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(item.detail, "Assembled 12 contigs")
        XCTAssertEqual(item.finishedAt, completed.finishedAt)
    }

    func testARowWithNoFinishTimeLoadsWithNone() throws {
        let record = PersistedOperationRecord(
            recordID: UUID(),
            title: "Export FASTA",
            operationType: OperationType.export.rawValue,
            state: .completed,
            startedAt: Date(timeIntervalSince1970: 1_765_029_787),
            lastDetail: "Exported 3 sequences"
        )
        let item = try PersistedOperationRecord.decode(try record.encodedJSON())
            .makeItem(projectContext: context, reportsDirectory: scratchURL)
        XCTAssertEqual(item.state, .completed)
        XCTAssertNil(item.finishedAt)
        XCTAssertNil(item.wallTimeSeconds)
        XCTAssertEqual(item.operationType, .export)
    }

    func testCompletedWithWarningsComesBack() throws {
        let center = OperationCenter()
        let id = center.begin(title: "Trim Reads (fastp): sample", detail: "Trimming", operationType: .fastqOperation, cliCommand: nil).rowID
        center.log(id: id, level: .warning, message: "Adapter not found in 12% of reads")
        center.log(id: id, level: .info, message: "Wrote trimmed reads")
        center.log(id: id, level: .warning, message: "Read 7 is shorter than 15 bp")
        XCTAssertTrue(center.complete(id: id, detail: "Trimmed 1,000 reads", outputURLs: [outputURL]))
        let live = try XCTUnwrap(center.items.first { $0.id == id })
        XCTAssertEqual(live.warningCount, 2)

        let fields = PersistedOperationRecord.Fields(item: live, recordID: UUID())
        let item = try reloaded(fields)
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(item.warningCount, 2)
        XCTAssertTrue(item.logEntries.isEmpty, "the log loads on demand")
        XCTAssertEqual(item.displayStateLabel, "Completed with Warnings")

        var withLog = item
        let log = try PersistedOperationLog.decode(
            try PersistedOperationLog(fields: fields, sanitize: portableSanitizer(context)).encodedJSON()
        )
        log.apply(to: &withLog)
        XCTAssertEqual(withLog.logEntries.map(\.message), live.logEntries.map(\.message))
        XCTAssertEqual(withLog.logEntryCount, live.logEntryCount)
        XCTAssertEqual(withLog.displayStateLabel, "Completed with Warnings")
    }

    // MARK: - The file format

    /// A version 1 record as a build of Preview 2026.11.26 writes it. Never edit it to make a test pass.
    private static let frozenRecordJSON = """
    {"bundles":["@/Imports/ref.lungfishref"],\
    "cliCommand":"lungfish-cli classify @/Imports/sample.lungfishfastq --db <external>/kraken2-db",\
    "errorDetail":"stderr: database not found","errorMessage":"Kraken2 exited with status 2",\
    "failureReportFileName":"20261206-140307-classify-reads-kraken2-sample-6f9619ff.log",\
    "finishedAt":"2026-12-06T14:05:09.250Z","formatVersion":1,"hasSavedLog":true,\
    "lastDetail":"Kraken2 failed","operationType":"Classification","outputs":["@/Analyses/classify-run"],\
    "peakMemoryBytes":1073741824,"recordID":"6F9619FF-8B86-4011-B42D-00C04FC964FF",\
    "startedAt":"2026-12-06T14:03:07.125Z","state":"failed","targetBundle":"@/Imports/sample.lungfishfastq",\
    "title":"Classify Reads (Kraken2): sample","trackedAnalysisFolder":"@/Analyses/classify-run",\
    "wallTimeSeconds":122.125,"warningCount":1}
    """

    /// A version 1 log as the same build writes it.
    private static let frozenLogJSON = """
    {"entries":[{"level":"info","message":"Running kraken2","timestamp":"2026-12-06T14:03:08.000Z"},\
    {"isElisionMarker":true,"level":"info","message":"… 3 entries omitted","timestamp":"2026-12-06T14:04:00.500Z"},\
    {"level":"error","message":"Failed: Kraken2 exited with status 2","timestamp":"2026-12-06T14:05:09.250Z"}],\
    "errorDetail":"stderr: database not found","errorMessage":"Kraken2 exited with status 2",\
    "formatVersion":1,"recordID":"6F9619FF-8B86-4011-B42D-00C04FC964FF","totalEntryCount":5}
    """

    func testFrozenVersion1JSONDecodes() throws {
        let record = try PersistedOperationRecord.decode(Data(Self.frozenRecordJSON.utf8))
        XCTAssertEqual(record.formatVersion, 1)
        XCTAssertEqual(record.recordID, UUID(uuidString: "6F9619FF-8B86-4011-B42D-00C04FC964FF"))
        XCTAssertEqual(record.title, "Classify Reads (Kraken2): sample")
        XCTAssertEqual(record.operationType, "Classification")
        XCTAssertEqual(record.state, .failed)
        let started = try Date("2026-12-06T14:03:07Z", strategy: .iso8601).timeIntervalSince1970 + 0.125
        XCTAssertEqual(record.startedAt.timeIntervalSince1970, started, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(record.finishedAt).timeIntervalSince1970, started + 122.125, accuracy: 0.0005)
        XCTAssertEqual(record.wallTimeSeconds, 122.125)
        XCTAssertEqual(record.peakMemoryBytes, 1_073_741_824)
        XCTAssertEqual(record.warningCount, 1)
        XCTAssertEqual(record.lastDetail, "Kraken2 failed")
        XCTAssertEqual(record.errorMessage, "Kraken2 exited with status 2")
        XCTAssertEqual(record.errorDetail, "stderr: database not found")
        XCTAssertEqual(record.cliCommand, "lungfish-cli classify @/Imports/sample.lungfishfastq --db <external>/kraken2-db")
        XCTAssertEqual(record.outputs, ["@/Analyses/classify-run"])
        XCTAssertEqual(record.bundles, ["@/Imports/ref.lungfishref"])
        XCTAssertEqual(record.targetBundle, "@/Imports/sample.lungfishfastq")
        XCTAssertEqual(record.failureReportFileName, "20261206-140307-classify-reads-kraken2-sample-6f9619ff.log")
        XCTAssertTrue(record.hasSavedLog)
        XCTAssertEqual(record.trackedAnalysisFolder, "@/Analyses/classify-run")
        XCTAssertNil(record.stopMark)
        XCTAssertEqual(try PersistedOperationRecord.decode(try record.encodedJSON()), record)
        XCTAssertEqual(String(data: try record.encodedJSON(), encoding: .utf8), Self.frozenRecordJSON)

        let log = try PersistedOperationLog.decode(Data(Self.frozenLogJSON.utf8))
        XCTAssertEqual(log.recordID, record.recordID)
        XCTAssertEqual(log.entries.map(\.message), [
            "Running kraken2", "… 3 entries omitted", "Failed: Kraken2 exited with status 2",
        ])
        XCTAssertEqual(log.entries.map(\.isElisionMarker), [false, true, false])
        XCTAssertEqual(log.entries.map(\.level), [.info, .info, .error])
        XCTAssertEqual(log.totalEntryCount, 5)
        XCTAssertEqual(log.errorDetail, "stderr: database not found")
        XCTAssertEqual(String(data: try log.encodedJSON(), encoding: .utf8), Self.frozenLogJSON)
    }

    func testAnUnknownKeyIsIgnored() throws {
        let frozen = try PersistedOperationRecord.decode(Data(Self.frozenRecordJSON.utf8))
        let withFutureKeys = Self.frozenRecordJSON.replacingOccurrences(
            of: "\"formatVersion\":1,",
            with: "\"formatVersion\":1,\"futureKey\":{\"nested\":[1,2]},\"zNote\":\"added later\","
        )
        XCTAssertNotEqual(withFutureKeys, Self.frozenRecordJSON)
        XCTAssertEqual(try PersistedOperationRecord.decode(Data(withFutureKeys.utf8)), frozen)

        let log = try PersistedOperationLog.decode(Data(Self.frozenLogJSON.utf8))
        let logWithFutureKey = Self.frozenLogJSON.replacingOccurrences(
            of: "\"level\":\"error\",",
            with: "\"level\":\"error\",\"source\":\"stderr\","
        )
        XCTAssertEqual(try PersistedOperationLog.decode(Data(logWithFutureKey.utf8)), log)
    }

    func testANewerFormatVersionIsRefusedWithoutACrash() throws {
        let newer = Data(#"{"formatVersion":2,"recordID":"not a UUID","rows":[{"anything":true}]}"#.utf8)
        XCTAssertEqual(PersistedOperationRecord.formatVersion(in: newer), 2)
        XCTAssertThrowsError(try PersistedOperationRecord.decode(newer)) { error in
            XCTAssertEqual(error as? PersistedOperationRecordError, .unsupportedFormatVersion(2))
        }
        XCTAssertThrowsError(try PersistedOperationLog.decode(newer)) { error in
            XCTAssertEqual(error as? PersistedOperationRecordError, .unsupportedFormatVersion(2))
        }
        for unreadable in [#"{"title":"no version"}"#, #"{"formatVersion":"1"}"#, "[1,2,3]", "not JSON"] {
            XCTAssertThrowsError(try PersistedOperationRecord.decode(Data(unreadable.utf8))) { error in
                XCTAssertEqual(error as? PersistedOperationRecordError, .missingFormatVersion, unreadable)
            }
        }
        let oversize = Data(repeating: UInt8(ascii: " "), count: PersistedOperationRecord.maximumEncodedBytes + 1)
        XCTAssertThrowsError(try PersistedOperationRecord.decode(oversize)) { error in
            XCTAssertEqual(
                error as? PersistedOperationRecordError,
                .tooLarge(bytes: PersistedOperationRecord.maximumEncodedBytes + 1, limit: PersistedOperationRecord.maximumEncodedBytes)
            )
        }
    }

    func testOutputsResolveInsideAFinderCopy() throws {
        var item = row(.completed, detail: "Assembled 12 contigs")
        item.bundleURLs = [projectURL.appendingPathComponent("Assemblies/contigs.lungfishref", isDirectory: true)]
        item.targetBundleURL = projectURL.appendingPathComponent("Imports/sample.lungfishfastq", isDirectory: true)
        let record = PersistedOperationRecord(
            fields: PersistedOperationRecord.Fields(
                item: item,
                recordID: UUID(),
                trackedAnalysisDirectory: outputURL
            ),
            context: context,
            sanitize: portableSanitizer(context)
        )
        XCTAssertEqual(record.trackedAnalysisFolder, "@/Analyses/classify-run")

        let copyURL = scratchURL.appendingPathComponent("P.lungfish copy", isDirectory: true)
        try FileManager.default.createDirectory(at: copyURL, withIntermediateDirectories: true)
        let restored = try PersistedOperationRecord.decode(try record.encodedJSON()).makeItem(
            projectContext: PortablePath.Context(projectURL: copyURL),
            reportsDirectory: scratchURL
        )
        let copyRoot = copyURL.standardizedFileURL.path
        XCTAssertEqual(restored.outputURLs.map(\.path), ["\(copyRoot)/Analyses/classify-run"])
        XCTAssertEqual(restored.bundleURLs.map(\.path), ["\(copyRoot)/Assemblies/contigs.lungfishref"])
        XCTAssertEqual(restored.targetBundleURL?.path, "\(copyRoot)/Imports/sample.lungfishfastq")
    }

    func testNoLoadedPathBecomesADeleteTarget() throws {
        let crafted = PersistedOperationRecord(
            recordID: UUID(),
            title: "Crafted",
            operationType: "Not a type",
            state: .running,
            startedAt: Date(timeIntervalSince1970: 1_765_029_787),
            lastDetail: "Running",
            outputs: [
                "@/../../../../etc", "@/Analyses/../../outside", "/etc/passwd", "<external>/reads.fastq",
                "<workspace>/scratch", "@/", "@/Analyses/classify-run",
            ],
            bundles: ["@/../Other.lungfish/x.lungfishref"],
            targetBundle: "@/../../x",
            failureReportFileName: "../../../.ssh/id_rsa",
            trackedAnalysisFolder: "@/Analyses/classify-run"
        )
        let before = try FileManager.default.subpathsOfDirectory(atPath: scratchURL.path).sorted()
        let item = crafted.makeItem(projectContext: context, reportsDirectory: scratchURL)

        XCTAssertNil(item.interruptedRunDirectory, "only the adopt call sets the folder Remove Partial Output deletes")
        XCTAssertTrue(item.interruptedRunScratchDirectories.isEmpty)
        XCTAssertEqual(item.outputURLs.map(\.path), [outputURL.standardizedFileURL.path])
        XCTAssertTrue(item.bundleURLs.isEmpty)
        XCTAssertNil(item.targetBundleURL)
        XCTAssertNil(item.failureReportURL)
        XCTAssertEqual(item.operationType, .workflow)

        var slashName = crafted
        slashName.failureReportFileName = "Failures/report.log"
        XCTAssertNil(slashName.makeItem(projectContext: context, reportsDirectory: scratchURL).failureReportURL)
        XCTAssertEqual(
            try FileManager.default.subpathsOfDirectory(atPath: scratchURL.path).sorted(),
            before,
            "a load changes no file"
        )
    }

    func testEveryTextFieldPassesThroughTheSanitizer() throws {
        var item = row(.failed, detail: "SPAdes failed")
        item.errorMessage = "SPAdes exited with status 255"
        item.errorDetail = "== Error == system call for: python3 spades.py"
        item.cliCommand = "lungfish-cli assemble --tool spades"
        item.failureReportURL = scratchURL.appendingPathComponent("20261206-140307-assemble-1a2b3c4d.log")
        item.logEntries = [
            OperationLogEntry(level: .info, message: "Running SPAdes"),
            OperationLogEntry(level: .error, message: "Failed: SPAdes exited with status 255"),
        ]
        var seen: [String] = []
        let sanitize: (String) -> String = { text in
            seen.append(text)
            return "[clean] " + text
        }
        let fields = PersistedOperationRecord.Fields(item: item, recordID: UUID())
        let record = PersistedOperationRecord(fields: fields, context: context, sanitize: sanitize)
        let log = PersistedOperationLog(fields: fields, sanitize: sanitize)

        let texts = [record.title, record.lastDetail, record.errorMessage, record.errorDetail, record.cliCommand]
            + log.entries.map(\.message) + [log.errorMessage, log.errorDetail]
        for text in texts {
            XCTAssertTrue(try XCTUnwrap(text).hasPrefix("[clean] "), text ?? "nil")
        }
        XCTAssertNil(record.failureReportFileName, "a report name the sanitizer would change is not kept")
        XCTAssertTrue(seen.contains("20261206-140307-assemble-1a2b3c4d.log"))
        XCTAssertEqual(record.outputs, ["@/Analyses/classify-run"], "paths go through PortablePath, not the text sanitizer")

        let long = String(repeating: "A", count: 10_000)
        item.logEntries = [OperationLogEntry(level: .info, message: long)]
        let cut = PersistedOperationLog(fields: .init(item: item, recordID: UUID()), sanitize: { $0 })
        let message = try XCTUnwrap(cut.entries.first?.message)
        XCTAssertTrue(message.hasSuffix("… (cut)"))
        XCTAssertLessThanOrEqual(message.utf8.count, PersistedOperationLog.maximumMessageBytes)
    }

    func testARecordTextOverItsCapIsCutAndNoPathIsCut() throws {
        var item = row(.failed, detail: "Failed")
        item.cliCommand = String(repeating: "c", count: 20_000)
        item.errorMessage = String(repeating: "m", count: 6_000)
        let tail = String(repeating: "d", count: 150)
        item.outputURLs = (0 ..< 400).map {
            projectURL.appendingPathComponent("Analyses/run-\($0)/\(tail)", isDirectory: true)
        }
        let record = PersistedOperationRecord(
            fields: PersistedOperationRecord.Fields(item: item, recordID: UUID()),
            context: context,
            sanitize: { $0 }
        )
        let command = try XCTUnwrap(record.cliCommand)
        XCTAssertTrue(command.hasSuffix("… (cut)"))
        XCTAssertLessThanOrEqual(command.utf8.count, 16_384)
        let message = try XCTUnwrap(record.errorMessage)
        XCTAssertTrue(message.hasSuffix("… (cut)"))
        XCTAssertLessThanOrEqual(message.utf8.count, 4_096)

        XCTAssertFalse(record.outputs.isEmpty)
        XCTAssertLessThan(record.outputs.count, 400, "a path past the 24,576-byte budget is left out")
        XCTAssertLessThanOrEqual(record.outputs.reduce(0) { $0 + $1.utf8.count + 3 }, 24_576)
        for path in record.outputs {
            XCTAssertTrue(path.hasPrefix("@/Analyses/run-"), path)
            XCTAssertTrue(path.hasSuffix(tail), "a path is never cut")
        }
        let data = try record.encodedJSON()
        XCTAssertLessThanOrEqual(data.count, PersistedOperationRecord.maximumEncodedBytes)
        XCTAssertEqual(try PersistedOperationRecord.decode(data), record)
    }

    func testALogOverItsByteCapKeepsItsEndsAndCountsTheRest() throws {
        var item = row(.failed, detail: "Failed")
        item.logEntries = (0 ..< 2_000).map { index in
            OperationLogEntry(level: .info, message: "line \(index) " + String(repeating: "x", count: 3_000))
        }
        let log = PersistedOperationLog(fields: .init(item: item, recordID: UUID()), sanitize: { $0 })
        let data = try log.encodedJSON()
        XCTAssertLessThanOrEqual(data.count, PersistedOperationLog.maximumEncodedBytes)
        XCTAssertTrue(log.entries.first?.message.hasPrefix("line 0 ") == true)
        XCTAssertTrue(log.entries.last?.message.hasPrefix("line 1999 ") == true)
        let markers = log.entries.filter(\.isElisionMarker)
        XCTAssertEqual(markers.count, 1)
        let kept = log.entries.count - 1
        XCTAssertEqual(markers.first?.message, "… \(2_000 - kept) entries omitted")
        XCTAssertEqual(log.totalEntryCount, 2_000)
        XCTAssertEqual(try PersistedOperationLog.decode(data), log)
    }
}
