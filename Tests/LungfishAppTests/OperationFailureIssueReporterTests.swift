// OperationFailureIssueReporterTests.swift - GitHub issue prefill tests
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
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
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }

        let clock = ContinuousClock()
        let started = clock.now
        let url = try Self.issueURL(for: item, report: report, pasteboard: board)
        let elapsed = started.duration(to: clock.now)

        XCTAssertLessThan(elapsed, .seconds(3), "The draft took \(elapsed) to build.")
        // The line is cut to 4,096 bytes before anything else, so what is left of the megabyte fits in the address
        // with the lines around it, and the clipboard is not needed.
        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, 6_000, "The address is \(url.absoluteString.utf8.count) bytes.")
        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])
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
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }

        let body = try Self.body(of: item, report: report, pasteboard: board)

        // The cut report is the text on the clipboard, and the address carries its leading lines.
        let cutReport = try XCTUnwrap(board.string(forType: .string), "The clipboard holds no report.")
        XCTAssertLessThanOrEqual(
            cutReport.utf8.count, PersistedOperationLog.maximumErrorDetailBytes,
            "The draft carries more than the saved log keeps."
        )
        for kept in ["Operation: Import Reads", "Error: Process exited with code 1", "entry 1 "] {
            XCTAssertTrue(cutReport.contains(kept), "The cut took \"\(kept)\" from the start of the report.")
        }
        XCTAssertFalse(cutReport.contains("entry 40 "), "The end of the report was not cut.")
        XCTAssertTrue(cutReport.contains("(cut)"), "The cut is not marked.")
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

    // MARK: - The address that opens the form stays short

    /// github.com answers an address of about 16,000 bytes or more with an error page (HTTP 414), and the draft put the
    /// whole report in the address. The address is at most 6,000 bytes. A report that would not fit goes on the
    /// clipboard in full, and the address carries the report's leading lines and one line that says where the rest is.
    func testALongReportKeepsTheAddressShortAndTheFullReportIsOnTheClipboard() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        var item = Self.failedItem()
        item.errorMessage = "Process exited with code 1"
        item.logEntries = Self.longLog(lastLine: "LAST-LINE-MARKER", hiddenLine: "read /Users/alice/run7/R1.fastq.gz with token ghp_ABCDEFGHIJKLMNOPQRSTuvwx")
        let report = OperationFailureReportStore.buildFailureReport(for: item)
        XCTAssertGreaterThan(report.utf8.count, 20_000, "The fixture is a report of 20 KB.")

        let url = try Self.issueURL(for: item, report: report, pasteboard: board)

        let address = url.absoluteString
        XCTAssertLessThanOrEqual(address.utf8.count, 6_000, "The address is \(address.utf8.count) bytes.")
        XCTAssertGreaterThan(address.utf8.count, 5_000, "The address leaves most of its room unused.")
        XCTAssertNotNil(address.removingPercentEncoding, "The address holds a broken percent escape.")

        let clipboard = try XCTUnwrap(board.string(forType: .string), "The clipboard holds no report.")
        let clipboardLines = clipboard.components(separatedBy: "\n")
        XCTAssertEqual(clipboardLines.count, report.components(separatedBy: "\n").count, "The clipboard holds every line.")
        XCTAssertEqual(clipboardLines.first, "=== Lungfish Operation Failure Report ===")
        XCTAssertTrue(clipboard.hasSuffix("LAST-LINE-MARKER"), "The clipboard lost the end of the report.")
        for hidden in ["alice", "ghp_"] {
            XCTAssertFalse(clipboard.contains(hidden), "The clipboard still holds \"\(hidden)\".")
        }

        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])
        let carried = try Self.carriedLines(in: body)
        XCTAssertGreaterThan(carried.count, 10, "The address carries too few lines of the report.")
        XCTAssertLessThan(carried.count, clipboardLines.count, "The address carries the whole report.")
        XCTAssertEqual(carried, Array(clipboardLines.prefix(carried.count)), "The address carries part of a line, or lines out of order.")
        XCTAssertFalse(body.contains("LAST-LINE-MARKER"), "The end of the report is in the address.")
        let pointers = Self.clipboardLines(in: body)
        XCTAssertEqual(pointers.count, 1, "The draft says once where the rest of the report is.")
        let pointer = try XCTUnwrap(pointers.first)
        XCTAssertTrue(
            pointer.localizedCaseInsensitiveContains("paste") && pointer.localizedCaseInsensitiveContains("below"),
            "The line does not say to paste the report below it: \(pointer)"
        )
        XCTAssertFalse(
            pointer.contains("\u{2014}") || pointer.contains(";") || pointer.contains(":"),
            "The line breaks the prose rules: \(pointer)"
        )
        for kept in ["## What were you trying to do?", "Mac model and memory: Mac99,1, 64 GB RAM", "Remove private paths, PHI, credentials"] {
            XCTAssertTrue(body.contains(kept), "The short draft lost \"\(kept)\".")
        }
    }

    /// A report that fits keeps the address it always had and leaves the clipboard alone.
    func testAShortReportKeepsItsAddressAndTouchesNoPasteboard() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("COPIED-BEFORE", forType: .string))
        XCTAssertEqual(board.string(forType: .string), "COPIED-BEFORE", "Check the seed before composing the draft.")
        let changeCount = board.changeCount
        let report = "=== Lungfish Operation Failure Report ===\nOperation: Import Reads\n\nError: Import failed"

        let url = try Self.issueURL(for: Self.failedItem(), report: report, pasteboard: board)

        var expected = URLComponents()
        expected.scheme = "https"
        expected.host = "github.com"
        expected.path = "/dhoconno/lungfish-genome-explorer/issues/new"
        expected.queryItems = [
            URLQueryItem(name: "template", value: "rough_report.md"),
            URLQueryItem(name: "labels", value: "triage"),
            URLQueryItem(name: "title", value: "[Operation failure]: Import Reads"),
            URLQueryItem(name: "body", value: Self.bodyOfAShortReport(report)),
        ]
        XCTAssertEqual(url, expected.url, "The address of a short report moved.")
        XCTAssertEqual(board.changeCount, changeCount, "A short report wrote the pasteboard.")
        XCTAssertEqual(board.string(forType: .string), "COPIED-BEFORE")
    }

    /// The Help menu draft is held to the same limit. Its long part is the lock summary, which a project's lock file
    /// can make as long as it likes.
    func testALongGeneralDraftKeepsTheAddressShortAndTheFullContextIsOnTheClipboard() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        let lockSummary = "Project opened read-only because the project lock is held by alice@alice-mbp.local pid 47779. "
            + String(repeating: "The lock file was written by another session on this project. ", count: 300)
            + "END-OF-LOCK-SUMMARY"
        let context = OperationFailureIssueContext(
            environment: Self.environment,
            projectPath: "/Volumes/LabDisk/alice/projects/Locked Project.lungfish",
            isReadOnlyRecommended: true,
            lockSummary: lockSummary,
            windowTitle: "Locked Project (Read Only) - Lungfish Genome Explorer"
        )

        let url = try XCTUnwrap(OperationFailureIssueReporter.generalIssueURL(
            context: context, accountName: "alice", hostNames: ["alice-mbp"], pasteboard: board
        ))

        let address = url.absoluteString
        XCTAssertLessThanOrEqual(address.utf8.count, 6_000, "The address is \(address.utf8.count) bytes.")
        let clipboard = try XCTUnwrap(board.string(forType: .string), "The clipboard holds no report.")
        for kept in [
            "Window title: Locked Project (Read Only) - Lungfish Genome Explorer", "Project path: ",
            "Project lock warning: Project opened read-only because the project lock is held by",
        ] {
            XCTAssertTrue(clipboard.contains(kept), "The clipboard lost \"\(kept)\".")
        }
        XCTAssertTrue(clipboard.hasSuffix("END-OF-LOCK-SUMMARY"), "The clipboard lost the end of the lock summary.")
        for hidden in ["alice", "alice-mbp", "LabDisk"] {
            XCTAssertFalse(clipboard.contains(hidden), "The clipboard still holds \"\(hidden)\".")
        }
        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])
        XCTAssertTrue(body.contains("Window title: Locked Project (Read Only) - Lungfish Genome Explorer"), "The short draft lost the window title.")
        XCTAssertFalse(body.contains("END-OF-LOCK-SUMMARY"), "The end of the lock summary is in the address.")
        XCTAssertEqual(Self.clipboardLines(in: body).count, 1, "The draft says once where the rest is.")
        XCTAssertTrue(body.contains("## Logs or screenshots"), "The short draft lost its closing section.")
    }

    /// The address is cut between lines of the report, so no percent escape and no character is cut. Lines of two, three
    /// and four byte characters, and a first line one byte longer each time, move the limit through every kind of
    /// character.
    func testTheAddressNeverCutsAPercentEscapeOrACharacter() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        for padding in 0 ..< 12 {
            var item = Self.failedItem()
            item.errorMessage = String(repeating: "x", count: padding)
            item.logEntries = (1 ... 120).map {
                OperationLogEntry(level: .info, message: "é🧬日本 \($0) " + String(repeating: "é🧬日本 ", count: 8))
            }
            let report = OperationFailureReportStore.buildFailureReport(for: item)

            let url = try Self.issueURL(for: item, report: report, pasteboard: board)

            let address = url.absoluteString
            XCTAssertLessThanOrEqual(address.utf8.count, 6_000, "padding \(padding)")
            XCTAssertNotNil(address.removingPercentEncoding, "padding \(padding): a percent escape is cut")
            let body = try XCTUnwrap(Self.queryItems(of: url)["body"])
            XCTAssertFalse(body.contains("\u{FFFD}"), "padding \(padding): a character is cut")
            let carried = try Self.carriedLines(in: body)
            let clipboardLines = try XCTUnwrap(board.string(forType: .string)).components(separatedBy: "\n")
            XCTAssertEqual(carried, Array(clipboardLines.prefix(carried.count)), "padding \(padding)")
            XCTAssertTrue(carried.contains { $0.contains("é🧬日本") }, "padding \(padding): the lines with multi-byte text are gone")
        }
    }

    /// The limit holds when the text around the report is itself too long for the address.
    func testAnOversizedEnvironmentStillGivesAnAddressUnderTheLimit() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        let environment = OperationFailureIssueEnvironment(
            appVersion: "9.8.7 (654)", operatingSystem: "macOS 99.0", hardware: String(repeating: "H", count: 20_000)
        )

        let url = try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: Self.failedItem(),
            failureReport: "Operation: Import Reads",
            environment: environment,
            accountName: "alice",
            hostNames: ["alice-mbp"],
            pasteboard: board
        ))

        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, 6_000, "The address is \(url.absoluteString.utf8.count) bytes.")
        XCTAssertEqual(board.string(forType: .string), "Operation: Import Reads")
        let body = try XCTUnwrap(Self.queryItems(of: url)["body"])
        XCTAssertEqual(Self.clipboardLines(in: body).count, 1, "The draft says where the report is.")
    }

    /// The Issue button, the row menus and the Operations menu all reach `perform(.openGitHubIssue)`, which gives the
    /// panel's own pasteboard to the draft.
    func testTheIssueActionOfThePanelPutsALongReportOnThePanelsPasteboard() throws {
        let board = Self.privatePasteboard()
        defer { board.releaseGlobally() }
        var item = Self.failedItem()
        item.logEntries = Self.longLog(lastLine: "LAST-LINE-MARKER", hiddenLine: "read the file")
        let controller = OperationsPanelController()
        defer { controller.close() }
        let viewController = try XCTUnwrap(controller.window?.contentViewController as? OperationsPanelViewController)
        _ = viewController.view
        viewController.pasteboard = board
        var opened: [URL] = []
        GitHubIssueOpener.openForTesting = { opened.append($0) }
        defer { GitHubIssueOpener.openForTesting = nil }

        viewController.perform(.openGitHubIssue, on: item)

        XCTAssertEqual(opened.count, 1, "The action opens one address.")
        let url = try XCTUnwrap(opened.first)
        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, 6_000, "The address is \(url.absoluteString.utf8.count) bytes.")
        let clipboard = try XCTUnwrap(board.string(forType: .string), "The panel's pasteboard holds no report.")
        XCTAssertTrue(clipboard.hasSuffix("LAST-LINE-MARKER"), "The panel's pasteboard lost the end of the report.")
    }

    /// 270 log lines of about 80 bytes, then `hiddenLine` and `lastLine`.
    private static func longLog(lastLine: String, hiddenLine: String) -> [OperationLogEntry] {
        (1 ... 270).map {
            OperationLogEntry(level: .info, message: "entry \($0) of the import finished with a warning about coverage")
        } + [
            OperationLogEntry(level: .error, message: hiddenLine),
            OperationLogEntry(level: .error, message: lastLine),
        ]
    }

    /// A pasteboard of this test's own, so that no test writes the one the person running the suite copies from.
    private static func privatePasteboard() -> NSPasteboard {
        // Keep the name distinct even after an earlier case releases its board.
        NSPasteboard(name: NSPasteboard.Name("OperationFailureIssueReporterTests-\(UUID().uuidString)"))
    }

    private static func issueURL(for item: OperationCenter.Item, report: String, pasteboard: NSPasteboard) throws -> URL {
        try XCTUnwrap(OperationFailureIssueReporter.newIssueURL(
            for: item,
            failureReport: report,
            environment: environment,
            accountName: "alice",
            hostNames: ["alice-mbp"],
            pasteboard: pasteboard
        ))
    }

    /// The lines of `body` that point at the clipboard.
    private static func clipboardLines(in body: String) -> [String] {
        body.components(separatedBy: "\n").filter { $0.localizedCaseInsensitiveContains("clipboard") }
    }

    /// The report lines a draft carries, between the fences of its code block.
    private static func carriedLines(in body: String) throws -> [String] {
        let afterOpening = try XCTUnwrap(body.components(separatedBy: "```text\n").dropFirst().first, "The draft has no report block.")
        let block = try XCTUnwrap(afterOpening.components(separatedBy: "\n```").first)
        return block.components(separatedBy: "\n")
    }

    /// The draft of a failed row as it was written before the address had a limit, with `report` in its code block.
    private static func bodyOfAShortReport(_ report: String) -> String {
        """
        ## What happened?

        An operation failed in the Operations panel.

        ```text
        \(report)
        ```

        ## What were you trying to do?

        (Describe the workflow or input data you were using.)

        ## What did you expect?

        (Describe the expected result.)

        ## What version and Mac?

        - Lungfish Genome Explorer version: 9.8.7 (654)
        - macOS version: macOS 99.0
        - Mac model and memory: Mac99,1, 64 GB RAM

        ## Logs or screenshots

        Review the Operations panel output above before submitting. Remove private paths, PHI, credentials, API keys, and unpublished data.
        """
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
    private static func body(of item: OperationCenter.Item, report: String, pasteboard: NSPasteboard) throws -> String {
        let url = try issueURL(for: item, report: report, pasteboard: pasteboard)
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
