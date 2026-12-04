// AffectedResults+DemultiplexReadNames.swift - Whether an Exact Bare record searched for barcodes that sat in the read names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults {
    /// Whether a `lungfish fastq demultiplex` record is an Exact Bare Barcode run whose input's read names carry two or more
    /// of the kit's barcodes, a run that searched the read sequences for barcodes that sat in the names
    /// (DEMUX-EXACT-BARE-NO-FLOOR, BIO-DEMUX-THREE item 11). Every record of the engine names it as `engine: "exact-bare"`
    /// since its landing in 4389cd101, and the input and the kit beside it. Records since 9ad886777 also say
    /// `chanceCheck: "none"`.
    ///
    /// The names decide: the first read names of the input the record names (the primary FASTQ of a bundle), counted against
    /// the kit the record names by the route owner's rule (`DemultiplexSearchRouteOwner.presentBarcodes(of:inProbed:)`). The
    /// kit is the built-in kit of that id or the definition file the run keeps in its result folder. A record whose input
    /// or definition cannot be read has no names to count, and then only its `optIn` decides, since preflight refuses a run
    /// on such names without it. `optIn` is the flag as the person gave it, so it never overrules names that can be read.
    /// It reads files, so the Inspector's lookup runs it off the main actor. With `recordFolder`, the folder that holds the
    /// record now, the definition is read first as the run's kept copy there (``keptCopy(of:_:in:)``), so a moved project
    /// still names it (AFFECTED-NARROWER-DEMUX-KIND-BY-ABSOLUTE-PATH). The input is read first where it sits now beside the
    /// record (``inputBesideRecord(_:_:in:)``), then at its recorded path.
    static func searchedReadNameBarcodesWithExactBare(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        guard options["engine"] == .string(DemultiplexEngine.exactBareBarcode.rawValue) else { return false }
        return exactBareNamesCarryTheKitsBarcodes(options, recordFolder: recordFolder) ?? (options["optIn"] == .boolean(true))
    }

    /// Whether the first read names of the input `options` name carry two or more barcodes of the kit `options` name, or nil
    /// when the input, the kit or the definition cannot be read.
    private static func exactBareNamesCarryTheKitsBarcodes(_ options: [String: ParameterValue], recordFolder: URL?) -> Bool? {
        let inputPath: String
        switch options["input"] {
        case .file(let url)?: inputPath = url.path
        case .string(let path)?: inputPath = path
        default: return nil
        }
        guard case .string(let named)? = options["kit"] else { return nil }
        let kit: BarcodeKitDefinition
        if let builtIn = BarcodeKitRegistry.kit(byID: named) {
            kit = builtIn
        } else {
            let url = URL(fileURLWithPath: named)
            guard let data = keptCopy(of: url, options, in: recordFolder) ?? (try? Data(contentsOf: url)),
                  let loaded = try? BarcodeKitRegistry.loadCustomKit(data: data, name: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            kit = loaded
        }
        var input = inputBesideRecord(inputPath, options, in: recordFolder) ?? URL(fileURLWithPath: inputPath)
        if FASTQBundle.isBundleURL(input) { input = FASTQBundle.resolvePrimaryFASTQURL(for: input) ?? input }
        guard FileManager.default.fileExists(atPath: input.path),
              let headers = try? FASTQReadLayoutClassifier.readHeaders(
                from: input, limit: DemultiplexSearchRouteOwner.readOnCount
              ).headers
        else { return nil }
        // A header line holds the name and its comment as the FASTQ reader splits them, at the first space or tab.
        let names = headers.map { header -> FASTQReadNameIndex in
            let parts = header.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count > 1 else { return FASTQReadNameIndex(rawName: header) }
            return FASTQReadNameIndex(rawName: "\(parts[0]) \(parts[1].drop { $0 == " " || $0 == "\t" })")
        }
        return DemultiplexSearchRouteOwner.presentBarcodes(of: kit, inProbed: names) >= 2
    }

    /// The input at `path` as it sits now beside `recordFolder`, the folder that holds the record and so the recorded
    /// `output` (`lungfish fastq demultiplex` writes its record there), or nil when nothing sits there. A run folder made
    /// outside a `.lungfish` project keeps absolute paths that no reader rewrites, so once it moves its input is found by
    /// climbing from the folder once for each `output` component past the part the two paths share, then naming the
    /// input's components past it (AFFECTED-EXACT-BARE-NAMES-INPUT-BY-ABSOLUTE-PATH). Paths that share only `/` give nil.
    private static func inputBesideRecord(_ path: String, _ options: [String: ParameterValue], in recordFolder: URL?) -> URL? {
        let output: URL
        switch options["output"] {
        case .file(let named)?: output = named
        case .string(let named)?: output = URL(fileURLWithPath: named)
        default: return nil
        }
        guard var mapped = recordFolder?.standardizedFileURL else { return nil }
        let outputParts = output.standardizedFileURL.pathComponents
        let inputParts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let shared = zip(outputParts, inputParts).prefix { $0 == $1 }.count
        guard shared > 1 else { return nil }
        for _ in shared..<outputParts.count { mapped.deleteLastPathComponent() }
        for part in inputParts[shared...] { mapped.appendPathComponent(part) }
        return FileManager.default.fileExists(atPath: mapped.path) ? mapped : nil
    }
}
