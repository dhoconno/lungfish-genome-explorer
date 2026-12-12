// OperationFailureIssueReporterTests.swift - GitHub issue prefill tests
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishKit

@MainActor
final class OperationFailureIssueReporterTests: XCTestCase {

    func testNewIssueURLPrefillsTitleBodyAndMetadataFromFailureReport() throws {
        let item = OperationCenter.Item(
            title: "Classify Reads",
            detail: "Process exited with code 137",
            progress: 0.3,
            state: .failed,
            operationType: .classification,
            cliCommand: "lungfish-cli conda classify --input /Users/alice/private reads/R1.fastq.gz"
        )
        let failureReport = """
        === Lungfish Operation Failure Report ===
        Operation: Classify Reads

        CLI Command:
          lungfish-cli conda classify --input /Users/alice/private reads/R1.fastq.gz

        Error: Out of memory
        """
        let environment = OperationFailureIssueEnvironment(
            appVersion: "9.8.7 (654)",
            operatingSystem: "macOS 99.0",
            hardware: "Mac99,1, 64 GB RAM"
        )

        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: failureReport,
            environment: environment,
            homeDirectory: "/Users/alice"
        ))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })

        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/dhoconno/lungfish-genome-explorer/issues/new")
        XCTAssertEqual(query["template"], "rough_report.md")
        XCTAssertEqual(query["labels"], "triage")
        XCTAssertEqual(query["title"], "[Operation failure]: Classify Reads")

        let body = try XCTUnwrap(query["body"])
        XCTAssertTrue(body.contains("## What happened?"))
        XCTAssertTrue(body.contains("Operation: Classify Reads"))
        XCTAssertTrue(body.contains("Lungfish Genome Explorer version: 9.8.7 (654)"))
        XCTAssertTrue(body.contains("macOS version: macOS 99.0"))
        XCTAssertTrue(body.contains("Mac model and memory: Mac99,1, 64 GB RAM"))
        XCTAssertTrue(body.contains("<external>/private reads/R1.fastq.gz"))
        XCTAssertFalse(body.contains("/Users/alice/private reads"))
    }

    func testNewIssueTitleTruncatesLongOperationNames() {
        let longTitle = String(repeating: "Very Long Operation ", count: 12)
        let item = OperationCenter.Item(
            title: longTitle,
            detail: "Failed",
            progress: 1,
            state: .failed,
            operationType: .download,
            cliCommand: nil
        )

        let title = OperationFailureIssueReporter.issueTitle(for: item)

        XCTAssertLessThanOrEqual(title.count, 120)
        XCTAssertTrue(title.hasPrefix("[Operation failure]: Very Long Operation"))
    }

    func testGeneralIssueURLPrefillsEnvironmentAndProjectContext() throws {
        let environment = OperationFailureIssueEnvironment(
            appVersion: "9.8.7 (654)",
            operatingSystem: "macOS 99.0",
            hardware: "Mac99,1, 64 GB RAM"
        )
        let context = OperationFailureIssueContext(
            environment: environment,
            projectPath: "/Users/alice/projects/Locked Project.lungfish",
            isReadOnlyRecommended: true,
            lockSummary: "Project opened read-only because lungfish project lock has an active exclusive lock from dho@raven.local pid 47779.",
            windowTitle: "Locked Project (Read Only) - Lungfish Genome Explorer"
        )

        let url = try XCTUnwrap(OperationFailureIssueReporter.generalIssueURL(
            context: context,
            homeDirectory: "/Users/alice"
        ))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })

        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/dhoconno/lungfish-genome-explorer/issues/new")
        XCTAssertEqual(query["template"], "rough_report.md")
        XCTAssertEqual(query["labels"], "triage")
        XCTAssertEqual(query["title"], "[Bug]: ")

        let body = try XCTUnwrap(query["body"])
        XCTAssertTrue(body.contains("## What happened?"))
        XCTAssertTrue(body.contains("## Steps to reproduce"))
        XCTAssertTrue(body.contains("Lungfish Genome Explorer version: 9.8.7 (654)"))
        XCTAssertTrue(body.contains("macOS version: macOS 99.0"))
        XCTAssertTrue(body.contains("Mac model and memory: Mac99,1, 64 GB RAM"))
        XCTAssertTrue(body.contains("Window title: Locked Project (Read Only) - Lungfish Genome Explorer"))
        XCTAssertTrue(body.contains("Project path: <external>/Locked Project.lungfish"))
        XCTAssertTrue(body.contains("Project read-only recommended: true"))
        XCTAssertTrue(body.contains("active exclusive lock"))
        XCTAssertFalse(body.contains("/Users/alice/projects"))
    }

    // MARK: - A row from this session has not been through the shareable-text sanitizer

    /// "Report on GitHub" on a failed row from this session is the usual way to report. The row's text has
    /// not been through `PortablePath.sanitize(shareableText:context:hostNames:)`, which a restored row's text
    /// has, so the draft must hide the account, the host names, the disk and every secret shape itself,
    /// before the URL that carries the draft to github.com is built.
    func testLiveRowDraftHidesAccountHostAndSecrets() throws {
        var item = OperationCenter.Item(
            title: "Import Reads",
            detail: "Import failed",
            progress: 0.4,
            state: .failed,
            operationType: .download,
            cliCommand: "lungfish-cli fastq ingest /Volumes/LabDisk/alice/run7/R1.fastq.gz --ncbi-api-key 0123456789abcdef0123"
        )
        item.errorMessage = "HTTP 403 from https://alice:hunter2@proxy.example.org/sra?api_key=abcdef0123456789"
        item.logEntries = [
            OperationLogEntry(level: .info, message: "tool ran on alice-mbp.local as user alice"),
            OperationLogEntry(level: .error, message: "token ghp_ABCDEFGHIJKLMNOPQRSTuvwx"),
        ]

        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: OperationFailureReportStore.buildFailureReport(for: item),
            environment: Self.environment,
            homeDirectory: "/Users/alice",
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])

        for hidden in ["alice-mbp", "alice", "LabDisk", "hunter2", "0123456789abcdef0123", "abcdef0123456789", "ghp_"] {
            XCTAssertFalse(body.contains(hidden), "The draft still holds \"\(hidden)\".")
        }
        for readable in [
            "Operation: Import Reads", "lungfish-cli fastq ingest", "R1.fastq.gz", "--ncbi-api-key",
            "HTTP 403 from", "proxy.example.org", "tool ran on", "as user", "token ",
            "Review the Operations panel output above before submitting. Remove private paths, PHI, credentials, API keys, and unpublished data.",
        ] {
            XCTAssertTrue(body.contains(readable), "The draft lost \"\(readable)\", so the failure no longer reads.")
        }

        // A home folder whose name starts another folder's name (`/Users/al` and `/Users/alice`) leaves no fragment.
        let collisionURL = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: "open /Users/alice/x failed",
            environment: Self.environment,
            homeDirectory: "/Users/al",
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        let collisionBody = try XCTUnwrap(Self.queryItems(of: collisionURL)["body"])
        XCTAssertFalse(collisionBody.contains("~ice"), "The home folder replaced the start of another folder name.")
        XCTAssertFalse(collisionBody.contains("alice"), "The draft still holds the account name.")
        XCTAssertTrue(collisionBody.contains("open "), "The draft lost the start of the failure text.")
        XCTAssertTrue(collisionBody.contains(" failed"), "The draft lost the end of the failure text.")
    }

    /// The Help menu draft reads the project path, the window title and the lock summary from the open window.
    /// The lock summary names the account and the host that hold the project.
    func testGeneralDraftHidesAccountAndHostInPathTitleAndLockSummary() throws {
        let context = OperationFailureIssueContext(
            environment: Self.environment,
            projectPath: "/Volumes/LabDisk/alice/projects/Locked Project.lungfish",
            isReadOnlyRecommended: true,
            lockSummary: "Project opened read-only because the project lock is held by alice@alice-mbp.local pid 47779.",
            windowTitle: "alice's Locked Project (Read Only) - Lungfish Genome Explorer"
        )

        let url = try XCTUnwrap(OperationFailureIssueReporter.generalIssueURL(
            context: context,
            homeDirectory: "/Users/alice",
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])

        for hidden in ["alice-mbp", "alice", "LabDisk"] {
            XCTAssertFalse(body.contains(hidden), "The draft still holds \"\(hidden)\".")
        }
        for readable in [
            "Window title: ", "Locked Project (Read Only) - Lungfish Genome Explorer",
            "Project path: ", "Locked Project.lungfish", "Project read-only recommended: true",
            "Project lock warning: Project opened read-only because the project lock is held by", "pid 47779.",
        ] {
            XCTAssertTrue(body.contains(readable), "The draft lost \"\(readable)\", so the context no longer reads.")
        }
    }

    private static let environment = OperationFailureIssueEnvironment(
        appVersion: "9.8.7 (654)",
        operatingSystem: "macOS 99.0",
        hardware: "Mac99,1, 64 GB RAM"
    )

    private static func queryItems(of url: URL) throws -> [String: String] {
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
    }
}
