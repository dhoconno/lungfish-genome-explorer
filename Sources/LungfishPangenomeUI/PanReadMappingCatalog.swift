// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// What the catalog needs from a saved mapping, so the linking rules can be
/// tested without writing a real record.
package protocol PanReadMappingLinkable: Sendable {
    var graphSHA256: String { get }
    var createdAt: Date { get }
}

extension PanReadMappingRecord: PanReadMappingLinkable {}

/// Finds saved read mappings for one graph. It lists the immediate, visible,
/// real folders under `project/Analyses` whose names start with `Pangenome-`,
/// and reads only each folder's small summary record. It never follows a
/// symbolic link and never opens `alignments.gaf`.
package enum PanReadMappingCatalog {
    package static let prefix = "Pangenome-"
    package static let files = ["mapping.json", "alignments.gaf", "evidence.tsv"]

    package struct Entry<Record: PanReadMappingLinkable>: Sendable, Identifiable {
        package var id: URL { folder }
        package let folder: URL
        package let record: Record
        /// Which expected files the folder held when it was listed.
        package let files: [Presence]
    }

    package struct Presence: Sendable, Equatable {
        package let name: String
        package let present: Bool
    }

    package struct Unreadable: Sendable, Equatable, Identifiable {
        package var id: URL { folder }
        package let folder: URL
        package let reason: String
    }

    package struct Listing<Record: PanReadMappingLinkable>: Sendable {
        /// Results for this graph, newest first.
        package var entries: [Entry<Record>] = []
        /// Results whose record names another graph. They stay out of the list.
        package var otherGraphs = 0
        package var unreadable: [Unreadable] = []
        package init() {}
    }

    /// The candidate folders, in name order. Returns none when `Analyses` is
    /// missing, is not a folder or is itself a symbolic link.
    package static func folders(in project: URL) throws -> [URL] {
        let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey]
        guard let top = try? analyses.resourceValues(forKeys: keys),
              top.isDirectory == true, top.isSymbolicLink != true else { return [] }
        let children = try FileManager.default.contentsOfDirectory(
            at: analyses, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var found = [URL]()
        for (i, child) in children.enumerated() {
            if i.isMultiple(of: 64) { try Task.checkCancellation() }
            let name = child.lastPathComponent
            guard name.hasPrefix(prefix), !name.hasPrefix(".") else { continue }
            let values = try child.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isDirectory == true, values.isHidden != true else { continue }
            found.append(child)
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Reads each candidate's record with `load` and keeps those made from the graph with `digest`.
    package static func list<Record>(in project: URL, digest: String,
                                     load: (URL) throws -> Record) throws -> Listing<Record> {
        var listing = Listing<Record>()
        for folder in try folders(in: project) {
            try Task.checkCancellation()
            do {
                let record = try load(folder)
                if record.graphSHA256.caseInsensitiveCompare(digest) == .orderedSame {
                    let mapping = record as? PanReadMappingRecord
                    let indexed = mapping?.pileupIndexed ?? (mapping?.omittedUnmapped != nil)
                    listing.entries.append(Entry(folder: folder, record: record, files: presence(in: folder, indexed: indexed)))
                } else {
                    listing.otherGraphs += 1
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                listing.unreadable.append(Unreadable(folder: folder, reason: error.localizedDescription))
            }
        }
        listing.entries.sort {
            $0.record.createdAt == $1.record.createdAt
                ? $0.folder.lastPathComponent > $1.folder.lastPathComponent
                : $0.record.createdAt > $1.record.createdAt
        }
        return listing
    }

    /// Which expected files the folder holds. Checks names only and opens nothing.
    package static func presence(in folder: URL, indexed: Bool = false) -> [Presence] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        // A full GAF can have an optional display index. Mapped-only results require one.
        let expected = (indexed || names.contains("pileup.bin")) ? files + ["pileup.bin"] : files
        return expected.map { Presence(name: $0, present: names.contains($0)) }
            + [Presence(name: "provenance", present: names.contains { $0.localizedCaseInsensitiveContains("provenance") })]
    }
}

/// The mapping results the viewer shows for one GBZ graph.
@MainActor @Observable
package final class PanReadMappingState {
    package enum Screen: Hashable { case graph, mappings }

    var alignments = false
    var pileup = PanPileupState()
    package var screen = Screen.graph
    package var listing = PanReadMappingCatalog.Listing<PanReadMappingRecord>()
    package var selected: URL? {
        didSet {
            if selected != oldValue { pileup = pileup.forNextResult() }
        }
    }
    package var loading = false
    /// The last scan failure, shown in place of the list.
    package var failure: String?
    var task: Task<Void, Never>?

    package init() {}

    package var selection: PanReadMappingCatalog.Entry<PanReadMappingRecord>? {
        listing.entries.first { $0.folder == selected } ?? listing.entries.first
    }

    func reload(project: URL, digest: String) {
        task?.cancel()
        loading = true
        task = Task { [weak self] in
            do {
                let listing = try await Self.scan(project: project, digest: digest)
                guard let self, !Task.isCancelled else { return }
                self.pileup = self.pileup.forNextResult()
                self.listing = listing
                self.failure = nil
                if let selected = self.selected, !listing.entries.contains(where: { $0.folder == selected }) {
                    self.selected = nil
                }
                self.loading = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.failure = "Could not list the Analyses folder. \(error.localizedDescription)"
                self.loading = false
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        loading = false
    }

    @concurrent private static func scan(project: URL, digest: String) async throws
        -> PanReadMappingCatalog.Listing<PanReadMappingRecord> {
        try PanReadMappingCatalog.list(in: project, digest: digest) { try PanReadMappingRecord.load(from: $0) }
    }
}
