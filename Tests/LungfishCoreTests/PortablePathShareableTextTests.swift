// PortablePathShareableTextTests.swift - The one sanitizer for text that travels with a project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// `PortablePath.sanitize(shareableText:context:hostNames:)` cleans log lines, CLI commands and
/// error text before they are written into a project. Every fixture is built in this file from
/// made-up values plus this Mac's own home folder, account and host name, so no real log line
/// is ever stored in the repository.
final class PortablePathShareableTextTests: XCTestCase {
    private var root: URL!
    private var project: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("shareable-text-\(UUID().uuidString)", isDirectory: true)
        project = root.appendingPathComponent("Run.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent("Imports", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The context a project write uses: this project, this Mac's temporary folders and the
    /// account name given (this Mac's account unless a test names one).
    private func context(account: String? = NSUserName()) -> PortablePath.Context {
        PortablePath.Context(projectURL: project, accountName: account)
    }

    private func shareable(_ text: String, account: String = "someone", hostNames: [String] = ["lab-mac-07"]) -> String {
        PortablePath.sanitize(shareableText: text, context: context(account: account), hostNames: hostNames)
    }

    // MARK: - The failure report line

    func testAFailureReportLineLosesHomeAccountHostVolumeTempAndSecret() {
        let account = NSUserName()
        let host = AnalysisRunRecord.currentHostName()
        let home = NSHomeDirectory()
        let line = "Run by \(account) on \(host): NCBI_API_KEY=0123456789abcdef lungfish-cli import "
            + "\(home)/Desktop/notes.txt /Volumes/LabDisk/run1/reads.fq "
            + "--scratch /private/var/folders/ab/cd/T/x.tmp "
            + "-H 'Authorization: Bearer abc.def' "
            + "-o \(project.path)/Imports/reads.lungfishfastq 2>/Volumes/LabDisk/run1/err.txt "
            + "(no space left on /Volumes/LabDisk)"
        let expected = "Run by <account> on <host>: NCBI_API_KEY=<redacted> lungfish-cli import "
            + "<external>/notes.txt <external>/reads.fq "
            + "--scratch <workspace>/x.tmp "
            + "-H 'Authorization: Bearer <redacted>' "
            + "-o @/Imports/reads.lungfishfastq 2><external>/err.txt "
            + "(no space left on <volume>)"

        XCTAssertEqual(PortablePath.sanitize(shareableText: line, context: context()), expected)
    }

    // MARK: - Lines with no path

    func testALineWithNoSlashLosesHostAndSecret() {
        XCTAssertEqual(
            shareable("Recorded by process 4242 on Lab-Mac-07.local. Started by someone. NCBI_API_KEY=0123456789abcdef"),
            "Recorded by process 4242 on <host>. Started by <account>. NCBI_API_KEY=<redacted>"
        )
        XCTAssertEqual(shareable("Recorded by process 4242 on lab-mac-07."), "Recorded by process 4242 on <host>.")
    }

    // MARK: - Secret shapes

    func testATokenHoldingASlashIsRedactedWhole() {
        let pem = [
            "-----BEGIN OPENSSH PRIVATE KEY-----",
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBD",
            "b3BlbnNzaC1rZXktdjEAAAAA+/Zm9v==",
            "-----END OPENSSH PRIVATE KEY-----",
        ].joined(separator: "\n")
        XCTAssertEqual(
            shareable("ssh key:\n\(pem)\nthen --token /9j/4AAQSkZJRg+abc/def== and Authorization: Bearer /aGVsbG8/d29ybGQ+=="),
            "ssh key:\n<redacted>\nthen --token <redacted> and Authorization: Bearer <redacted>"
        )
        XCTAssertEqual(
            shareable("NCBI_API_KEY=/q1w2/e3r4+t5== and a key cut short -----BEGIN PRIVATE KEY-----\nMIIEvQ/IBADANBgkqhkiG9w0BAQEFAASC"),
            "NCBI_API_KEY=<redacted> and a key cut short <redacted>"
        )
    }

    func testAURLWithAUserAndPasswordIsRedacted() {
        XCTAssertEqual(
            shareable("GET https://alice:s3cr3t@data.example.org/run/reads.fq then ftp://bob:p%40ss@ftp.example.org/x"),
            "GET https://<redacted>@data.example.org/run/reads.fq then ftp://<redacted>@ftp.example.org/x"
        )
        XCTAssertEqual(
            shareable(
                "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=sra&api_key=0123456789abcdef&id=SRR1 "
                    + "https://x.example.org/cb?access_token=abc/def&token=xyz#top"
            ),
            "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=sra&api_key=<redacted>&id=SRR1 "
                + "https://x.example.org/cb?access_token=<redacted>&token=<redacted>#top"
        )
        XCTAssertEqual(
            shareable("https://data.example.org:8443/run and https://someone@data.example.org/x"),
            "https://data.example.org:8443/run and https://<account>@data.example.org/x"
        )
    }

    // MARK: - One long unbroken run

    /// A tool that quotes a bad sequence line prints one unbroken run of letters. The `scheme://user:password@`
    /// shape began a match at every letter of the run and read to the run's end before it failed, so the time grew
    /// with the square of the run: 40,000 letters took about 25 seconds.
    func testOneLongNucleotideRunIsCleanedInUnderASecond() {
        let line = "invalid sequence: " + String(repeating: "ACGT", count: 10_000)
        let clock = ContinuousClock()
        let started = clock.now
        let cleaned = shareable(line)
        let elapsed = started.duration(to: clock.now)

        XCTAssertLessThan(elapsed, .seconds(1), "A run of 40,000 letters took \(elapsed) to clean.")
        XCTAssertEqual(cleaned, line, "A run of letters holds no secret and stays as it is.")
    }

    /// The shape may start only where a run of scheme characters starts, and the run keeps what it holds before its
    /// first letter, so each URL comes out as it did when a match could start at any letter.
    func testASchemeRunWithCharactersBeforeItsFirstLetterKeepsItsOutput() {
        XCTAssertEqual(shareable("2https://u:p@h"), "2https://<redacted>@h")
        XCTAssertEqual(shareable("git+ssh://u:p@h/x"), "git+ssh://<redacted>@h/x")
        XCTAssertEqual(shareable("xhttps://u:p@h"), "xhttps://<redacted>@h")
        XCTAssertEqual(shareable("see https://u:p@h."), "see https://<redacted>@h.")
    }

    func testTheEqualsFormOfAnAPIKeyIsRedacted() {
        XCTAssertEqual(
            shareable(
                "lungfish-cli fetch --api-key=0123456789abcdef --token abc123 --password='hunter 2' "
                    + "--api-key \"q/w+e==\" --token-file creds.txt"
            ),
            "lungfish-cli fetch --api-key=<redacted> --token <redacted> --password=<redacted> "
                + "--api-key <redacted> --token-file creds.txt"
        )
        XCTAssertEqual(
            shareable("export GITHUB_TOKEN=ghp_0123456789abcdefABCDEF; env 'AWS_SECRET_ACCESS_KEY=q/w+e' TOKEN=\"a b\" MAPQ=30 X=1"),
            "export GITHUB_TOKEN=<redacted>; env 'AWS_SECRET_ACCESS_KEY=<redacted>' TOKEN=<redacted> MAPQ=30 X=1"
        )
    }

    func testOptionsNamedAfterAToolOrServiceAreRedacted() {
        XCTAssertEqual(
            shareable(
                "tool --ncbi-api-key 0123456789abcdef --github-token t0k3n --openai-api-key=abc --client-secret s3 "
                    + "--credential c --aws-secret-access-key q/w+e --aws-session-token st --max-output-tokens 4096 "
                    + "--token-file creds.txt"
            ),
            "tool --ncbi-api-key <redacted> --github-token <redacted> --openai-api-key=<redacted> --client-secret <redacted> "
                + "--credential <redacted> --aws-secret-access-key <redacted> --aws-session-token <redacted> "
                + "--max-output-tokens 4096 --token-file creds.txt"
        )
    }

    func testKnownTokenPrefixesAreRedacted() {
        XCTAssertEqual(
            shareable(
                "ghp_0123456789abcdefABCDEF gho_0123456789abcdefABCDEF github_pat_11ABCDEFG0123456789_abcdef "
                    + "sk-proj-0123456789abcdefgh xoxb-0123456789-abcdefghij AKIA0123456789ABCDEF "
                    + "ASIA0123456789ABCDEF task-0123456789abcdefghij sk-short"
            ),
            "<redacted> <redacted> <redacted> <redacted> <redacted> <redacted> <redacted> "
                + "task-0123456789abcdefghij sk-short"
        )
    }

    // MARK: - Paths the path pass reads

    func testARedirectTargetIsAPath() {
        XCTAssertEqual(
            shareable(
                "samtools view x.bam 2>\(NSHomeDirectory())/Documents/Grant/err.txt >\(project.path)/Imports/out.sam "
                    + "&>/dev/null; echo `/Volumes/LabDisk/run1/a.txt` <b>/Users/someone/c.txt"
            ),
            "samtools view x.bam 2><external>/err.txt > @/Imports/out.sam "
                + "&>/dev/null; echo `<volume>/run1/a.txt` <b><external>/c.txt"
        )
        XCTAssertEqual(
            PortablePath.resolve(text: shareable(">\(project.path)/Imports/out.sam"), context: context()),
            "> \(project.path)/Imports/out.sam"
        )
    }

    // MARK: - Temporary folders

    func testAnotherMacsTempPathBecomesWorkspaceAndFileName() {
        let here = FileManager.default.temporaryDirectory.appendingPathComponent("lungfish-run/out.bam").path
        XCTAssertEqual(
            shareable(
                "/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/T/lungfish-1234/reads.fq and "
                    + "/var/folders/q1/abc_d/T/x.bam and 2>/var/folders/zz/y/T/err.log and \(here)"
            ),
            "<workspace>/reads.fq and <workspace>/x.bam and 2><workspace>/err.log and <workspace>/lungfish-run/out.bam"
        )
    }

    // MARK: - Stability and round trips

    func testSanitizingTwiceEqualsOnce() {
        let lines = [
            "Run by someone on lab-mac-07.local: NCBI_API_KEY=abc lungfish-cli import "
                + "\(NSHomeDirectory())/Desktop/notes.txt /Volumes/LabDisk/run1/reads.fq --scratch "
                + "/private/var/folders/ab/cd/T/x.tmp -o \(project.path)/Imports/reads.lungfishfastq 2>/Volumes/LabDisk/e.txt",
            "Authorization: Bearer abc.def and https://alice:pw@host.example.org/x?api_key=k&token=t",
            "-----BEGIN RSA PRIVATE KEY-----\n/abc+def==\n-----END RSA PRIVATE KEY-----",
            "<tool-root>/envs/samtools and <storage-root>/databases and <external>/x and <workspace>/y",
            "TOKEN=\"a b\"x --password 'p w'q /tmp/someone/x 2>/Users/someone/err.txt",
        ]
        let placeholderWords: [(account: String, host: String)] = [
            ("someone", "lab-mac-07"), ("root", "host"), ("external", "volume"), ("redacted", "account"), ("workspace", "tool"),
        ]
        for line in lines {
            for words in placeholderWords {
                let once = shareable(line, account: words.account, hostNames: [words.host])
                XCTAssertEqual(shareable(once, account: words.account, hostNames: [words.host]), once)
            }
        }
        XCTAssertEqual(
            shareable("<tool-root>/envs/x <storage-root>/y <host> <account>", account: "root", hostNames: ["host"]),
            "<tool-root>/envs/x <storage-root>/y <host> <account>"
        )
    }

    func testAProjectPathResolvesBackOnThisMac() {
        let command = "lungfish-cli import \(project.path)/Imports/reads.lungfishfastq --output \(project.path)/Analyses/out"
        let shared = shareable(command)
        XCTAssertEqual(shared, "lungfish-cli import @/Imports/reads.lungfishfastq --output @/Analyses/out")
        XCTAssertEqual(PortablePath.resolve(text: shared, context: context()), command)
    }

    func testAProjectOnADiskWhoseNameHasASpaceStillBecomesAtSlash() {
        let onDisk = PortablePath.Context(
            projectURL: URL(fileURLWithPath: "/Volumes/Samsung T7/Study.lungfish", isDirectory: true),
            accountName: "someone"
        )
        XCTAssertEqual(
            PortablePath.sanitize(
                shareableText: "Wrote /Volumes/Samsung T7/Study.lungfish/Analyses/out.bam (no space left on /Volumes/LabDisk)",
                context: onDisk,
                hostNames: ["lab-mac-07"]
            ),
            "Wrote @/Analyses/out.bam (no space left on <volume>)"
        )
    }

    func testAnAccountNameInsideAnotherWordStays() {
        XCTAssertEqual(
            shareable("sleeve lee_7 Leeds lee-side LEE. benchmark bench.", account: "lee", hostNames: ["bench"]),
            "sleeve lee_7 Leeds <account>-side <account>. benchmark <host>."
        )
    }

    func testTheEmptyStringStaysEmpty() {
        XCTAssertEqual(PortablePath.sanitize(shareableText: "", context: context()), "")
    }

    func testDefaultHostNamesHoldThisMacsHostName() throws {
        let host = AnalysisRunRecord.currentHostName()
        let short = host.lowercased().hasSuffix(".local") ? String(host.dropLast(".local".count)) : host
        try XCTSkipIf(short.count < 2 || short.lowercased() == "localhost", "This Mac's host name is not a private word")
        XCTAssertTrue(
            PortablePath.defaultHostNames.contains { $0.caseInsensitiveCompare(short) == .orderedSame },
            "defaultHostNames lacks the gethostname name"
        )
        XCTAssertFalse(PortablePath.defaultHostNames.contains { $0.isEmpty || $0.lowercased() == "localhost" })
    }
}
