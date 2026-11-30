// ExtractedCountedReadsDisplayTests.swift - The child of a read-ID extraction from counted reads reads "No quality scores"
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W4-8 (backlog zero 2026-11-29), ruling FLUIDIGM-EXTRACT-REFUSED (BIO-a L1). A read-ID extraction from reads built
// from sequence counts keeps the `u000001;size=N` names and the written `I` lines, so the child bundle opens with the
// Mean Q card of reads that carry no measured score, whatever the source bundle's manifest says. A measure of the child's
// own reads still gives the written Q40, which is the figure the dashboard never shows for it.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

final class ExtractedCountedReadsDisplayTests: XCTestCase {

    func testTheChildOfAnIDExtractionFromCountedReadsReadsNoQualityScores() async throws {
        let root = try TestTempDirectory.make(prefix: "extracted-counted-display")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = root.appendingPathComponent("counted.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let source = bundle.appendingPathComponent("reads.fastq")
        try (1...4).map { "@u\(String(format: "%06d", $0));size=\(9 - $0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
            .write(to: source, atomically: true, encoding: .utf8)

        let service = try standInService(in: root)
        let result = try await service.extractByReadIDs(config: ReadIDExtractionConfig(
            sourceFASTQs: [source], readIDs: ["u000001;size=8", "u000002;size=7", "u000004;size=5"],
            outputDirectory: root.appendingPathComponent("out", isDirectory: true), outputBaseName: "picked"
        ))
        let child = try await service.createBundle(
            from: result, sourceName: "counted", selectionDescription: "extract",
            metadata: ExtractionMetadata(sourceDescription: "counted", toolName: "extract reads"), in: root
        )

        let payload = child.appendingPathComponent(try XCTUnwrap(result.fastqURLs.first).lastPathComponent)
        let measured = try await FASTQReader(validateSequence: false).computeStatistics(from: payload, sampleLimit: 0).statistics
        XCTAssertEqual(measured.readCount, 3)
        XCTAssertEqual(String(format: "%.1f", measured.meanQuality), "40.0", "a measure of the written scores gives Q40")
        let shown = FASTQStatisticsDisplayRules.statisticsToShow(measured, readsAt: payload)
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(shown), "No quality scores", "the Mean Q card of the child")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(shown), "No quality scores", "Q20 of the child")
    }

    /// A service whose seqkit writes the records of the source that the ID file names, gzipped as `seqkit grep -f` does,
    /// and counts the records of a file for `stats`.
    private func standInService(in root: URL) throws -> ReadExtractionService {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let bin = home.appendingPathComponent(".lungfish/conda/envs/seqkit/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = """
        #!/bin/bash
        if [ "$1" = "grep" ]; then
          /usr/bin/awk 'NR == FNR { want[$1] = 1; next } FNR % 4 == 1 { keep = (substr($1, 2) in want) } keep { print }' "$3" "$4" | /usr/bin/gzip -c > "$6"
          exit 0
        fi
        count=$(/usr/bin/gzip -dc "$3" | /usr/bin/awk 'END { print NR / 4 }')
        printf 'file\\tformat\\ttype\\tnum_seqs\\n%s\\tFASTQ\\tDNA\\t%s\\n' "$3" "$count"

        """
        let tool = bin.appendingPathComponent("seqkit")
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return ReadExtractionService(toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview))
    }
}
