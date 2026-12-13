import Foundation
import XCTest
import LungfishCore
import LungfishKitTestSupport
import LungfishTestSupport
import LungfishWorkflow

final class BAMCoverageRegionsReplayTests: XCTestCase {
    func testManagedCoverageIntervalsBreadthAndTranscripts() async throws {
        let root = try TestTempDirectory.make(prefix: "coverage-replay").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let home: ManagedSamtoolsHome
        do { home = try ManagedSamtoolsHome.makeReal(rootURL: root) }
        catch ManagedSamtoolsHome.HomeError.samtoolsNotFound { throw XCTSkip("Requires samtools") }
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let cli = try XCTUnwrap(CLITestBinaryResolver.cliBinaryURL(buildProductsDirectory: products))
        let fixture = try BundleAlignmentFixture.make(
            rootURL: root, samtoolsPath: home.samtoolsPath, includeMappingResult: false
        )
        let folder = ProvenanceCompatCorpus.repositoryRoot
            .appendingPathComponent("Tests/Fixtures/cli-events/commands/bam-coverage-regions")
        for outcome in ["complete", "failed"] {
            let output = root.appendingPathComponent("coverage")
            let args = ["bam", "coverage-regions", "--bundle", fixture.bundleURL.path,
                        "--alignment-track", fixture.sourceTrackID, "--low", "1", "--separate-zero",
                        "--output", output.path, "--format", "json"]
            let run = await RouteParityHarness.runCLI(
                cli, arguments: args, timeout: .seconds(90),
                environment: ["HOME": home.homeURL.path, "LUNGFISH_STORAGE_ROOT": home.managedRootURL.path]
            )
            XCTAssertEqual(run.end, outcome == "complete" ? .completed : .failed, run.detail)
            let lines = run.stdout.replacingOccurrences(of: root.path, with: "/work")
                .replacingOccurrences(of: root.path.replacingOccurrences(of: "/", with: "\\/"), with: "\\/work")
            let file = folder.appendingPathComponent(outcome + ".ndjson")
            guard run.status != nil, lines.contains("\"event\":\"\(outcome)\"") else {
                XCTFail("Missing terminal event — \(run.detail) \(lines)")
                return
            }
            if ProcessInfo.processInfo.environment["LUNGFISH_RECAPTURE_CLI_EVENTS"] == "1" {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(lines.utf8).write(to: file, options: .atomic)
            }
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), lines)
            // A second invocation must refuse to overwrite the first output.
            let data = try Data(contentsOf: output.appendingPathComponent("coverage.json"))
            let report = try JSONDecoder().decode(CoverageRegionWorkflow.Report.self, from: data)
            XCTAssertEqual(report.bases, 1000)
            XCTAssertEqual(report.histogram, [0: 900, 1: 100])
            XCTAssertEqual(report.intervals.map(\.display), ["chr1:1-99", "chr1:150-199", "chr1:250-1000"])
            let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: output))
            for item in record.outputs {
                let saved = URL(fileURLWithPath: item.path)
                XCTAssertEqual(try ProvenanceFileHasher.sha256(of: saved), item.checksumSHA256)
            }
        }
    }
}
