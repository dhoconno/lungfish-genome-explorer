// ViralReconSharedSampleNamePlatformWordsTests.swift - The same-name refusal fits the platform and the kind of input (X4-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

final class ViralReconSharedSampleNamePlatformWordsTests: XCTestCase {
    /// A resolved input at `path`. A bundle is named by its `.lungfishfastq` folder and a plain FASTQ by its file.
    private func input(_ path: String, name: String, platform: ViralReconPlatform) -> ViralReconResolvedInput {
        ViralReconResolvedInput(
            bundleURL: URL(fileURLWithPath: path),
            sampleName: name,
            fastqURLs: [URL(fileURLWithPath: path)],
            platform: platform,
            barcode: nil,
            sequencingSummaryURL: nil
        )
    }

    private func refusal(_ first: ViralReconResolvedInput, _ second: ViralReconResolvedInput) -> String? {
        XCTAssertThrowsError(try ViralReconInputResolver.makeSamples(from: [first, second]))
        do {
            _ = try ViralReconInputResolver.makeSamples(from: [first, second])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // VIRALRECON-SAME-NAME-WORDS-OVERCLAIM (S3). `makeSamples` refuses a repeated name on every platform, and the
    // words named an Illumina run only, so a Nanopore user got an Illumina fact and no reason of their own. What
    // viralrecon does with two Nanopore samples of one name was read from its source and not measured, so the words
    // claim only the one fact that follows from it, that the results of both go under one name.
    func testTwoNanoporeBundlesOfOneNameGetWordsOfTheirOwn() {
        let words = refusal(
            input("/runs/Run A/NTC.lungfishfastq", name: "NTC", platform: .nanopore),
            input("/runs/Run B/NTC.lungfishfastq", name: "NTC", platform: .nanopore)
        )

        XCTAssertEqual(
            words,
            "The inputs “Run A/NTC.lungfishfastq” and “Run B/NTC.lungfishfastq” both have the sample name “NTC”, "
                + "and a Nanopore run of viralrecon would write the results of both under that one name. "
                + "Rename the sample of one of them in its metadata, and run again."
        )
    }

    // The sample name of a plain FASTQ file is its file name, and it has no metadata to rename a sample in.
    func testTwoPlainFASTQFilesOfOneNameAreToldToRenameAFile() {
        let words = refusal(
            input("/runs/A/x.fastq.gz", name: "x", platform: .illumina),
            input("/runs/B/x.fastq.gz", name: "x", platform: .illumina)
        )

        XCTAssertEqual(
            words,
            "The inputs “A/x.fastq.gz” and “B/x.fastq.gz” both have the sample name “x”, "
                + "and an Illumina run of viralrecon would join their reads into one sample. "
                + "Rename one of the files, and run again."
        )
    }

    // The walk line, `--input A/x.fastq.gz --input B/x.fastq.gz --platform nanopore`: both faults at once.
    func testTwoPlainNanoporeFilesOfOneNameGetBothClausesOfTheirOwn() {
        let words = refusal(
            input("/runs/A/x.fastq.gz", name: "x", platform: .nanopore),
            input("/runs/B/x.fastq.gz", name: "x", platform: .nanopore)
        )

        XCTAssertEqual(
            words,
            "The inputs “A/x.fastq.gz” and “B/x.fastq.gz” both have the sample name “x”, "
                + "and a Nanopore run of viralrecon would write the results of both under that one name. "
                + "Rename one of the files, and run again."
        )
    }

    // A bundle and a plain file can each be fixed in its own way, and the words say both.
    func testABundleAndAPlainFileAreToldWhatEachCanDo() {
        let words = refusal(
            input("/runs/A/x.lungfishfastq", name: "x", platform: .illumina),
            input("/runs/B/x.fastq.gz", name: "x", platform: .illumina)
        )

        XCTAssertEqual(
            words,
            "The inputs “x.lungfishfastq” and “x.fastq.gz” both have the sample name “x”, "
                + "and an Illumina run of viralrecon would join their reads into one sample. "
                + "Rename the sample of the bundle in its metadata, or rename the file, and run again."
        )
    }

    // The letter-case sentence is platform-neutral already, and its last sentence follows the kind of input too.
    func testTwoPlainFilesThatDifferOnlyInLetterCaseAreToldToRenameAFile() {
        let words = refusal(
            input("/runs/A/Sample_1.fastq.gz", name: "Sample_1", platform: .nanopore),
            input("/runs/B/sample_1.fastq.gz", name: "sample_1", platform: .nanopore)
        )

        XCTAssertEqual(
            words,
            "The inputs “A/Sample_1.fastq.gz” and “B/sample_1.fastq.gz” have the sample names “Sample_1” and "
                + "“sample_1”, which differ only in letter case, and viralrecon's result files for the two would "
                + "replace each other on a disk that ignores case. Rename one of the files, and run again."
        )
    }
}
