import Foundation
import LungfishIO
import os
import XCTest
@testable import LungfishWorkflow

/// PRIMALSCHEME3-SHORT-INPUT-WORDS. An input shorter than the minimum amplicon span cannot hold one amplicon, so the
/// tool stops on it with its whole stderr and no input named. The design is refused before the tool runs instead.
final class PrimalScheme3ShortInputTests: XCTestCase {
    /// The eight PR8 segments of the PrimalScheme3 probe (D2), at their real record lengths.
    private static let pr8: [(name: String, length: Int)] = [
        ("NC_002023.1", 2341), ("NC_002021.1", 2341), ("NC_002022.1", 2233), ("NC_002017.1", 1778),
        ("NC_002019.1", 1565), ("NC_002018.1", 1413), ("NC_002016.1", 1027), ("NC_002020.1", 890),
    ]

    private func makeRequest(
        _ segments: [(name: String, length: Int)], size: Int = 1200, minimum: Int = 1080, maximum: Int = 1320,
        grouping: PrimerAnalysisGrouping = .independent
    ) throws -> PrimalScheme3DesignRequest {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("short-input-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var inputs: [URL] = []
        var checksums: [URL: String] = [:]
        for segment in segments {
            let url = root.appendingPathComponent("\(segment.name).fasta")
            let bases = String(String(repeating: "ACGT", count: segment.length / 4 + 1).prefix(segment.length))
            try Data(">\(segment.name)\n\(bases)\n".utf8).write(to: url)
            inputs.append(url)
            checksums[url] = try Primer3InputLoader.fingerprint(url)
        }
        return PrimalScheme3DesignRequest(
            inputURLs: inputs, destinationURL: root.appendingPathComponent("result.lungfishprimeranalysis"),
            options: .init(ampliconSize: size, poolCount: 2, ampliconSizeMinimum: minimum, ampliconSizeMaximum: maximum),
            grouping: grouping,
            invocation: .init(argv: ["lungfish", "primer", "design"], callerVersion: "test", explicitOptions: [:],
                              runtimeIdentity: .init()),
            expectedInputChecksums: checksums)
    }

    /// A stand-in tool that fails the way the real one does on a short input and counts its calls.
    private func pipeline(calls: OSAllocatedUnfairLock<Int>) -> PrimalScheme3DesignPipeline {
        PrimalScheme3DesignPipeline(runner: { command in
            calls.withLock { $0 += 1 }
            return .init(argv: ["/fixture/primalscheme3"] + command.arguments, stdout: "",
                         stderr: "Usage: primalscheme3 scheme-create [OPTIONS]\nNo valid primerpairs found in any MSA",
                         exitStatus: 64, version: PrimalScheme3DesignPipeline.toolVersion,
                         runtime: .init(executablePath: "/fixture/primalscheme3"), startedAt: Date(), endedAt: Date())
        })
    }

    func testPR8At1200NamesBothShortSegmentsAndTheMinimumBeforeTheToolRuns() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        do {
            _ = try await pipeline(calls: calls).run(request: try makeRequest(Self.pr8))
            XCTFail("Two of the eight segments are shorter than 1,080, so the design must be refused")
        } catch PrimalScheme3DesignError.invalidRequest(let words) {
            XCTAssertTrue(words.contains("NC_002016.1"), words)
            XCTAssertTrue(words.contains(1_027.formatted()), words)
            XCTAssertTrue(words.contains("NC_002020.1"), words)
            XCTAssertTrue(words.contains(890.formatted()), words)
            XCTAssertTrue(words.contains(1_080.formatted()), words)
            XCTAssertFalse(words.contains("NC_002023.1"), "an input that is long enough is not named: \(words)")
        } catch {
            XCTFail("Expected a refusal that names the short inputs before the run, got \(error)")
        }
        XCTAssertEqual(calls.withLock { $0 }, 0, "the tool must not run on a design that cannot succeed")
    }

    func testAnInputAsLongAsTheMinimumSpanIsNotRefusedAndOneBaseShorterIs() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        do {
            _ = try await pipeline(calls: calls).run(request: try makeRequest([("exactly_minimum", 1080)]))
        } catch PrimalScheme3DesignError.executionFailed {
            // The stand-in tool fails by design. Reaching it is the point.
        }
        XCTAssertEqual(calls.withLock { $0 }, 1, "the minimum span is inclusive, so 1,080 bases reach the tool")
        do {
            _ = try await pipeline(calls: calls).run(request: try makeRequest([("one_short", 1079)]))
            XCTFail("1,079 bases cannot hold a 1,080 base amplicon")
        } catch PrimalScheme3DesignError.invalidRequest(let words) {
            XCTAssertTrue(words.contains("one_short"), words)
        }
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }

    /// X4-8 review SF3 (ruling Q1). A combined panel with one short input is refused too, and only that input is named.
    /// Without the refusal the short segment would come out at 0% under a reason (a primer dimer in the shared pool)
    /// that is false for it, and the person should choose before the run between a panel without that segment and a
    /// smaller amplicon. This pins the ruling, so a later narrowing to "every input is short" is a red test.
    func testACombinedPanelWithOneShortInputIsRefusedBeforeTheToolRuns() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        do {
            _ = try await pipeline(calls: calls).run(
                request: try makeRequest([("NC_002023.1", 2341), ("NC_002020.1", 890)], grouping: .combined))
            XCTFail("One of the two segments is shorter than 1,080, so the combined panel must be refused")
        } catch PrimalScheme3DesignError.invalidRequest(let words) {
            XCTAssertTrue(words.contains("NC_002020.1"), words)
            XCTAssertTrue(words.contains(890.formatted()), words)
            XCTAssertFalse(words.contains("NC_002023.1"), "an input that is long enough is not named: \(words)")
        } catch {
            XCTFail("Expected a refusal that names the short input before the run, got \(error)")
        }
        XCTAssertEqual(calls.withLock { $0 }, 0, "the tool must not run on a panel that cannot succeed")
    }

    // MARK: - PRIMALSCHEME3-STAGES-RAW-STDERR
    //
    // The probe (lane W3A-18): the default selection on an aligned FASTA 1,000 columns wide whose first row holds 300
    // bases reached the tool, which stopped with its progress bars, its usage line and "No valid primerpairs found in
    // any MSA". The same MSA with its first row ungapped wrote an analysis. The tool pairs in first-row coordinates,
    // so the span that matters is the first row's bases, not the alignment's width. Coverage and allele selection
    // pair the same way and were refused only by the tool.

    func testAShortInputIsRefusedUnderTheDefaultSelection() throws {
        let input = try writeFASTA([("short300", bases(300))], name: "short300.fasta")
        let words = try XCTUnwrap(refusal([input], .legacy), "300 bases cannot hold a 360 base amplicon")
        XCTAssertTrue(words.contains("short300.fasta (\(300.formatted()) nt)"), words)
        XCTAssertTrue(words.contains(360.formatted()), words)
    }

    func testAShortInputIsRefusedUnderCoverageSelection() throws {
        let input = try writeFASTA([("short300", bases(300))], name: "short300.fasta")
        let words = try XCTUnwrap(refusal([input], .coverage),
                                  "coverage selection pairs on the first row too, so 300 bases hold no 360 base amplicon")
        XCTAssertTrue(words.contains("short300.fasta (\(300.formatted()) nt)"), words)
    }

    func testAShortInputIsRefusedUnderAlleleSelection() throws {
        let input = try writeFASTA([("short300", bases(300))], name: "short300.fasta")
        let words = try XCTUnwrap(refusal([input], .alleleCoverage),
                                  "allele selection pairs on the first row too, so 300 bases hold no 360 base amplicon")
        XCTAssertTrue(words.contains("short300.fasta (\(300.formatted()) nt)"), words)
    }

    func testAGappedFirstRowIsMeasuredByItsBasesNotTheAlignmentWidth() throws {
        let full = bases(1_000)
        let gapped = try writeFASTA([("first_short", String(full.prefix(300)) + String(repeating: "-", count: 700)),
                                     ("full", full)], name: "gapped.fasta")
        let words = try XCTUnwrap(refusal([gapped], .legacy),
                                  "the first row holds 300 bases in 1,000 columns, and the tool pairs on the first row")
        XCTAssertTrue(words.contains("gapped.fasta (\(300.formatted()) nt)"), words)
        XCTAssertFalse(words.contains(1_000.formatted()), "the width is not the span: \(words)")
        let longEnough = try writeFASTA([("first", String(full.prefix(360)) + String(repeating: ".", count: 640)),
                                         ("full", full)], name: "long-enough.fasta")
        XCTAssertNil(refusal([longEnough], .legacy), "360 bases of a gapped first row hold a 360 base amplicon")
    }

    private func writeFASTA(_ rows: [(name: String, sequence: String)], name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("short-input-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent(name)
        try Data(rows.map { ">\($0.name)\n\($0.sequence)\n" }.joined().utf8).write(to: url)
        return url
    }

    private func bases(_ count: Int) -> String {
        String(String(repeating: "ACGT", count: count / 4 + 1).prefix(count))
    }

    private func refusal(_ inputs: [URL], _ selection: PrimalScheme3SelectionAlgorithm) -> String? {
        let options = PrimalScheme3DesignOptions(ampliconSize: 400, poolCount: 2, ampliconSizeMinimum: 360,
                                                 ampliconSizeMaximum: 440, selectionAlgorithm: selection)
        do {
            try PrimalScheme3DesignError.refuseShortInputs(inputs, options: options)
            return nil
        } catch PrimalScheme3DesignError.invalidRequest(let words) {
            return words
        } catch {
            return "unexpected \(error)"
        }
    }
}
