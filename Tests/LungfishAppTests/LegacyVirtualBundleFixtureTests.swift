// LegacyVirtualBundleFixtureTests.swift - The ../ pointer subsets and trims older builds wrote open, read Virtual and materialize
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

/// Lane L5, item 3. `Tests/Fixtures/legacy-virtual-bundles/Legacy.lungfish` is a project as older builds left it: a
/// root bundle of 12 reads of 40 bases, and virtual bundles whose manifests name their parent and root with a `../`
/// path (no `@/` form), with no schema version and no sequence format. `subset` keeps 5 read IDs, `trimmed` cuts 5
/// bases off each end of every read, and `Results/deep-subset` keeps 3 read IDs through `../../`. Each bundle's
/// `preview.fastq` holds the records its recipe gives. Each test works on a copy of the project.
final class LegacyVirtualBundleFixtureTests: XCTestCase {
    private var scratch: URL!
    private var project: URL!

    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/legacy-virtual-bundles/Legacy.lungfish", isDirectory: true)

    /// Each virtual bundle, its read count and its read length.
    private static let virtualBundles: [(path: String, reads: Int, length: Int)] = [
        ("subset.lungfishfastq", 5, 40),
        ("trimmed.lungfishfastq", 12, 30),
        ("Results/deep-subset.lungfishfastq", 3, 40),
    ]

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "legacy-virtual-bundles")
        project = scratch.appendingPathComponent("Legacy.lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: Self.fixture, to: project)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    private func bundle(_ relative: String) -> URL {
        project.appendingPathComponent(relative, isDirectory: true)
    }

    /// They open: each manifest decodes as the older schema, its `../` parent and root resolve to the root bundle, and
    /// its state is virtual.
    func testTheOlderVirtualBundlesOpenAndFindTheirRoot() throws {
        let root = bundle("root.lungfishfastq").standardizedFileURL.path
        for entry in Self.virtualBundles {
            let url = bundle(entry.path)
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: url), entry.path)
            XCTAssertEqual(manifest.schemaVersion, 1, entry.path)
            XCTAssertNil(manifest.sequenceFormat, entry.path)
            XCTAssertTrue(manifest.rootBundleRelativePath.hasPrefix("../"), entry.path)
            XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.rootBundleRelativePath, from: url).path, root, entry.path)
            XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.parentBundleRelativePath, from: url).path, root, entry.path)
            XCTAssertEqual(manifest.cachedStatistics.readCount, entry.reads, entry.path)
            XCTAssertEqual(manifest.resolvedState, .virtual, entry.path)
        }
    }

    /// The sidebar shows each as a FASTQ bundle whose subtitle reads "Virtual" (SidebarProjectScanner.swift:185-187).
    /// The root, which holds its reads, has no subtitle.
    func testTheSidebarSubtitleReadsVirtual() throws {
        for entry in Self.virtualBundles {
            let node = SidebarProjectScanner.scanTree(from: bundle(entry.path))
            XCTAssertEqual(node.type, .fastqBundle, entry.path)
            XCTAssertEqual(node.subtitle, "Virtual", entry.path)
        }
        XCTAssertNil(SidebarProjectScanner.scanTree(from: bundle("root.lungfishfastq")).subtitle)
    }

    /// Each materializes to the reads its recipe implies, the records of its `preview.fastq`: the subsets keep their
    /// read IDs in root order, and the trim keeps every read cut to 30 bases. Subsets run `seqkit grep`, here a
    /// stand-in that keeps the listed records in file order.
    func testTheyMaterializeToTheReadCountTheirRecipeImplies() async throws {
        let materializer = FASTQCLIMaterializer(runner: try standInRunner())
        for entry in Self.virtualBundles {
            let work = scratch.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let output = try await materializer.materialize(bundleURL: bundle(entry.path), tempDirectory: work)
            let text = try String(contentsOf: output, encoding: .utf8)
            let lines = text.split(separator: "\n")
            XCTAssertEqual(lines.count, entry.reads * 4, "\(entry.path): \(text)")
            XCTAssertEqual(Set(stride(from: 1, to: lines.count, by: 4).map { lines[$0].count }), [entry.length], entry.path)
            let preview = try String(contentsOf: bundle(entry.path).appendingPathComponent("preview.fastq"), encoding: .utf8)
            XCTAssertEqual(text, preview, entry.path)
        }
    }

    /// A runner whose `seqkit` is a stand-in for `seqkit grep -f IDS FILE... -o OUT`.
    private func standInRunner() throws -> NativeToolRunner {
        let home = scratch.appendingPathComponent("home", isDirectory: true)
        let bin = home.appendingPathComponent(".lungfish/conda/envs/seqkit/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        [ "$1" = "grep" ] || { echo "seqkit v2.8.0"; exit 0; }
        ids="$3"; shift 3; files=""; out=""
        while [ $# -gt 0 ]; do
          if [ "$1" = "-o" ]; then out="$2"; shift 2; else files="$files $1"; shift; fi
        done
        awk 'NR == FNR { want[$1] = 1; next } FNR % 4 == 1 { split(substr($0, 2), f, " "); keep = (f[1] in want) } keep' "$ids" $files > "$out"
        """
        let url = bin.appendingPathComponent("seqkit")
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
    }
}
