// AnnotationDrawerBundleFixture.swift - A small reference bundle whose annotation tracks are present or missing
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6. The tests of the annotation drawer's foot line, of the left-out tracks of the search index and
// of the annotation export's words all need a bundle that lists several annotation tracks and has the database of only
// some of them. This builds it in a scratch folder, as `AnnotationDrawerFootLineBoundsTests` does for its own cases.

import Foundation
import LungfishCore
import LungfishIO

enum AnnotationDrawerBundleFixture {
    /// A one-chromosome bundle that lists one track for each name, with the ids `track-0`, `track-1` and so on. The first
    /// `openedCount` tracks have an annotation database with two rows, and the rest name a database file that is not there.
    static func makeBundle(in scratch: URL, named name: String, trackNames: [String], openedCount: Int) throws -> URL {
        let fileManager = FileManager.default
        let bundle = scratch.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        for member in ["genome", "annotations"] {
            try fileManager.createDirectory(at: bundle.appendingPathComponent(member, isDirectory: true), withIntermediateDirectories: true)
        }
        let bases = String(repeating: "ACGTTGCAAC", count: 300)
        let lines = stride(from: 0, to: bases.count, by: 60).map { start -> String in
            let from = bases.index(bases.startIndex, offsetBy: start)
            return String(bases[from..<bases.index(from, offsetBy: min(60, bases.count - start))])
        }
        try (">chr1\n" + lines.joined(separator: "\n") + "\n")
            .write(to: bundle.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t3000\t6\t60\t61\n"
            .write(to: bundle.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        for number in 0..<openedCount {
            let bed = scratch.appendingPathComponent("track-\(number)-\(UUID().uuidString).bed")
            let records = (0..<2).map { "chr1\t\(1_000 + $0 * 300)\t\(1_200 + $0 * 300)\tgene-\($0)\t0\t+\n" }
            try records.joined().write(to: bed, atomically: true, encoding: .utf8)
            _ = try AnnotationDatabase.createFromBED(
                bedURL: bed, outputURL: bundle.appendingPathComponent("annotations/track-\(number).db")
            )
            try fileManager.removeItem(at: bed)
        }
        let tracks = trackNames.enumerated().map { number, trackName in
            AnnotationTrackInfo(
                id: "track-\(number)", name: trackName,
                path: "annotations/track-\(number).bb", databasePath: "annotations/track-\(number).db"
            )
        }
        try BundleManifest(
            name: name,
            identifier: "org.lungfish.test.drawer-fixture.\(UUID().uuidString)",
            source: SourceInfo(organism: "Test organism", assembly: "fixture"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 3000,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 3000, offset: 6, lineBases: 60, lineWidth: 61)]
            ),
            annotations: tracks,
            variants: [],
            tracks: [],
            recordStore: nil
        ).save(to: bundle)
        return bundle
    }
}
