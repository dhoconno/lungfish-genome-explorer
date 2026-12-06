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
}
