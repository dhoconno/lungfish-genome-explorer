// ExtractReadsPlaceholderAlignmentRefusalTests.swift - extract reads refuses the alignment of placeholder reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane FLUIDIGM-3, review FLUIDIGM-BIO B1 (ruling BIO-FLUIDIGM-CHILDREN item 7). `lungfish extract reads` wraps the reads
// it pulls from a BAM in a plain bundle that no mark can sit on, and the mapping viewer's "Extract Reads... (original
// reads)" runs this command on the BAM of the mapping. Mapping keeps the FASTQ quality string, so the BAM of mapped
// Fluidigm reads holds `I` on every base and the bundle opened with Mean Q 40.0. Both BAM routes (`--by-region` and `--by-id
// --bam`) now end in the refusal of the read-ID extraction before any tool runs. The command builds its own extraction
// service with the shared tool runner, so the case plants no stand-in samtools: the refusal words and the empty output
// folder show that nothing past the refusal ran. The helper's own cases are in `ReadExtractionAlignmentProvenanceTests`.
//
// Lane FLUIDIGM-4, review FLUIDIGM-3 (BIO) B1. The app's argv, `AlignmentReadExtractionInvocation.arguments`, always carries
// `--index`, which sends the command down the evidence route, and that route had no refusal. The cases at the end run the
// app's own argv for both selections the app makes and for the original FASTQs of the run, and end in the same words.

import XCTest
import ArgumentParser
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

final class ExtractReadsPlaceholderAlignmentRefusalTests: XCTestCase {

    /// W4-8 (ruling BIO-a L1). An alignment mapped from reads built from counts together with reads whose scores were
    /// measured is refused whole, since the mark of what is extracted is read from its first 64 reads only. Red when the
    /// helper names no bundle, since the command then goes on to samtools with a BAM of two bytes.
    func testTheExtractReadsCommandRefusesAnAlignmentMappedFromCountedAndMeasuredReads() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractPlaceholderBAM")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: counted, also: measured)
        let ids = root.appendingPathComponent("ids.txt")
        try "r1\n".write(to: ids, atomically: true, encoding: .utf8)

        let routes: [(name: String, output: String, arguments: [String])] = [
            ("by region", "region-out.fastq", ["--by-region", "--bam", bam.path, "--region", "chr1:1-100"]),
            ("by read ID", "ids-out.fastq", ["--by-id", "--ids", ids.path, "--bam", bam.path]),
        ]
        for route in routes {
            let output = root.appendingPathComponent(route.output).standardizedFileURL
            let argv = route.arguments + ["-o", output.path]
            var cmd = try ExtractReadsSubcommand.parse(argv)
            cmd.testingRawArgs = argv
            try cmd.validate()
            do {
                try await cmd.run()
                XCTFail("\(route.name): the extraction of an alignment of placeholder reads ran")
            } catch {
                let words = ExtractReadsSubcommand.message(for: error)
                XCTAssertTrue(words.contains("counted.lungfishfastq"), "\(route.name): the words name the bundle: \(words)")
                XCTAssertTrue(
                    words.contains("built from sequence counts"),
                    "\(route.name): the words say where the reads come from: \(words)"
                )
                XCTAssertNotEqual(ExtractReadsSubcommand.exitCode(for: error).rawValue, 0, "\(route.name): a refusal exits nonzero")
            }
            let written = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(output.deletingPathExtension().lastPathComponent) }
            XCTAssertEqual(written, [], "\(route.name): a refusal writes no output")
        }
    }

    // MARK: - The app's own argv (FLUIDIGM-4)

    /// "Extract Reads... (original reads)" and "Extract Reads in Selected Region" run the argv of `AlignmentReadExtractionInvocation`
    /// with `--index`. Both selections over the alignment of placeholder reads end in the refusal of the read-ID extraction,
    /// before the evidence is hashed or a tool runs, and no bundle is written. Red when the evidence route has no check: the
    /// run goes on to hash and to samtools and ends in other words.
    func testTheEvidenceRouteRefusesTheAlignmentMappedFromCountedAndMeasuredReadsThatTheAppExtracts() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidencePlaceholderBAM")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: counted, also: measured)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)

        for (name, selection) in appSelections(ids: ids) {
            let failure = try await runTheAppsArgv(selection, bam: bam, index: index, root: root)
            guard let error = failure else {
                XCTFail("\(name): the extraction of an alignment of placeholder reads ran")
                continue
            }
            let words = ExtractReadsSubcommand.message(for: error)
            XCTAssertTrue(words.contains("counted.lungfishfastq"), "\(name): the words name the bundle: \(words)")
            XCTAssertTrue(words.contains("built from sequence counts"), "\(name): the words say where the reads come from: \(words)")
            XCTAssertNotEqual(ExtractReadsSubcommand.exitCode(for: error).rawValue, 0, "\(name): a refusal exits nonzero")
            XCTAssertEqual(try outputs(in: root), [], "\(name): a refusal writes no bundle")
        }
    }

    /// Reads named from the original FASTQs of the run (`--source`): a FASTQ of placeholder reads is refused whatever record the
    /// alignment holds, and this BAM has none.
    func testTheEvidenceRouteRefusesSourceFASTQsOfCountedAndMeasuredReads() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidencePlaceholderSource")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignmentWithoutRecord(in: root)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [counted, measured].map { $0.appendingPathComponent("reads.fastq") },
            keepReadPairs: true, recordsWithoutSequence: 0
        ))

        let failure = try await runTheAppsArgv(selection, bam: bam, index: index, root: root)
        guard let error = failure else { return XCTFail("the extraction of source FASTQs of placeholder reads ran") }
        let words = ExtractReadsSubcommand.message(for: error)
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the bundle: \(words)")
        XCTAssertTrue(words.contains("built from sequence counts"), "the words say where the reads come from: \(words)")
        XCTAssertNotEqual(ExtractReadsSubcommand.exitCode(for: error).rawValue, 0, "a refusal exits nonzero")
        XCTAssertEqual(try outputs(in: root), [], "a refusal writes no bundle")
    }

    /// W14-2 (FLUIDIGM-SOURCE-NAME-NESTED-FILE). Source FASTQs nested below the folder of their bundle are named in the refusal
    /// by their bundles, as the alignment's inputs are, and not by `reads.fastq`, the file that every bundle holds.
    func testTheEvidenceRouteNamesTheBundlesOfNestedSourceFASTQsInItsRefusal() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceNestedSource")
        defer { TestTempDirectory.cleanup(root) }
        func nested(_ bundle: URL, under path: String) throws -> URL {
            let folder = bundle.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("reads.fastq")
            try FileManager.default.copyItem(at: bundle.appendingPathComponent("reads.fastq"), to: file)
            return file
        }
        let counted = try nested(try makeBundle(in: root, named: "counted"), under: "payload")
        let measured = try nested(try makeBundle(in: root, named: "measured", marked: false), under: "a/b")
        let bam = try makeAlignmentWithoutRecord(in: root)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [counted, measured], keepReadPairs: true, recordsWithoutSequence: 0
        ))

        let failure = try await runTheAppsArgv(selection, bam: bam, index: index, root: root)
        guard let error = failure else { return XCTFail("the extraction of nested source FASTQs of counted and measured reads ran") }
        let words = ExtractReadsSubcommand.message(for: error)
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the counted bundle: \(words)")
        XCTAssertTrue(words.contains("measured.lungfishfastq"), "the words name the measured bundle: \(words)")
        XCTAssertFalse(words.contains("reads.fastq"), "the words name no file that every bundle holds: \(words)")
    }

    /// Control (BIO 3, W14-2 FLUIDIGM-MEASURED-CONTROL-ENDS-ANYWHERE): the same two selections over the alignment of reads whose
    /// scores were measured are not refused, and each run reaches its stager, the step that runs samtools. The stagers are
    /// stand-ins that note the call and stop, so a run that ends for another reason before them (a refusal, a missing file, a
    /// failed contig check) is told from one that reached the tool. The form before this one passed for any ending but the
    /// refusal's words.
    func testTheEvidenceRouteDoesNotRefuseTheAlignmentOfMeasuredReads() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceMeasuredBAM")
        defer { TestTempDirectory.cleanup(root) }
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: measured)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)

        for (name, selection) in appSelections(ids: ids) {
            let invocation = AlignmentReadExtractionInvocation(
                alignmentURL: bam, indexURL: index, decodingReferenceURL: nil, selection: selection,
                readsName: "out", outputURL: root.appendingPathComponent("out.lungfishfastq")
            )
            let reached = StagerLog()
            var stages = ExtractReadsEvidenceStages()
            stages.header = { _ in "@SQ\tSN:chr1\tLN:1000\n" }
            stages.region = { _ in
                await reached.add("region")
                throw ReachedTheStager()
            }
            stages.sources = { _, _, _ in
                await reached.add("sources")
                throw ReachedTheStager()
            }
            stages.alignment = { _, _, _ in
                await reached.add("alignment")
                throw ReachedTheStager()
            }
            do {
                _ = try await ExtractReadsSubcommand.extractEvidence(invocation, stages: stages)
                XCTFail("\(name): the stand-in stager stops the run, so it cannot end without an error")
            } catch is ReachedTheStager {
                // The run passed the refusal check, the hashing and the contig check, and reached its stager.
            } catch {
                XCTFail("\(name): the run ended before its stager: \(ExtractReadsSubcommand.message(for: error))")
            }
            let stager = name == "by region" ? "region" : "alignment"
            let calls = await reached.names
            XCTAssertEqual(calls, [stager], "\(name): the run reaches its stager once")
        }
    }

    // MARK: - A source file written for the run (FLUIDIGM-4 BIO review B1)

    /// "Extract Reads... (original reads)" passes the mapping record's input files as `--source`. A mapping that ran on a file
    /// written for its run (a subsample, a trim, a chunk or a concatenation of counted reads) names that file, which sits in no
    /// bundle and so reads as measured. The record of the run beside the alignment names the bundle of placeholder reads, so the
    /// refusal stands. Red when the evidence route reads the source files only: the run goes on to samtools and ends in other words.
    func testTheEvidenceRouteRefusesALooseSourceFileWhenTheRunRecordNamesCountedAndMeasuredReads() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidencePlaceholderLooseSource")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: counted, also: measured)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let staged = try makeStagedFile(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [staged], keepReadPairs: true, recordsWithoutSequence: 0
        ))

        let failure = try await runTheAppsArgv(selection, bam: bam, index: index, root: root)
        guard let error = failure else { return XCTFail("the extraction of a loose source file of placeholder reads ran") }
        let words = ExtractReadsSubcommand.message(for: error)
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the bundle: \(words)")
        XCTAssertTrue(words.contains("built from sequence counts"), "the words say where the reads come from: \(words)")
        XCTAssertNotEqual(ExtractReadsSubcommand.exitCode(for: error).rawValue, 0, "a refusal exits nonzero")
        XCTAssertEqual(try outputs(in: root), [], "a refusal writes no bundle")
    }

    /// Control (BIO 3): the same loose source file over the alignment of a mapping of reads whose scores were measured is not
    /// refused. The BAM has two bytes, so the run ends in the tool's own words, never in the refusal's.
    func testTheEvidenceRouteDoesNotRefuseALooseSourceFileOfMeasuredReads() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceMeasuredLooseSource")
        defer { TestTempDirectory.cleanup(root) }
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: measured)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let staged = try makeStagedFile(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [staged], keepReadPairs: true, recordsWithoutSequence: 0
        ))

        let failure = try await runTheAppsArgv(selection, bam: bam, index: index, root: root)
        if let error = failure {
            let words = ExtractReadsSubcommand.message(for: error)
            XCTAssertFalse(words.contains("built from sequence counts"), "reads with measured scores are not refused: \(words)")
        }
    }

    // MARK: - The words of the refusal (W4-8, ruling FLUIDIGM-MAPPED-MIX-REFUSES-ALL)

    /// An alignment mapped from reads built from counts together with measured reads is refused whole, and the words say that
    /// no read of the alignment was extracted and name the measured input beside the counted bundle. The sentence that
    /// extracted reads would show their scores as measured is not true of a mix, which is marked by its first 64 reads only.
    func testTheRefusalOfAMixedMappingNamesTheMeasuredInputs() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractMixedMappingWords")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let measured = try makeBundle(in: root, named: "measured", marked: false)
        let bam = try makeAlignment(in: root, mappedFrom: counted, also: measured)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)

        let argv = ["--by-id", "--ids", ids.path, "--bam", bam.path, "-o", root.appendingPathComponent("plain-out.fastq").path]
        var plain = try ExtractReadsSubcommand.parse(argv)
        plain.testingRawArgs = argv
        try plain.validate()
        var refusals: [(route: String, error: Error?)] = []
        do {
            try await plain.run()
            refusals.append(("by read ID, plain", nil))
        } catch {
            refusals.append(("by read ID, plain", error))
        }
        for (name, selection) in appSelections(ids: ids) {
            refusals.append((name, try await runTheAppsArgv(selection, bam: bam, index: index, root: root)))
        }

        for (route, error) in refusals {
            let words = try XCTUnwrap(error.map { ExtractReadsSubcommand.message(for: $0) }, "\(route): the extraction of a mixed mapping ran")
            XCTAssertTrue(words.contains("No read of the alignment was extracted"), "\(route): the words say nothing was extracted: \(words)")
            XCTAssertTrue(words.contains("counted.lungfishfastq"), "\(route): the words name the counted bundle: \(words)")
            XCTAssertTrue(words.contains("measured.lungfishfastq"), "\(route): the words name the measured input: \(words)")
            XCTAssertFalse(words.contains("would show them as measured"), "\(route): a mix is not shown as measured: \(words)")
            XCTAssertTrue(
                words.contains("Map the counted reads and the measured reads in separate runs"),
                "\(route): the words give a next step: \(words)"
            )
        }
    }

    // MARK: - Reads built from counts only (W4-8, rulings FLUIDIGM-EXTRACT-REFUSED and FLUIDIGM-EXTRACT-REFUSAL-SCOPE)

    /// An alignment mapped only from reads built from sequence counts holds their `u000001;size=N` names and written `I`
    /// lines, so what is extracted from it is marked by its reads and reads "No quality scores". Both BAM routes run, and
    /// the BAM of two bytes ends each in the tool's own words, never in the refusal's. Red when the helper names the bundle.
    func testTheExtractReadsCommandDoesNotRefuseAnAlignmentOfCountedReadsOnly() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractCountedOnlyBAM")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let bam = try makeAlignment(in: root, mappedFrom: counted)
        let ids = try makeReadNames(in: root)

        let routes: [(name: String, output: String, arguments: [String])] = [
            ("by region", "region-out.fastq", ["--by-region", "--bam", bam.path, "--region", "chr1:1-100"]),
            ("by read ID", "ids-out.fastq", ["--by-id", "--ids", ids.path, "--bam", bam.path]),
        ]
        for route in routes {
            let argv = route.arguments + ["-o", root.appendingPathComponent(route.output).standardizedFileURL.path]
            var cmd = try ExtractReadsSubcommand.parse(argv)
            cmd.testingRawArgs = argv
            try cmd.validate()
            do {
                try await cmd.run()
            } catch {
                let words = ExtractReadsSubcommand.message(for: error)
                XCTAssertFalse(words.contains("built from sequence counts"), "\(route.name): counted reads alone are not refused: \(words)")
            }
        }
    }

    /// The same alignment through the app's own argv, for both selections the mapping viewer makes.
    func testTheEvidenceRouteDoesNotRefuseTheAlignmentOfCountedReadsOnly() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceCountedOnlyBAM")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let bam = try makeAlignment(in: root, mappedFrom: counted)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)

        for (name, selection) in appSelections(ids: ids) {
            if let error = try await runTheAppsArgv(selection, bam: bam, index: index, root: root) {
                let words = ExtractReadsSubcommand.message(for: error)
                XCTAssertFalse(words.contains("built from sequence counts"), "\(name): counted reads alone are not refused: \(words)")
            }
        }
    }

    /// The original FASTQs of the run (`--source`), when every one is reads built from counts, are extracted from.
    func testTheEvidenceRouteDoesNotRefuseSourceFASTQsOfCountedReadsOnly() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceCountedOnlySource")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let bam = try makeAlignmentWithoutRecord(in: root)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [counted.appendingPathComponent("reads.fastq")], keepReadPairs: true, recordsWithoutSequence: 0
        ))

        if let error = try await runTheAppsArgv(selection, bam: bam, index: index, root: root) {
            let words = ExtractReadsSubcommand.message(for: error)
            XCTAssertFalse(words.contains("built from sequence counts"), "counted reads alone are not refused: \(words)")
        }
    }

    /// A source file written for the run, whose run record names reads built from counts only, is not refused either.
    func testTheEvidenceRouteDoesNotRefuseALooseSourceFileWhenTheRunRecordNamesCountedReadsOnly() async throws {
        let root = try TestTempDirectory.make(prefix: "ExtractEvidenceCountedOnlyLooseSource")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let bam = try makeAlignment(in: root, mappedFrom: counted)
        let index = try makeIndex(for: bam)
        let ids = try makeReadNames(in: root)
        let selection = AlignmentReadExtractionInvocation.Selection.readNames(.init(
            file: ids, sourceFASTQs: [try makeStagedFile(in: root)], keepReadPairs: true, recordsWithoutSequence: 0
        ))

        if let error = try await runTheAppsArgv(selection, bam: bam, index: index, root: root) {
            let words = ExtractReadsSubcommand.message(for: error)
            XCTAssertFalse(words.contains("built from sequence counts"), "counted reads alone are not refused: \(words)")
        }
    }

    // MARK: - A plain FASTQ the mapper ran on beside a counted bundle (W4-8 review B1)

    /// `lungfish map` given a counted bundle's payload and a plain FASTQ records both in `inputFASTQPaths`. The plain file
    /// sits in no bundle, and its reads were measured, so the mapping mixes the two kinds and is refused, with the file named.
    /// Red when every mapper input in no bundle is left unlisted: the counted bundle is then the only input and nothing refuses.
    func testAMappingOfACountedBundleAndAPlainMeasuredFASTQIsRefusedAndNamesTheFile() throws {
        let root = try TestTempDirectory.make(prefix: "ExtractMixedPlainFASTQ")
        defer { TestTempDirectory.cleanup(root) }
        let counted = try makeBundle(in: root, named: "counted")
        let plain = root.appendingPathComponent("plain.fastq")
        try "@r1\nACGTACGT\n+\n5555IIII\n".write(to: plain, atomically: true, encoding: .utf8)
        let bam = try makeAlignment(in: root, inputFASTQURLs: [counted.appendingPathComponent("reads.fastq"), plain])

        let refusal = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam), "a mapping of counted and measured reads is refused")
        let words = try XCTUnwrap(refusal.errorDescription)
        XCTAssertTrue(words.contains("plain.fastq"), "the words name the measured file: \(words)")
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the counted bundle: \(words)")
    }

    /// A mapping that ran on a file written for its run, of counted reads, beside its reference: the record names the
    /// counted bundle and `reference.fa` among `inputFiles`. Neither the staged file nor the reference is a measured input.
    func testAMappingOfAStagedFileOfCountedReadsBesideItsReferenceIsNotRefused() throws {
        let root = try TestTempDirectory.make(prefix: "ExtractCountedStagedFile")
        defer { TestTempDirectory.cleanup(root) }
        let bam = try makeCountedStagedMapping(in: root)

        XCTAssertNil(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam), "a mapping of counted reads alone is not refused")
    }

    /// The same mapping once its staged file was removed. A missing file says nothing of its reads.
    func testAMappingWhoseStagedFileWasRemovedIsNotRefused() throws {
        let root = try TestTempDirectory.make(prefix: "ExtractCountedStagedFileRemoved")
        defer { TestTempDirectory.cleanup(root) }
        let bam = try makeCountedStagedMapping(in: root)
        try FileManager.default.removeItem(at: root.appendingPathComponent("staged/materialized.fastq"))

        XCTAssertNil(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam), "a removed staged file is not a measured input")
    }

    // MARK: - Fixtures

    /// A mapping whose mapper ran on `staged/materialized.fastq`, three records built from counts, with the counted bundle
    /// and `reference.fa` recorded among `inputFiles`, as a mapping of a derived bundle records them.
    private func makeCountedStagedMapping(in root: URL) throws -> URL {
        let counted = try makeBundle(in: root, named: "counted")
        let staged = try makeStagedFile(
            in: root, records: "@u000001;size=18\nACGTACGT\n+\nIIIIIIII\n@u000002;size=11\nTTGGCCAA\n+\nIIIIIIII\n@u000003;size=7\nCCCCAAAA\n+\nIIIIIIII\n"
        )
        let reference = root.appendingPathComponent("reference.fa")
        try ">chr1\nACGTACGTACGT\n".write(to: reference, atomically: true, encoding: .utf8)
        return try makeAlignment(
            in: root, inputFASTQURLs: [staged],
            inputFiles: [LungfishWorkflow.FileRecord(path: counted.path), LungfishWorkflow.FileRecord(path: reference.path)]
        )
    }

    /// A file the mapping wrote for its run, `staged/materialized.fastq`, in no bundle.
    private func makeStagedFile(in root: URL, records: String = "@r1\nACGTACGT\n+\nIIIIIIII\n") throws -> URL {
        let folder = root.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("materialized.fastq")
        try records.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    /// The two selections the mapping viewer makes over its alignment: the reads of a region, and the reads of named records.
    private func appSelections(ids: URL) -> [(name: String, selection: AlignmentReadExtractionInvocation.Selection)] {
        [
            ("by region", .regions(["chr1:1-100"], minimumMapQ: nil, excludedFlags: nil, readGroups: [])),
            ("by read name", .readNames(.init(file: ids, sourceFASTQs: [], keepReadPairs: true, recordsWithoutSequence: 0))),
        ]
    }

    /// Runs the argv the app runs for `selection`, `invocation.arguments` after `extract reads`, and returns the error it ends in,
    /// or nil when it ends without one.
    private func runTheAppsArgv(
        _ selection: AlignmentReadExtractionInvocation.Selection, bam: URL, index: URL, root: URL
    ) async throws -> Error? {
        let invocation = AlignmentReadExtractionInvocation(
            alignmentURL: bam, indexURL: index, decodingReferenceURL: nil, selection: selection,
            readsName: "out", outputURL: root.appendingPathComponent("out.lungfishfastq")
        )
        let argv = Array(invocation.arguments.dropFirst(2))
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        try cmd.validate()
        do {
            try await cmd.run()
            return nil
        } catch {
            return error
        }
    }

    /// What the runs wrote under `root` with the output's name.
    private func outputs(in root: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("out") }
    }

    /// A two-byte index beside the BAM, `mapped.bam.bai`, which the app's argv names with `--index`.
    private func makeIndex(for bam: URL) throws -> URL {
        let index = bam.appendingPathExtension("bai")
        try Data([0x1F, 0x8B]).write(to: index)
        return index
    }

    /// A file of one read name, which the app writes beside the bundle before the run.
    private func makeReadNames(in root: URL) throws -> URL {
        let ids = root.appendingPathComponent("ids.txt")
        try "r1\n".write(to: ids, atomically: true, encoding: .utf8)
        return ids
    }

    /// A BAM of two bytes in a folder with no mapping record.
    private func makeAlignmentWithoutRecord(in root: URL) throws -> URL {
        let folder = root.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bam = folder.appendingPathComponent("mapped.bam")
        try Data([0x1F, 0x8B]).write(to: bam)
        return bam
    }

    /// A `.lungfishfastq` bundle of one read. `marked` puts the placeholder mark on its derived manifest.
    private func makeBundle(in root: URL, named name: String, marked: Bool = true) throws -> URL {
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
                qualityScoresArePlaceholders: marked ? true : nil
            ),
            in: bundle
        )
        return bundle
    }

    /// A folder as a mapping run leaves it: `mapped.bam` of two bytes beside a `mapping-provenance.json` whose mapper ran on
    /// the payload of `bundle`.
    private func makeAlignment(in root: URL, mappedFrom bundle: URL, also other: URL? = nil) throws -> URL {
        try makeAlignment(
            in: root, inputFASTQURLs: ([bundle] + (other.map { [$0] } ?? [])).map { $0.appendingPathComponent("reads.fastq") }
        )
    }

    /// The same folder, whose mapper ran on `inputFASTQURLs` and whose record holds `inputFiles`.
    private func makeAlignment(in root: URL, inputFASTQURLs: [URL], inputFiles: [LungfishWorkflow.FileRecord] = []) throws -> URL {
        let folder = root.appendingPathComponent("mapping", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bam = folder.appendingPathComponent("mapped.bam")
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
            inputFASTQURLs: inputFASTQURLs,
            referenceFASTAURL: root.appendingPathComponent("reference.fa"),
            mapperInvocation: MappingCommandInvocation(label: "minimap2", argv: ["minimap2", "-a"]),
            normalizationInvocations: [],
            mapperVersion: "test",
            samtoolsVersion: "test",
            wallClockSeconds: 1,
            inputFiles: inputFiles,
            exitStatus: 0
        ).save(to: folder)
        return bam
    }
}

/// The stagers that a run on measured reads reached, in order (the control of FLUIDIGM-MEASURED-CONTROL-ENDS-ANYWHERE).
private actor StagerLog {
    private(set) var names: [String] = []

    func add(_ name: String) {
        names.append(name)
    }
}

/// What a stand-in stager throws to stop a run that reached it.
private struct ReachedTheStager: Error {}
