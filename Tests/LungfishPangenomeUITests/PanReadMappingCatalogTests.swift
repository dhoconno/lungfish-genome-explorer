// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

/// Synthetic folders only. The loader stands in for PanReadMappingRecord.load,
/// so the rules for finding and linking results are tested on their own.
struct PanReadMappingCatalogTests {
    private struct Fake: PanReadMappingLinkable, Equatable {
        let graphSHA256: String
        let createdAt: Date
    }

    private final class Scratch {
        let root: URL
        let project: URL
        var analyses: URL { project.appendingPathComponent("Analyses", isDirectory: true) }
        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("PanReadMappingCatalogTests-" + UUID().uuidString, isDirectory: true)
            project = root.appendingPathComponent("Example.lungfish", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        @discardableResult
        func folder(_ name: String, files: [String] = PanReadMappingCatalog.files + ["run.lungfish-provenance.json"]) throws -> URL {
            let url = analyses.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for file in files { try Data().write(to: url.appendingPathComponent(file)) }
            return url
        }
    }

    @Test func onlyVisibleRealImmediateFoldersWithThePrefixAreListed() throws {
        let scratch = try Scratch()
        try scratch.folder("Pangenome-b")
        try scratch.folder("Pangenome-a")
        try scratch.folder("Mapping-1")
        try scratch.folder(".Pangenome-hidden")
        try scratch.folder("Other/Pangenome-nested")
        try Data().write(to: scratch.analyses.appendingPathComponent("Pangenome-file"))
        let away = scratch.root.appendingPathComponent("Away/Pangenome-linked", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: scratch.analyses.appendingPathComponent("Pangenome-linked"), withDestinationURL: away)

        let names = try PanReadMappingCatalog.folders(in: scratch.project).map(\.lastPathComponent)
        #expect(names == ["Pangenome-a", "Pangenome-b"])
    }

    @Test func missingOrLinkedAnalysesFolderListsNothing() throws {
        let scratch = try Scratch()
        #expect(try PanReadMappingCatalog.folders(in: scratch.project).isEmpty)

        let real = scratch.root.appendingPathComponent("RealAnalyses", isDirectory: true)
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Pangenome-x"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: scratch.analyses, withDestinationURL: real)
        #expect(try PanReadMappingCatalog.folders(in: scratch.project).isEmpty)
    }

    @Test func resultsAreLinkedByGraphDigestAndListedNewestFirst() throws {
        let scratch = try Scratch()
        let old = try scratch.folder("Pangenome-old")
        let new = try scratch.folder("Pangenome-new")
        let other = try scratch.folder("Pangenome-other")
        let broken = try scratch.folder("Pangenome-broken")
        // Keyed by name: the listing may spell the temporary folder's path differently.
        let records: [String: Fake] = [
            old.lastPathComponent: Fake(graphSHA256: "ABC123", createdAt: Date(timeIntervalSince1970: 1_000)),
            new.lastPathComponent: Fake(graphSHA256: "abc123", createdAt: Date(timeIntervalSince1970: 2_000)),
            other.lastPathComponent: Fake(graphSHA256: "fff000", createdAt: Date(timeIntervalSince1970: 3_000)),
        ]
        var asked = [String]()
        let listing = try PanReadMappingCatalog.list(in: scratch.project, digest: "abc123") { folder in
            asked.append(folder.lastPathComponent)
            guard let record = records[folder.lastPathComponent] else { throw PanError("mapping.json has schema version 9.") }
            return record
        }
        #expect(listing.entries.map(\.folder.lastPathComponent) == ["Pangenome-new", "Pangenome-old"])
        #expect(listing.otherGraphs == 1)
        #expect(listing.unreadable.map(\.folder.lastPathComponent) == [broken.lastPathComponent])
        #expect(listing.unreadable.first?.reason == "mapping.json has schema version 9.")
        #expect(asked.sorted() == ["Pangenome-broken", "Pangenome-new", "Pangenome-old", "Pangenome-other"])
    }

    @Test func filePresenceIsReportedByNameWithoutOpeningFiles() throws {
        let scratch = try Scratch()
        let folder = try scratch.folder("Pangenome-partial", files: ["mapping.json", "evidence.tsv"])
        let listing = try PanReadMappingCatalog.list(in: scratch.project, digest: "d") { _ in
            Fake(graphSHA256: "d", createdAt: .now)
        }
        let files = try #require(listing.entries.first { $0.folder.lastPathComponent == folder.lastPathComponent }).files
        #expect(files.map(\.name) == ["mapping.json", "alignments.gaf", "evidence.tsv", "provenance"])
        #expect(files.map(\.present) == [true, false, true, false])
    }

    @Test func optionalIndexAppearsForFullGAFAndRequiredMissingIndexIsReported() throws {
        let scratch = try Scratch()
        let full = try scratch.folder("Pangenome-full", files: ["alignments.gaf", "pileup.bin"])
        let missing = try scratch.folder("Pangenome-mapped", files: ["alignments.gaf"])
        let index = PanReadMappingCatalog.presence(in: full).first { $0.name == "pileup.bin" }
        #expect(index?.present == true)
        let absent = PanReadMappingCatalog.presence(in: missing, indexed: true).first { $0.name == "pileup.bin" }
        #expect(absent?.present == false)
    }

    @Test func cancellationStopsTheScanInsteadOfMarkingFoldersUnreadable() throws {
        let scratch = try Scratch()
        try scratch.folder("Pangenome-a")
        #expect(throws: CancellationError.self) {
            _ = try PanReadMappingCatalog.list(in: scratch.project, digest: "d") { _ -> Fake in
                throw CancellationError()
            }
        }
    }
}
