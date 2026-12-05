import CryptoKit
import Darwin
import Foundation
import LungfishIO

public enum PrimalScheme3DesignError: Error, LocalizedError, Sendable {
    case invalidRequest(String)
    case executionFailed(Int32, String)
    public var errorDescription: String? {
        switch self {
        case .invalidRequest(let reason): return "PrimalScheme: \(reason)"
        case .executionFailed(let code, let detail): return "PrimalScheme exited with status \(code): \(detail)"
        }
    }
}

extension PrimalScheme3DesignError {
    /// Refuses, before the managed tool is prepared or run, a design with an input shorter than the minimum amplicon
    /// span. No amplicon fits in such an input, so the tool stopped on it with its whole stderr and no input named.
    /// The check needs explicit bounds, which the CLI and the app always send, since only then the minimum is a span
    /// on the reference. Every selection pairs in first-row coordinates, so the span is the first row's bases and not
    /// the alignment's width (PRIMALSCHEME3-STAGES-RAW-STDERR). An input that cannot be read here is left to the run,
    /// which reports it.
    static func refuseShortInputs(_ inputs: [URL], options: PrimalScheme3DesignOptions) throws {
        guard options.ampliconSizeMetric == "reference-span" else { return }
        let minimum = options.ampliconSizeMinimum
        var short: [String] = []
        for url in inputs {
            let fasta = Primer3InputLoader.isAlignmentBundle(url)
                ? url.appendingPathComponent("alignment/primary.aligned.fasta") : Primer3InputLoader.fastaURL(for: url)
            guard let fasta,
                  let row = (try? Primer3InputLoader.readAlignedRows(at: fasta, allowingRNAU: true))?.first,
                  case let length = row.sequence.filter({ $0 != "-" && $0 != "." }).count,
                  length < minimum else { continue }
            short.append("\(url.lastPathComponent) (\(length.formatted()) nt)")
        }
        guard !short.isEmpty else { return }
        let words = short.count == 1
            ? "The minimum amplicon span is \(minimum.formatted()) nt, and \(short[0]) is shorter, so no amplicon fits in it. "
                + "Lower the amplicon size or leave it out."
            : "The minimum amplicon span is \(minimum.formatted()) nt, and \(short.count) inputs are shorter, "
                + "so no amplicon fits in them: \(short.joined(separator: ", ")). Lower the amplicon size or leave them out."
        throw PrimalScheme3DesignError.invalidRequest(words)
    }
}
