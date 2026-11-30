// FASTQDemultiplexChanceNotice+Floor.swift - The floor's chance line in the window
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension FASTQDemultiplexChanceNotice {
    /// The line under the row's name when barcodes sit within the floor's chance, which starts with the cause.
    static let floorRowPrefix = "Some barcodes could be chance matches. "

    /// The one warning a finished run's Operations row carries, with the line that starts its detail.
    struct RowNotice: Equatable {
        let message: String
        let detailPrefix: String

        func rowDetail(_ completionDetail: String) -> String {
            detailPrefix + completionDetail
        }
    }

    /// The folders whose records can hold the run's floor: the folder each command wrote (its `-o` or `--output`), then
    /// the imported folders and the container, each once. A run of several inputs per input, or of a FASTQ and a FASTA
    /// input grouped, runs one command an input into `<run>/<input name>`, and the run folder holds no record of its own
    /// or the app's, which has no `chanceFloor` block (FLOOR-WINDOW-ROUTES-UNPROVEN, measured by
    /// `FASTQDemultiplexFloorRoutesConformanceTests`).
    static func runFolders(for result: FASTQOperationExecutionResult) -> [URL] {
        let written = result.executedInvocations.compactMap { invocation -> URL? in
            let arguments = invocation.arguments
            guard let flag = arguments.firstIndex(where: { $0 == "-o" || $0 == "--output" }),
                  arguments.indices.contains(flag + 1) else { return nil }
            return URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
        }
        var seen = Set<String>()
        return (written + result.importedURLs + [result.groupedContainerURL].compactMap { $0 })
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// The `chanceFloor` block of each run folder's record that holds one, with its folder, in the order of
    /// `runFolders(for:)`. The record is the CLI's (`options.explicit["chanceFloor"]`).
    private static func floorBlocks(for result: FASTQOperationExecutionResult) -> [(folder: URL, floor: [String: ParameterValue])] {
        runFolders(for: result).compactMap { folder in
            guard let envelope = try? ProvenanceEnvelopeReader.loadCanonical(from: folder),
                  case .dictionary(let floor)? = envelope.options.explicit["chanceFloor"] else { return nil }
            return (folder: folder, floor: floor)
        }
    }

    /// The floor's line for the barcodes the run's records name within chance, or nil when they name none, hold no
    /// `chanceFloor` block or cannot be read. A record's barcodes come in the natural order of their IDs, since a record
    /// keeps them in a dictionary. When several commands wrote a floor, or the run made several commands and only some
    /// wrote one (the Read Names route writes none), each barcode is named with its command's folder, the input's name
    /// (`S2 in poolB`), since each input has a folder of that barcode, and each null keeps its own sentence. It reads
    /// files, so a caller runs it off the main actor.
    static func floorNotice(for result: FASTQOperationExecutionResult) -> String? {
        guard case .derivative(.demultiplex, _, _) = result.resolvedRequest else { return nil }
        let blocks = floorBlocks(for: result)
        let namesInput = blocks.count > 1 || result.executedInvocations.count > 1
        var byNull: [(null: DemultiplexChanceFloor.Null, counts: [(barcodeID: String, readCount: Int)])] = []
        for (folder, floor) in blocks {
            guard case .dictionary(let within)? = floor["barcodesWithinChance"], !within.isEmpty else { continue }
            var null = DemultiplexChanceFloor.Null.randomBases
            if case .string(let raw)? = floor["null"], let named = DemultiplexChanceFloor.Null(rawValue: raw) { null = named }
            let counts = within.compactMap { key, value -> (barcodeID: String, readCount: Int)? in
                guard case .integer(let count) = value else { return nil }
                return (barcodeID: namesInput ? "\(key) in \(folder.lastPathComponent)" : key, readCount: count)
            }.sorted { $0.barcodeID.localizedStandardCompare($1.barcodeID) == .orderedAscending }
            if let index = byNull.firstIndex(where: { $0.null == null }) {
                byNull[index].counts += counts
            } else {
                byNull.append((null: null, counts: counts))
            }
        }
        let lines = byNull.compactMap { DemultiplexChanceWords.withinChanceSummary($0.counts, null: $0.null) }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// The warning of a finished run, the Exact Bare words or the floor's line. One run has one of them.
    static func rowNotice(for result: FASTQOperationExecutionResult) -> RowNotice? {
        if let words = notice(for: result) { return RowNotice(message: words, detailPrefix: rowPrefix) }
        if let line = floorNotice(for: result) { return RowNotice(message: line, detailPrefix: floorRowPrefix) }
        return nil
    }

    // The limit of the floor (DEMUX-FLOOR-DECOY-MAX, rulings BIO-DECOY-MAX-STABLE and STB-R2-UX section D). A barcode that
    // is not in the pool can still pass the floor, so a run that published a sample file says so. It is information about
    // the method and not a cause found in this run, so it is never the row's warning: `rowNotice(for:)` is not changed and
    // alone decides the warning, and the line goes to the Log at `.info`.

    /// The line under the row's name when the run published a sample and names no barcode within chance. That run has no
    /// cause to name, so the line is the check that the limit ends on, word for word, and the row stays Completed.
    static let floorLimitRowPrefix = "Check samples with few reads against your sample sheet. "

    /// The limit of the floor for a finished run, or nil when no record of its run folders (`runFolders(for:)`) holds a
    /// `chanceFloor` block or can be read. A record holds the block only when a barcode beat the floor (a run where none
    /// did throws before it writes one, `DemultiplexChanceFloor+Run.swift`), so the block alone says the run published a
    /// sample, and the manifest is not read. It reads files, so a caller runs it off the main actor.
    /// A record whose null is `saturated-kit` gives the line that the floor could not check its kit in place of the limit
    /// (DEMUX-FLOOR-SATURATED-KIT), and a run with records of both says each line once.
    static func floorLimitLine(for result: FASTQOperationExecutionResult) -> String? {
        guard case .derivative(.demultiplex, _, _) = result.resolvedRequest else { return nil }
        var lines: [String] = []
        for (_, floor) in floorBlocks(for: result) {
            var null = DemultiplexChanceFloor.Null.randomBases
            if case .string(let raw)? = floor["null"], let named = DemultiplexChanceFloor.Null(rawValue: raw) { null = named }
            if let line = DemultiplexChanceWords.floorLimit(publishedBarcodes: 1, null: null), !lines.contains(line) {
                lines.append(line)
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// The line under the row's name when the run kept the samples of a kit the floor could not check.
    static let uncheckedKitRowPrefix = "The check for chance matches could not check this kit. "

    /// The run's one warning and its information line, read together so that one call off the main actor serves the row and
    /// the Log. It reads files.
    /// The run's information lines are the floor's limit, then the line of the form it read (DEMUX-DUAL-FORM), then the
    /// count of reads that two rows fit (DEMUX-DUAL-OFFSET-SHIFT).
    static func rowWords(for result: FASTQOperationExecutionResult) -> (notice: RowNotice?, floorLimitLine: String?) {
        let lines = [floorLimitLine(for: result), secondaryFormLine(for: result), ambiguousReadsLine(for: result)]
            .compactMap { $0 }
        return (rowNotice(for: result), lines.isEmpty ? nil : lines.joined(separator: " "))
    }

    /// The start of every line of ``secondaryFormLine(for:)``, which no line of the floor holds.
    static let secondaryFormLinePrefix = "The run read each secondary sequence "

    /// The way a run of a Custom Definition of dual indexes at Both Ends with no sample sheet read the secondary sequence,
    /// from the `secondaryForm` and `secondaryFormVotes` of its run folders' records, or nil when no record names it
    /// (DEMUX-DUAL-FORM, UX-WORDS-2 section 3 (c)). It is a line of information and no warning. It reads files.
    /// When two or more run folders give a line, each line starts "In <input folder name>, ", the folder of its command,
    /// as the floor's line names `S2 in poolB`, so each input's line shows once (DEMUX-FORM-LINE-NO-INPUT-NAME).
    static func secondaryFormLine(for result: FASTQOperationExecutionResult) -> String? {
        guard case .derivative(.demultiplex, _, _) = result.resolvedRequest else { return nil }
        var lines: [(folder: URL, line: String)] = []
        for folder in runFolders(for: result) {
            guard let envelope = try? ProvenanceEnvelopeReader.loadCanonical(from: folder),
                  case .string(let form)? = envelope.options.explicit["secondaryForm"] else { continue }
            var votes: [String: Int] = [:]
            if case .dictionary(let recorded)? = envelope.options.explicit["secondaryFormVotes"] {
                for (key, value) in recorded { if case .integer(let count) = value { votes[key] = count } }
            }
            if let line = DemultiplexingPipeline.SecondaryFormChoice(recordedForm: form, votes: votes)?.line {
                lines.append((folder: folder, line: line))
            }
        }
        guard lines.count > 1 else { return lines.first?.line }
        return lines.map { "In \($0.folder.lastPathComponent), " + $0.line.prefix(1).lowercased() + $0.line.dropFirst() }
            .joined(separator: " ")
    }

    /// The count of reads that two rows fit at their fewest errors, from the `ambiguousReads` of the run folders' records,
    /// added over the commands of a run of several inputs, in the ruling's words, or nil when no record counts one
    /// (DEMUX-DUAL-OFFSET-SHIFT, BIO-OFFSET-SHIFT item 4). The words name the distances of the ends the lines searched,
    /// the record's `ambiguousReadsEnds`, both when it names none. It is a line of information and no warning. It reads
    /// files.
    static func ambiguousReadsLine(for result: FASTQOperationExecutionResult) -> String? {
        guard case .derivative(.demultiplex, _, _) = result.resolvedRequest else { return nil }
        var total = 0
        var ends: DemultiplexingPipeline.SearchedEnds?
        for folder in runFolders(for: result) {
            guard let envelope = try? ProvenanceEnvelopeReader.loadCanonical(from: folder),
                  case .integer(let count)? = envelope.options.explicit["ambiguousReads"] else { continue }
            total += count
            if ends == nil {
                if case .string(let raw)? = envelope.options.explicit["ambiguousReadsEnds"] {
                    ends = DemultiplexingPipeline.SearchedEnds(rawValue: raw)
                } else {
                    ends = .both
                }
            }
        }
        return DemultiplexingPipeline.ambiguousReadsLine(total, ends: ends ?? .both)
    }

    /// Where the line of ``ambiguousReadsLine(for:)`` starts in `line`, at its count, "1,204 reads" or "1 read".
    static func ambiguousReadsLineStart(in line: String) -> String.Index? {
        let marker = NSRegularExpression.escapedPattern(for: DemultiplexingPipeline.ambiguousReadsMarker)
        return line.range(of: "[0-9][0-9,]* reads?" + marker, options: .regularExpression)?.lowerBound
    }

    /// Where the first line of ``secondaryFormLine(for:)`` starts in `line`. The prefix is found ignoring case, since a line
    /// that names its input reads "In poolA, the run read ...", and such a line starts at the first "In " before the prefix,
    /// which no line of the floor holds, so the name stays with its line (DEMUX-FORM-LINE-NO-INPUT-NAME).
    static func secondaryFormLineStart(in line: String) -> String.Index? {
        guard let found = line.range(of: secondaryFormLinePrefix, options: .caseInsensitive) else { return nil }
        guard line[found].hasPrefix("the") else { return found.lowerBound }
        return line[..<found.lowerBound].range(of: "In ")?.lowerBound ?? found.lowerBound
    }

    /// The information line of ``rowWords(for:)`` split into the floor's limit and the lines of the form and of the reads
    /// that two rows fit, which come last.
    static func informationParts(_ line: String?) -> (floorLimit: String?, form: String?) {
        guard let line else { return (nil, nil) }
        let starts = [secondaryFormLineStart(in: line), ambiguousReadsLineStart(in: line)]
        guard let start = starts.compactMap({ $0 }).min() else { return (line, nil) }
        let limit = line[..<start].trimmingCharacters(in: .whitespaces)
        return (limit.isEmpty ? nil : limit, String(line[start...]))
    }

    /// The detail of the finished row: the warning's own prefix when there is a warning, else the check when only the
    /// information line is there, else the plain completion detail. The row's warning state is the notice alone.
    static func rowDetail(_ notice: RowNotice?, _ floorLimitLine: String?, _ completionDetail: String) -> String {
        // The line of the form stands before the completion detail, after any prefix (UX-WORDS-2 section 3 (c)).
        let (limit, form) = informationParts(floorLimitLine)
        let detail = form.map { $0 + " " + completionDetail } ?? completionDetail
        if let notice { return notice.rowDetail(detail) }
        guard let limit else { return detail }
        let unchecked = limit.contains(DemultiplexChanceWords.uncheckedKitLine)
        return (unchecked ? uncheckedKitRowPrefix : floorLimitRowPrefix) + detail
    }

    /// The run's chance lines in its Log: the warning at `.warning`, then the information line at `.info`. A `.warning`
    /// entry turns a finished row into Completed with Warnings (`OperationCenter.Item.hasWarnings`), so the information
    /// line stays at `.info`.
    @MainActor
    static func log(_ notice: RowNotice?, _ floorLimitLine: String?, id: UUID, in center: OperationCenter) {
        if let notice { center.log(id: id, level: .warning, message: notice.message) }
        let (limit, form) = informationParts(floorLimitLine)
        if let limit { center.log(id: id, level: .info, message: limit) }
        guard let form else { return }
        // The count of reads that two rows fit is a Log line of its own (DEMUX-DUAL-OFFSET-SHIFT).
        if let split = ambiguousReadsLineStart(in: form), split > form.startIndex {
            center.log(id: id, level: .info, message: form[..<split].trimmingCharacters(in: .whitespaces))
            center.log(id: id, level: .info, message: String(form[split...]))
        } else {
            center.log(id: id, level: .info, message: form)
        }
    }
}
