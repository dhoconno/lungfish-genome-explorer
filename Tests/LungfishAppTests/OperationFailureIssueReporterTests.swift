// OperationFailureIssueReporterTests.swift - GitHub issue prefill tests
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishKit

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

    /// The title is the row's title and travels in the same address as the body.
    func testLiveRowTitleHidesAccountHostAndSecrets() throws {
        let item = OperationCenter.Item(
            title: "Import alice-mbp.local for alice token ghp_ABCDEFGHIJKLMNOPQRSTuvwx",
            detail: "Import failed",
            progress: 0.4,
            state: .failed,
            operationType: .download,
            cliCommand: nil
        )
        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: "Operation: Import",
            environment: Self.environment,
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        let title = try XCTUnwrap(Self.queryItems(of: url)["title"])
        for hidden in ["alice", "alice-mbp", "ghp_"] {
            XCTAssertFalse(title.contains(hidden), "The title still holds \"\(hidden)\".")
        }
        XCTAssertTrue(title.hasPrefix("[Operation failure]: Import "), "The title lost its start.")
        XCTAssertTrue(title.contains("<host>") && title.contains("<account>"), "The title does not say what was hidden.")
    }

    /// A key that straddles the 120-character cut would lose its end, and what is left may be too short to read as
    /// a key. The title is cleaned first and cut after, so no start of a key stays.
    func testLiveRowTitleIsCleanedBeforeItIsCutToTheLimit() throws {
        let item = OperationCenter.Item(
            title: String(repeating: "a", count: 85) + " ghp_ABCDEFGHIJKLMNOPQRSTuvwx and more",
            detail: "Import failed",
            progress: 0.4,
            state: .failed,
            operationType: .download,
            cliCommand: nil
        )
        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: "Operation: Import",
            environment: Self.environment,
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        let title = try XCTUnwrap(Self.queryItems(of: url)["title"])
        XCTAssertFalse(title.contains("ghp_"), "The cut left the start of a key in the title.")
        XCTAssertLessThanOrEqual(title.count, OperationFailureIssueReporter.issueTitleLimit, "The title passed its limit.")
        XCTAssertTrue(title.hasPrefix("[Operation failure]: aaaa"), "The title lost its start.")
    }

    // MARK: - A live row holds the text a tool printed, whole

    /// A tool can print a megabyte on one line (an encoded blob, a dump of reads), and a live row keeps it whole. The
    /// saved log cuts each line to 4,096 bytes and the error detail to 64 KB before the sanitizer reads it. The draft
    /// does the same, so one long line costs the sanitizer no more than its cap and the address that carries the
    /// draft to github.com stays small.
    func testOneMegabyteLogLineIsCutBeforeTheSanitizerAndTheDraftStaysSmall() throws {
        var item = Self.failedItem()
        item.logEntries = [
            OperationLogEntry(level: .info, message: "started"),
            OperationLogEntry(level: .error, message: "reply " + Self.base64Text(byteCount: 786_432)),
            OperationLogEntry(level: .error, message: "LAST-LINE-MARKER"),
        ]
        let report = OperationFailureReportStore.buildFailureReport(for: item)
        XCTAssertGreaterThan(report.utf8.count, 1_000_000, "The fixture holds the megabyte.")
        let template = try Self.body(of: item, report: "").utf8.count

        let clock = ContinuousClock()
        let started = clock.now
        let body = try Self.body(of: item, report: report)
        let elapsed = started.duration(to: clock.now)

        XCTAssertLessThan(elapsed, .seconds(1), "The draft took \(elapsed) to build.")
        XCTAssertLessThanOrEqual(
            body.utf8.count, PersistedOperationLog.maximumErrorDetailBytes + template,
            "The draft carries more than the saved log keeps."
        )
        let longLine = try XCTUnwrap(body.components(separatedBy: "\n").first { $0.contains("reply ") })
        XCTAssertLessThanOrEqual(
            longLine.utf8.count, PersistedOperationLog.maximumMessageBytes, "The long line was not cut to a line's cap."
        )
        XCTAssertTrue(longLine.hasSuffix("(cut)"), "The cut is not marked.")
        XCTAssertTrue(body.contains("LAST-LINE-MARKER"), "One long line cost the lines after it their place.")
    }

    /// The report as a whole is cut to the saved error detail's cap, so a log of many lines that are each under the
    /// line cap does not carry its length to github.com either. The cut keeps the start of the report, which names
    /// the operation and its error.
    func testALongReportIsCutToTheSavedErrorDetailCap() throws {
        var item = Self.failedItem()
        item.errorMessage = "Process exited with code 1"
        item.logEntries = (1 ... 40).map {
            OperationLogEntry(level: .info, message: "entry \($0) " + String(repeating: "0123456789", count: 300))
        }
        let report = OperationFailureReportStore.buildFailureReport(for: item)
        XCTAssertGreaterThan(report.utf8.count, 100_000, "The fixture is over the cap.")
        let template = try Self.body(of: item, report: "").utf8.count

        let body = try Self.body(of: item, report: report)

        XCTAssertLessThanOrEqual(
            body.utf8.count, PersistedOperationLog.maximumErrorDetailBytes + template,
            "The draft carries more than the saved log keeps."
        )
        for kept in ["Operation: Import Reads", "Error: Process exited with code 1", "entry 1 "] {
            XCTAssertTrue(body.contains(kept), "The cut took \"\(kept)\" from the start of the report.")
        }
        XCTAssertFalse(body.contains("entry 40 "), "The end of the report was not cut.")
        XCTAssertTrue(body.contains("(cut)"), "The cut is not marked.")
        XCTAssertTrue(
            body.hasSuffix("Remove private paths, PHI, credentials, API keys, and unpublished data."),
            "The cut reached the draft's closing words."
        )
    }

    /// `PersistedOperationJSON.cut` is internal to LungfishKit, so the reporter repeats its rule. The two must give the
    /// same text, or the draft and the saved log would cut one report in two ways.
    func testTheDraftCutsAsTheSavedLogDoes() {
        let line = PersistedOperationLog.maximumMessageBytes
        let texts = [
            "", "short", String(repeating: "a", count: line), String(repeating: "a", count: line + 1),
            String(repeating: "\"", count: line), String(repeating: "é", count: line),
            String(repeating: "🧬", count: line), String(repeating: "\u{01}x", count: line),
            String(repeating: "tab\there\\ and\nnew line ", count: 700),
        ]
        for text in texts {
            for limit in [0, 10, line, PersistedOperationLog.maximumErrorDetailBytes] {
                XCTAssertEqual(
                    OperationFailureIssueReporter.cut(text, toEncodedBytes: limit),
                    PersistedOperationJSON.cut(text, toEncodedBytes: limit),
                    "The two cuts differ for a text that starts \(text.prefix(12)) at \(limit) bytes."
                )
            }
        }
        XCTAssertEqual(OperationFailureIssueReporter.cutMark, PersistedOperationJSON.cutMark)
    }

    private static let environment = OperationFailureIssueEnvironment(
        appVersion: "9.8.7 (654)",
        operatingSystem: "macOS 99.0",
        hardware: "Mac99,1, 64 GB RAM"
    )

    private static func failedItem() -> OperationCenter.Item {
        OperationCenter.Item(
            title: "Import Reads",
            detail: "Import failed",
            progress: 0.4,
            state: .failed,
            operationType: .download,
            cliCommand: nil
        )
    }

    /// The `body` of the draft for `item` with `report` as its failure report, under a made-up account and host.
    private static func body(of item: OperationCenter.Item, report: String) throws -> String {
        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: report,
            environment: environment,
            accountName: "alice",
            hostNames: ["alice-mbp"]
        ))
        return try XCTUnwrap(queryItems(of: url)["body"])
    }

    /// Standard base64 of `byteCount` made-up bytes. Its `/` and `+` break a run of letters about every 64 characters.
    private static func base64Text(byteCount: Int) -> String {
        var state: UInt32 = 0x2545_F491
        let bytes = (0 ..< byteCount).map { _ -> UInt8 in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
        return Data(bytes).base64EncodedString()
    }

    private static func queryItems(of url: URL) throws -> [String: String] {
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
    }
}
