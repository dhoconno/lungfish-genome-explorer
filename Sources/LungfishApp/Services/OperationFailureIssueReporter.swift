import AppKit
import Darwin
import Foundation
import LungfishCore
import LungfishKit

struct OperationFailureIssueEnvironment: Equatable, Sendable {
    var appVersion: String
    var operatingSystem: String
    var hardware: String

    static var current: OperationFailureIssueEnvironment {
        OperationFailureIssueEnvironment(
            appVersion: Self.bundleVersionString(),
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            hardware: Self.hardwareString()
        )
    }

    private static func bundleVersionString() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "Unknown"
        guard let build = info["CFBundleVersion"] as? String, !build.isEmpty else {
            return version
        }
        return "\(version) (\(build))"
    }

    private static func hardwareString() -> String {
        let memory = ByteCountFormatter.string(
            fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
            countStyle: .memory
        )
        if let model = sysctlString(named: "hw.model"), !model.isEmpty {
            return "\(model), \(memory) RAM"
        }
        return "Unknown Mac, \(memory) RAM"
    }

    private static func sysctlString(named name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBufferPointer { ptr in
            let bytes = ptr.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

struct OperationFailureIssueContext: Equatable, Sendable {
    var environment: OperationFailureIssueEnvironment
    var projectPath: String?
    var isReadOnlyRecommended: Bool
    var lockSummary: String?
    var windowTitle: String?
}

/// Builds the address that opens a prefilled issue form on the project's GitHub page. The text of the draft
/// travels in that address, so every piece of row or window text passes through
/// `PortablePath.sanitize(shareableText:context:hostNames:)`, the sanitizer a restored row's text passes
/// through, before the address is built. A failed row from this session is cleaned the same way as one restored
/// after a relaunch. The failure report is cut to the saved log's caps first (`OperationFailureIssueReporter+Caps.swift`),
/// because a live row keeps whatever a tool printed and the sanitizer runs on the main thread. The whole address
/// stays at or under ``maximumAddressBytes``, and a draft that would not fit puts its full report on the pasteboard
/// (`OperationFailureIssueReporter+Address.swift`).
enum OperationFailureIssueReporter {
    static let repositoryIssuePath = "/dhoconno/lungfish-genome-explorer/issues/new"
    static let issueTitleLimit = 120

    /// - Parameters:
    ///   - homeDirectory: Not read. The sanitizer rewrites a path under the home folder as it rewrites any other
    ///     path (`<external>/<file name>`), so the draft needs no home folder name. Callers that pass it still compile.
    ///   - accountName: The account name the sanitizer hides. A test passes a fake name.
    ///   - hostNames: The host names the sanitizer hides. A test passes fake names.
    ///   - pasteboard: Takes the full report when the draft is too long for the address. A test passes a private one.
    static func newIssueURL(
        for item: OperationCenter.Item,
        failureReport: String,
        environment: OperationFailureIssueEnvironment = .current,
        homeDirectory: String = NSHomeDirectory(),
        accountName: String? = NSUserName(),
        hostNames: [String] = PortablePath.defaultHostNames,
        pasteboard: NSPasteboard = .general
    ) -> URL? {
        let shareable = ShareableSanitizer(accountName: accountName, hostNames: hostNames)
        let report = cappedAfterSanitizing(shareable(cappedBeforeSanitizing(failureReport)))
        return address(
            title: issueTitle(for: item, accountName: accountName, hostNames: hostNames),
            draft: Draft(lines: lines(of: report)) { carried, note in
                issueBody(report: carried.joined(separator: "\n"), environment: environment, note: note)
            },
            pasteboard: pasteboard
        )
    }

    static func blankIssueURL() -> URL? {
        newIssueURL(title: nil, body: nil)
    }

    /// The parameters are those of ``newIssueURL(for:failureReport:environment:homeDirectory:accountName:hostNames:pasteboard:)``.
    /// The report that goes on the pasteboard when the draft is too long is the list of app and project context lines.
    static func generalIssueURL(
        context: OperationFailureIssueContext,
        homeDirectory: String = NSHomeDirectory(),
        accountName: String? = NSUserName(),
        hostNames: [String] = PortablePath.defaultHostNames,
        pasteboard: NSPasteboard = .general
    ) -> URL? {
        let shareable = ShareableSanitizer(accountName: accountName, hostNames: hostNames)
        return address(
            title: "[Bug]: ",
            draft: Draft(lines: generalContextLines(context: context, shareable: shareable)) { carried, note in
                generalIssueBody(contextLines: carried, note: note)
            },
            pasteboard: pasteboard
        )
    }

    /// The title travels in the address as the body does, so the row's title passes through the sanitizer
    /// before the 120-character cut. Cleaning first keeps the cut from leaving half of a key that no
    /// longer matches a secret shape.
    static func issueTitle(
        for item: OperationCenter.Item,
        accountName: String? = NSUserName(),
        hostNames: [String] = PortablePath.defaultHostNames
    ) -> String {
        let shareable = ShareableSanitizer(accountName: accountName, hostNames: hostNames)
        let rowTitle = shareable(item.title.trimmingCharacters(in: .whitespacesAndNewlines))
        let title = "[Operation failure]: \(rowTitle)"
        guard title.count > issueTitleLimit else { return title }
        return String(title.prefix(issueTitleLimit - 3)) + "..."
    }

    static func newIssueURL(title: String?, body: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = repositoryIssuePath

        var queryItems = [
            URLQueryItem(name: "template", value: "rough_report.md"),
            URLQueryItem(name: "labels", value: "triage"),
        ]
        if let title, !title.isEmpty {
            queryItems.append(URLQueryItem(name: "title", value: title))
        }
        if let body, !body.isEmpty {
            queryItems.append(URLQueryItem(name: "body", value: body))
        }
        components.queryItems = queryItems
        return components.url
    }

    /// `report` is the cleaned failure report, or its leading lines when `note` is given. `note` is the line that
    /// says where the rest of the report is.
    private static func issueBody(
        report: String,
        environment: OperationFailureIssueEnvironment,
        note: String?
    ) -> String {
        let noteBlock = note.map { "\n\($0)\n" } ?? ""
        return """
        ## What happened?

        An operation failed in the Operations panel.

        ```text
        \(report)
        ```
        \(noteBlock)
        ## What were you trying to do?

        (Describe the workflow or input data you were using.)

        ## What did you expect?

        (Describe the expected result.)

        ## What version and Mac?

        - Lungfish Genome Explorer version: \(environment.appVersion)
        - macOS version: \(environment.operatingSystem)
        - Mac model and memory: \(environment.hardware)

        ## Logs or screenshots

        Review the Operations panel output above before submitting. Remove private paths, PHI, credentials, API keys, and unpublished data.
        """
    }

    /// The bullets of the app and project context, each cleaned. A value can hold a line feed, so a bullet is one
    /// line of the draft here and is never split.
    private static func generalContextLines(
        context: OperationFailureIssueContext,
        shareable: ShareableSanitizer
    ) -> [String] {
        let projectPath = context.projectPath.map { shareable($0) } ?? "No project open"
        let windowTitle = context.windowTitle?.isEmpty == false
            ? shareable(context.windowTitle!)
            : "No active main window"
        let lockSummary = context.lockSummary?.isEmpty == false
            ? shareable(context.lockSummary!)
            : "No project lock warning"
        return [
            "- Lungfish Genome Explorer version: \(context.environment.appVersion)",
            "- macOS version: \(context.environment.operatingSystem)",
            "- Mac model and memory: \(context.environment.hardware)",
            "- Window title: \(windowTitle)",
            "- Project path: \(projectPath)",
            "- Project read-only recommended: \(context.isReadOnlyRecommended)",
            "- Project lock warning: \(lockSummary)",
        ]
    }

    /// `contextLines` are the bullets of ``generalContextLines(context:shareable:)``, or the leading ones when `note`
    /// is given. `note` is the line that says where the rest of them are.
    private static func generalIssueBody(contextLines: ArraySlice<String>, note: String?) -> String {
        let noteBlock = note.map { "\n\($0)\n" } ?? ""
        return """
        ## What happened?

        (Describe the bug or unexpected behavior.)

        ## Steps to reproduce

        1.
        2.
        3.

        ## What did you expect?

        (Describe the expected result.)

        ## App and project context

        \(contextLines.joined(separator: "\n"))
        \(noteBlock)
        ## Logs or screenshots

        Add screenshots, logs, or CLI commands if they help. Remove private paths, PHI, credentials, API keys, and unpublished data before submitting.
        """
    }

    /// What the sanitizer reads one piece of draft text against. A live row has no saved project root, so a path
    /// inside the project reads `<external>/<file name>`, and the managed tool and storage roots keep their names.
    private struct ShareableSanitizer {
        let context: PortablePath.Context
        let hostNames: [String]

        init(accountName: String?, hostNames: [String]) {
            let managed = PortablePath.defaultManagedRoots
            self.context = PortablePath.Context(
                projectURL: nil,
                toolRootURL: managed.toolRoot,
                storageRootURL: managed.storageRoot,
                accountName: accountName
            )
            self.hostNames = hostNames
        }

        func callAsFunction(_ text: String) -> String {
            PortablePath.sanitize(shareableText: text, context: context, hostNames: hostNames)
        }
    }
}

@MainActor
enum GitHubIssueOpener {
    /// Takes the URL in place of the browser. A unit test sets it so that none opens one.
    static var openForTesting: ((URL) -> Void)?

    static func open(_ url: URL) {
        if let openForTesting {
            openForTesting(url)
            return
        }
        let uiTestConfiguration = AppUITestConfiguration.current
        if uiTestConfiguration.isEnabled {
            uiTestConfiguration.appendEvent("githubIssueOpened: \(url.absoluteString)")
            return
        }
        NSWorkspace.shared.open(url)
    }
}
