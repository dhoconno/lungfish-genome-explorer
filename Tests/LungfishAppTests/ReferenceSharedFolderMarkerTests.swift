// ReferenceSharedFolderMarkerTests.swift - A reference import or merge never hides the folder it publishes into
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

/// What a hook inside a running import or merge saw: whether the shared folder held the `.processing`
/// marker, and the titles the sidebar listed in that folder (nil when it did not list the folder).
private final class SharedFolderObservations: @unchecked Sendable {
    private let lock = NSLock()
    private var markers: [Bool] = []
    private var listings: [[String]?] = []

    func record(marker: Bool, listing: [String]?) {
        lock.withLock {
            markers.append(marker)
            listings.append(listing)
        }
    }

    var count: Int { lock.withLock { markers.count } }
    var sawMarker: Bool { lock.withLock { markers.contains(true) } }
    var listingsSeen: [[String]?] { lock.withLock { listings } }
}

/// The titles the sidebar lists in the project-root folder named `folderName`, or nil when the sidebar
/// does not list that folder at all.
private func sidebarListing(of folderName: String, in project: URL) -> [String]? {
    SidebarProjectScanner.scanRootNodes(from: project)
        .first { $0.title == folderName }
        .map { $0.children.map(\.title) }
}

/// Lane F-REFMARK (owner report 2026-12-15). The reference import and the reference merge wrote the
/// `.processing` marker into the folder they publish into, the shared Reference Sequences folder, and the
/// sidebar hides any folder that holds the marker. So every reference left the sidebar while one imported,
/// and a crash mid-import hid them for good.
final class ReferenceSharedFolderMarkerTests: XCTestCase {
    /// While one reference imports, the references already in the folder stay listed, and the folder never
    /// holds the marker. The bundle is built in hidden staging and published by one rename, so nothing
    /// partial is ever listed either.
    @MainActor
    func testAReferenceImportNeverMarksOrHidesTheSharedReferenceFolder() async throws {
        if let missingInfo = await NativeBundleBuilder().checkRequiredTools() {
            try ToolAvailability.skipOrFail("Native reference bundle tools are unavailable: \(missingInfo.description)")
        }
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let references = try ReferenceSequenceFolder.ensureFolder(in: project)
        let earlier = root.appendingPathComponent("earlier.fa")
        try ">chrE\nACGTACGT\n".write(to: earlier, atomically: true, encoding: .utf8)
        try ReferenceSequenceFolder.importReference(from: earlier, into: project, displayName: "Earlier")
        XCTAssertEqual(sidebarListing(of: ReferenceSequenceFolder.folderName, in: project), ["Earlier"])

        let source = root.appendingPathComponent("incoming.fa")
        try ">chr1\nACGTACGTAC\n>chr2\nTTGGCCAATT\n".write(to: source, atomically: true, encoding: .utf8)
        let seen = SharedFolderObservations()
        let result = try await ReferenceBundleImportService.shared.importAsReferenceBundle(
            sourceURL: source,
            outputDirectory: references,
            preferredBundleName: "Incoming",
            progressHandler: { progress, _ in
                guard progress < 1.0 else { return }
                seen.record(
                    marker: OperationMarker.isInProgress(references),
                    listing: sidebarListing(of: ReferenceSequenceFolder.folderName, in: project)
                )
            }
        )

        XCTAssertGreaterThan(seen.count, 0, "the import reported no progress, so nothing was seen inside it")
        XCTAssertFalse(seen.sawMarker, "the import marked the shared Reference Sequences folder in progress")
        XCTAssertTrue(
            seen.listingsSeen.allSatisfy { $0 == ["Earlier"] },
            "while a reference imports the sidebar lists the folder and only its finished reference: \(seen.listingsSeen)"
        )
        XCTAssertEqual(sidebarListing(of: ReferenceSequenceFolder.folderName, in: project), ["Earlier", "Incoming"])
        XCTAssertFalse(OperationMarker.isInProgress(references))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.bundleURL.path))
    }

    /// The sidebar's Merge into New Bundle writes into the folder that holds the bundles it merges, which is
    /// Reference Sequences for references, so the same marker hid the merge's own sources while it ran.
    @MainActor
    func testAReferenceMergeNeverMarksOrHidesTheFolderThatHoldsItsSources() async throws {
        if let missingInfo = await NativeBundleBuilder().checkRequiredTools() {
            try ToolAvailability.skipOrFail("Native reference bundle tools are unavailable: \(missingInfo.description)")
        }
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let fastaA = root.appendingPathComponent("A.fa")
        let fastaB = root.appendingPathComponent("B.fa")
        try ">chrMergeA\nAAAA\n".write(to: fastaA, atomically: true, encoding: .utf8)
        try ">chrMergeB\nCCCC\n".write(to: fastaB, atomically: true, encoding: .utf8)
        let bundleA = try ReferenceSequenceFolder.importReference(from: fastaA, into: project, displayName: "Merge A")
        let bundleB = try ReferenceSequenceFolder.importReference(from: fastaB, into: project, displayName: "Merge B")
        let references = bundleA.deletingLastPathComponent()

        let seen = SharedFolderObservations()
        let merged = try await ReferenceBundleMergeService.mergeOffMain(
            sourceBundleURLs: [bundleA, bundleB],
            outputDirectory: references,
            bundleName: "Merged",
            provenanceWriter: .live,
            reporter: .none,
            beforePublish: { _ in
                seen.record(
                    marker: OperationMarker.isInProgress(references),
                    listing: sidebarListing(of: ReferenceSequenceFolder.folderName, in: project)
                )
            }
        )

        XCTAssertEqual(seen.count, 1, "the merge never reached the moment before it publishes")
        XCTAssertFalse(seen.sawMarker, "the merge marked the folder that holds its sources in progress")
        XCTAssertEqual(
            seen.listingsSeen, [["Merge A", "Merge B"]],
            "while the merge runs the sidebar lists the folder and the two bundles it merges"
        )
        XCTAssertEqual(
            sidebarListing(of: ReferenceSequenceFolder.folderName, in: project),
            ["Merge A", "Merge B", merged.deletingPathExtension().lastPathComponent]
        )
        XCTAssertFalse(OperationMarker.isInProgress(references))
    }

    /// A crash or force-quit under an older build left the marker behind, and the folder and every reference
    /// in it stayed hidden for good. Only the reference import and the reference merge wrote these words, and
    /// both build in hidden staging, so a marker that holds them covers nothing a person could see. A marker
    /// any other operation writes keeps its meaning.
    func testALeftoverMarkerFromAnOlderReferenceImportOrMergeNoLongerHidesTheFolder() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let fasta = root.appendingPathComponent("kept.fa")
        try ">chrK\nACGT\n".write(to: fasta, atomically: true, encoding: .utf8)
        let kept = try ReferenceSequenceFolder.importReference(from: fasta, into: project, displayName: "Kept")
        OperationMarker.markInProgress(kept.deletingLastPathComponent(), detail: "Importing reference bundle\u{2026}")

        // A merge wrote into the common folder of the bundles it merged, which can be a person's own folder.
        let mine = project.appendingPathComponent("My references", isDirectory: true)
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try "kept\n".write(to: mine.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        OperationMarker.markInProgress(mine, detail: "Merging reference bundles\u{2026}")

        // A folder another operation is still building stays hidden while its marker is there.
        let building = project.appendingPathComponent("Building output", isDirectory: true)
        try FileManager.default.createDirectory(at: building, withIntermediateDirectories: true)
        try "partial\n".write(to: building.appendingPathComponent("partial.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(sidebarListing(of: "Building output", in: project), ["partial.txt"])
        OperationMarker.markInProgress(building, detail: "Running minimap2 alignment\u{2026}")

        XCTAssertEqual(sidebarListing(of: ReferenceSequenceFolder.folderName, in: project), ["Kept"])
        XCTAssertEqual(sidebarListing(of: "My references", in: project), ["notes.txt"])
        XCTAssertNil(sidebarListing(of: "Building output", in: project), "a live operation's marker still hides its folder")
    }

    /// Audit of the other markers (F-REFMARK). `BAMImportService` marks a bundle's `alignments` folder, which
    /// holds the bundle's earlier tracks. The sidebar lists a reference bundle as one row and never opens it,
    /// and the viewer lists tracks from the manifest, so that marker hides no finished item and stays.
    func testABAMImportMarkerInsideAReferenceBundleHidesNoSidebarRow() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let fasta = root.appendingPathComponent("tracked.fa")
        try ">chrT\nACGT\n".write(to: fasta, atomically: true, encoding: .utf8)
        let bundle = try ReferenceSequenceFolder.importReference(from: fasta, into: project, displayName: "Tracked")
        let alignments = bundle.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        OperationMarker.markInProgress(alignments, detail: "Importing BAM alignment\u{2026}")

        XCTAssertEqual(sidebarListing(of: ReferenceSequenceFolder.folderName, in: project), ["Tracked"])
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReferenceSharedFolderMarkerTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
