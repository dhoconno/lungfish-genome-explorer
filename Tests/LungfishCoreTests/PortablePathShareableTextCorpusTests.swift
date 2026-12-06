// PortablePathShareableTextCorpusTests.swift - Run the shareable-text sanitizer over this Mac's own failure reports
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// Reads every file in the folder named by `LUNGFISH_SHAREABLE_TEXT_CORPUS` (a folder of failure
/// reports such as `<home>/Library/Logs/Lungfish/Operations/Failures`), sanitizes each line as
/// `PortablePath.sanitize(shareableText:context:hostNames:)` would before a project write, and
/// fails when a cleaned line still names this Mac or holds a secret shape.
///
/// The test skips when the variable is unset, so the unit tier never reads a person's logs. Set it
/// on the one `swift test` command only. The test prints counts and never a line, so no real
/// text reaches a log or a report.
final class PortablePathShareableTextCorpusTests: XCTestCase {
    enum Category: String, CaseIterable {
        case home, account, host, volume, temp, secret
    }

    func testEveryLineOfTheLocalReportCorpusComesOutClean() throws {
        guard let folder = ProcessInfo.processInfo.environment["LUNGFISH_SHAREABLE_TEXT_CORPUS"], !folder.isEmpty else {
            throw XCTSkip("Set LUNGFISH_SHAREABLE_TEXT_CORPUS to a folder of failure reports to run this check.")
        }
        let files = try regularFiles(under: URL(fileURLWithPath: folder, isDirectory: true))
        let context = PortablePath.Context(projectURL: nil)
        let probe = CorpusProbe(home: NSHomeDirectory(), account: NSUserName(), hostNames: PortablePath.defaultHostNames)
        var lineCount = 0
        var before = Dictionary(uniqueKeysWithValues: Category.allCases.map { ($0, 0) })
        var after = before
        for file in files {
            let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
                let original = String(line)
                lineCount += 1
                for category in probe.hits(in: original) { before[category, default: 0] += 1 }
                let cleaned = PortablePath.sanitize(shareableText: original, context: context)
                for category in probe.hits(in: cleaned) { after[category, default: 0] += 1 }
            }
        }
        let summary = Category.allCases.map { "\($0.rawValue) \(before[$0] ?? 0)->\(after[$0] ?? 0)" }.joined(separator: ", ")
        print("shareable-text corpus: \(files.count) files, \(lineCount) lines; lines hit before->after: \(summary)")
        for category in Category.allCases {
            XCTAssertEqual(after[category], 0, "\(category.rawValue): cleaned lines still hit (counts only, no text)")
        }
    }

    private func regularFiles(under folder: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }
}

/// The checks the corpus run counts, written apart from the sanitizer so a shape it misses
/// shows up as a hit.
private struct CorpusProbe {
    private let homePattern: NSRegularExpression?
    private let accountPattern: NSRegularExpression?
    private let hostPattern: NSRegularExpression?
    private let secretPatterns: [NSRegularExpression]
    private let placeholderPattern = Self.compile("<(?:external|workspace|tool-root|storage-root|bundle|volume|account|host|redacted)>")

    init(home: String, account: String, hostNames: [String]) {
        homePattern = home.count > 1 ? Self.compile(NSRegularExpression.escapedPattern(for: home) + "(?![A-Za-z0-9_.-])") : nil
        accountPattern = Self.wholeWords([account])
        var hosts: [String] = []
        for name in hostNames {
            let base = name.lowercased().hasSuffix(".local") ? String(name.dropLast(".local".count)) : name
            hosts += [base + ".local", base]
        }
        hostPattern = Self.wholeWords(hosts)
        secretPatterns = [
            "(?<![A-Za-z0-9_.\\-/])[A-Z][A-Z0-9]*_[A-Z0-9_]*=(?!<redacted>)[^\\s\"'<;&|()]",
            "(?<![A-Za-z0-9_.\\-/])[A-Z0-9_]*(?:KEY|TOKEN|SECRET|PASSWORD|PASSWD)[A-Z0-9_]*=(?!<redacted>)[^\\s\"'<;&|()]",
            "--(?:api[-_]key|token|password)(?:=|[ \\t]+)(?!<redacted>)[^\\s<]",
            "(?i)(?<![a-z0-9])(?:api[_-]?key|access_token|token|password)=(?!<redacted>)[^\\s&#\"'<]",
            "(?i)[a-z][a-z0-9+.\\-]*://(?!<redacted>@)[^\\s/@:<]+:[^\\s/]*@",
            "(?i)authorization[\"']?\\s*[:=]\\s*(?:(?:bearer|basic|token|digest)[ \\t]+)?(?!<redacted>)[^\\s\"'<]",
            "(?i)(?<![a-z0-9])bearer[ \\t]+[A-Za-z0-9._~+/\\-]{8,}",
            "(?<![A-Za-z0-9_\\-])(?:ghp_|gho_|github_pat_|sk-|xox[abp]-|AKIA|ASIA)[A-Za-z0-9_\\-]{16,}",
            "PRIVATE KEY(?: BLOCK)?-----",
        ].map(Self.compile)
    }

    func hits(in line: String) -> Set<PortablePathShareableTextCorpusTests.Category> {
        // Placeholders are the sanitizer's own words; an account or host that spells one is not a hit.
        let bare = placeholderPattern.stringByReplacingMatches(
            in: line, range: NSRange(line.startIndex..., in: line), withTemplate: " "
        )
        var found: Set<PortablePathShareableTextCorpusTests.Category> = []
        if matches(homePattern, bare) { found.insert(.home) }
        if matches(accountPattern, bare) { found.insert(.account) }
        if matches(hostPattern, bare) { found.insert(.host) }
        if line.contains("/Volumes/") { found.insert(.volume) }
        if line.contains("/var/folders") { found.insert(.temp) }
        if secretPatterns.contains(where: { matches($0, line) }) { found.insert(.secret) }
        return found
    }

    private func matches(_ pattern: NSRegularExpression?, _ text: String) -> Bool {
        guard let pattern else { return false }
        return pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func wholeWords(_ words: [String]) -> NSRegularExpression? {
        let kept = words.filter { $0.count > 1 }.sorted { $0.count > $1.count }
        guard !kept.isEmpty else { return nil }
        let alternatives = kept.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return compile("(?i)(?<![\\p{L}\\p{N}_])(?:\(alternatives))(?![\\p{L}\\p{N}_])")
    }

    private static func compile(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("CorpusProbe pattern does not compile: \(pattern)")
        }
    }
}
