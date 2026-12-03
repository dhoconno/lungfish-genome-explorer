// ReadExtractionScoreKindFixtures.swift - Bundles, loose files and mapping records for the score-kind cases of read extraction
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-8. The cases ask `ReadExtractionService.scoreOrigins` and `mixedScoreRefusal`, which every extraction route asks
// before any folder or tool: a read-ID extraction (`ReadExtractionService.swift`), both BAM routes of `extract reads` and its
// evidence route, which the app's "Extract Reads..." runs.

import Foundation
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

enum ReadExtractionScoreKindFixtures {
    /// Two records as `CountedFASTQMaterializer` writes them: `u000001;size=N` names and the written `I` on every base.
    static let countedRecords = "@u000001;size=18\nACGTACGT\n+\nIIIIIIII\n@u000002;size=11\nTTGGCCAA\n+\nIIIIIIII\n"

    /// Two records of measured scores.
    static let measuredRecords = "@r1\nACGTACGT\n+\n5555IIII\n@r2\nTTGGCCAA\n+\n++55IIII\n"

    /// A `.lungfishfastq` bundle of one read, `reads.fastq`. `placeholders` puts the mark on its derived manifest.
    static func makeBundle(in root: URL, named name: String, placeholders: Bool) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "@r1\nACGTACGT\n+\nIIIIIIII\n".write(
            to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8
        )
        let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 1)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: ".", rootBundleRelativePath: ".",
                rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
                lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .singleEnd,
                qualityScoresArePlaceholders: placeholders ? true : nil
            ),
            in: bundle
        )
        return bundle
    }

    /// A FASTQ file at `path` under `root`, in no bundle, holding `records`.
    static func makeFile(in root: URL, at path: String, records: String) throws -> URL {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try records.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    /// A folder as a mapping run leaves it: `x.bam` of two bytes beside a `mapping-provenance.json` that records the files
    /// the mapper ran on (`mapperRanOn`) and the inputs as the run found them (`inputRecords`). Returns the BAM.
    static func makeAlignment(in root: URL, named name: String, mapperRanOn: [URL], inputRecords: [URL] = []) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bam = folder.appendingPathComponent("x.bam")
        try Data([0x1F, 0x8B]).write(to: bam)
        try MappingProvenance(
            mapper: .minimap2,
            modeID: "short-read-default",
            sampleName: "Sample",
            pairedEnd: false,
            threads: 1,
            minimumMappingQuality: 0,
            includeSecondary: true,
            includeSupplementary: true,
            advancedArguments: [],
            inputFASTQURLs: mapperRanOn,
            referenceFASTAURL: root.appendingPathComponent("reference.fa"),
            mapperInvocation: MappingCommandInvocation(label: "minimap2", argv: ["minimap2", "-a"]),
            normalizationInvocations: [],
            mapperVersion: "test",
            samtoolsVersion: "test",
            wallClockSeconds: 1,
            inputFiles: inputRecords.map { FileRecord(path: $0.path, role: .input) },
            exitStatus: 0
        ).save(to: folder)
        return bam
    }
}
