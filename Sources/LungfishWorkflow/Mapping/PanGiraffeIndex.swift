// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO

/// A complete set travels with the project. Publish all three files together only on success.
struct PanGiraffeIndex {
    struct Manifest: Codable, Equatable {
        let graphSHA256: String
        let vgVersion: String
        let presetGroup: String
        let files: [String: String]
    }
    let graph: String
    let tool: String
    let group: String
    let destination: URL
    let reused: Bool
    let prefix: URL
    var manifest: URL { destination.appendingPathComponent("index.json") }
    var filenames: [String] { ["graph.dist", "graph.\(group).withzip.min", "graph.\(group).zipcodes"] }

    static func folder(graph: String, long: Bool, parent: URL) -> URL {
        let group = long ? "longread" : "shortread"
        return parent.appendingPathComponent(".vg-1.79.0-\(graph)-\(group)", isDirectory: true)
    }

    init(graph: String, tool: String, long: Bool, parent: URL, scratch: URL) throws {
        self.graph = graph
        self.tool = tool
        group = long ? "longread" : "shortread"
        destination = Self.folder(graph: graph, long: long, parent: parent)
        reused = FileManager.default.fileExists(atPath: destination.path)
        let directory = reused ? destination : scratch.appendingPathComponent("index", isDirectory: true)
        prefix = directory.appendingPathComponent("graph")
        if reused {
            try verify()
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
    }

    /// vg 1.79 preallocates its default short-read table before inserting
    /// occurrences. Use the smaller two-word zipcode payload, ignoring the
    /// optional path word, distance data, GBWT and temporary allocations.
    /// This is a lower estimate for a fresh default build, not a peak forecast.
    static func checkShortReadBuild(bases: Int, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) throws {
        let keys = floor(Double(bases) * (2.0 / 12.0) * 0.8)
        var cells = 1024.0
        while cells * 0.77 < keys { cells *= 2 }
        let minimum = 32 * cells + 2 * Double(bases)
        if minimum > Double(memory) {
            let gib = Double(1 << 30)
            throw PanError(
                "Estimated memory for short-read indexing is at least \(Int(ceil(minimum / gib))) GiB. "
                + "This Mac has \(Int(Double(memory) / gib)) GiB. Use a larger machine for whole-graph mapping."
            )
        }
    }

    private func check(_ url: URL, type: FileAttributeType, limit: Int = Int.max) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == type,
              type == .typeDirectory || (1...limit).contains((attrs[.size] as? NSNumber)?.intValue ?? 0) else {
            throw PanError("Missing or unsafe Giraffe index at \(url.path).")
        }
    }

    private func snapshot(in directory: URL) throws -> Manifest {
        var files = [String: String]()
        for name in filenames {
            let url = directory.appendingPathComponent(name)
            try check(url, type: .typeRegular)
            files[name] = try PangenomeReadMapping.hash(url)
        }
        return Manifest(graphSHA256: graph, vgVersion: "1.79.0", presetGroup: group, files: files)
    }

    private func verify() throws {
        try check(destination, type: .typeDirectory)
        try check(manifest, type: .typeRegular, limit: 8192)
        let saved = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifest))
        guard try saved == snapshot(in: destination) else {
            throw PanError("The Giraffe index changed. Move \(destination.path) aside and map again to rebuild it.")
        }
    }

    func publish() throws {
        guard !reused else { return }
        let directory = prefix.deletingLastPathComponent()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(snapshot(in: directory)).write(to: directory.appendingPathComponent("index.json"))
        do {
            try PangenomeReadMapping.publish(directory, as: destination)
        } catch let error as POSIXError where error.code == .EEXIST {
            try verify()
        }
    }
}
