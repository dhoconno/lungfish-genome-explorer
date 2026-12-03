// AnnotationSearchIndexBuildFromDatabaseLeftOutTests.swift - The second build path sets the left-out tracks too
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6, BUILD-FROM-DATABASE-LEFTOUT-STALE. `buildIndex` sets `leftOutAnnotationTracks` for every bundle
// it reads. `buildFromDatabase`, the second build path, returned false for a missing file and kept what the last build set,
// so Go to Gene and the annotation export could say nothing or name another bundle's track. No file under `Sources` calls
// `buildFromDatabase` at this base (the callers are tests), so the staleness is reached only by a caller of the public
// method, and the tests call it as those callers do.

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishTestSupport

@MainActor
final class AnnotationSearchIndexBuildFromDatabaseLeftOutTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "build-from-database-left-out")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// An index that built a first bundle, which left the track `Enhancers` out, then reads a second bundle whose one
    /// database is missing. The index names the second bundle's track. At the base it still named `Enhancers`.
    func testAMissingDatabaseNamesItsOwnTrackAndNotTheTrackOfTheLastBuild() throws {
        let index = try indexThatBuiltABundleLeavingOutEnhancers()
        let second = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Second", trackNames: ["Promoters"], openedCount: 0
        )

        let built = index.buildFromDatabase(
            bundle: try reference(second), trackId: "track-0", databasePath: "annotations/track-0.db"
        )

        XCTAssertFalse(built, "the database file is not there")
        XCTAssertEqual(
            index.leftOutAnnotationTracks, [AnnotationDatabase.LeftOutTrack(id: "track-0", name: "Promoters")],
            "the second build names its own missing track, found \(index.leftOutAnnotationTracks.map(\.name))"
        )
    }

    /// A database that opens leaves no track out, so the track the last build left out is not named for this bundle.
    func testAnOpenedDatabaseLeavesNoTrackOutAndClearsTheLastBuildsList() throws {
        let index = try indexThatBuiltABundleLeavingOutEnhancers()
        let second = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Second", trackNames: ["Promoters"], openedCount: 1
        )

        let built = index.buildFromDatabase(
            bundle: try reference(second), trackId: "track-0", databasePath: "annotations/track-0.db"
        )

        XCTAssertTrue(built, "the database opens")
        XCTAssertEqual(
            index.leftOutAnnotationTracks, [],
            "the bundle that was read leaves no track out, found \(index.leftOutAnnotationTracks.map(\.name))"
        )
    }

    /// A file that is there and cannot be opened names its track too, by the one reader's rule.
    func testADatabaseThatCannotBeOpenedNamesItsTrack() throws {
        let index = try indexThatBuiltABundleLeavingOutEnhancers()
        let second = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Second", trackNames: ["Promoters"], openedCount: 0
        )
        try Data("this is not a database".utf8).write(to: second.appendingPathComponent("annotations/track-0.db"))

        let built = index.buildFromDatabase(
            bundle: try reference(second), trackId: "track-0", databasePath: "annotations/track-0.db"
        )

        XCTAssertFalse(built, "the file is not a database")
        XCTAssertEqual(
            index.leftOutAnnotationTracks, [AnnotationDatabase.LeftOutTrack(id: "track-0", name: "Promoters")],
            "the second build names the track whose database cannot be opened, found \(index.leftOutAnnotationTracks.map(\.name))"
        )
    }

    // MARK: - Fixture

    private func reference(_ bundle: URL) throws -> ReferenceBundle {
        ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle))
    }

    /// An index whose last `buildIndex` read a bundle with two tracks, the second of which has no database.
    private func indexThatBuiltABundleLeavingOutEnhancers() throws -> AnnotationSearchIndex {
        let first = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "First", trackNames: ["Genes", "Enhancers"], openedCount: 1
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: try reference(first), chromosomes: [])
        XCTAssertEqual(
            index.leftOutAnnotationTracks.map(\.name), ["Enhancers"], "Precondition: the first build leaves Enhancers out."
        )
        return index
    }
}
