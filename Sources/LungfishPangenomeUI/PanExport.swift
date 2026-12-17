// SPDX-License-Identifier: MIT
import Foundation
import CryptoKit
import LungfishIO
import LungfishCore
import LungfishWorkflow

enum PanExport: String, Sendable {
    case project, original, segment, path, matching, visits, graph, matrix

    func filename(_ doc: PanDocument) -> String {
        let base = doc.sourceName as NSString
        let file = ["gz", "bgz"].contains(base.pathExtension.lowercased()) ? base.deletingPathExtension : doc.sourceName
        let stem = (file as NSString).deletingPathExtension
        switch self {
        case .project: return stem + ".lungfishpan"
        case .original: return doc.sourceName
        case .segment: return stem + "-segment.fa"
        case .path: return stem + "-path.fa"
        case .matching: return stem + "-matching.fa"
        case .visits: return stem + "-visits.tsv"
        case .graph: return stem + "-local.svg"
        case .matrix: return stem + "-filtered.Rtab"
        }
    }

    func write(_ doc: PanDocument, _ state: PanDocument.Session, to url: URL) throws {
        guard self != .project else { throw PanError("Use Save to create a portable project.") }
        let clock = ProvenanceRunClock()
        let source = doc.location.resolvingSymlinksInPath().standardizedFileURL
        for output in [url, ProvenanceRecorder.fileSidecarURL(for: url)] {
            guard source != output.resolvingSymlinksInPath().standardizedFileURL else {
                throw PanError("Use a new filename to preserve the open input.")
            }
        }
        if !doc.isProject {
            guard let file = try? FileHandle(forReadingFrom: source) else {
                throw PanError("Source unavailable. Save a portable project first, then export from it.")
            }
            defer { try? file.close() }
            var hash = SHA256()
            var size = 0
            while let block = try file.read(upToCount: 1 << 20), !block.isEmpty {
                try Task.checkCancellation()
                size += block.count
                if size > doc.source.count { break }
                hash.update(data: block)
            }
            guard size == doc.source.count,
                  hash.finalize().map({ String(format: "%02x", $0) }).joined() == doc.digest else {
                throw PanError("The source has changed. Reopen it or save this snapshot as a portable project first.")
            }
        }
        var settings = state
        settings.bookmarks = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(settings), as: UTF8.self)
        let format: FileFormat = switch self {
        case .segment, .path, .matching: .fasta
        case .visits: FileFormat(rawValue: "tsv")
        case .graph: FileFormat(rawValue: "svg")
        case .matrix: FileFormat(rawValue: "rtab")
        default: .unknown
        }
        let tool = LungfishAppIdentity.recordedToolName
        let request = ScientificFileExportProvenance.Request(
            workflowName: "Pangenome Explorer export", toolName: tool,
            toolKind: LungfishAppIdentity.recordedToolKind, sourceURLs: [source],
            outputURL: url, outputFormat: format, argv: [tool, "Pangenome Explorer", rawValue],
            explicitOptions: ["sourceName": .string(doc.sourceName), "sourceSHA256": .string(doc.digest),
                              "export": .string(rawValue), "settings": .string(json)], runClock: clock)
        try ScientificFileExportProvenance.writeAtomically(request) { staged in
            let data = try bytes(doc, state)
            try Task.checkCancellation()
            try data.write(to: staged, options: .withoutOverwriting)
            try Task.checkCancellation()
        }
    }

    func bytes(_ doc: PanDocument, _ state: PanDocument.Session) throws -> Data {
        if case .gbz = doc.content { throw PanError("Keep the entire GBZ bundle to preserve the index.") }
        if case .cohort = doc.content { throw PanError("Keep the complete bundle to preserve cohort data.") }
        if self == .project { return try doc.portable(state) }
        if self == .original { return doc.source }
        if case .matrix(let table) = doc.content, self == .matrix {
            let filtered = try FamilyQuery(state).filter(table)
            return try Data(table.export(rows: filtered.rows, columns: filtered.columns).utf8)
        }
        guard case .graph(let graph) = doc.content, let selection = state.selection,
              graph.accepts(selection) else { throw PanError("Select a graph item first.") }
        let text: String
        switch self {
        case .segment: text = try graph.segmentFASTA(selection)
        case .path: text = try graph.pathFASTA(selection)
        case .matching:
            var fasta = Data()
            var previous: Int?
            for hit in graph.support(selection) where previous != hit.pathIndex {
                try Task.checkCancellation()
                let path = graph.paths[hit.pathIndex]
                guard let length = path.length, path.issue == nil else {
                    throw PanError(path.issue ?? "One or more matching paths cannot be reconstructed.")
                }
                guard length <= (128 << 20) - fasta.count - path.id.utf8.count - 32 else {
                    throw PanError("Matching paths exceed 128 MB. Export visits or a single anchor instead.")
                }
                let anchor = PanSelection(pathIndex: hit.pathIndex, stepIndex: hit.stepIndex,
                                          segmentID: selection.segmentID, reverse: selection.reverse)
                fasta.append(contentsOf: try graph.pathFASTA(anchor).utf8)
                previous = hit.pathIndex
            }
            guard !fasta.isEmpty else { throw PanError("No recorded path matches this selection.") }
            return fasta
        case .visits: text = try graph.evidenceTSV(selection)
        case .graph: text = svg(graph, selection)
        default: throw PanError("Choose a supported export format.")
        }
        return Data(text.utf8)
    }

    private func svg(_ graph: GFAGraph, _ selected: PanSelection) -> String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let focus = graph.focus(selected)
        let local = PangenomeGraphSnapshot.neighborhood(graph, selected)
        let endpoints = local.incoming.map { (incoming: true, link: $0) }
            + local.outgoing.map { (incoming: false, link: $0) }
        let h = max(230, 140 + endpoints.count * 50)
        let mid = h / 2 + 20
        let caption = local.clipped ? "100 records plus anchor continuation · clipped" : "Incident records"
        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 980 \(h)" font-family="Helvetica, sans-serif" font-size="15" fill="#222">
        <rect width="980" height="\(h)" fill="white"/>
        <text x="22" y="32" font-size="21">Local graph · \(escape(focus.label))</text>
        <text x="22" y="58">\(caption) · left to right · dashed jumps · schematic, not to scale</text>
        """
        for (i, end) in endpoints.enumerated() {
            let y = 100 + i * 50
            let x = end.incoming ? 250 : 730
            let side = end.incoming ? "end" : "start"
            let active = !end.incoming && !end.link.jump && end.link.endpoint == selected.branch
            let stroke = active ? "#bd4c00" : "#527779"
            let dash = end.link.jump ? "7 6" : "none"
            let detail = end.link.jump ? "jump " : ""
            let label = escape(end.link.endpoint.label + " · " + detail + end.link.overlap)
            svg += """
            <path d="M \(x) \(y) L 490 \(mid)" stroke="\(stroke)" stroke-width="\(active ? 4 : 2)" stroke-dasharray="\(dash)"/>
            <text text-anchor="\(side)" x="\(x + (end.incoming ? -8 : 8))" y="\(y + 5)">\(label)</text>
            """
        }
        svg += """
        <rect x="370" y="\(mid - 24)" rx="10" width="240" height="48" fill="#e1f1ef" stroke="#527779"/>
        <text text-anchor="middle" x="490" y="\(mid + 6)">\(escape(focus.label))</text></svg>
        """
        return svg
    }
}
