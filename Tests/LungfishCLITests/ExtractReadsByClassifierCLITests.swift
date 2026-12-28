// ExtractReadsByClassifierCLITests.swift — Parse tests for --by-classifier strategy
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import ArgumentParser
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishCLI

/// Parse-only tests for the new `--by-classifier` strategy on
/// `lungfish extract reads`, plus the `--by-region --exclude-unmapped` flag and
/// regression coverage for the Option C `--by-db` rename
/// (`--sample`/`--accession`/`--taxid` → `--db-sample`/`--db-accession`/`--db-taxid`).
///
/// These tests do NOT execute extractions — they only confirm that
/// `ExtractReadsSubcommand.parse([...])` accepts/rejects the expected flag
/// combinations and that `validate()` enforces the per-tool requirements.
final class ExtractReadsByClassifierCLITests: XCTestCase {

    // MARK: - --by-classifier parse + validation tests
    //
    // ArgumentParser's `parse(...)` runs `validate()` automatically as part of
    // parsing, so the negative tests assert that `parse(...)` itself throws.
    // The positive tests still call `parse(...)` followed by an explicit
    // `validate()` to make the round-trip explicit.

    func testParse_byClassifier_esviritu_requiresAccession() throws {
        // Missing --accession should fail validation.
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "esviritu",
                "--result", "/tmp/fake.sqlite",
                "--sample", "S1",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_esviritu_withAccession_validates() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--sample", "S1",
            "--accession", "NC_001803",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertNoThrow(try cmd.validate())
    }

    func testParse_byClassifier_kraken2_requiresTaxon() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "kraken2",
                "--result", "/tmp/fake",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_kraken2_rejectsIncludeUnmappedMates() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "kraken2",
                "--result", "/tmp/fake",
                "--taxon", "9606",
                "--include-unmapped-mates",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_nonKraken2_acceptsIncludeUnmappedMates() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "taxtriage",
            "--result", "/tmp/fake",
            "--sample", "S1",
            "--accession", "NC_001803",
            "--include-unmapped-mates",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertNoThrow(try cmd.validate())
    }

    func testParse_byClassifier_multipleStrategiesFails() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier", "--by-region",
                "--tool", "esviritu",
                "--result", "/tmp/fake.sqlite",
                "--accession", "X",
                "--bam", "/tmp/x.bam",
                "--region", "chr1",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_invalidToolName_fails() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "bogus",
                "--result", "/tmp/fake",
                "--accession", "X",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_missingTool_fails() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--result", "/tmp/fake",
                "--accession", "X",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_missingResult_fails() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "esviritu",
                "--accession", "X",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_invalidFormat_fails() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier",
                "--tool", "nvd",
                "--result", "/tmp/fake",
                "--accession", "X",
                "--read-format", "bam",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_perSampleSelection_groupsAccessions() throws {
        // Two samples; each sample's --accession flags bind to the immediately
        // preceding --sample. The grouping is reconstructed by walking the raw
        // argv, which the test passes to `buildClassifierSelectors(rawArgs:)`
        // explicitly because the production default reads CommandLine.arguments
        // (which holds xctest's argv during the test run).
        let argv = [
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--sample", "A",
            "--accession", "NC_111",
            "--accession", "NC_222",
            "--sample", "B",
            "--accession", "NC_333",
            "-o", "/tmp/out.fastq",
        ]
        let cmd = try ExtractReadsSubcommand.parse(argv)
        XCTAssertNoThrow(try cmd.validate())
        let selectors = cmd.buildClassifierSelectors(rawArgs: argv)
        XCTAssertEqual(selectors.count, 2)
        XCTAssertEqual(selectors[0].sampleId, "A")
        XCTAssertEqual(selectors[0].accessions, ["NC_111", "NC_222"])
        XCTAssertEqual(selectors[1].sampleId, "B")
        XCTAssertEqual(selectors[1].accessions, ["NC_333"])
    }

    func testParse_byClassifier_singleUnnamedSample() throws {
        // No --sample at all → one selector with nil sampleId holding all accessions.
        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", "/tmp/fake.sqlite",
            "--accession", "contig1",
            "--accession", "contig2",
            "-o", "/tmp/out.fastq",
        ]
        let cmd = try ExtractReadsSubcommand.parse(argv)
        XCTAssertNoThrow(try cmd.validate())
        let selectors = cmd.buildClassifierSelectors(rawArgs: argv)
        XCTAssertEqual(selectors.count, 1)
        XCTAssertNil(selectors[0].sampleId)
        XCTAssertEqual(selectors[0].accessions, ["contig1", "contig2"])
    }

    func testParse_byClassifier_bundleFlag() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "nvd",
            "--result", "/tmp/fake.sqlite",
            "--accession", "c1",
            "--bundle",
            "--bundle-name", "my-extract",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertTrue(cmd.createBundle)
        XCTAssertEqual(cmd.bundleName, "my-extract")
    }

    func testParse_byClassifier_formatFasta() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "nvd",
            "--result", "/tmp/fake.sqlite",
            "--accession", "c1",
            "--read-format", "fasta",
            "-o", "/tmp/out.fasta",
        ])
        XCTAssertEqual(cmd.classifierFormat, "fasta")
    }

    // MARK: - --by-region --exclude-unmapped

    func testParse_byRegion_excludeUnmapped_setsFlag() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-region",
            "--bam", "/tmp/x.bam",
            "--region", "chr1",
            "--exclude-unmapped",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertTrue(cmd.excludeUnmapped)
    }

    func testParse_byRegion_default_excludeUnmappedIsFalse() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-region",
            "--bam", "/tmp/x.bam",
            "--region", "chr1",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertFalse(cmd.excludeUnmapped)
    }

    // MARK: - --by-db rename regression (Option C)

    func testParse_byDb_renamedFlags_validate() throws {
        // The renamed --db-sample / --db-accession / --db-taxid flags must
        // parse and validate cleanly. This proves the rename landed AND that
        // the new name doesn't shadow --by-classifier's --sample/etc.
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-db",
            "--database", "/tmp/fake.db",
            "--db-sample", "S1",
            "--db-taxid", "562",
            "--db-accession", "NC_000913",
            "-o", "/tmp/out.fastq",
        ])
        XCTAssertNoThrow(try cmd.validate())
        XCTAssertEqual(cmd.sample, "S1")
        XCTAssertEqual(cmd.taxIds, ["562"])
        XCTAssertEqual(cmd.accessions, ["NC_000913"])
    }

    func testParse_byDb_oldFlagNames_areRejected() throws {
        // The OLD names (--sample/--taxid/--accession bound to --by-db) must
        // no longer parse against --by-db. This test exercises the legacy
        // `--taxid` spelling: because `--taxid` no longer exists on
        // `ExtractReadsSubcommand`, ArgumentParser raises an unknown-option
        // diagnostic.
        //
        // NOTE on test construction: ArgumentParser evaluates its
        // "unknown option" check AFTER its "missing required argument" check.
        // If we passed only `--by-db --database ... --taxid 562 -o ...`,
        // validate() would fire FIRST with the "At least one --db-taxid or
        // --db-accession is required" ValidationError and mask the unknown-
        // option diagnostic. So we ALSO pass a valid `--db-accession` to
        // satisfy validate(); that way parsing reaches the unknown-option
        // path and the parser emits the "Unknown option '--taxid'" message
        // we actually want to assert on.
        //
        // The assertion pattern-matches on the error message so a regressed
        // rename (where --taxid still exists as a valid @Option) would parse
        // cleanly, validate cleanly, and this test would correctly FAIL.
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-db",
                "--database", "/tmp/fake.db",
                "--db-accession", "NC_000913",
                "--taxid", "562",
                "-o", "/tmp/out.fastq",
            ])
        ) { error in
            let message = ExtractReadsSubcommand.fullMessage(for: error)
                .lowercased()
            XCTAssertTrue(
                message.contains("unknown") || message.contains("unexpected"),
                "Expected an 'unknown option' diagnostic from the parser for the legacy --taxid flag, got: \(message)"
            )
        }
    }

    // MARK: - --by-classifier individual mutual-exclusion pairs
    //
    // `testParse_byClassifier_multipleStrategiesFails` already covers
    // (--by-classifier + --by-region). These two pin the remaining pairs so
    // all three combinations are explicitly tested.

    func testParse_byClassifier_vs_byId_mutuallyExclusive() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier", "--by-id",
                "--tool", "esviritu",
                "--result", "/tmp/fake.sqlite",
                "--accession", "X",
                "--ids", "/tmp/ids.txt",
                "--source", "/tmp/reads.fastq",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    func testParse_byClassifier_vs_byDb_mutuallyExclusive() throws {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-classifier", "--by-db",
                "--tool", "esviritu",
                "--result", "/tmp/fake.sqlite",
                "--accession", "X",
                "--database", "/tmp/fake.db",
                "--db-taxid", "562",
                "-o", "/tmp/out.fastq",
            ])
        )
    }

    // MARK: - Equals-form and mixed-form argv walker tests
    //
    // ArgumentParser accepts both `--sample A` (space-separated) and
    // `--sample=A` (equals-joined). The raw-argv walker in
    // `buildClassifierSelectors` must handle both. Phase 3 review #1 flagged
    // this as a critical bug because the original walker only matched on
    // literal tokens, silently producing an empty selector list for any caller
    // that used the equals form.

    func testParse_byClassifier_equalsForm_sampleAndAccession() throws {
        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", "/tmp/fake.sqlite",
            "--sample=A",
            "--accession=NC_001",
            "--sample=B",
            "--accession=NC_002",
            "-o", "/tmp/out.fastq",
        ]
        let cmd = try ExtractReadsSubcommand.parse(argv)
        XCTAssertNoThrow(try cmd.validate())
        let selectors = cmd.buildClassifierSelectors(rawArgs: argv)
        XCTAssertEqual(selectors.count, 2)
        XCTAssertEqual(selectors[0].sampleId, "A")
        XCTAssertEqual(selectors[0].accessions, ["NC_001"])
        XCTAssertEqual(selectors[1].sampleId, "B")
        XCTAssertEqual(selectors[1].accessions, ["NC_002"])
    }

    func testParse_byClassifier_equalsForm_taxon() throws {
        let argv = [
            "--by-classifier",
            "--tool", "kraken2",
            "--result", "/tmp/fake",
            "--sample=S1",
            "--taxon=9606",
            "--taxon=562",
            "-o", "/tmp/out.fastq",
        ]
        let cmd = try ExtractReadsSubcommand.parse(argv)
        XCTAssertNoThrow(try cmd.validate())
        let selectors = cmd.buildClassifierSelectors(rawArgs: argv)
        XCTAssertEqual(selectors.count, 1)
        XCTAssertEqual(selectors[0].sampleId, "S1")
        XCTAssertEqual(selectors[0].taxIds, [9606, 562])
    }

    func testParse_byClassifier_mixedForm_spaceAndEquals() throws {
        // A single invocation that mixes space-separated and equals-joined
        // flag forms. The walker must handle both within one argv.
        let argv = [
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--sample", "A",
            "--accession=NC_001",
            "--accession", "NC_002",
            "--sample=B",
            "--accession", "NC_003",
            "-o", "/tmp/out.fastq",
        ]
        let cmd = try ExtractReadsSubcommand.parse(argv)
        XCTAssertNoThrow(try cmd.validate())
        let selectors = cmd.buildClassifierSelectors(rawArgs: argv)
        XCTAssertEqual(selectors.count, 2)
        XCTAssertEqual(selectors[0].sampleId, "A")
        XCTAssertEqual(selectors[0].accessions, ["NC_001", "NC_002"])
        XCTAssertEqual(selectors[1].sampleId, "B")
        XCTAssertEqual(selectors[1].accessions, ["NC_003"])
    }

    func testProvenanceCommand_byClassifier_preservesRawSelectionGrouping() throws {
        let outputURL = URL(fileURLWithPath: "/tmp/out.fastq")
        let argv = [
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--sample", "A",
            "--accession=NC_001",
            "--sample=B",
            "--accession", "NC_002",
            "-o", outputURL.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        let replay = cmd.provenanceCommand(outputURL: outputURL)
        let selectionStart = try XCTUnwrap(replay.firstIndex { $0 == "--sample" || $0.hasPrefix("--sample=") })
        let selectionEnd = try XCTUnwrap(replay.firstIndex(of: "--read-format"))
        XCTAssertEqual(
            Array(replay[selectionStart..<selectionEnd]),
            ["--sample", "A", "--accession=NC_001", "--sample=B", "--accession", "NC_002"]
        )

        let replaySelectors = cmd.buildClassifierSelectors(rawArgs: replay)
        XCTAssertEqual(replaySelectors.count, 2)
        XCTAssertEqual(replaySelectors[0].sampleId, "A")
        XCTAssertEqual(replaySelectors[0].accessions, ["NC_001"])
        XCTAssertEqual(replaySelectors[1].sampleId, "B")
        XCTAssertEqual(replaySelectors[1].accessions, ["NC_002"])

        let selectionArgv = cmd.classifierSelectionReplayArguments(rawArgs: argv)
        XCTAssertEqual(selectionArgv, ["--sample", "A", "--accession=NC_001", "--sample=B", "--accession", "NC_002"])
    }

    /// Replaying a recorded classifier bundle must leave its public -o path vacant on refusal.
    func testClassifierOccupiedBundleRefusesWithoutPublishingLooseReads() async throws {
        do {
            _ = try await NativeToolRunner.shared.findTool(.seqkit)
        } catch {
            try ToolAvailability.skipOrFail("Managed seqkit is required: \(error)")
        }
        let root = try TestTempDirectory.make(prefix: "occupied-classifier-bundle")
        defer { TestTempDirectory.cleanup(root) }
        let projectRoot = root.resolvingSymlinksInPath()
        let result = try Self.writeGenusWithOwnReadResult(in: projectRoot)
        let folder = projectRoot.appendingPathComponent("Project.lungfish/Extractions", isDirectory: true)
        let output = folder.appendingPathComponent("Fixture.fastq")
        let selection = [
            "--by-classifier", "--tool", "kraken2", "--result", result.path,
            "--taxon", "12", "--read-format", "fastq",
        ]
        func command(_ args: [String]) throws -> ExtractReadsSubcommand {
            var command = try ExtractReadsSubcommand.parse(args)
            command.testingRawArgs = args
            return command
        }

        let fm = FileManager.default
        let row = selection + ["--bundle", "--bundle-name", "Fixture", "-o", output.path]
        let first = try await command(row).extract()
        let leaf = ExtractionBundleNaming.bundleName(source: "Fixture", selection: "extract") + ".lungfishfastq"
        let bundle = folder.appendingPathComponent(leaf, isDirectory: true)
        XCTAssertEqual(first.outputs, [bundle.path])
        XCTAssertEqual(first.readCount, 1)
        let payload = bundle.appendingPathComponent(output.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: payload, encoding: .utf8).split(separator: "\n").first, "@a3")
        let record = bundle.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let focused = ProvenanceRecorder.fileSidecarURL(for: payload)
        let originals = try [payload, record, focused].map { ($0, try Data(contentsOf: $0)) }
        let before = Set(try fm.contentsOfDirectory(atPath: folder.path))
        // Use the project's resolved argv. Only this fixture's entire command can reach the parser.
        let saved = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: record))
        let argv = try XCTUnwrap(saved.durableReplayArgv)
        let prefix = [CLICommandIdentity.executableName, "extract", "reads"]
        let expected = prefix + selection + ["--output", output.path, "--bundle", "--bundle-name", "Fixture"]
        let files = saved.files + saved.steps.flatMap { $0.inputs + $0.outputs }
        guard argv == expected, saved.argv == argv, !before.contains(output.lastPathComponent),
              saved.output?.path == payload.path, saved.outputs.map(\.path) == [payload.path],
              files.contains(where: { $0.role == .input }),
              files.allSatisfy({ file in
                  let path = file.path
                  let input = file.role == .input && path.hasPrefix(result.path + "/")
                  guard input || (file.role == .output && path == payload.path) else { return false }
                  return URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path
              }) else {
            return XCTFail("Expected only the temporary Kraken2 result and the named fixture output")
        }
        let replay = Array(argv.dropFirst(prefix.count))
        let recorded = try command(replay)
        do {
            _ = try await recorded.extract()
            XCTFail("Replayed an occupied classifier bundle")
        } catch let refusal as ExtractReadsRefusal {
            XCTAssertTrue(refusal.message.contains(leaf), refusal.message)
        } catch {
            XCTFail("Expected a named input refusal, got \(error.localizedDescription)")
        }
        for (url, bytes) in originals {
            XCTAssertTrue(try Data(contentsOf: url) == bytes, url.lastPathComponent)
        }
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)), before)
        guard !fm.fileExists(atPath: output.path) else {
            return XCTFail("The refused command published a loose FASTQ beside the bundle")
        }

        // The suggested new bundle name alone must be sufficient for retry.
        var renamed = replay
        renamed[renamed.count - 1] = "Retry" // The full-array guard pins the final --bundle-name value.
        let retry = try await command(renamed).extract()
        XCTAssertEqual(retry.readCount, 1)
        XCTAssertNotEqual(retry.outputs, first.outputs)
        XCTAssertFalse(fm.fileExists(atPath: output.path))
    }

    // MARK: - --taxon-scope (BIO's ruling on Phase 2.12 lane 12.11, section 2)

    /// Genus 10 holds g1 of its own beside a1 to a3 in its species. `--taxon-scope exact` takes g1 alone,
    /// its record names the scope and replays it, and a tool other than kraken2 refuses the option.
    func testKraken2TaxonScopeExactTakesOnlyTheTaxonsOwnReads() async throws {
        do {
            _ = try await NativeToolRunner.shared.findTool(.seqkit)
        } catch {
            try ToolAvailability.skipOrFail("Managed seqkit is required: \(error)")
        }
        let root = try TestTempDirectory.make(prefix: "kraken2-taxon-scope")
        defer { TestTempDirectory.cleanup(root) }
        let result = try Self.writeGenusWithOwnReadResult(in: root)
        let outputFolder = root.appendingPathComponent("Project.lungfish/out", isDirectory: true)
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let output = outputFolder.appendingPathComponent("exact.fastq")
        let argv = [
            "--by-classifier", "--tool", "kraken2", "--result", result.path,
            "--taxon", "10", "--taxon-scope", "exact", "-o", output.path,
        ]
        var command = try ExtractReadsSubcommand.parse(argv)
        command.testingRawArgs = argv
        try await command.run()

        let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n")
        let names = lines.enumerated().filter { $0.offset % 4 == 0 }.map { String($0.element.dropFirst()) }
        XCTAssertEqual(names, ["g1"], "exact takes the taxon's own read only")
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: outputFolder), "extract reads records its run")
        XCTAssertEqual(record.options.explicit["includeChildren"], .boolean(false))
        XCTAssertEqual(record.options.explicit["taxIds"], .array([.integer(10)]))
        XCTAssertEqual(record.options.explicit["resolvedTaxIds"], .array([.integer(10)]))
        let scope = try XCTUnwrap(record.argv.firstIndex(of: "--taxon-scope"), "the record replays the scope: \(record.argv)")
        XCTAssertEqual(record.argv[scope + 1], "exact")

        XCTAssertThrowsError(try ExtractReadsSubcommand.parse([
            "--by-classifier", "--tool", "esviritu", "--result", result.path,
            "--accession", "NC_1", "--taxon-scope", "exact", "-o", output.path,
        ])) { error in
            XCTAssertTrue(
                ExtractReadsSubcommand.message(for: error).contains("--taxon-scope is only supported with --tool kraken2"),
                ExtractReadsSubcommand.message(for: error)
            )
        }
    }

    /// A single-end Kraken2 result in `root`'s project whose reads a1 to a3 belong to the species of
    /// genus 10 and g1 to the genus itself.
    private static func writeGenusWithOwnReadResult(in root: URL) throws -> URL {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let directory = project.appendingPathComponent("Analyses/kraken2-own", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let reads = project.appendingPathComponent("own-reads.fastq")
        try ["a1", "a2", "a3", "g1"].map { "@\($0)\nACGT\n+\nIIII\n" }.joined()
            .write(to: reads, atomically: true, encoding: .utf8)
        let kreport = directory.appendingPathComponent("classification.kreport")
        try [
            "100.00\t4\t0\tR\t1\troot", "100.00\t4\t1\tG\t10\t  Genus A",
            " 50.00\t2\t2\tS\t11\t    Species A1", " 25.00\t1\t1\tS\t12\t    Species A2",
        ].joined(separator: "\n").appending("\n").write(to: kreport, atomically: true, encoding: .utf8)
        let kraken = directory.appendingPathComponent("classification.kraken")
        try ["a1\t11", "a2\t11", "a3\t12", "g1\t10"].map { line -> String in
            let parts = line.split(separator: "\t")
            return "C\t\(parts[0])\t\(parts[1])\t4\t\(parts[1]):3\n"
        }.joined().write(to: kraken, atomically: true, encoding: .utf8)
        let inputs = [URL(string: "../../own-reads.fastq")!]
        var config = ClassificationConfig(
            inputFiles: inputs, isPairedEnd: false, databaseName: "Viral",
            databasePath: URL(string: ".")!, outputDirectory: URL(string: ".")!
        )
        config.originalInputFiles = inputs
        try ClassificationResult(
            config: config, tree: try KreportParser.parse(url: kreport), reportURL: kreport, outputURL: kraken,
            brackenURL: nil, runtime: 1, toolVersion: "2.17.1", provenanceId: nil
        ).save(to: directory)
        return directory
    }

    /// Adding a new loose FASTQ must preserve the only record of the images already in this folder.
    func testClassifierFilePreservesEarlierBulkGraphicRecord() async throws {
        do {
            _ = try await NativeToolRunner.shared.findTool(.seqkit)
        } catch {
            try ToolAvailability.skipOrFail("Managed seqkit is required: \(error)")
        }
        let root = try TestTempDirectory.make(prefix: "classifier-after-figures")
        defer { TestTempDirectory.cleanup(root) }
        let result = try Self.writeGenusWithOwnReadResult(in: root)
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let bundle = try BundleExportGraphicCommandTests.makeBundle(in: project)
        let bed = project.appendingPathComponent("regions.bed")
        try "chr1\t100\t200\tfirst\nchr1\t999\t2000\n".write(to: bed, atomically: true, encoding: .utf8)
        let folder = project.appendingPathComponent("figures", isDirectory: true)
        let parsed = try LungfishCLI.parseAsRoot([
            "bundle", "export-graphic", bundle.path, "--regions-file", bed.path,
            "--track", "genes", "--output-format", "png", "-o", folder.path,
        ])
        let graphic = try XCTUnwrap(parsed as? BundleExportGraphicSubcommand)
        _ = try await graphic.export(events: CLIEventEmitter(enabled: false) { _ in })

        let shared = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let original = try Data(contentsOf: shared)
        let figures = ["first.png", "chr1_999_2000.png"].map { folder.appendingPathComponent($0) }
        let hashes = try figures.map { try ProvenanceFileHasher.sha256(of: $0) }
        for figure in figures {
            let adjacent = ProvenanceRecorder.fileSidecarURL(for: figure)
            XCTAssertFalse(FileManager.default.fileExists(atPath: adjacent.path))
            let before = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: figure))
            XCTAssertEqual(before.sidecarURL.standardizedFileURL, shared.standardizedFileURL)
            XCTAssertTrue(before.envelope.argv.contains("--regions-file"))
        }

        let output = folder.appendingPathComponent("exact.fastq")
        let args = [
            "--by-classifier", "--tool", "kraken2", "--result", result.path,
            "--taxon", "10", "--taxon-scope", "exact", "-o", output.path,
        ]
        var command = try ExtractReadsSubcommand.parse(args)
        command.testingRawArgs = args
        try await command.run()

        let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines.first, "@g1")
        let reads = try ProvenanceCommand.resolveProvenanceSource(output)
        XCTAssertEqual(reads.sidecarURL.standardizedFileURL, ProvenanceRecorder.fileSidecarURL(for: output).standardizedFileURL)
        XCTAssertEqual(reads.envelope.options.explicit["readCount"], .integer(1))
        XCTAssertEqual(reads.envelope.outputs.first?.checksumSHA256, try ProvenanceFileHasher.sha256(of: output))
        XCTAssertEqual(try figures.map { try ProvenanceFileHasher.sha256(of: $0) }, hashes)

        let current = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
        XCTAssertTrue(current.argv.contains("--regions-file"), "Folder record now names \(current.workflowName)")
        XCTAssertTrue(try Data(contentsOf: shared) == original, "The figures lost their original folder record")
        for figure in figures {
            let after = ProvenanceRecorder.findProvenanceEnvelope(for: figure)
            XCTAssertEqual(after?.sidecarURL.standardizedFileURL, shared.standardizedFileURL, figure.lastPathComponent)
            XCTAssertEqual(after?.envelope.argv.contains("--regions-file"), true, figure.lastPathComponent)
        }
    }

    // MARK: - makeExtractionOptions flow-through
    //
    // Pins that CLI flags (--read-format, --include-unmapped-mates) are
    // correctly translated into the `ExtractionOptions` struct that
    // `runByClassifier` hands to `ClassifierReadResolver`. This is the parse-
    // level proof that the flags do anything at all without having to run a
    // full extraction pipeline.

    func testMakeExtractionOptions_defaults_areFastqAndNoMates() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--accession", "X",
            "-o", "/tmp/out.fastq",
        ])
        let options = cmd.makeExtractionOptions()
        XCTAssertEqual(options.format, .fastq)
        XCTAssertFalse(options.includeUnmappedMates)
        // Sanity-check the samtools flag derivation (the resolver reads this).
        XCTAssertEqual(options.samtoolsExcludeFlags, 0xD04)
    }

    func testMakeExtractionOptions_includeUnmappedMates_flowsThrough() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "esviritu",
            "--result", "/tmp/fake.sqlite",
            "--accession", "X",
            "--include-unmapped-mates",
            "-o", "/tmp/out.fastq",
        ])
        let options = cmd.makeExtractionOptions()
        XCTAssertTrue(options.includeUnmappedMates)
        // With --include-unmapped-mates, the mask 0xD00 leaves 0x004 out, so unmapped mates stay.
        XCTAssertEqual(options.samtoolsExcludeFlags, 0xD00)
    }

    func testMakeExtractionOptions_readFormatFasta_flowsThrough() throws {
        let cmd = try ExtractReadsSubcommand.parse([
            "--by-classifier",
            "--tool", "nvd",
            "--result", "/tmp/fake.sqlite",
            "--accession", "X",
            "--read-format", "fasta",
            "-o", "/tmp/out.fasta",
        ])
        let options = cmd.makeExtractionOptions()
        XCTAssertEqual(options.format, .fasta)
    }

    // MARK: - Nonexistent --result surfacing
    //
    // Regression guard: runByClassifier must pre-check `fm.fileExists(…)` on
    // the classifier result path BEFORE calling into the resolver. Without
    // this, a typo'd `--result` path would fall through to a lower-level
    // resolver error (`bamNotFound`, `sqliteOpenFailed`, etc.) and dump a raw
    // Swift error instead of the friendly formatter.error(...).

    func testRun_byClassifier_nonexistentResult_failsWithReadableMessage() async throws {
        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-nx-out-\(UUID().uuidString).fastq")
            .standardizedFileURL
        defer { removeIfPresent(tempOut) }

        // A path that definitely doesn't exist. We don't have to worry about
        // accidentally hitting a real file because the UUID is unique.
        let bogusResult = "/does/not/exist/\(UUID().uuidString).sqlite"

        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", bogusResult,
            "--sample", "s2",
            "--accession", "anything",
            "-o", tempOut.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        try cmd.validate()

        // The pre-flight check in runByClassifier should classify the missing result as bad user input.
        do {
            try await cmd.run()
            XCTFail("Expected run() to throw when --result points to a nonexistent path")
        } catch {
            // `ExitCode` is a CustomStringConvertible so the fallback branch
            // is for future refactors that might rethrow a different type.
            if let exit = error as? ExitCode {
                XCTAssertEqual(exit, CLIExitCode.inputError.exitCode)
            } else {
                // Leaving the soft-assert here rather than XCTFail so a
                // future refactor that switches to a more informative error
                // type doesn't silently break this test.
                XCTAssertFalse(
                    "\(error)".isEmpty,
                    "Expected a non-empty error description"
                )
            }
        }

        // The output file must NOT have been created.
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: tempOut.path),
            "Pre-flight check should fail before any output file is created"
        )
    }

    // MARK: - End-to-end run tests
    //
    // These tests actually execute `ExtractReadsSubcommand.run()` against the
    // sarscov2 fixture BAM to verify the CLI → ClassifierReadResolver → FASTQ
    // pipeline end-to-end. They exercise samtools via `NativeToolRunner.shared`
    // and so are skipped if samtools is unavailable or the fixture is missing.
    //
    // The `testingRawArgs` hook on `ExtractReadsSubcommand` (DEBUG-only) lets
    // us inject a simulated argv so per-sample grouping works from the test
    // without falling through to xctest's own `CommandLine.arguments`.

    /// Set up a fake NVD-style result directory by copying the sarscov2 fixture
    /// BAM + BAI into the `bam/{sampleId}.filtered.bam` layout that
    /// `ClassifierReadResolver.resolveBAMURL(tool: .nvd, …)` scans for.
    ///
    /// Returns the fake result path (a .sqlite URL inside the temp dir). Caller
    /// must clean up `returnedURL.deletingLastPathComponent()`.
    ///
    /// The `#filePath` walk here mirrors `ImportFastqE2ETests.fixturesDir`
    /// (LungfishCLITests → Tests → repo root). `TestFixtures.swift` lives in
    /// `LungfishIntegrationTests` and is not importable from this target, so
    /// we duplicate the walk locally rather than introduce a cross-target
    /// dependency for a single helper.
    private func makeSarscov2NVDFixture(sampleId: String) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cli-nvd-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile
            .deletingLastPathComponent() // LungfishCLITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        // NOTE: the sarscov2 fixture BAM on disk is `test.paired_end.sorted.bam`,
        // not `test.sorted.bam` as the Phase 3 plan originally said.
        let bam = repoRoot.appendingPathComponent("Tests/Fixtures/sarscov2/test.paired_end.sorted.bam")
        let bai = URL(fileURLWithPath: bam.path + ".bai")
        guard fm.fileExists(atPath: bam.path), fm.fileExists(atPath: bai.path) else {
            throw XCTSkip("sarscov2 fixture BAM/BAI missing at \(bam.path)")
        }
        let bamDirectory = root.appendingPathComponent("bam", isDirectory: true)
        try fm.createDirectory(at: bamDirectory, withIntermediateDirectories: true)
        let dest = bamDirectory.appendingPathComponent("\(sampleId).filtered.bam")
        try fm.copyItem(at: bam, to: dest)
        try fm.copyItem(at: bai, to: URL(fileURLWithPath: dest.path + ".bai"))
        let resultURL = root.appendingPathComponent("fake-nvd.sqlite")
        try Data("fake nvd classifier result\n".utf8).write(to: resultURL, options: .atomic)
        return resultURL
    }

    func testRun_byClassifier_nvd_endToEnd() async throws {
        let resultPath = try makeSarscov2NVDFixture(sampleId: "s2")
        let fixtureRoot = resultPath.deletingLastPathComponent()
        defer { removeIfPresent(fixtureRoot) }

        // Discover the actual BAM reference name so we don't hard-code
        // MN908947.3 and accidentally couple the test to the specific fixture
        // version. The resolver itself uses `BAMRegionMatcher` internally; we
        // mirror that here.
        let fixtureBAM = fixtureRoot.appendingPathComponent("bam/s2.filtered.bam")
        let bamRefs = try await BAMRegionMatcher.readBAMReferences(
            bamURL: fixtureBAM,
            runner: .shared
        )
        guard let region = bamRefs.first else {
            throw XCTSkip("sarscov2 BAM header has no references")
        }

        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-nvd-out-\(UUID().uuidString).fastq")
            .standardizedFileURL
        defer { removeIfPresent(tempOut) }

        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", resultPath.path,
            "--sample", "s2",
            "--accession", region,
            "-o", tempOut.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        try cmd.validate()
        try await cmd.run()

        let fm = FileManager.default
        XCTAssertTrue(
            fm.fileExists(atPath: tempOut.path),
            "Expected CLI to write output FASTQ at \(tempOut.path)"
        )
        let size = (try? fm.attributesOfItem(atPath: tempOut.path)[.size] as? Int64) ?? 0
        XCTAssertGreaterThan(size, 0, "Expected non-empty FASTQ output from sarscov2 fixture")
    }

    func testRun_byClassifier_format_fasta_endToEnd() async throws {
        let resultPath = try makeSarscov2NVDFixture(sampleId: "s2")
        let fixtureRoot = resultPath.deletingLastPathComponent()
        defer { removeIfPresent(fixtureRoot) }

        let fixtureBAM = fixtureRoot.appendingPathComponent("bam/s2.filtered.bam")
        let bamRefs = try await BAMRegionMatcher.readBAMReferences(
            bamURL: fixtureBAM,
            runner: .shared
        )
        guard let region = bamRefs.first else {
            throw XCTSkip("sarscov2 BAM header has no references")
        }

        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-nvd-out-\(UUID().uuidString).fasta")
            .standardizedFileURL
        defer { removeIfPresent(tempOut) }

        // NOTE: the CLI spells this `--read-format` (not `--format`) because
        // `GlobalOptions.outputFormat` already claims `--format` for the report
        // format (text/json/tsv). The parsed property is `classifierFormat`.
        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", resultPath.path,
            "--sample", "s2",
            "--accession", region,
            "--read-format", "fasta",
            "-o", tempOut.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        XCTAssertEqual(cmd.classifierFormat, "fasta")
        try cmd.validate()
        try await cmd.run()

        let fm = FileManager.default
        XCTAssertTrue(
            fm.fileExists(atPath: tempOut.path),
            "Expected CLI to write output FASTA at \(tempOut.path)"
        )
        let size = (try? fm.attributesOfItem(atPath: tempOut.path)[.size] as? Int64) ?? 0
        XCTAssertGreaterThan(size, 0, "Expected non-empty FASTA output from sarscov2 fixture")

        // FASTA records start with '>'. Read just the first byte to avoid
        // loading the full file into memory.
        let handle = try FileHandle(forReadingFrom: tempOut)
        defer { try? handle.close() }
        let firstByte = try handle.read(upToCount: 1) ?? Data()
        XCTAssertEqual(
            firstByte.first,
            UInt8(ascii: ">"),
            "FASTA output should begin with '>' header marker"
        )
    }

    /// U36. A result whose BAM is a link to a file outside the result folder is refused with the words for that
    /// cause, where a missing BAM reads "may be corrupted", and the run writes no output.
    func testRun_byClassifier_nvd_bamLinkedOutsideTheResult_isRefusedWithItsOwnWords() async throws {
        let resultPath = try makeSarscov2NVDFixture(sampleId: "s2")
        let fixtureRoot = resultPath.deletingLastPathComponent()
        defer { removeIfPresent(fixtureRoot) }

        // Move the BAM and its index to a folder outside the result, and leave a link where the BAM was.
        let fm = FileManager.default
        let outside = fm.temporaryDirectory.appendingPathComponent("cli-nvd-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { removeIfPresent(outside) }
        let inResult = fixtureRoot.appendingPathComponent("bam/s2.filtered.bam")
        let moved = outside.appendingPathComponent("s2.filtered.bam")
        try fm.moveItem(at: inResult, to: moved)
        try fm.moveItem(
            at: URL(fileURLWithPath: inResult.path + ".bai"),
            to: URL(fileURLWithPath: moved.path + ".bai")
        )
        try fm.createSymbolicLink(at: inResult, withDestinationURL: moved)

        let tempOut = fm.temporaryDirectory
            .appendingPathComponent("cli-nvd-out-\(UUID().uuidString).fastq")
            .standardizedFileURL
        defer { removeIfPresent(tempOut) }
        let argv = [
            "--by-classifier",
            "--tool", "nvd",
            "--result", resultPath.path,
            "--sample", "s2",
            "--accession", "MN908947.3",
            "-o", tempOut.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        try cmd.validate()
        do {
            try await cmd.run()
            XCTFail("Expected the refusal for a BAM outside the result")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "The BAM file of sample 's2' is a link to a file outside this result folder, and LGE extracts reads only from BAM files inside it. Replace the link with a copy of the file and try again."
            )
        }
        XCTAssertFalse(fm.fileExists(atPath: tempOut.path), "A refusal writes no output")
    }
}

private func removeIfPresent(_ url: URL) {
    let normalizedURL = url.standardizedFileURL
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: normalizedURL.path) else {
        return
    }
    try? fileManager.removeItem(at: normalizedURL)
}
