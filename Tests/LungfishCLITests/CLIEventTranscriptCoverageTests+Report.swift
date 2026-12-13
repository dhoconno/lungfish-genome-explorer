import Foundation
@testable import LungfishCLI

extension CLIEventTranscriptCoverageTests {
    static func reportCaptures() -> [Capture] {
        [false, true].map { incompatible in
            Capture(leaf: "bundle export-report", name: incompatible ? "failed" : "complete") { scratch in
                let source = scratch.root.appendingPathComponent("positions.tsv")
                try Data("Position\tDepth\n1\t7\n2\t0\n".utf8).write(to: source)
                let output = scratch.root.appendingPathComponent("report")
                let command = try BundleExportReport.parse([
                    "--input", source.path, "--output", output.path, "--format", "json", "--file-type", "csv",
                    "--preset", incompatible ? "ryan-variant" : "original"
                ])
                return try await standardOutputLines(in: scratch, expectingFailure: incompatible) {
                    try await command.run()
                }
            }
        }
    }
}
