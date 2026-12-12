import Foundation
import LungfishIO

public struct ONTFluidigmAmpliconMaterializationRequest: Sendable {
    public let inputURL: URL
    public let barcodeDefinitionsURL: URL
    public let outputDirectory: URL
    public let forwardPrimer: String
    public let reversePrimer: String
    public let primerMismatches: Int
    public let minimumInsertLength: Int
    public let canonicalizeReverseComplements: Bool
    public let force: Bool
    /// The thread count the command was given. The materializer runs on one
    /// thread and reads no other value from it, so it changes no output. The
    /// sample bundles record it only so their command matches the run's argv.
    public let threads: Int

    public init(
        inputURL: URL,
        barcodeDefinitionsURL: URL,
        outputDirectory: URL,
        forwardPrimer: String = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer,
        reversePrimer: String = ONTFluidigmAmpliconMaterializer.defaultReversePrimer,
        primerMismatches: Int = 2,
        minimumInsertLength: Int = 20,
        canonicalizeReverseComplements: Bool = true,
        force: Bool = false,
        threads: Int = 1
    ) {
        self.inputURL = inputURL.standardizedFileURL
        self.barcodeDefinitionsURL = barcodeDefinitionsURL.standardizedFileURL
        self.outputDirectory = outputDirectory.standardizedFileURL
        self.forwardPrimer = ONTFluidigmAmpliconMaterializer.normalizedDNA(forwardPrimer)
        self.reversePrimer = ONTFluidigmAmpliconMaterializer.normalizedDNA(reversePrimer)
        self.primerMismatches = max(0, primerMismatches)
        self.minimumInsertLength = max(1, minimumInsertLength)
        self.canonicalizeReverseComplements = canonicalizeReverseComplements
        self.force = force
        self.threads = max(1, threads)
    }
}

public struct ONTFluidigmAmpliconMaterializationResult: Sendable {
    public let outputDirectory: URL
    public let manifestURL: URL
    public let outputBundleURLs: [URL]
    public let inputReadCount: Int
    public let assignedReadCount: Int
    public let extractedReadCount: Int
    public let uniqueSequenceCount: Int
    public let unassignedReadCount: Int
    public let unextractedReadCount: Int
    /// Written reads that are possible joins, two or more CS1 and CS2 tags, each written as the insert beside its barcode (FLD-BIO 1g).
    public let joinedAmpliconReadCount: Int
    /// Assigned reads set aside, with no insert written, because the cut from the CS1 ahead to the barcode's rc(CS2) held
    /// another CS1 or rc(CS2) and so crossed an earlier amplicon (FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE). They are also in
    /// `unextractedReadCount`.
    public let crossedAmpliconReadCount: Int
}

public enum ONTFluidigmAmpliconMaterializerError: LocalizedError, Sendable, Equatable {
    case missingInput(URL)
    case missingBarcodeDefinitions(URL)
    case outputExists(URL)
    case noBarcodeRows(URL)
    case noInputFASTQs(URL)
    case compressionFailed(URL, Int32)
    /// R3-R3H-5: two barcode-sheet rows resolve to the same effective
    /// barcode sequence (identical strings, or one row's forward barcode
    /// equal to another's reverse-complement). BarcodeMatcher.findFirst()
    /// would otherwise silently resolve this collision to whichever sample
    /// happened to load first.
    case duplicateBarcodeSequence(firstSampleID: String, secondSampleID: String, barcode: String)

    public var errorDescription: String? {
        switch self {
        case .missingInput(let url):
            return "Input FASTQ or .lungfishfastq bundle does not exist: \(url.path)"
        case .missingBarcodeDefinitions(let url):
            return "Barcode definition CSV does not exist: \(url.path)"
        case .outputExists(let url):
            return "Output directory already exists: \(url.path). Use --force to replace it."
        case .noBarcodeRows(let url):
            return "No sample/barcode rows were found in \(url.path). Expected columns: sample,barcode."
        case .noInputFASTQs(let url):
            return "No physical FASTQ payloads could be resolved from \(url.path)."
        case .compressionFailed(let url, let status):
            return "Failed to gzip counted amplicon FASTQ \(url.path) (exit \(status))."
        case .duplicateBarcodeSequence(let firstSampleID, let secondSampleID, let barcode):
            return "Barcode sheet assigns the same effective barcode '\(barcode)' to both '\(firstSampleID)' and '\(secondSampleID)'. Every matching read would be silently misattributed to whichever sample loaded first; fix the barcode sheet so each sample has a unique barcode (forward or reverse-complement)."
        }
    }
}

public final class ONTFluidigmAmpliconMaterializer: Sendable {
    public static let defaultForwardPrimer = "ACACTGACGACATGGTTCTACA"
    public static let defaultReversePrimer = "TACGGTAGCAGAGACTTGGTCT"
    public static let manifestFilename = "ont-fluidigm-counted-samples-manifest.json"

    public init() {}

    public func run(
        _ request: ONTFluidigmAmpliconMaterializationRequest,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws
        -> ONTFluidigmAmpliconMaterializationResult
    {
        let fm = FileManager.default
        progress?(0.02, "Preparing ONT Fluidigm sample split.")
        guard fm.fileExists(atPath: request.inputURL.path) else {
            throw ONTFluidigmAmpliconMaterializerError.missingInput(request.inputURL)
        }
        guard fm.fileExists(atPath: request.barcodeDefinitionsURL.path) else {
            throw ONTFluidigmAmpliconMaterializerError.missingBarcodeDefinitions(request.barcodeDefinitionsURL)
        }
        if fm.fileExists(atPath: request.outputDirectory.path) {
            guard request.force else {
                throw ONTFluidigmAmpliconMaterializerError.outputExists(request.outputDirectory)
            }
            try fm.removeItem(at: request.outputDirectory)
        }
        try fm.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)

        let barcodeEntries = try Self.loadBarcodeEntries(from: request.barcodeDefinitionsURL)
        guard !barcodeEntries.isEmpty else {
            throw ONTFluidigmAmpliconMaterializerError.noBarcodeRows(request.barcodeDefinitionsURL)
        }
        let inputScratch = request.outputDirectory.appendingPathComponent(".input-read-sets", isDirectory: true)
        defer { try? fm.removeItem(at: inputScratch) }
        let inputFASTQs = try await ONTBarcodeDemuxGenotypingPipeline.plannedInputReads(for: request.inputURL, readType: .ont, workDirectory: inputScratch).fastqURLs
        guard !inputFASTQs.isEmpty else {
            throw ONTFluidigmAmpliconMaterializerError.noInputFASTQs(request.inputURL)
        }
        progress?(
            0.08,
            "Found \(inputFASTQs.count) ONT FASTQ chunk\(inputFASTQs.count == 1 ? "" : "s")."
        )
        guard let barcodeMatcher = BarcodeMatcher(entries: barcodeEntries) else {
            throw ONTFluidigmAmpliconMaterializerError.noBarcodeRows(request.barcodeDefinitionsURL)
        }
        var accumulators = Dictionary(uniqueKeysWithValues: barcodeEntries.map { entry in
            (entry.sampleID, SampleAccumulator(entry: entry))
        })
        var inputReadCount = 0
        var assignedReadCount = 0
        var extractedReadCount = 0
        var unassignedReadCount = 0
        var unextractedReadCount = 0
        var joinedAmpliconReadCount = 0
        var crossedAmpliconReadCount = 0
        let reader = FASTQReader(validateSequence: false)
        let extractor = InsertExtractor(
            forwardPrimer: request.forwardPrimer,
            reversePrimer: request.reversePrimer,
            maxMismatches: request.primerMismatches,
            minimumInsertLength: request.minimumInsertLength,
            canonicalizeReverseComplements: request.canonicalizeReverseComplements
        )

        for (chunkIndex, fastqURL) in inputFASTQs.enumerated() {
            let chunkNumber = chunkIndex + 1
            let chunkStartProgress = 0.10 + (0.70 * Double(chunkIndex) / Double(inputFASTQs.count))
            let chunkEndProgress = 0.10 + (0.70 * Double(chunkNumber) / Double(inputFASTQs.count))
            progress?(
                chunkStartProgress,
                "Scanning chunk \(chunkNumber)/\(inputFASTQs.count): \(fastqURL.lastPathComponent)"
            )
            var chunkReadCount = 0
            for try await record in reader.records(from: fastqURL) {
                inputReadCount += 1
                chunkReadCount += 1
                if chunkReadCount.isMultiple(of: 10_000) {
                    progress?(
                        min(chunkEndProgress - 0.001, chunkStartProgress + 0.01),
                        "Scanning chunk \(chunkNumber)/\(inputFASTQs.count): \(chunkReadCount) reads..."
                    )
                }
                let bases = Self.normalizedDNABases(record.sequence)
                guard let (sampleID, strand, anchorEnd) = barcodeMatcher.assignAnchored(
                    bases: bases,
                    forwardPrimer: request.forwardPrimer,
                    reversePrimer: request.reversePrimer,
                    primerMismatches: request.primerMismatches
                ) else {
                    unassignedReadCount += 1
                    continue
                }
                assignedReadCount += 1
                accumulators[sampleID]?.recordAssignedRead()
                let extraction = extractor.extract(strand: strand, anchorEnd: anchorEnd)
                if extraction.crossesAmplicon { crossedAmpliconReadCount += 1 }
                guard let sequence = extraction.insert else {
                    unextractedReadCount += 1
                    continue
                }
                if extraction.joinsAmplicons { joinedAmpliconReadCount += 1 }
                extractedReadCount += 1
                accumulators[sampleID]?.recordExtracted(sequence: sequence)
            }
            progress?(
                chunkEndProgress,
                "Scanned chunk \(chunkNumber)/\(inputFASTQs.count): \(chunkReadCount) reads."
            )
        }

        let nonEmptySampleCount = accumulators.values.filter { $0.uniqueSequenceCount > 0 }.count
        progress?(
            0.84,
            "Writing \(nonEmptySampleCount) sample bundle\(nonEmptySampleCount == 1 ? "" : "s")."
        )
        let sampleOutputs: [SampleOutput] = try barcodeEntries.compactMap { entry -> SampleOutput? in
            guard let accumulator = accumulators[entry.sampleID],
                  accumulator.uniqueSequenceCount > 0 else {
                return nil
            }
            return try writeSampleBundle(
                accumulator: accumulator,
                request: request,
                inputURL: request.inputURL
            )
        }

        progress?(0.92, "Writing ONT Fluidigm sample manifest.")
        let manifestURL = request.outputDirectory.appendingPathComponent(Self.manifestFilename)
        let sampleTotals = Dictionary<String, Int>(uniqueKeysWithValues: sampleOutputs.map { output in
            (output.sampleID, output.rawReadCount)
        })
        let sampleItems = sampleOutputs.map { output -> [String: Any] in
            [
                "sample": output.sampleID,
                "barcode": output.barcode,
                "bundle": output.bundleURL.lastPathComponent,
                "fastq": output.fastqURL.path,
                "readCount": output.rawReadCount,
                "extractedReadCount": output.extractedReadCount,
                "uniqueSequenceCount": output.uniqueSequenceCount,
                "baseCount": output.uniqueBaseCount,
                "weightedBaseCount": output.weightedBaseCount,
            ]
        }
        let manifest: [String: Any] = [
            "schemaVersion": 1,
            "toolName": "lungfish fastq ont-fluidigm-samples",
            "input": request.inputURL.path,
            "barcodes": request.barcodeDefinitionsURL.path,
            "outputDirectory": request.outputDirectory.path,
            "forwardPrimer": request.forwardPrimer,
            "reversePrimer": request.reversePrimer,
            "primerMismatches": request.primerMismatches,
            "minimumInsertLength": request.minimumInsertLength,
            "canonicalizeReverseComplements": request.canonicalizeReverseComplements,
            "payloadRepresentation": "deduplicated gzip-compressed CS1-CS2 insert FASTQ",
            "duplicateCountEncoding": "size=N",
            "inputReadCount": inputReadCount,
            "assignedReadCount": assignedReadCount,
            "unassignedReadCount": unassignedReadCount,
            "extractedReadCount": extractedReadCount,
            "unextractedReadCount": unextractedReadCount,
            "uniqueSequenceCount": sampleOutputs.reduce(0) { $0 + $1.uniqueSequenceCount },
            "sampleTotals": sampleTotals,
            "samples": sampleItems,
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: manifestURL, options: .atomic)
        progress?(1.0, "ONT Fluidigm sample split complete.")

        return ONTFluidigmAmpliconMaterializationResult(
            outputDirectory: request.outputDirectory,
            manifestURL: manifestURL,
            outputBundleURLs: sampleOutputs.map(\.bundleURL),
            inputReadCount: inputReadCount,
            assignedReadCount: assignedReadCount,
            extractedReadCount: extractedReadCount,
            uniqueSequenceCount: sampleOutputs.reduce(0) { $0 + $1.uniqueSequenceCount },
            unassignedReadCount: unassignedReadCount,
            unextractedReadCount: unextractedReadCount,
            joinedAmpliconReadCount: joinedAmpliconReadCount,
            crossedAmpliconReadCount: crossedAmpliconReadCount
        )
    }

    public static func normalizedDNA(_ sequence: String) -> String {
        String(decoding: normalizedDNABases(sequence), as: UTF8.self)
    }

    private static func normalizedDNABases(_ sequence: String) -> [UInt8] {
        sequence.utf8.map { byte in
            switch byte {
            case UInt8(ascii: "A"), UInt8(ascii: "a"):
                return UInt8(ascii: "A")
            case UInt8(ascii: "C"), UInt8(ascii: "c"):
                return UInt8(ascii: "C")
            case UInt8(ascii: "G"), UInt8(ascii: "g"):
                return UInt8(ascii: "G")
            case UInt8(ascii: "T"), UInt8(ascii: "t"), UInt8(ascii: "U"), UInt8(ascii: "u"):
                return UInt8(ascii: "T")
            case UInt8(ascii: "N"), UInt8(ascii: "n"):
                return UInt8(ascii: "N")
            default:
                return UInt8(ascii: "N")
            }
        }
    }

    private static func loadBarcodeEntries(from url: URL) throws -> [BarcodeEntry] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let entries = text.components(separatedBy: .newlines)
            .compactMap { line -> BarcodeEntry? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
                let columns = splitDelimitedLine(trimmed)
                guard columns.count >= 2 else { return nil }
                let first = Self.stripUTF8BOM(
                    columns[0].trimmingCharacters(in: .whitespacesAndNewlines)
                )
                let second = columns[1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !first.isEmpty, !second.isEmpty else { return nil }
                let normalizedHeader = first.lowercased().replacingOccurrences(of: " ", with: "_")
                if ["sample", "sample_id", "id", "barcodeid", "barcode_id"].contains(normalizedHeader) {
                    return nil
                }
                return BarcodeEntry(
                    sampleID: sanitizedSampleID(first),
                    barcode: normalizedDNA(second)
                )
            }

        // R3-R3H-5: reject colliding barcode sequences before they reach
        // BarcodeMatcher, which would otherwise silently resolve the
        // collision to whichever sample happened to load first.
        try ONTFluidigmBarcodeCollisionValidation.validateNoDuplicateBarcodeSequences(
            entries.map {
                .init(sampleID: $0.sampleID, barcode: $0.barcode, reverseComplementBarcode: $0.reverseComplementBarcode)
            }
        ) { firstSampleID, secondSampleID, barcode in
            ONTFluidigmAmpliconMaterializerError.duplicateBarcodeSequence(
                firstSampleID: firstSampleID,
                secondSampleID: secondSampleID,
                barcode: barcode
            )
        }

        return entries
    }

    private static func splitDelimitedLine(_ line: String) -> [String] {
        if line.contains(",") {
            return line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        }
        if line.contains("\t") {
            return line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
        return line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    private static func stripUTF8BOM(_ value: String) -> String {
        value.hasPrefix("\u{feff}") ? String(value.dropFirst()) : value
    }

    private static func sanitizedSampleID(_ value: String) -> String {
        let sanitized = value.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "_"
        }
        let collapsed = String(sanitized)
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        return collapsed.isEmpty ? "sample" : collapsed
    }

    private struct InsertExtractor: Sendable {
        let forwardLeftPrimer: [UInt8]
        let forwardRightPrimer: [UInt8]
        let reverseLeftPrimer: [UInt8]
        let reverseRightPrimer: [UInt8]
        let maxMismatches: Int
        let minimumInsertLength: Int
        let canonicalizeReverseComplements: Bool

        init(
            forwardPrimer: String,
            reversePrimer: String,
            maxMismatches: Int,
            minimumInsertLength: Int,
            canonicalizeReverseComplements: Bool
        ) {
            self.forwardLeftPrimer = Array(forwardPrimer.utf8)
            self.forwardRightPrimer = reverseComplementBytes(Array(reversePrimer.utf8))
            self.reverseLeftPrimer = Array(reversePrimer.utf8)
            self.reverseRightPrimer = reverseComplementBytes(Array(forwardPrimer.utf8))
            self.maxMismatches = maxMismatches
            self.minimumInsertLength = minimumInsertLength
            self.canonicalizeReverseComplements = canonicalizeReverseComplements
        }

        /// The insert of the amplicon whose barcode assigned the read (FLD-BIO 1g, reviews FLD-2nd and FLD-3rd). `strand` and
        /// `anchorEnd` are the matcher's own decision: the read as oriented and the end of the rc(CS2) before the barcode. The insert
        /// ends exactly at that rc(CS2), which must be within the primer mismatches, and starts after the nearest CS1 ahead of it
        /// with room for the minimum insert, searched backwards on this strand only: an exact copy first, as the cut always
        /// preferred, then one within the primer mismatches. The search stops at the last rc(CS2) ahead, the end of the previous
        /// amplicon (review FLD-4th). An rc(CS2) within the anchor's mismatches would have been the anchor, so this one is found
        /// at one mismatch more. At two more (4), read r5317 of the ruling's single-e10 set lost a valid insert to a chance hit
        /// inside it. At one more, the five single-molecule sets keep every insert. When the barcoded amplicon's own CS1 is lost
        /// and a CS2 ahead of it is damaged past that bound (an indel, or 4 or more substitutions), the nearest CS1 is an earlier
        /// amplicon's. Such a cut holds that amplicon's damaged rc(CS2) and the barcoded amplicon's damaged CS1, so the cut is
        /// searched for either tag within one edit more than the bound, indels counted (FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE,
        /// ruling BIO-PROBES 5a). A hit sets the read aside with no insert, where the cut once wrote the earlier amplicon's
        /// sequence under the winning barcode. On the probe sets every such cut holds a tag within 2 edits, and no insert of
        /// the five single-molecule sets holds one within 3 (r5317 of single-e10 holds an rc(CS2) at 4, so the ruling's
        /// maxMismatches + 2 would lose it). A read is a possible join when it holds two or more CS1 and CS2 tags, either
        /// orientation.
        func extract(strand: [UInt8], anchorEnd: Int) -> (insert: String?, joinsAmplicons: Bool, crossesAmplicon: Bool) {
            let anchorStart = anchorEnd - forwardRightPrimer.count
            let lastLeftStart = anchorStart - minimumInsertLength - forwardLeftPrimer.count
            func holds(_ pattern: [UInt8], at offset: Int, within limit: Int) -> Bool {
                var mismatches = 0
                for index in pattern.indices where strand[offset + index] != pattern[index] {
                    mismatches += 1
                    if mismatches > limit { return false }
                }
                return true
            }
            var bound = 0
            while let end = ONTFluidigmAnchoredBarcodeAssigner.firstApproximateMatchEnd(
                pattern: forwardRightPrimer, in: strand, startAt: bound, maxMismatches: max(maxMismatches, 2) + 1
            ), end <= anchorStart { bound = end }
            let ahead = stride(from: lastLeftStart, through: bound, by: -1)
            guard holds(forwardRightPrimer, at: anchorStart, within: maxMismatches),
                  let leftStart = ahead.first(where: { holds(forwardLeftPrimer, at: $0, within: 0) })
                      ?? ahead.first(where: { holds(forwardLeftPrimer, at: $0, within: maxMismatches) })
            else { return (nil, false, false) }
            let cut = strand[(leftStart + forwardLeftPrimer.count)..<anchorStart]
            let crossLimit = max(maxMismatches, 2) + 1
            if [forwardLeftPrimer, forwardRightPrimer].contains(where: {
                ONTFluidigmAmpliconMaterializer.holdsTag($0, in: cut, withinEdits: crossLimit)
            }) {
                return (nil, false, true)
            }
            func tags(_ patterns: [[UInt8]]) -> Int {
                patterns.reduce(0) { count, pattern in
                    var (found, offset) = (count, 0)
                    while let end = ONTFluidigmAnchoredBarcodeAssigner.firstApproximateMatchEnd(
                        pattern: pattern, in: strand, startAt: offset, maxMismatches: max(maxMismatches, 2)
                    ) { found += 1; offset = end }
                    return found
                }
            }
            let joins = min(tags([forwardLeftPrimer, reverseRightPrimer]), tags([forwardRightPrimer, reverseLeftPrimer])) >= 2
            let insert = Array(cut)
            return (ONTFluidigmAmpliconMaterializer.canonicalized(insert, enabled: canonicalizeReverseComplements), joins, false)
        }
    }

    /// Whether `pattern` occurs anywhere in `text` within `edits` substitutions, insertions and deletions, with free ends in
    /// the text. Myers' bit-vector search for a pattern of up to 64 bases, and a two-row table past that.
    static func holdsTag(_ pattern: [UInt8], in text: ArraySlice<UInt8>, withinEdits edits: Int) -> Bool {
        let length = pattern.count
        guard length > edits else { return true }
        guard length <= 64 else {
            var column = Array(0...length)
            for byte in text {
                var diagonal = 0
                for row in 1...length {
                    let above = column[row]
                    column[row] = min(above + 1, column[row - 1] + 1, diagonal + (pattern[row - 1] == byte ? 0 : 1))
                    diagonal = above
                }
                if column[length] <= edits { return true }
            }
            return false
        }
        var equal = [UInt64](repeating: 0, count: 256)
        for (offset, byte) in pattern.enumerated() { equal[Int(byte)] |= 1 << UInt64(offset) }
        let mask: UInt64 = length == 64 ? ~0 : (1 << UInt64(length)) - 1
        let high: UInt64 = 1 << UInt64(length - 1)
        var (plus, minus, score): (UInt64, UInt64, Int) = (mask, 0, length)
        for byte in text {
            let eq = equal[Int(byte)]
            let vertical = eq | minus
            let horizontal = ((((eq & plus) &+ plus) & mask) ^ plus) | eq
            var horizontalPlus = minus | (~(horizontal | plus) & mask)
            var horizontalMinus = plus & horizontal
            if horizontalPlus & high != 0 { score += 1 } else if horizontalMinus & high != 0 { score -= 1 }
            horizontalPlus = (horizontalPlus << 1) & mask
            horizontalMinus = (horizontalMinus << 1) & mask
            plus = (horizontalMinus | (~(vertical | horizontalPlus) & mask)) & mask
            minus = horizontalPlus & vertical
            if score <= edits { return true }
        }
        return false
    }

    private static func canonicalized(_ sequence: [UInt8], enabled: Bool) -> String {
        guard enabled else { return String(decoding: sequence, as: UTF8.self) }
        let rc = reverseComplementBytes(sequence)
        return String(decoding: rc.lexicographicallyPrecedes(sequence) ? rc : sequence, as: UTF8.self)
    }

    private static func reverseComplement(_ sequence: String) -> String {
        String(decoding: reverseComplementBytes(Array(sequence.utf8)), as: UTF8.self)
    }

    private static func reverseComplementBytes(_ sequence: [UInt8]) -> [UInt8] {
        let table: [UInt8: UInt8] = [
            UInt8(ascii: "A"): UInt8(ascii: "T"),
            UInt8(ascii: "a"): UInt8(ascii: "T"),
            UInt8(ascii: "C"): UInt8(ascii: "G"),
            UInt8(ascii: "c"): UInt8(ascii: "G"),
            UInt8(ascii: "G"): UInt8(ascii: "C"),
            UInt8(ascii: "g"): UInt8(ascii: "C"),
            UInt8(ascii: "T"): UInt8(ascii: "A"),
            UInt8(ascii: "t"): UInt8(ascii: "A"),
            UInt8(ascii: "U"): UInt8(ascii: "A"),
            UInt8(ascii: "u"): UInt8(ascii: "A"),
            UInt8(ascii: "N"): UInt8(ascii: "N"),
            UInt8(ascii: "n"): UInt8(ascii: "N"),
        ]
        return sequence.reversed().map { table[$0] ?? UInt8(ascii: "N") }
    }

    private func writeSampleBundle(
        accumulator: SampleAccumulator,
        request: ONTFluidigmAmpliconMaterializationRequest,
        inputURL: URL
    ) throws -> SampleOutput {
        let bundleURL = request.outputDirectory
            .appendingPathComponent("\(accumulator.entry.sampleID).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let rawFASTQFilename = "deduplicated-sample-reads.fastq"
        let rawFASTQURL = bundleURL.appendingPathComponent(rawFASTQFilename)
        let countedResult = try CountedFASTQMaterializer().write(
            counts: accumulator.sequenceCounts,
            outputURL: rawFASTQURL.appendingPathExtension("gz"),
            compress: true,
            inputRecordCount: accumulator.extractedReadCount,
            totalReadCount: accumulator.extractedReadCount
        )
        let fastqURL = countedResult.outputURL
        let fastqFilename = fastqURL.lastPathComponent
        let checksum = try PayloadChecksum.sha256Hex(fileAt: fastqURL)
        let operation = FASTQDerivativeOperation(
            kind: .demultiplex,
            primerForwardSequence: request.forwardPrimer,
            primerReverseSequence: request.reversePrimer,
            primerErrorRate: request.primerMismatches == 0
                ? 0
                : Double(request.primerMismatches) / Double(max(request.forwardPrimer.count, request.reversePrimer.count)),
            primerSearchReverseComplement: true,
            barcodeID: accumulator.entry.sampleID,
            sampleName: accumulator.entry.sampleID,
            toolUsed: request.recordedCommandArguments.first,
            toolVersion: WorkflowRun.currentAppVersion,
            toolCommand: request.recordedCommandLine
        )
        let manifest = FASTQDerivedBundleManifest(
            name: accumulator.entry.sampleID,
            parentBundleRelativePath: ".",
            rootBundleRelativePath: ".",
            rootFASTQFilename: fastqFilename,
            payload: .full(fastqFilename: fastqFilename),
            lineage: [operation],
            operation: operation,
            cachedStatistics: Self.countedInsertStatistics(for: accumulator.sequenceCounts),
            pairingMode: nil,
            sequenceFormat: .fastq,
            provenance: SampleProvenance(
                sampleID: accumulator.entry.sampleID,
                libraryPrep: "Fluidigm Access Array MHC amplicon",
                notes: "Materialized gzip-compressed CS1-CS2 insert exemplars after exact Fluidigm barcode assignment; duplicate counts encoded as size=N."
            ),
            payloadChecksums: PayloadChecksum(checksums: [fastqFilename: checksum]),
            materializationState: .materialized(checksum: checksum),
            qualityScoresArePlaceholders: true
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundleURL)

        return SampleOutput(
            sampleID: accumulator.entry.sampleID,
            barcode: accumulator.entry.barcode,
            bundleURL: bundleURL.standardizedFileURL,
            fastqURL: fastqURL.standardizedFileURL,
            rawReadCount: accumulator.rawReadCount,
            extractedReadCount: accumulator.extractedReadCount,
            uniqueSequenceCount: accumulator.uniqueSequenceCount,
            uniqueBaseCount: countedResult.uniqueBaseCount,
            weightedBaseCount: countedResult.weightedBaseCount
        )
    }

    /// The statistics of reads built from sequence counts. Counts, lengths and GC are measured. The reads hold no
    /// measured scores, so Mean Q, Q20, Q30, the score histogram and the per-position summaries are left empty, the
    /// form `FASTQDatasetStatistics.withoutQualities` gives and a view reads as "No quality scores". They were once
    /// stored as Mean Q 40, Q20 100%, Q30 100% and a flat Q40 at every position, which a view showed as measured.
    private static func countedInsertStatistics(for sequenceCounts: [String: Int]) -> FASTQDatasetStatistics {
        var readCount = 0
        var baseCount: Int64 = 0
        var gcCount: Int64 = 0
        var minReadLength = Int.max
        var maxReadLength = 0
        var readLengthHistogram: [Int: Int] = [:]

        for (sequence, count) in sequenceCounts where count > 0 {
            let length = sequence.count
            readCount += count
            baseCount += Int64(length * count)
            minReadLength = min(minReadLength, length)
            maxReadLength = max(maxReadLength, length)
            readLengthHistogram[length, default: 0] += count
            for byte in sequence.utf8 {
                let upper = byte & 0xDF
                if upper == UInt8(ascii: "G") || upper == UInt8(ascii: "C") {
                    gcCount += Int64(count)
                }
            }
        }

        guard readCount > 0 else {
            return .empty
        }

        return FASTQDatasetStatistics(
            readCount: readCount,
            baseCount: baseCount,
            meanReadLength: Double(baseCount) / Double(readCount),
            minReadLength: minReadLength == Int.max ? 0 : minReadLength,
            maxReadLength: maxReadLength,
            medianReadLength: medianReadLength(from: readLengthHistogram, readCount: readCount),
            n50ReadLength: n50ReadLength(from: readLengthHistogram, baseCount: baseCount),
            meanQuality: 0,
            q20Percentage: 0,
            q30Percentage: 0,
            gcContent: baseCount > 0 ? Double(gcCount) / Double(baseCount) : 0,
            readLengthHistogram: readLengthHistogram,
            qualityScoreHistogram: [:],
            perPositionQuality: []
        )
    }

    private static func medianReadLength(from histogram: [Int: Int], readCount: Int) -> Int {
        let target = (readCount + 1) / 2
        var cumulative = 0
        for length in histogram.keys.sorted() {
            cumulative += histogram[length] ?? 0
            if cumulative >= target {
                return length
            }
        }
        return 0
    }

    private static func n50ReadLength(from histogram: [Int: Int], baseCount: Int64) -> Int {
        SequenceLengthStatistics.nx(histogram: histogram, totalBases: baseCount)
    }

    private struct BarcodeEntry: Sendable {
        let sampleID: String
        let barcode: String

        var reverseComplementBarcode: String {
            ONTFluidigmAmpliconMaterializer.reverseComplement(barcode)
        }
    }

    /// Previously a free two-bit
    /// leftmost k-mer scan over the whole read, which matched several MCM
    /// DRB alleles' own sequence as a barcode. Replaced with
    /// `ONTFluidigmAnchoredBarcodeAssigner`, which only looks in the short
    /// window immediately after the CS1/rc(CS2) anchor and refuses to guess
    /// when zero or multiple samples match there.
    private struct BarcodeMatcher: Sendable {
        private let barcodesBySample: [(sampleID: String, barcode: [UInt8])]

        init?(entries: [BarcodeEntry]) {
            guard !entries.isEmpty else { return nil }
            // Only the forward-strand barcode is needed: the read itself is
            // restored to the sequencing (CS1-first) orientation before the
            // anchor search runs, so the barcode always appears in its
            // as-sequenced orientation immediately after rc(CS2).
            self.barcodesBySample = entries.map { ($0.sampleID, Array($0.barcode.utf8)) }
        }

        /// Assigns `bases` (already normalized to uppercase ACGTN) to the
        /// unique sample whose barcode is found in the anchored window.
        /// Tries the read's as-sequenced orientation first, then its
        /// reverse complement (for chemistries where CS1 lands at the 3'
        /// end). Returns nil for no anchor, no barcode match, or an
        /// ambiguous (multi-sample) match -- never a leftmost guess. With the
        /// sample it returns the strand it matched and its rc(CS2) end.
        func assignAnchored(
            bases: [UInt8],
            forwardPrimer: String,
            reversePrimer: String,
            primerMismatches: Int
        ) -> (sampleID: String, strand: [UInt8], anchorEnd: Int)? {
            let forward = Array(forwardPrimer.utf8)
            let reverse = Array(reversePrimer.utf8)
            let anchorMismatches = max(primerMismatches, 2)

            if case .success(let assignment) = ONTFluidigmAnchoredBarcodeAssigner.assign(
                bases: bases,
                forwardPrimer: forward,
                reversePrimer: reverse,
                anchorMismatches: anchorMismatches,
                barcodes: barcodesBySample
            ) {
                return (assignment.sampleID, bases, assignment.anchorEnd)
            }

            let rc = ONTFluidigmAnchoredBarcodeAssigner.reverseComplementBytes(bases)
            if case .success(let assignment) = ONTFluidigmAnchoredBarcodeAssigner.assign(
                bases: rc,
                forwardPrimer: forward,
                reversePrimer: reverse,
                anchorMismatches: anchorMismatches,
                barcodes: barcodesBySample
            ) {
                return (assignment.sampleID, rc, assignment.anchorEnd)
            }
            return nil
        }
    }

    private struct SampleAccumulator: Sendable {
        let entry: BarcodeEntry
        private(set) var rawReadCount: Int = 0
        private(set) var extractedReadCount: Int = 0
        private(set) var sequenceCounts: [String: Int] = [:]

        init(entry: BarcodeEntry) {
            self.entry = entry
        }

        var uniqueSequenceCount: Int { sequenceCounts.count }

        mutating func recordAssignedRead() {
            rawReadCount += 1
        }

        mutating func recordExtracted(sequence: String) {
            extractedReadCount += 1
            sequenceCounts[sequence, default: 0] += 1
        }
    }

    private struct SampleOutput: Sendable {
        let sampleID: String
        let barcode: String
        let bundleURL: URL
        let fastqURL: URL
        let rawReadCount: Int
        let extractedReadCount: Int
        let uniqueSequenceCount: Int
        let uniqueBaseCount: Int
        let weightedBaseCount: Int
    }
}
