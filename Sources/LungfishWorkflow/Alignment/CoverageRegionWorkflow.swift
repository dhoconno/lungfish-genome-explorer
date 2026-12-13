import Foundation
import LungfishCore
import LungfishIO

package enum CoverageRegionWorkflow {
    package struct Span: Codable, Sendable {
        package let name: String
        package let range: Range<Int>
    }

    package struct Report: Codable, Sendable {
        package let version: Int
        package let track: String
        package let alignmentSHA256: String
        package let criteria: CoverageCriteria
        package let rules: String
        package let spans: [Span]
        package let bases: Int
        package let histogram: [Int: Int]
        package let intervals: [CoverageInterval]

        package var preview: String {
            var lines = ["\(intervals.count) intervals across \(bases) bases"]
            if let low = criteria.low, bases > 0 {
                let count = histogram.reduce(0) { $0 + ($1.key >= low ? $1.value : 0) }
                let percent = String(format: "%.2f", 100 * Double(count) / Double(bases))
                lines.append("Depth ≥ \(low) at \(count)/\(bases) bases (\(percent)%)")
            }
            for interval in intervals.prefix(6) {
                lines.append("\(interval.kind.rawValue) · \(interval.display) · \(interval.length) bp")
            }
            if intervals.count > 6 { lines.append("Showing the first 6 intervals.") }
            return lines.joined(separator: "\n")
        }

        package var table: String {
            var text = "Reference\tStart\tEnd\tLength\tRegion\tMinimum\tMean\tMedian\tMaximum\n"
            for row in intervals {
                text += "\(row.reference)\t\(row.start + 1)\t\(row.end)\t\(row.length)\t\(row.kind.rawValue)"
                text += "\t\(row.minimum)\t\(row.mean)\t\(row.median)\t\(row.maximum)\n"
            }
            return text
        }

        package var breadth: String {
            var text = "AtLeast\tBases\tTotal\tPercent\n"
            var thresholds = Set(histogram.keys)
            thresholds.insert(0)
            if let low = criteria.low { thresholds.insert(low) }
            if let high = criteria.high, high < Int.max { thresholds.insert(high + 1) }
            var count = 0
            for depth in thresholds.sorted(by: >) {
                count += histogram[depth, default: 0]
                text += "\(depth)\t\(count)\t\(bases)\t\(100 * Double(count) / Double(bases))\n"
            }
            return text
        }
    }

    package struct Result: Sendable {
        package let report: Report
        package let inputs: [URL]
        package let steps: [ProvenanceStep]
    }

    package static let rules = """
        Uncapped depth. Minimum base and mapping qualities are zero. Excludes unmapped, secondary, supplementary, \
        QC-failed and duplicate reads. Counts overlapping mates separately. Deletions and skipped bases do not count. \
        Breadth includes every base. A separate zero track excludes zero from low intervals before length filtering.
        """

    package static func spans(header: String, name: String?, start: Int?, end: Int?) throws -> [Span] {
        guard (start == nil) == (end == nil), name != nil || start == nil else { throw CoverageError.invalidSpan }
        var spans = [Span]()
        var seen = Set<String>()
        for line in header.split(whereSeparator: \.isNewline) where line.hasPrefix("@SQ\t") {
            let fields = line.split(separator: "\t")
            guard let sn = fields.first(where: { $0.hasPrefix("SN:") })?.dropFirst(3), !sn.isEmpty,
                  let len = fields.first(where: { $0.hasPrefix("LN:") })?.dropFirst(3),
                  let length = Int(len), length > 0, seen.insert(String(sn)).inserted else {
                throw CoverageError.invalidSpan
            }
            if let name, name != sn { continue }
            let first = start ?? 1
            let last = end ?? length
            guard first > 0, first <= last, last <= length else { throw CoverageError.invalidSpan }
            spans.append(Span(name: String(sn), range: (first - 1)..<last))
        }
        guard !spans.isEmpty else { throw CoverageError.invalidSpan }
        return spans
    }

    package static func run(
        target: AlignmentFilterTarget, track: String, reference: String?, start: Int?, end: Int?,
        criteria: CoverageCriteria, runner: NativeToolRunner = .shared,
        progress: @Sendable (Double, String) -> Void
    ) async throws -> Result {
        let resolved = try AlignmentFilterTargetResolver.resolve(target)
        let bundle = try await ReferenceBundle(url: resolved.bundleURL)
        guard let source = bundle.alignmentTrack(id: track) else {
            throw BundleAlignmentFilterServiceError.sourceTrackNotFound(track)
        }
        let path = try bundle.resolveAlignmentPath(source)
        let index = try bundle.resolveAlignmentIndexPath(source)
        let alignment = URL(fileURLWithPath: path)
        var inputs = [alignment, URL(fileURLWithPath: index)]
        var decoding = [String]()
        switch alignment.pathExtension.lowercased() {
        case "bam": break
        case "cram":
            guard let fasta = bundle.referenceFASTAPath() else { throw CoverageError.unsupportedFormat }
            decoding = ["--reference", fasta]
            inputs.append(URL(fileURLWithPath: fasta))
            inputs.append(URL(fileURLWithPath: fasta + ".fai"))
        default: throw CoverageError.unsupportedFormat
        }
        guard inputs.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw CoverageError.missingIndex
        }
        let identities = try inputs.map { try AlignmentEvidenceFileIdentity.current(of: $0) }
        let descriptors = try inputs.map { url in
            try ProvenanceFileDescriptor.file(url: url, cancellationCheck: { try Task.checkCancellation() })
        }
        guard let digest = descriptors.first?.checksumSHA256,
              let version = await runner.getToolVersion(.samtools) else { throw CoverageError.unavailableTool }
        var steps = [ProvenanceStep]()
        func runTool(_ arguments: [String]) async throws -> String {
            try Task.checkCancellation()
            let clock = ProvenanceRunClock()
            let result = try await runner.run(.samtools, arguments: arguments)
            try Task.checkCancellation()
            guard result.isSuccess else { throw AlignmentFetchError.samtoolsFailed(result.stderr) }
            steps.append(ProvenanceStep(
                toolName: "samtools", toolVersion: version, argv: result.arguments,
                runtimeIdentity: ProvenanceRuntimeIdentity(), inputs: descriptors,
                exitStatus: Int(result.exitCode), wallTimeSeconds: clock.elapsed, stderr: result.stderr,
                startedAt: clock.startedAt, completedAt: clock.now, stdoutReadInProcess: true
            ))
            return result.stdout
        }
        let header = try await runTool(["view", "-H"] + decoding + [path])
        let selected = try spans(header: header, name: reference, start: start, end: end)
        let total = selected.reduce(0.0) { $0 + Double($1.range.count) }
        var scan = CoverageScan(criteria: criteria)
        for span in selected {
            var position = span.range.lowerBound
            while position < span.range.upperBound {
                let next = position + min(250_000, span.range.upperBound - position)
                let region = "\(span.name):\(position + 1)-\(next)"
                let flags = MappingSummaryBuilder.primaryMappedReadExclusionFlags
                let args = ["depth", "-aa", "-q", "0", "-Q", "0", "-G", flags]
                let text = try await runTool(args + decoding + ["-r", region, "-X", path, index])
                let depths = try CoverageScan.parse(text, reference: span.name, range: position..<next)
                try scan.consume(span.name, start: position, depths: depths)
                position = next
                progress(Double(scan.bases) / total, region)
            }
            scan.endSpan()
        }
        guard try inputs.map({ try AlignmentEvidenceFileIdentity.current(of: $0) }) == identities else {
            throw CoverageError.badDepth
        }
        let report = Report(version: 1, track: track, alignmentSHA256: digest, criteria: criteria, rules: rules,
                            spans: selected, bases: scan.bases, histogram: scan.histogram, intervals: scan.intervals)
        return Result(report: report, inputs: inputs, steps: steps)
    }
}
