// SequenceExtractionTrackCopyFailureTests+CopyFailureWords.swift - A track whose copy fails is not called unreadable
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-COPY-FAIL-WORDS-NONNEWER (S3, backlog-zero X6-7). A database that opened and whose copy into the new bundle then
// failed, for a reason other than a newer schema, was called unreadable ("is missing or cannot be read") and the person
// was sent to import the annotations or the variants again, which brings nothing back, since the database is fine. The
// words now say the track could not be copied into this bundle, give the reason the copy failed with, and say to extract
// again. A database that does not open keeps its words. Each case copies a track whose id is longer than a file name can
// be, so the copy throws while the track's own database opens (`unwritableTrackID`).

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension SequenceExtractionTrackCopyFailureTests {
    /// A variant track whose copy fails says it could not be copied, with the reason, and to extract again. The line on
    /// standard error says it too.
    func testAVariantTrackWhoseCopyFailsSaysItCouldNotBeCopiedWithTheReasonAndToExtractAgain() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let failing = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
            .init(id: Self.unwritableTrackID, name: "calls b", databaseURL: failing, variantType: .snp),
        ])

        let words = closingWords(of: run)
        XCTAssertTrue(
            words.hasPrefix(
                "Bundle ready. 1 variant track is not in this bundle, because its variant database could not be copied "
                    + "into this bundle: calls b ("),
            words)
        XCTAssertTrue(words.contains("unable to open database file"), "the words give the reason the copy failed with. \(words)")
        XCTAssertTrue(words.hasSuffix("). Extract again."), words)
        XCTAssertFalse(words.contains("import"), "a database that opened is not sent to import again. \(words)")
        XCTAssertFalse(words.contains("missing or cannot be read"), words)
        let line = try XCTUnwrap(run.leftOut.first).line(notIn: "bundle")
        XCTAssertTrue(
            line.hasPrefix("calls b: its variant database could not be copied into this bundle ("), line)
        XCTAssertTrue(line.hasSuffix("), so its variants are not in this bundle."), line)
    }

    /// An annotation track whose copy fails says the same in the annotation words.
    func testAnAnnotationTrackWhoseCopyFailsSaysItCouldNotBeCopiedAndToExtractAgain() async throws {
        let healthy = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let failing = try makeSourceDatabase(name: "genes-b", gene: "geneB", start: 12, end: 24)

        let run = try await extractWholeContig(keeping: [
            .init(id: "track-a", name: "genes a", databaseURL: healthy, annotationType: .gene),
            .init(id: Self.unwritableTrackID, name: "genes b", databaseURL: failing, annotationType: .gene),
        ])

        let words = closingWords(of: run)
        XCTAssertTrue(
            words.hasPrefix(
                "Bundle ready. 1 annotation track is not in this bundle, because its annotation database could not be "
                    + "copied into this bundle: genes b ("),
            words)
        XCTAssertTrue(words.hasSuffix("). Extract again."), words)
        XCTAssertFalse(words.contains("import"), words)
        XCTAssertFalse(words.contains("missing or cannot be read"), words)
    }

    /// A track whose database is missing, which needs the person to import it again, and a track whose copy failed, which
    /// needs only another extraction, are told apart in one sentence, and the sentence ends on the one step they share.
    func testAMissingDatabaseAndAFailedCopyKeepTheirOwnWordsInOneSentence() async throws {
        let failing = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await extractWholeContig(
            keeping: [
                .init(id: "track-m", name: "genes m", databaseURL: root.appendingPathComponent("gone.db"), annotationType: .gene),
            ],
            keepingVariants: [
                .init(id: Self.unwritableTrackID, name: "calls b", databaseURL: failing, variantType: .snp),
            ])

        let words = closingWords(of: run)
        XCTAssertTrue(
            words.hasPrefix(
                "Bundle ready. 1 annotation track is not in this bundle, because its annotation database is missing or "
                    + "cannot be read: genes m. Reopen the bundle, and if this repeats, import those annotations again. "
                    + "1 variant track is not in this bundle, because its variant database could not be copied into this "
                    + "bundle: calls b ("),
            words)
        XCTAssertTrue(words.hasSuffix("). Then extract again."), words)
    }

    /// A variant database that does not open is not a copy that failed, so it keeps the words of a database that cannot be
    /// read. This guard passes at the base.
    func testAVariantDatabaseThatDoesNotOpenStillSaysItCannotBeRead() async throws {
        let notADatabase = root.appendingPathComponent("calls-x.db")
        try Data("this is not a database".utf8).write(to: notADatabase)

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-vx", name: "calls x", databaseURL: notADatabase, variantType: .snp),
        ])

        XCTAssertEqual(
            closingWords(of: run),
            "Bundle ready. 1 variant track is not in this bundle, because its variant database is missing or cannot be read: "
                + "calls x. Reopen the bundle, and if this repeats, import those variants again. Then extract again.")
    }
}
