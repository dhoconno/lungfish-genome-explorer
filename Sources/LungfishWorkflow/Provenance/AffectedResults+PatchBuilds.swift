// AffectedResults+PatchBuilds.swift - The patch builds of the Affected Results table
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    /// A patch build: stamped on a patch branch of an older release, so its number says nothing of the fixes between that
    /// release and itself. It holds every fix of the release it patches (`base`) and the fixes of the rows it `carries`, by
    /// backlog id, and no other.
    public struct PatchBuild: Equatable, Sendable {
        public let build: Int
        public let base: Int
        public let carries: [String]
        /// The version the patch's build is stamped with, which no other build carries, so a record that names only this
        /// version names this build (AFFECTED-STAMP-NO-BUILD-NUMBER).
        public let version: String?

        init(build: Int, base: Int, carries: [String], version: String? = nil) {
            self.build = build
            self.base = base
            self.carries = carries
            self.version = version
        }
    }

    /// Every patch build, each with the rows it carries (BIO-ROUTES-4 item 6, FIX-ROUTES-5). Stable 2026.11.14 is build
    /// 13927 of a patch branch of v2026.11.7 (12972). `git log v2026.11.7..v2026.11.14` holds twelve commits, and one is a
    /// result fix: the port `bbfe6550d` of DEMUX-SHARED-NAME-GZIP, with its red test `83741bccd`. The others are the TOOL
    /// commits of the patch mode and its notes, so no other row's fix is in the patch, and a row of 12972 holds 13927.
    public static let patchBuilds: [PatchBuild] = [
        .init(build: 13927, base: 12972, carries: ["DEMUX-SHARED-NAME-GZIP"], version: "2026.11.14"),
    ]

    /// The build a row of `backlogID` reads `build` as: the base of a patch build the row's fix is not in, else `build`.
    static func build(_ build: Int, readFor backlogID: String) -> Int {
        guard let patch = patchBuilds.first(where: { $0.build == build }), !patch.carries.contains(backlogID) else { return build }
        return patch.base
    }
}

// MARK: - A candidate packaged before a fix

extension AffectedResults {
    /// The build of each row's fix commit, which is `git rev-list --count <fixCommit>`, the number `release.py` stamps on a build
    /// packaged from it, and so the first build that holds the fix (AFFECTED-TABLE-BUILD-GAPS). A row's `lastBuild` is the newest
    /// published build that lacks the fix, so a candidate that was packaged after it and before this build, and never
    /// published, lacks the fix too. A fix commit with no entry leaves its row at `lastBuild` alone, as every row of
    /// `lastBuild` 14072 and later does for now, since the tests of those rows pin the build after `lastBuild` as not held.
    static let fixCommitBuilds: [String: Int] = [
        "c7e9e3bb3": 12523, "734e00d5a": 13048, "a77b7dd43": 12954, "e9a83bb94": 13712, "25a9357f6": 12486,
        "14c18d52c": 12288,
        "b3471bc21": 12105, "ede56dffd": 12473, "fd48a7c29": 12493, "21f9d9b3b": 12445, "1259d57d7": 12259,
        "f8dcd190e": 12718, "f3f9bc09e": 12126, "04aea4b3b": 11681, "a8274f7f1": 11623, "bd429ad8f": 11821,
        "035372991": 11949, "62f06f7d2": 11964, "0721d9182": 12265, "3c943cb8a": 13726, "622463625": 12017,
        "21f491b8e": 13038, "8739d18dd": 5524, "3b0f0c233": 13087, "4bf400438": 13707, "c86b0c2d2": 13071,
        "3d75f96a4": 13076, "1cf7f7b28": 13092, "c4e2d9908": 13154, "dbadae4f5": 13147, "367ba1fed": 13099,
        "f0103d9f4": 13734, "50f30d4e3": 13778, "713276a94": 13781, "95021de8b": 13789, "ce890d4a4": 13912,
        "794ae5bff": 13915, "eba5464b1": 13751,
    ]

    /// Whether `build` is neither the build of a published release nor a patch build, so it names a candidate.
    static func isAnUnpublishedCandidate(_ build: Int) -> Bool {
        !publishedReleases.contains { $0.build == build } && !patchBuilds.contains { $0.build == build }
    }
}

extension AffectedResultRow {
    /// Whether a record of `build` may hold the defect, which is ``holds(build:)`` and also a candidate packaged after `lastBuild`
    /// and before the build of the fix commit (``AffectedResults/fixCommitBuilds``). A published build after `lastBuild`
    /// holds the fix, so the candidate rule never reaches one.
    func mayHold(build: Int) -> Bool {
        if holds(build: build) { return true }
        guard let fix = AffectedResults.fixCommitBuilds[fixCommit], build > lastBuild, build < fix, build >= (firstBuild ?? 0) else {
            return false
        }
        return AffectedResults.isAnUnpublishedCandidate(build)
    }
}
