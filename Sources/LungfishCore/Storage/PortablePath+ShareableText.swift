// PortablePath+ShareableText.swift - The one sanitizer for log lines and messages that travel with a project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
#if canImport(SystemConfiguration)
import SystemConfiguration
#endif

/// `sanitize(shareableText:context:hostNames:)` is the one function that cleans the text an
/// operation leaves behind (log lines, CLI commands, error messages, error details and detail
/// lines) before it is written into a project, so a copied or shared project carries the full log
/// with private details removed. Each removal leaves a placeholder a reader can name:
///
/// | Found | Written as |
/// |---|---|
/// | a key, token, password or private key | `<redacted>` (an option or variable keeps its name) |
/// | a path inside the project | `@/<relative>` |
/// | a scratch path on this Mac | `<workspace>/<relative>`, or `<workspace>/<file name>` when it holds the account name |
/// | a scratch path from another Mac | `<workspace>/<file name>` |
/// | any other path | `<external>/<file name>` |
/// | a disk named on its own (`/Volumes/<name>`), or one the path pass cannot see | `<volume>` |
/// | the account name, as a whole word | `<account>` |
/// | this Mac's host and computer names, with the `.local` form | `<host>` |
///
/// The function is pure: it reads no main-actor state and may run on any queue.
extension PortablePath {
    public static let volumePlaceholder = "<volume>"
    public static let accountPlaceholder = "<account>"
    public static let hostPlaceholder = "<host>"
    public static let redactedPlaceholder = "<redacted>"

    /// This Mac's names, read once: the BSD host name (`gethostname`) and SystemConfiguration's
    /// computer name and local host name, without a `.local` suffix and without `localhost`.
    /// `Host.current()` is never used because it can block on a network name lookup (vote V3).
    public static let defaultHostNames: [String] = ShareableText.currentHostNames()

    /// Cleans one piece of text that is about to travel with a project. The passes run in a fixed
    /// order and running the function on its own output gives the same text:
    ///
    /// 1. secret shapes on the raw text, so a token or key body holding `/` is redacted whole
    ///    before the path pass could split it;
    /// 2. `sanitize(text:context:)`, with another Mac's `/var/folders` paths left for pass 4, a
    ///    bare `/Volumes/<name>` (a disk, never a project) named first, and a path right after a
    ///    `>` (a shell redirect such as `2>/path`) read as a path;
    /// 3. any `/Volumes/<name>` left becomes `<volume>`;
    /// 4. any `/private/var/folders/...` or `/var/folders/...` left becomes `<workspace>/<file name>`;
    /// 5. the host names, then `context.accountName`, as whole words.
    ///
    /// Passes 1, 3, 4 and 5 run on every string, including one with no `/`. An `@/` path still
    /// resolves through `resolve(text:context:)`.
    public static func sanitize(
        shareableText text: String,
        context: Context,
        hostNames: [String] = PortablePath.defaultHostNames
    ) -> String {
        guard !text.isEmpty else { return text }
        var result = ShareableText.redactingSecrets(in: text)
        result = ShareableText.replacingVolumes(in: result, rootsOnly: true, keeping: ShareableText.volumeRoots(of: context))
        result = ShareableText.sanitizingPaths(in: result, context: context)
        result = ShareableText.replacingVolumes(in: result, rootsOnly: false)
        result = ShareableText.replacingLeftoverTemporaryPaths(in: result)
        return ShareableText.replacingNames(in: result, hostNames: hostNames, accountName: context.accountName)
    }
}

/// The passes of `PortablePath.sanitize(shareableText:context:hostNames:)`.
enum ShareableText {
    // MARK: - Pass 1, secret shapes

    /// A value after `=` or a space: a quoted string (closed, or cut off at the end of the line)
    /// or a bare word. A bare word stops at `<`, so a value already redacted is left alone.
    private static let value = #"("[^"]*"[^\s;&|()<]*|"[^"\n]*|'[^']*'[^\s;&|()<]*|'[^'\n]*|[^\s"'<;&|()]+)"#

    /// Each secret shape and its replacement template, applied in this order.
    static let secretPatterns: [(regex: NSRegularExpression, template: String)] = [
        // A PEM private key block, or one cut off before its END line.
        (#"-----BEGIN[A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END[A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|\z)"#, "<redacted>"),
        // An Authorization header. The value never starts with a scheme word, so a second pass
        // does not take `Bearer` for the value.
        (#"(?i)((?<![A-Za-z0-9])authorization["']?[ \t]*[:=][ \t]*(?:(?:bearer|basic|token|digest|negotiate)[ \t]+)?)"#
            + #"(?!(?:bearer|basic|token|digest|negotiate)(?:[ \t]|$))("[^"]*"|[^\s"'<]+)"#, "$1<redacted>"),
        // A bearer token without the header name.
        (#"(?i)((?<![A-Za-z0-9])bearer[ \t]+)[A-Za-z0-9._~+/\-]{8,}=*"#, "$1<redacted>"),
        // `--api-key value` and `--api-key=value`, with the token, password, secret and credential options,
        // also behind a word (`--ncbi-api-key`, `--github-token`, `--client-secret`, `--aws-secret-access-key`).
        (#"((?<![A-Za-z0-9_\-])--(?:[A-Za-z0-9]+[-_])*(?:api[-_]?key|token|password|passwd|passphrase|secret|credentials?|access[-_]key))(=|[ \t]+)"#
            + value, "$1$2<redacted>"),
        // An environment assignment: an UPPER_SNAKE name, or an upper-case name that holds a secret word.
        (#"((?<![A-Za-z0-9_.\-/])(?:[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+|[A-Z0-9]*(?:KEY|TOKEN|SECRET|PASSWORD|PASSWD)[A-Z0-9]*))="#
            + value, "$1=<redacted>"),
        // `scheme://user:password@host`. A match may start only where a run of scheme characters starts, so a long
        // run of letters (a sequence line) is read once and not once from each of its letters. The run keeps the
        // digits, `+`, `.` and `-` that come before its first letter, so the text written back is the same.
        (#"(?<![A-Za-z0-9+.\-])([0-9+.\-]*[A-Za-z][A-Za-z0-9+.\-]*://)[^\s/@:<>"']+:[^\s/"'<>]*@"#, "$1<redacted>@"),
        // `api_key=`, `token=` and `access_token=` in a URL or a line.
        (#"(?i)((?<![A-Za-z0-9])(?:api[_-]?key|access[_-]token|auth[_-]token|token|password|passwd|secret)=)[^\s&#"'<]+"#,
            "$1<redacted>"),
        // Tokens known by their prefix, with at least 16 more characters.
        (#"(?<![A-Za-z0-9_\-])(?:ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-|xox[abprs]-|AKIA|ASIA)[A-Za-z0-9_\-]{16,}"#,
            "<redacted>"),
    ].map { (compile($0.0), $0.1) }

    static func redactingSecrets(in text: String) -> String {
        var result = text
        for (regex, template) in secretPatterns {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    // MARK: - Pass 2, paths

    private static let foldersRoots = ["/var/folders", "/private/var/folders"]

    /// The path pass. `sanitize(text:)` starts a path only after a space, `=`, a quote or a
    /// bracket, never after `>`, so that its own `<external>/x` is left alone on a second pass. A
    /// redirect target (`2>/path`, `>/path`) is a path all the same, so the text is cut after each
    /// such `>` and every piece starts with its path. A `>` that closes a placeholder is not cut.
    static func sanitizingPaths(in text: String, context: PortablePath.Context) -> String {
        let pathContext = pathContext(from: context)
        guard text.contains(">/") else { return PortablePath.sanitize(text: text, context: pathContext) }
        var pieces: [String] = []
        var current = ""
        for character in text {
            if character == "/", current.hasSuffix(">"), !closesPlaceholder(current) {
                pieces.append(current)
                current = ""
            }
            current.append(character)
        }
        pieces.append(current)
        var cleaned = pieces.map { PortablePath.sanitize(text: $0, context: pathContext) }
        // `resolve` starts an `@/` path only after a space, `=` or a quote, never after `>`.
        for index in cleaned.indices.dropFirst() where cleaned[index].hasPrefix(PortablePath.projectPrefix) {
            cleaned[index] = " " + cleaned[index]
        }
        return cleaned.joined()
    }

    private static let placeholderWords = [
        "external", "workspace", "tool-root", "storage-root", "bundle", "volume", "account", "host", "redacted",
    ]

    private static func closesPlaceholder(_ text: String) -> Bool {
        placeholderWords.contains { text.hasSuffix("<" + $0 + ">") }
    }

    /// The context for the path pass. The generic `/var/folders` roots would turn another Mac's
    /// scratch path into `<workspace>/<its per-user folders>/...`, so they are preserved here and
    /// pass 4 keeps only the file name. This Mac's own temporary folder stays a root, so its
    /// paths keep their layout and still resolve while the file exists.
    static func pathContext(from context: PortablePath.Context) -> PortablePath.Context {
        var copy = context
        copy.temporaryRootURLs = context.temporaryRootURLs.filter { !foldersRoots.contains($0.standardizedFileURL.path) }
        copy.preservedPrefixes += foldersRoots.filter { !copy.preservedPrefixes.contains($0) }
        return copy
    }

    /// The folders of `context` that sit on a disk (`/Volumes/<name>/...`), longest first, as characters.
    static func volumeRoots(of context: PortablePath.Context) -> [[Character]] {
        var urls = [context.projectURL, context.bundleURL, context.toolRootURL, context.storageRootURL].compactMap { $0 }
        urls += context.workspaceURLs
        urls += context.temporaryRootURLs
        var seen = Set<String>()
        return urls.map { $0.standardizedFileURL.path }
            .filter { $0.hasPrefix("/Volumes/") && seen.insert($0).inserted }
            .sorted { $0.count > $1.count }
            .map { Array($0) }
    }

    // MARK: - Pass 3, volumes

    private static let volumesMarker = Array("/Volumes/")

    /// Replaces `/Volumes/<name>` with `<volume>`. With `rootsOnly`, only a path that ends at the
    /// disk itself is replaced. Naming it before the path pass keeps the disk's name out of
    /// `<external>/<name>`. A folder in `roots` (a project or scratch folder of the context that
    /// sits on a disk) is passed on whole, because its disk name may hold a space.
    static func replacingVolumes(in text: String, rootsOnly: Bool, keeping roots: [[Character]] = []) -> String {
        guard text.contains("/Volumes/") else { return text }
        let characters = Array(text)
        var output = ""
        output.reserveCapacity(text.utf8.count)
        var index = 0
        while index < characters.count {
            // A project or scratch folder on a disk whose name holds a space (`/Volumes/My Passport/...`)
            // goes to the path pass whole. Read alone, its first word would pass for the whole disk name.
            if rootsOnly, let kept = roots.first(where: { starts(characters, at: index, with: $0) }) {
                output += String(kept)
                index += kept.count
                continue
            }
            if starts(characters, at: index, with: volumesMarker) {
                let nameStart = index + volumesMarker.count
                var end = nameStart
                while end < characters.count, characters[end] != "/", !PortablePath.pathTerminators.contains(characters[end]) {
                    end += 1
                }
                let nameEnd = trimmingTrailingPunctuation(characters, from: nameStart, to: end)
                let endsAtDisk = end == characters.count || characters[end] != "/"
                    || end + 1 == characters.count || PortablePath.pathTerminators.contains(characters[end + 1])
                if nameEnd > nameStart, !rootsOnly || endsAtDisk {
                    output += PortablePath.volumePlaceholder
                    index = nameEnd
                    continue
                }
            }
            output.append(characters[index])
            index += 1
        }
        return output
    }

    // MARK: - Pass 4, scratch paths the path pass left

    private static let foldersMarker = Array("/var/folders")
    private static let privateFoldersMarker = Array("/private/var/folders")

    /// Replaces each `/private/var/folders/...` or `/var/folders/...` path with
    /// `<workspace>/<file name>`, wherever it starts.
    static func replacingLeftoverTemporaryPaths(in text: String) -> String {
        guard text.contains("/var/folders") else { return text }
        let characters = Array(text)
        var output = ""
        output.reserveCapacity(text.utf8.count)
        var index = 0
        while index < characters.count {
            let marker = starts(characters, at: index, with: privateFoldersMarker) ? privateFoldersMarker
                : starts(characters, at: index, with: foldersMarker) ? foldersMarker : nil
            if let marker {
                let restStart = index + marker.count
                let bounded = restStart == characters.count || ["/", ".", ":"].contains(characters[restStart])
                    || PortablePath.pathTerminators.contains(characters[restStart])
                if bounded {
                    var end = restStart
                    while end < characters.count, !PortablePath.pathTerminators.contains(characters[end]) {
                        end += 1
                    }
                    let pathEnd = trimmingTrailingPunctuation(characters, from: restStart, to: end)
                    let name = String(characters[restStart ..< pathEnd]).split(separator: "/").last.map(String.init)
                    output += name.map { PortablePath.workspacePlaceholder + "/" + $0 } ?? PortablePath.workspacePlaceholder
                    index = pathEnd
                    continue
                }
            }
            output.append(characters[index])
            index += 1
        }
        return output
    }

    // MARK: - Pass 5, host and account names

    /// The sanitizer's own words. An account or host name that spells one inside its brackets
    /// (`root` in `<tool-root>`, `host` in `<host>`) is left alone.
    static let placeholderPattern = compile(
        "<(?:" + placeholderWords.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")>"
    )

    /// Replaces each host name (and its `.local` form) with `<host>` and the account name with
    /// `<account>`, as whole words in any case. A letter, digit or `_` beside a match keeps it.
    static func replacingNames(in text: String, hostNames: [String], accountName: String?) -> String {
        var words: [(word: String, placeholder: String)] = []
        for base in hostNameList(hostNames) {
            words += [(base + ".local", PortablePath.hostPlaceholder), (base, PortablePath.hostPlaceholder)]
        }
        if let account = accountName?.trimmingCharacters(in: .whitespacesAndNewlines), account.count > 1 {
            words.append((account, PortablePath.accountPlaceholder))
        }
        guard !words.isEmpty else { return text }
        // Longest first, so `name.local` wins over `name` and a host that holds the account wins over it.
        words.sort { $0.word.count != $1.word.count ? $0.word.count > $1.word.count : $0.placeholder == PortablePath.hostPlaceholder }
        let alternatives = words.map { "(" + NSRegularExpression.escapedPattern(for: $0.word) + ")" }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}_])(?:"# + alternatives + #")(?![\p{L}\p{N}_])"#,
            options: [.caseInsensitive]
        ) else {
            return words.reduce(text) { $0.replacingOccurrences(of: $1.word, with: $1.placeholder, options: .caseInsensitive) }
        }
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)
        let matches = regex.matches(in: text, range: full)
        guard !matches.isEmpty else { return text }
        let protected = placeholderPattern.matches(in: text, range: full).map(\.range)
        var output = ""
        var cursor = 0
        for match in matches where !protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            guard let group = (1 ... words.count).first(where: { match.range(at: $0).location != NSNotFound }) else { continue }
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += words[group - 1].placeholder
            cursor = match.range.location + match.range.length
        }
        return output + source.substring(from: cursor)
    }

    // MARK: - Host names

    static func currentHostNames() -> [String] {
        var names: [String] = []
        var buffer = [CChar](repeating: 0, count: 256)
        if gethostname(&buffer, buffer.count) == 0 {
            names.append(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        #if canImport(SystemConfiguration)
        if let computerName = SCDynamicStoreCopyComputerName(nil, nil) {
            names.append(computerName as String)
        }
        if let localHostName = SCDynamicStoreCopyLocalHostName(nil) {
            names.append(localHostName as String)
        }
        #endif
        return hostNameList(names)
    }

    /// Trimmed names without a `.local` suffix, each once in any case, leaving out `localhost`
    /// and names shorter than two characters.
    static func hostNameList(_ names: [String]) -> [String] {
        var result: [String] = []
        for name in names {
            var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if base.lowercased().hasSuffix(".local") { base.removeLast(".local".count) }
            guard base.count > 1, base.lowercased() != "localhost",
                  !result.contains(where: { $0.caseInsensitiveCompare(base) == .orderedSame }) else { continue }
            result.append(base)
        }
        return result
    }

    // MARK: - Helpers

    private static func starts(_ characters: [Character], at index: Int, with marker: [Character]) -> Bool {
        index + marker.count <= characters.count && characters[index] == marker[0]
            && Array(characters[index ..< index + marker.count]) == marker
    }

    /// The end of a path span without the `.` and `:` that close a sentence or a label.
    private static func trimmingTrailingPunctuation(_ characters: [Character], from start: Int, to end: Int) -> Int {
        var trimmed = end
        while trimmed > start, characters[trimmed - 1] == "." || characters[trimmed - 1] == ":" {
            trimmed -= 1
        }
        return trimmed
    }

    private static func compile(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("ShareableText pattern does not compile: \(pattern)")
        }
    }
}
