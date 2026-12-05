// VariantDeleteDelegateKeepsTheServiceCountTests.swift - A Variants tab delete keeps the count the service wrote
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VDCNT review B1. `VariantDeletionMutationService` writes manifest.json's `variant_count` in the edit's own step.
// After a Variants tab delete the viewer's delegate runs `syncVariantCountsToManifest`, which counts from the search
// index's handles and writes the manifest off the main thread when its count differs. The review held that a cached
// `totalCount()` on those handles would write the pre-delete count back on a second delete in one session. This runs
// two deletes the way the drawer's `performVariantDeletion` does, each followed by the delegate call its publish
// closure makes, with the handle's count read first as the table does, and pins that the manifest and the record's
// manifest.json digest still match the database afterwards.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishOperations
@testable import LungfishWorkflow

@MainActor
final class VariantDeleteDelegateKeepsTheServiceCountTests: XCTestCase {
    func testASecondDeleteInOneSessionKeepsTheManifestAtTheDatabaseCount() async throws {
        let scratch = try TestTempDirectory.make(prefix: "variant-delete-delegate-count")
        defer { TestTempDirectory.cleanup(scratch) }
        let fixture = try VariantEditFixture.make(in: scratch, withTrackManifest: true)
        let manifestURL = fixture.bundleURL.appendingPathComponent(BundleManifest.filename)
        func storedCount() throws -> Int? { try BundleManifest.load(from: fixture.bundleURL).variants[0].variantCount }

        // The viewer's open of the bundle: its search index holds the drawer's handle of the track.
        let index = AnnotationSearchIndex()
        index.buildIndex(
            bundle: ReferenceBundle(url: fixture.bundleURL, manifest: try BundleManifest.load(from: fixture.bundleURL)),
            chromosomes: []
        )
        let handles = index.variantDatabaseHandles
        XCTAssertEqual(handles.map(\.trackId), [VariantEditFixture.trackID])
        let viewer = ViewerViewController()
        _ = viewer.view
        viewer.currentBundleURL = fixture.bundleURL
        viewer.annotationSearchIndex = index
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        // The table reads the handle's count when it shows the track.
        XCTAssertEqual(handles[0].db.totalVariantCount(), 3)

        let targets = handles.map {
            VariantDeletionMutationTarget(trackId: $0.trackId, databaseURL: $0.db.databaseURL, trackName: VariantEditFixture.trackName)
        }
        for rowID in try fixture.variantIDs().prefix(2) {
            // The call performVariantDeletion makes, then the delegate call of its publish closure.
            let idsByTrack = [VariantEditFixture.trackID: [rowID]]
            let arguments = VariantDeletionMutationService.deleteSelectedArguments(bundleURL: fixture.bundleURL, idsByTrack: idsByTrack)
            let result = try VariantDeletionMutationService(
                toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
            ).deleteVariants(
                idsByTrack: idsByTrack, bundleURL: fixture.bundleURL, targets: targets,
                invocationArgv: [LungfishAppIdentity.recordedToolName] + arguments, durableReplayArgv: ["lungfish-cli"] + arguments
            )
            XCTAssertEqual(result.totalDeleted, 1)
            viewer.annotationDrawer(drawer, didDeleteVariants: result.totalDeleted)
        }

        let fresh = try VariantDatabase(url: fixture.databaseURL).totalCount()
        XCTAssertEqual(fresh, 1)
        // A delegate write runs off the main thread, so give one that would leave the database's count the standard
        // budget to land. The shared wait returns false when none comes, which is the expected outcome.
        _ = await LungfishTestSupport.waitUntil { (try? storedCount()) != fresh }
        XCTAssertEqual(try storedCount(), fresh, "the manifest must keep the count the service wrote, the database's")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: fixture.bundleURL))
        let recorded = envelope.outputs.filter { $0.path.hasSuffix("/" + BundleManifest.filename) }.map(\.checksumSHA256)
        XCTAssertEqual(
            recorded, [try ProvenanceFileDescriptor.file(url: manifestURL, format: .json, role: .output).checksumSHA256],
            "the record's manifest.json output must name the digest the file holds"
        )
    }
}
