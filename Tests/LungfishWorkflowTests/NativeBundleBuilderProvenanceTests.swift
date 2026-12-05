import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class NativeBundleBuilderProvenanceTests: XCTestCase {
    func testGenBankRecordStoreIsEmbeddedDeclaredAndRecordedAtFinalPath() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderProvenanceTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let fastaURL = root.appendingPathComponent("source.fa")
        try ">chr1\nACGT\n>chr2\nTGCA\n".write(to: fastaURL, atomically: true, encoding: .utf8)
        let stagedStoreURL = root.appendingPathComponent("temporary/genbank_records.sqlite")
        try GenBankRecordDatabase.create(
            records: [
                GenBankRecord(
                    sequence: try Sequence(name: "chr1", alphabet: .dna, bases: "ACGT"),
                    annotations: [],
                    locus: LocusInfo(name: "chr1", length: 4, moleculeType: .dna, topology: .linear)
                ),
                GenBankRecord(
                    sequence: try Sequence(name: "chr2", alphabet: .dna, bases: "TGCA"),
                    annotations: [],
                    locus: LocusInfo(name: "chr2", length: 4, moleculeType: .dna, topology: .linear)
                ),
            ],
            at: stagedStoreURL
        )
        let home = root.appendingPathComponent("home", isDirectory: true)
        try writeFakeManagedTool(home: home, environment: "samtools", executable: "samtools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then printf "chr1\\t4\\t6\\t4\\t5\\nchr2\\t4\\t17\\t4\\t5\\n" > "$2.fai"; exit 0; fi
        exit 2
        """)

        let bundleURL = try await NativeBundleBuilder(
            toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
        ).build(configuration: BuildConfiguration(
            name: "Record Store",
            identifier: "org.lungfish.test.record-store",
            fastaURL: fastaURL,
            outputDirectory: root,
            source: SourceInfo(organism: "Test", assembly: "Test"),
            compressFASTA: false,
            warnings: [BundleWarning(
                category: "genbank.record-field.recovery",
                code: "malformed_record_field",
                message: "Malformed continuation for record field DBLINK",
                recordIdentifier: "RECOVER",
                recordFieldKey: "DBLINK",
                lineNumber: 5
            )],
            referenceRecordStoreURL: stagedStoreURL
        ))

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(manifest.warnings.count, 1)
        XCTAssertEqual(manifest.warnings[0].recordFieldKey, "DBLINK")
        XCTAssertEqual(manifest.recordStore, ReferenceRecordStoreInfo(
            schemaVersion: 1,
            format: "genbank",
            databasePath: "metadata/genbank_records.sqlite",
            recordCount: 2
        ))
        let finalStoreURL = bundleURL.appendingPathComponent("metadata/genbank_records.sqlite")
        XCTAssertEqual(try GenBankRecordDatabase(url: finalStoreURL).recordCount(), 2)

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        let output = try XCTUnwrap(envelope.steps.flatMap(\.outputs).first { $0.path == finalStoreURL.path })
        XCTAssertEqual(output.checksumSHA256, try ProvenanceFileHasher.sha256(of: finalStoreURL))
        XCTAssertEqual(output.fileSize, try ProvenanceFileHasher.fileSize(of: finalStoreURL))
        XCTAssertTrue(envelope.files.contains { $0.path == stagedStoreURL.path && $0.role == .input })
        XCTAssertTrue(envelope.steps.flatMap(\.inputs).contains { $0.path == stagedStoreURL.path })
        XCTAssertFalse(envelope.steps.flatMap(\.outputs).contains { $0.path.contains("temporary/genbank_records.sqlite") })
        XCTAssertTrue(envelope.argv.contains(stagedStoreURL.path))
        XCTAssertTrue(envelope.reproducibleCommand.contains(stagedStoreURL.path))
        XCTAssertEqual(envelope.options.explicit["reference_record_store"], .file(stagedStoreURL))
        XCTAssertEqual(envelope.options.defaults["reference_record_store"], .string("none"))
        XCTAssertEqual(envelope.options.resolvedDefaults["reference_record_store"], .file(stagedStoreURL))
        XCTAssertEqual(envelope.options.explicit["warnings"], .array([
            .dictionary([
                "category": .string("genbank.record-field.recovery"),
                "code": .string("malformed_record_field"),
                "message": .string("Malformed continuation for record field DBLINK"),
                "recordIdentifier": .string("RECOVER"),
                "recordFieldKey": .string("DBLINK"),
                "lineNumber": .integer(5),
            ]),
        ]))
        let importStderr = try XCTUnwrap(envelope.steps.first?.stderr)
        XCTAssertTrue(importStderr.contains("DBLINK"))
        XCTAssertTrue(importStderr.contains("RECOVER"))
        XCTAssertTrue(importStderr.contains("line 5"))
        XCTAssertFalse(importStderr.contains("temporary/"))
    }

    func testRecordStoreProvenanceUsesDurableSourceOverrideWithoutStagingLeak() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderProvenanceTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let fastaURL = root.appendingPathComponent("staging/input.fa")
        try fm.createDirectory(at: fastaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ">record1\nACGT\n".write(to: fastaURL, atomically: true, encoding: .utf8)
        let stagedStoreURL = root.appendingPathComponent("staging/genbank_records.sqlite")
        try GenBankRecordDatabase.create(records: [
            GenBankRecord(
                sequence: try Sequence(name: "record1", alphabet: .dna, bases: "ACGT"),
                annotations: [],
                locus: LocusInfo(name: "record1", length: 4, moleculeType: .dna, topology: .linear)
            ),
        ], at: stagedStoreURL)
        let durableSourceURL = root.appendingPathComponent("original.gb")
        try "durable source".write(to: durableSourceURL, atomically: true, encoding: .utf8)
        let home = root.appendingPathComponent("home", isDirectory: true)
        try writeFakeManagedTool(home: home, environment: "samtools", executable: "samtools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then printf "record1\\t4\\t9\\t4\\t5\\n" > "$2.fai"; exit 0; fi
        exit 2
        """)

        let builder = NativeBundleBuilder(
            toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
        )
        do {
            _ = try await builder.build(configuration: BuildConfiguration(
                name: "Missing Replay",
                identifier: "org.lungfish.test.missing-replay",
                fastaURL: fastaURL,
                outputDirectory: root,
                source: SourceInfo(organism: "Test", assembly: "Test"),
                compressFASTA: false,
                provenanceInputFiles: [durableSourceURL],
                referenceRecordStoreURL: stagedStoreURL
            ))
            XCTFail("Expected explicit replay command requirement")
        } catch let error as BundleBuildError {
            guard case .unsupportedProvenanceConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let highLevelReplay = [
            "lungfish-cli", "import", "fasta", durableSourceURL.path,
            "--output-dir", root.path,
        ]
        let bundleURL = try await builder.build(configuration: BuildConfiguration(
            name: "Durable Store",
            identifier: "org.lungfish.test.durable-store",
            fastaURL: fastaURL,
            outputDirectory: root,
            source: SourceInfo(organism: "Test", assembly: "Test"),
            compressFASTA: false,
            provenanceWorkflowName: "lungfish import fasta",
            provenanceCommand: highLevelReplay,
            provenanceInputFiles: [durableSourceURL],
            referenceRecordStoreURL: stagedStoreURL
        ))

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertTrue(envelope.files.contains { $0.path == durableSourceURL.path && $0.role == .input })
        XCTAssertFalse(envelope.files.contains { $0.path.contains("/staging/") })
        XCTAssertFalse(envelope.steps.flatMap(\.inputs).contains { $0.path.contains("/staging/") })
        XCTAssertEqual(envelope.argv, highLevelReplay)
        XCTAssertEqual(envelope.durableReplayArgv, highLevelReplay)
        XCTAssertEqual(envelope.workflowName, "lungfish import fasta")
        XCTAssertEqual(envelope.options.explicit["reference_source"], .file(durableSourceURL))
        XCTAssertEqual(envelope.options.resolvedDefaults["reference_source"], .file(durableSourceURL))
        XCTAssertNil(envelope.options.explicit["reference_record_store"])
        XCTAssertNil(envelope.options.resolvedDefaults["reference_record_store"])
        XCTAssertTrue(envelope.steps.first?.inputs.contains {
            $0.path == durableSourceURL.path && $0.role == .input
        } == true)
        XCTAssertNil(envelope.options.explicit["warnings"])
        XCTAssertTrue(envelope.steps.allSatisfy { $0.stderr?.isEmpty != false })
    }

    func testRecordStoreIdentityMismatchRejectsBuildBeforePublication() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderProvenanceTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let fastaURL = root.appendingPathComponent("source.fa")
        try ">record1\nACGT\n".write(to: fastaURL, atomically: true, encoding: .utf8)
        let storeURL = root.appendingPathComponent("records.sqlite")
        try GenBankRecordDatabase.create(records: [
            GenBankRecord(
                sequence: try Sequence(name: "different", alphabet: .dna, bases: "ACGT"),
                annotations: [],
                locus: LocusInfo(name: "different", length: 4, moleculeType: .dna, topology: .linear)
            ),
        ], at: storeURL)
        let home = root.appendingPathComponent("home", isDirectory: true)
        try writeFakeManagedTool(home: home, environment: "samtools", executable: "samtools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then printf "record1\\t4\\t9\\t4\\t5\\n" > "$2.fai"; exit 0; fi
        exit 2
        """)
        let publishedURL = root.appendingPathComponent("Mismatch.lungfishref")

        do {
            _ = try await NativeBundleBuilder(
                toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
            ).build(configuration: BuildConfiguration(
                name: "Mismatch",
                identifier: "org.lungfish.test.mismatch",
                fastaURL: fastaURL,
                outputDirectory: root,
                source: SourceInfo(organism: "Test", assembly: "Test"),
                compressFASTA: false,
                referenceRecordStoreURL: storeURL
            ))
            XCTFail("Expected identity mismatch")
        } catch let error as BundleBuildError {
            guard case .validationFailed(let errors) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(errors.contains { $0.contains("sequence name") })
        }
        XCTAssertFalse(fm.fileExists(atPath: publishedURL.path))
    }

    func testCompressedReferenceBundleRecordsBgzipAndFaidxSteps() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderProvenanceTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let bundleURL = try await buildCompressedFixtureBundle(in: root)

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        let compressedFASTA = bundleURL.appendingPathComponent("genome/sequence.fa.gz").path
        let fastaIndex = bundleURL.appendingPathComponent("genome/sequence.fa.gz.fai").path
        let gzipIndex = bundleURL.appendingPathComponent("genome/sequence.fa.gz.gzi").path

        let bgzipStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "bgzip" })
        XCTAssertTrue(bgzipStep.argv.first?.hasSuffix("/envs/htslib/bin/bgzip") == true)
        XCTAssertEqual(bgzipStep.outputs.map(\.path), [compressedFASTA])
        XCTAssertNotNil(bgzipStep.outputs.first?.checksumSHA256)
        XCTAssertNotNil(bgzipStep.outputs.first?.fileSize)

        let faidxStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "samtools" && $0.argv.contains("faidx") })
        XCTAssertTrue(faidxStep.argv.first?.hasSuffix("/envs/samtools/bin/samtools") == true)
        XCTAssertTrue(faidxStep.inputs.contains { $0.path == compressedFASTA })
        XCTAssertTrue(faidxStep.outputs.contains { $0.path == fastaIndex && $0.checksumSHA256 != nil })
        XCTAssertTrue(faidxStep.outputs.contains { $0.path == gzipIndex && $0.checksumSHA256 != nil })
    }

    /// BIO 3 and 4 of F5a (lane 12.37). The published `manifest.json` holds no `browser_summary` that synthesis
    /// can give back, and every output entry of the import record that names it holds the published bytes' digest.
    func testRecordedManifestDigestMatchesPublishedManifest() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderProvenanceTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let bundleURL = try await buildCompressedFixtureBundle(in: root)
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename).standardizedFileURL

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        XCTAssertNil(json["browser_summary"], "the import stored a summary that synthesis gives back")

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        let entries = envelope.steps.flatMap(\.outputs).filter {
            URL(fileURLWithPath: $0.path).standardizedFileURL == manifestURL
        }
        XCTAssertFalse(entries.isEmpty, "the import record names no manifest output")
        let published = try ProvenanceFileHasher.sha256(of: manifestURL)
        for entry in entries {
            XCTAssertEqual(entry.checksumSHA256, published)
            XCTAssertEqual(entry.fileSize, try fm.attributesOfItem(atPath: manifestURL.path)[.size] as? UInt64)
        }
    }

    /// Builds a one-sequence compressed reference bundle under `root` with fake managed bgzip and samtools.
    private func buildCompressedFixtureBundle(in root: URL) async throws -> URL {
        let fastaURL = root.appendingPathComponent("source.fa")
        try """
        >chr1
        ACGTACGTACGT
        """.write(to: fastaURL, atomically: true, encoding: .utf8)

        let home = root.appendingPathComponent("home", isDirectory: true)
        try writeFakeManagedTool(home: home, environment: "htslib", executable: "bgzip", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "bgzip 1.23" >&2; exit 0; fi
        for arg in "$@"; do input="$arg"; done
        cp "$input" "$input.gz"
        rm -f "$input"
        exit 0
        """)
        try writeFakeManagedTool(home: home, environment: "samtools", executable: "samtools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then
          printf "chr1\\t12\\t6\\t12\\t13\\n" > "$2.fai"
          case "$2" in
            *.gz) printf "0\\t0\\n" > "$2.gzi" ;;
          esac
          exit 0
        fi
        exit 2
        """)

        let builder = NativeBundleBuilder(
            toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
        )
        return try await builder.build(
            configuration: BuildConfiguration(
                name: "Test Bundle",
                identifier: "org.lungfish.test.native-provenance",
                fastaURL: fastaURL,
                outputDirectory: root,
                source: SourceInfo(organism: "Test organism", assembly: "Test assembly"),
                compressFASTA: true
            )
        )
    }

    /// Ruling VCFGZ item 3. From 09f25cd62 (43) the builder counted a variant file by reading it as UTF-8 text, so a `.vcf.gz`
    /// stored `variant_count` 0 over a database of all its records. The stored count is the row count of the database the
    /// builder wrote, from `test.vcf.gz` and from `test.vcf` alike. bcftools and samtools are stand-ins, as above.
    func testAVariantTrackStoresItsDatabaseRowCountFromAGzippedOrAPlainVCF() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderVCFGZ-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let fixtures = ConformanceFixtures.sarscov2
        let home = root.appendingPathComponent("home", isDirectory: true)
        try writeFakeManagedTool(home: home, environment: "samtools", executable: "samtools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then cp '\(fixtures.appendingPathComponent("genome.fasta.fai").path)' "$2.fai"; exit 0; fi
        exit 2
        """)
        try writeFakeManagedTool(home: home, environment: "bcftools", executable: "bcftools", script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "bcftools 1.22"; exit 0; fi
        if [ "$1" = "index" ]; then printf 'CSI' > "$2.csi"; exit 0; fi
        while [ $# -gt 0 ]; do if [ "$1" = "-o" ]; then printf 'BCF' > "$2"; exit 0; fi; shift; done
        exit 2
        """)
        for (name, vcf) in [("gzipped", "test.vcf.gz"), ("plain", "test.vcf")] {
            let bundleURL = try await NativeBundleBuilder(
                toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
            ).build(configuration: BuildConfiguration(
                name: name,
                identifier: "org.lungfish.test.vcfgz.\(name)",
                fastaURL: fixtures.appendingPathComponent("genome.fasta"),
                variantFiles: [VariantInput(url: fixtures.appendingPathComponent(vcf), name: vcf)],
                outputDirectory: root,
                source: SourceInfo(organism: "Test", assembly: "Test"),
                compressFASTA: false
            ))
            let track = try XCTUnwrap(try BundleManifest.load(from: bundleURL).variants.first, vcf)
            let database = try VariantDatabase(url: bundleURL.appendingPathComponent(try XCTUnwrap(track.databasePath, vcf)))
            XCTAssertEqual(database.totalCount(), 9, "\(vcf): the database holds the file's 9 records")
            XCTAssertEqual(track.variantCount, 9, "\(vcf): the stored count is the database's row count")
        }
    }

    private func writeFakeManagedTool(
        home: URL,
        environment: String,
        executable: String,
        script: String
    ) throws {
        let binDir = home
            .appendingPathComponent(".lungfish/conda/envs", isDirectory: true)
            .appendingPathComponent(environment, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let toolURL = binDir.appendingPathComponent(executable)
        try script.write(to: toolURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: toolURL.path)
    }
}
