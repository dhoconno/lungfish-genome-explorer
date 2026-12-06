import LungfishCore
import LungfishWorkflow
import XCTest
@testable import LungfishApp

final class GeneiousImportCollectionServiceTests: XCTestCase {
    private let fileManager = FileManager.default
    private var tempRoots: [URL] = []

    override func tearDownWithError() throws {
        for url in tempRoots {
            try? fileManager.removeItem(at: url)
        }
        tempRoots.removeAll()
        try super.tearDownWithError()
    }

    func testImportCreatesOneCollectionFolderWithInventoryReportAndProvenance() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeGeneiousArchive(root: root, name: "Example.geneious")
        let service = makeService()

        let result = try await service.importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: .default
        )

        XCTAssertEqual(result.collectionURL.lastPathComponent, "Example Geneious Import")
        XCTAssertTrue(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("LGE Bundles").path))
        XCTAssertFalse(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("Binary Artifacts").path))
        XCTAssertFalse(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("Source").path))
        XCTAssertFalse(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("Decoded FASTA").path))
        XCTAssertTrue(fileManager.fileExists(atPath: result.inventoryURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: result.reportURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: result.provenanceURL.path))

        let inventoryData = try Data(contentsOf: result.inventoryURL)
        let inventoryDecoder = JSONDecoder()
        inventoryDecoder.dateDecodingStrategy = .iso8601
        let inventory = try inventoryDecoder.decode(GeneiousImportInventory.self, from: inventoryData)
        XCTAssertEqual(inventory.sourceKind, .geneiousArchive)
        XCTAssertEqual(inventory.items.count, 4)

        let report = try String(contentsOf: result.reportURL, encoding: .utf8)
        XCTAssertTrue(report.contains("# Geneious Import Report"))
        XCTAssertTrue(report.contains("Example.geneious"))
        XCTAssertTrue(report.contains("Native bundles"))
        XCTAssertTrue(report.contains("Preserved artifacts"))

        let provenanceData = PortablePath.resolveJSON(try Data(contentsOf: result.provenanceURL), forFileAt: result.provenanceURL)
        let provenance = try ProvenanceEnvelopeReader.decodeCanonical(provenanceData).legacyWorkflowRun()
        XCTAssertEqual(provenance.name, "Geneious Import")
        XCTAssertEqual(provenance.status, .completed)
        XCTAssertGreaterThanOrEqual(provenance.steps.count, 3)
        XCTAssertTrue(provenance.steps.contains { $0.toolName == "Geneious Import" })
        XCTAssertEqual(
            provenance.steps.first?.command,
            ["lungfish-cli", "import", "geneious", archiveURL.path, "--project", projectURL.path]
        )
        XCTAssertFalse(provenance.steps.flatMap(\.command).contains("--collection"))
        XCTAssertFalse(provenance.steps.flatMap(\.command).contains("--geneious-source"))

        let canonicalProvenance = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: result.provenanceURL))
        XCTAssertEqual(canonicalProvenance.output?.path, result.collectionURL.path)
        XCTAssertNotNil(canonicalProvenance.output?.checksumSHA256)
        XCTAssertNotNil(canonicalProvenance.output?.fileSize)
        XCTAssertTrue(canonicalProvenance.outputs.contains {
            $0.path == result.collectionURL.path && $0.checksumSHA256 != nil && $0.fileSize != nil
        })

        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let bundleProvenance = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(bundleProvenance.workflowName, "Geneious Import")
        XCTAssertEqual(bundleProvenance.argv, provenance.steps.first?.command)
        XCTAssertEqual(bundleProvenance.options.explicit["project"]?.fileValue, projectURL)
        XCTAssertEqual(bundleProvenance.options.explicit["collection"]?.fileValue, result.collectionURL)
        XCTAssertEqual(bundleProvenance.options.explicit["preserveRawSource"]?.booleanValue, false)
        XCTAssertEqual(bundleProvenance.options.explicit["importStandaloneReferences"]?.booleanValue, true)
        XCTAssertEqual(bundleProvenance.options.explicit["preserveUnsupportedArtifacts"]?.booleanValue, false)
        XCTAssertTrue(bundleProvenance.options.explicit["collectionName"]?.isNull == true)
        XCTAssertEqual(bundleProvenance.options.defaults["collectionName"], .null)
        XCTAssertEqual(bundleProvenance.options.defaults["preserveRawSource"]?.booleanValue, false)
        XCTAssertEqual(bundleProvenance.options.defaults["importStandaloneReferences"]?.booleanValue, true)
        XCTAssertEqual(bundleProvenance.options.defaults["preserveUnsupportedArtifacts"]?.booleanValue, false)
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["project"]?.fileValue, projectURL)
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["collection"]?.fileValue, result.collectionURL)
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["preserveRawSource"]?.booleanValue, false)
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["importStandaloneReferences"]?.booleanValue, true)
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["preserveUnsupportedArtifacts"]?.booleanValue, false)
        XCTAssertTrue(bundleProvenance.options.resolvedDefaults["collectionName"]?.isNull == true)
        XCTAssertEqual(bundleProvenance.durableReplayArgv, provenance.steps.first?.command)

        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let expectedManifestRecord = ProvenanceRecorder.fileRecord(url: manifestURL, format: .json, role: .output)
        let manifestOutput = try XCTUnwrap(bundleProvenance.outputs.first { $0.path == manifestURL.path })
        XCTAssertEqual(manifestOutput.checksumSHA256, expectedManifestRecord.sha256)
        XCTAssertEqual(manifestOutput.fileSize, expectedManifestRecord.sizeBytes)
    }

    func testCollectionProvenanceCommandRecordsCollectionNameWithRealCLIFlag() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeGeneiousArchive(root: root, name: "Example.geneious")

        let result = try await makeService().importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: GeneiousImportOptions(collectionName: "Reviewed Batch")
        )

        let provenanceData = PortablePath.resolveJSON(try Data(contentsOf: result.provenanceURL), forFileAt: result.provenanceURL)
        let provenance = try ProvenanceEnvelopeReader.decodeCanonical(provenanceData).legacyWorkflowRun()
        XCTAssertEqual(
            provenance.steps.first?.command,
            [
                "lungfish-cli", "import", "geneious", archiveURL.path,
                "--project", projectURL.path,
                "--collection-name", "Reviewed Batch",
            ]
        )

        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let bundleProvenance = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(bundleProvenance.options.explicit["collectionName"]?.stringValue, "Reviewed Batch")
        XCTAssertEqual(bundleProvenance.options.resolvedDefaults["collectionName"]?.stringValue, "Reviewed Batch")
    }

    func testImportPreservesUnsupportedArchiveMembersAsBinaryArtifactsWhenRequested() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeGeneiousArchive(root: root, name: "Example.geneious")

        let result = try await makeService().importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: GeneiousImportOptions(
                preserveRawSource: true,
                preserveUnsupportedArtifacts: true
            )
        )

        let artifactRoot = result.collectionURL.appendingPathComponent("Binary Artifacts", isDirectory: true)
        XCTAssertTrue(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("Source/Example.geneious").path))
        XCTAssertTrue(fileManager.fileExists(atPath: artifactRoot.appendingPathComponent("Example.geneious").path))
        XCTAssertTrue(fileManager.fileExists(atPath: artifactRoot.appendingPathComponent("fileData.0").path))
        XCTAssertTrue(fileManager.fileExists(atPath: artifactRoot.appendingPathComponent("docs/notes.txt").path))
        XCTAssertTrue(result.preservedArtifactURLs.contains { $0.path.hasSuffix("docs/notes.txt") })
        XCTAssertTrue(result.warnings.contains { $0.contains("not auto-routed") || $0.contains("not decoded") })
    }

    func testImportUsesInjectedReferenceImporterForStandaloneReferenceFiles() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeGeneiousArchive(root: root, name: "Example.geneious")
        let capture = ReferenceImportCapture()
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                await capture.record(sourceURL: sourceURL, outputDirectory: outputDirectory, preferredName: preferredName)
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                try writeMinimalReferenceBundleProvenance(
                    bundleURL: bundle,
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory
                )
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            }
        )

        let result = try await service.importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: .default
        )

        let calls = await capture.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.sourceURL.lastPathComponent, "reference.fa")
        XCTAssertEqual(calls.first?.outputDirectory.lastPathComponent, "LGE Bundles")
        XCTAssertEqual(calls.first?.preferredName, "reference")
        XCTAssertEqual(result.nativeBundleURLs.count, 1)
        XCTAssertEqual(result.nativeBundleURLs.first?.lastPathComponent, "reference.lungfishref")
    }

    func testImportRejectsReferenceBundleWithoutProvenanceSidecar() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeGeneiousArchive(root: root, name: "Example.geneious")
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { _, outputDirectory, preferredName in
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            }
        )

        do {
            _ = try await service.importGeneiousExport(
                sourceURL: archiveURL,
                projectURL: projectURL,
                options: .default
            )
            XCTFail("Import should fail when the created reference bundle has no provenance sidecar")
        } catch let error as ReferenceBundleImportProvenanceError {
            guard case .missingSidecar(let bundleURL) = error else {
                return XCTFail("Unexpected provenance error: \(error)")
            }
            XCTAssertEqual(bundleURL.pathExtension, "lungfishref")
        }
    }

    func testImportDecodesPackedGeneiousNucleotideSequencesIntoReferenceBundle() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("packed-source", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        try writePackedGeneiousSequenceXML(to: source.appendingPathComponent("Example.geneious"))
        try writePackedGeneiousSequence("ACGTACGT", to: source.appendingPathComponent("fileData.0"))
        try writeFourBitPackedGeneiousSequence([0, 1, 2, 3, 5, 9], to: source.appendingPathComponent("fileData.1"))
        let archiveURL = root.appendingPathComponent("Packed.geneious")
        try runZip(workingDirectory: source, archiveURL: archiveURL, entries: ["Example.geneious", "fileData.0", "fileData.1"])
        let capture = ReferenceImportCapture()
        let annotationCapture = AnnotationImportCapture()
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                await capture.record(
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory,
                    preferredName: preferredName,
                    fastaText: try? String(contentsOf: sourceURL, encoding: .utf8)
                )
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                try writeMinimalReferenceBundleProvenance(
                    bundleURL: bundle,
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory
                )
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            },
            annotationImporter: { gffURL, bundleURL in
                try await annotationCapture.record(gffURL: gffURL, bundleURL: bundleURL)
            }
        )

        let result = try await service.importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: .default
        )

        let calls = await capture.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.preferredName, "Packed Haplotypes")
        let fasta = try XCTUnwrap(calls.first?.fastaText)
        XCTAssertTrue(calls.first?.sourceURL.path.contains("/Project.lungfish/.tmp/geneious-import-") == true)
        XCTAssertTrue(fasta.contains(">Seq_One"))
        XCTAssertTrue(fasta.contains("ACGTACGT"))
        XCTAssertTrue(fasta.contains(">Seq_Two"))
        XCTAssertTrue(fasta.contains("ACGTNN"))
        XCTAssertEqual(result.nativeBundleURLs.count, 1)
        XCTAssertFalse(result.preservedArtifactURLs.contains { $0.lastPathComponent == "fileData.0" })
        XCTAssertFalse(result.preservedArtifactURLs.contains { $0.lastPathComponent == "fileData.1" })
        XCTAssertFalse(result.warnings.contains { $0.contains("fileData.0 contains native Geneious data") })
        XCTAssertFalse(result.warnings.contains { $0.contains("fileData.1 contains native Geneious data") })
        XCTAssertFalse(fileManager.fileExists(atPath: result.collectionURL.appendingPathComponent("Decoded FASTA").path))

        let annotationCalls = await annotationCapture.calls
        XCTAssertEqual(annotationCalls.count, 1)
        let gff3 = try XCTUnwrap(annotationCalls.first?.gff3Text)
        XCTAssertTrue(annotationCalls.first?.gffURL.path.contains("/Project.lungfish/.tmp/geneious-import-") == true)
        // Geneious XML intervals are 1-based and inclusive, as GFF3 is (GENEIOUS-XML-INTERVAL-PLUS-ONE).
        XCTAssertTrue(gff3.contains("Seq_One\tGeneious\tgene\t1\t4\t.\t+\t."))
        XCTAssertTrue(gff3.contains("Name=Test%20gene"))
        XCTAssertTrue(gff3.contains("Seq_One\tGeneious\tCDS\t1\t2\t.\t+\t.\tID=geneious-2;part=1;Name=Split%20CDS"))
        XCTAssertTrue(gff3.contains("Seq_One\tGeneious\tCDS\t5\t6\t.\t+\t.\tID=geneious-2;part=2;Name=Split%20CDS"))
        XCTAssertFalse(gff3.contains("Parent=geneious-2"))
        let tempChildren = (try? fileManager.contentsOfDirectory(
            at: projectURL.appendingPathComponent(".tmp", isDirectory: true),
            includingPropertiesForKeys: nil
        )) ?? []
        XCTAssertFalse(tempChildren.contains { $0.lastPathComponent.hasPrefix("geneious-import-") })
    }

    /// GENEIOUS-XML-INTERVAL-PLUS-ONE. Geneious writes `minimumIndex`/`maximumIndex` 1-based and inclusive, so a CDS
    /// over the ATG at 5..7 must reach the GFF3 as 5..7 and read ATG from the FASTA the bundle is built from.
    func testXMLCDSIntervalOverTheStartCodonReadsATGFromTheBundleFASTA() async throws {
        let imported = try await importOnePackedSequence(
            "CCCCATGAAATAG",
            annotationsXML: Self.inlineAnnotationXML(type: "CDS", name: "Start codon", minimum: 5, maximum: 7)
        )

        let cds = try XCTUnwrap(imported.rows.first { $0[2] == "CDS" })
        let range = [Int(cds[3]) ?? 0, Int(cds[4]) ?? 0]
        XCTAssertEqual(range, [5, 7], "The XML interval 5..7 must stay 5..7 in the GFF3.")
        XCTAssertEqual(Self.bases(imported.bases, range), "ATG", "The CDS must start on the ATG.")
    }

    /// GENEIOUS-XML-INTERVAL-PLUS-ONE. Every real archive has a `source` feature over 1..L, which must end on the
    /// last base of the sequence and not one past it.
    func testXMLSourceFeatureOverTheWholeSequenceEndsOnItsLastBase() async throws {
        let bases = "CCCCATGAAATAG"
        let imported = try await importOnePackedSequence(
            bases,
            annotationsXML: Self.inlineAnnotationXML(type: "source", name: "Whole", minimum: 1, maximum: bases.count)
        )

        let source = try XCTUnwrap(imported.rows.first { $0[2] == "source" })
        XCTAssertEqual([source[3], source[4]], ["1", "\(bases.count)"], "source 1..L must be GFF3 1 L.")
    }

    /// GENEIOUS-XML-INTERVAL-PLUS-ONE review. Geneious writes positions from 1, with the minimum at or before the maximum.
    /// A zero, negative or reversed pair is not a place on the sequence, so the feature is skipped with a warning that
    /// names it, and it must not land on base 1.
    func testXMLIntervalWithAZeroNegativeOrReversedEndIsSkippedWithAWarning() async throws {
        let imported = try await importOnePackedSequence(
            "CCCCATGAAATAG",
            annotationsXML: "<sequenceAnnotations>"
                + Self.annotationElementXML(type: "gene", name: "Zero start", minimum: "0", maximum: "4")
                + Self.annotationElementXML(type: "gene", name: "Negative start", minimum: "-3", maximum: "2")
                + Self.annotationElementXML(type: "gene", name: "Reversed", minimum: "7", maximum: "5")
                + Self.annotationElementXML(type: "CDS", name: "Start codon", minimum: "5", maximum: "7")
                + "</sequenceAnnotations>"
        )

        XCTAssertEqual(imported.rows.map { [$0[2], $0[3], $0[4]] }, [["CDS", "5", "7"]], "Only the valid feature may import.")
        for name in ["Zero start", "Negative start", "Reversed"] {
            let named = imported.warnings.filter { $0.contains("\"\(name)\"") && $0.contains("not imported") }
            XCTAssertEqual(named.count, 1, "The warnings must name the skipped feature \(name): \(imported.warnings)")
        }
    }

    /// GENEIOUS-XML-INTERVAL-PLUS-ONE review. The smallest integer must not trap when 1 is taken from it, and a value
    /// too large for an integer is skipped the same way.
    func testXMLIntervalWithTheSmallestIntegerIsSkippedWithoutATrap() async throws {
        let imported = try await importOnePackedSequence(
            "CCCCATGAAATAG",
            annotationsXML: "<sequenceAnnotations>"
                + Self.annotationElementXML(type: "gene", name: "Smallest", minimum: "\(Int.min)", maximum: "4")
                + Self.annotationElementXML(type: "gene", name: "Too large", minimum: "5", maximum: "99999999999999999999")
                + Self.annotationElementXML(type: "CDS", name: "Start codon", minimum: "5", maximum: "7")
                + "</sequenceAnnotations>"
        )

        XCTAssertEqual(imported.rows.map { [$0[2], $0[3], $0[4]] }, [["CDS", "5", "7"]], "Only the valid feature may import.")
        for name in ["Smallest", "Too large"] {
            let named = imported.warnings.filter { $0.contains("\"\(name)\"") && $0.contains("not imported") }
            XCTAssertEqual(named.count, 1, "The warnings must name the skipped feature \(name): \(imported.warnings)")
        }
    }

    /// GENEIOUS-XML-INTERVAL-PLUS-ONE. The binary annotation sidecar already turns its 1-based values 0-based, so its
    /// GFF3 is right today. This pin keeps the XML fix from moving it.
    func testSidecarCDSIntervalOverTheStartCodonStaysOnTheATG() async throws {
        let imported = try await importOnePackedSequence(
            "CCCCATGAAATAG",
            annotationsXML: #"<sequenceAnnotations xmlFileData="fileData.1" />"#,
            extraFiles: ["fileData.1": Self.annotationSidecar(type: "CDS", name: "Start codon", minimum: 5, maximum: 7)]
        )

        let cds = try XCTUnwrap(imported.rows.first { $0[2] == "CDS" })
        let range = [Int(cds[3]) ?? 0, Int(cds[4]) ?? 0]
        XCTAssertEqual(range, [5, 7], "The sidecar interval 5..7 must stay 5..7 in the GFF3.")
        XCTAssertEqual(Self.bases(imported.bases, range), "ATG", "The sidecar CDS must start on the ATG.")
    }

    /// GENEIOUS-INLINE-SEQUENCE-IMPORTS-NOTHING. A real Geneious 2023.2.1 archive keeps each sequence inline in its
    /// `<charSequence>`, which the import does not decode. An import that would make nothing must refuse, say how many
    /// sequences it skipped and why, say to export them as GenBank, and leave no empty collection behind.
    func testArchiveOfOnlyInlineSequencesIsRefusedWithTheCountAndWhatToDo() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("inline-source", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        try Self.inlineAlignmentDocumentsXML(count: 2)
            .write(to: source.appendingPathComponent("Plasmids.geneious"), atomically: true, encoding: .utf8)
        let archiveURL = root.appendingPathComponent("Plasmids.geneious")
        try runZip(workingDirectory: source, archiveURL: archiveURL, entries: ["Plasmids.geneious"])

        do {
            let result = try await makeService().importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL)
            XCTFail("An import that makes nothing must refuse, not report \(result.collectionURL.lastPathComponent).")
        } catch let error as GeneiousImportScannerError {
            XCTAssertEqual(error, .onlyInlineDocuments(documentKinds: [Self.alignmentClass: 2]))
            let words = error.localizedDescription
            XCTAssertTrue(
                words.contains("found 2 alignments stored inline"),
                "The count is of the inline sequences found, not of every sequence: \(words)"
            )
            XCTAssertTrue(words.contains("GenBank"), "The refusal must say what to do: \(words)")
        }
        // The refusal comes before any output folder exists, so there is nothing to roll back.
        XCTAssertFalse(
            fileManager.fileExists(atPath: projectURL.appendingPathComponent("Geneious Imports").path),
            "A refused import must make no output folder."
        )
        let tempURL = projectURL.appendingPathComponent(".tmp", isDirectory: true)
        if fileManager.fileExists(atPath: tempURL.path) {
            let staging = try fileManager.contentsOfDirectory(atPath: tempURL.path).filter { $0.hasPrefix("geneious-import-") }
            XCTAssertEqual(staging, [], "A refused import must leave no staging folder.")
        }
    }

    /// GENEIOUS-INLINE-SEQUENCE-IMPORTS-NOTHING. When the import makes a bundle from a packed sequence, the inline
    /// sequences beside it are named in the warnings with their count.
    func testInlineSequencesBesideAPackedOneAreCountedInTheWarnings() async throws {
        let root = try makeTempDirectory()
        let source = root.appendingPathComponent("mixed-source", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        try writePackedGeneiousSequenceXML(to: source.appendingPathComponent("Example.geneious"))
        try writePackedGeneiousSequence("ACGTACGT", to: source.appendingPathComponent("fileData.0"))
        try writePackedGeneiousSequence("ACGTAC", to: source.appendingPathComponent("fileData.1"))
        try Self.inlineAlignmentDocumentsXML(count: 1)
            .write(to: source.appendingPathComponent("Inline.geneious"), atomically: true, encoding: .utf8)
        let archiveURL = root.appendingPathComponent("Mixed.geneious")
        try runZip(
            workingDirectory: source,
            archiveURL: archiveURL,
            entries: ["Example.geneious", "fileData.0", "fileData.1", "Inline.geneious"]
        )

        let imported = try await importRecordingFASTAAndGFF3(archiveURL: archiveURL, root: root)

        XCTAssertTrue(imported.fasta.contains(">Seq_One"), "The packed sequences must still import.")
        let skipped = imported.warnings.filter { $0.contains("Inline.geneious") && $0.contains("inline") }
        XCTAssertEqual(skipped.count, 1, "The warnings must name the inline sequences once: \(imported.warnings)")
        XCTAssertTrue(skipped.first?.contains("1 alignment ") == true, "The warning must give the count: \(skipped)")
        XCTAssertTrue(skipped.first?.contains("GenBank") == true, "The warning must say what to do: \(skipped)")
    }

    /// GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN. The bundle builder names a sequence by the text before the first
    /// space of its FASTA header (`NativeBundleBuilder.swift:1355`), and a feature shows only on a sequence of that
    /// name, so each GFF3 seqid must be one of those names. The conformance class beside this one runs the real import.
    func testGFF3SeqidsAreTheSequenceNamesTheBundleBuilderGivesTheFASTARecords() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeSpacedNameGeneiousArchive(sequenceNames: ["HBB region", "HBB other"], in: root)
        let capture = ReferenceImportCapture()
        let annotationCapture = AnnotationImportCapture()
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                await capture.record(
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory,
                    preferredName: preferredName,
                    fastaText: try? String(contentsOf: sourceURL, encoding: .utf8)
                )
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                try writeMinimalReferenceBundleProvenance(
                    bundleURL: bundle,
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory
                )
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            },
            annotationImporter: { gffURL, bundleURL in
                try await annotationCapture.record(gffURL: gffURL, bundleURL: bundleURL)
            }
        )

        _ = try await service.importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL, options: .default)

        let calls = await capture.calls
        let annotationCalls = await annotationCapture.calls
        let fasta = try XCTUnwrap(calls.first?.fastaText)
        let gff3 = try XCTUnwrap(annotationCalls.first?.gff3Text)
        let bundleSequenceNames = fasta.split(separator: "\n")
            .filter { $0.hasPrefix(">") }
            .compactMap { $0.dropFirst().split(separator: " ", maxSplits: 1).first.map(String.init) }
        let seqids = gff3.split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .compactMap { $0.split(separator: "\t", omittingEmptySubsequences: false).first.map(String.init) }
        XCTAssertEqual(Set(bundleSequenceNames).count, 2, "Two names that share a first word must stay two sequences.")
        XCTAssertEqual(Set(seqids), Set(bundleSequenceNames), "Each feature must name a sequence the bundle will have.")
    }

    /// GENEIOUS-REPEATED-NAME-COLLIDES. Geneious allows two documents of one name, and the bundle builder keeps only
    /// the first of two sequences with one name. The second must reach the builder as its own sequence, each feature
    /// must carry the name of its own sequence, and the import says which name it changed. The conformance class
    /// `GeneiousImportNameSpaceConformanceTests` runs the real import of the same set.
    func testTwoSequencesOfOneNameGetTwoFASTAHeadersAndEachFeatureFollowsItsOwn() async throws {
        let root = try makeTempDirectory()
        let archiveURL = try makeSpacedNameGeneiousArchive(
            sequenceNames: ["HBB region", "HBB region"],
            bases: ["ACGTACGT", "TTGGCCAA"],
            in: root
        )

        let imported = try await importRecordingFASTAAndGFF3(archiveURL: archiveURL, root: root)

        XCTAssertEqual(
            imported.fasta.split(separator: "\n").map(String.init),
            [">HBB_region", "ACGTACGT", ">HBB_region_2", "TTGGCCAA"]
        )
        let rows = imported.gff3.split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(rows.map { $0[0] }, ["HBB_region", "HBB_region_2"])
        XCTAssertTrue(rows[0].last?.contains("Name=Test%20gene%201") == true, "The first feature left its sequence.")
        XCTAssertTrue(rows[1].last?.contains("Name=Test%20gene%202") == true, "The second feature left its sequence.")
        let renames = imported.warnings.filter { $0.contains("HBB_region_2") }
        XCTAssertEqual(renames.count, 1, "The import must say once which name it changed.")
        XCTAssertTrue(renames.first?.contains("\"HBB region\"") == true, "The words must name the old name.")
    }

    /// GENEIOUS-REPEATED-NAME-COLLIDES. Names that differ only in white space are one name once each whitespace run is
    /// `_`, so they are numbered too, and a sequence whose name no other sequence shares keeps it.
    func testNamesEqualAfterTheUnderscoreStepAreNumberedAndAUniqueNameIsKept() async throws {
        let root = try makeTempDirectory()
        let archiveURL = try makeSpacedNameGeneiousArchive(sequenceNames: ["A b", "A_b", "A  b", "A_b_2"], in: root)

        let imported = try await importRecordingFASTAAndGFF3(archiveURL: archiveURL, root: root)

        let headers = imported.fasta.split(separator: "\n").filter { $0.hasPrefix(">") }.map { String($0.dropFirst()) }
        XCTAssertEqual(headers, ["A_b", "A_b_3", "A_b_4", "A_b_2"])
        let seqids = imported.gff3.split(separator: "\n").filter { !$0.hasPrefix("#") }
            .compactMap { $0.split(separator: "\t", omittingEmptySubsequences: false).first.map(String.init) }
        XCTAssertEqual(seqids, headers, "Each feature must name its own sequence.")
    }

    func testImportFolderNameIsSanitizedAndUniqued() async throws {
        let root = try makeTempDirectory()
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let folder = root.appendingPathComponent("Bad: Name?", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: folder.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        let service = makeService()

        let first = try await service.importGeneiousExport(sourceURL: folder, projectURL: projectURL, options: .default)
        let second = try await service.importGeneiousExport(sourceURL: folder, projectURL: projectURL, options: .default)

        XCTAssertEqual(first.collectionURL.lastPathComponent, "Bad Name Geneious Import")
        XCTAssertEqual(second.collectionURL.lastPathComponent, "Bad Name Geneious Import 2")
        XCTAssertNotEqual(first.collectionURL, second.collectionURL)
    }

    /// Runs the import with stand-ins for the two bundle steps and returns the FASTA text, the GFF3 text and the warnings.
    private func importRecordingFASTAAndGFF3(
        archiveURL: URL,
        root: URL
    ) async throws -> (fasta: String, gff3: String, warnings: [String]) {
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let capture = ReferenceImportCapture()
        let annotationCapture = AnnotationImportCapture()
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                await capture.record(
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory,
                    preferredName: preferredName,
                    fastaText: try? String(contentsOf: sourceURL, encoding: .utf8)
                )
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                try writeMinimalReferenceBundleProvenance(
                    bundleURL: bundle,
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory
                )
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            },
            annotationImporter: { gffURL, bundleURL in
                try await annotationCapture.record(gffURL: gffURL, bundleURL: bundleURL)
            }
        )

        let result = try await service.importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL, options: .default)

        let calls = await capture.calls
        let annotationCalls = await annotationCapture.calls
        return (
            try XCTUnwrap(calls.first?.fastaText),
            try XCTUnwrap(annotationCalls.first?.gff3Text),
            result.warnings
        )
    }

    /// Imports an archive of one sequence, `bases` packed in `fileData.0`, whose `<sequenceAnnotations>` element is
    /// `annotationsXML`. Returns the bases of the FASTA the bundle is built from and the GFF3 rows split on tabs.
    private func importOnePackedSequence(
        _ bases: String,
        annotationsXML: String,
        extraFiles: [String: Data] = [:]
    ) async throws -> (bases: String, rows: [[String]], warnings: [String]) {
        let root = try makeTempDirectory()
        let source = root.appendingPathComponent("one-sequence-source", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2026.0.2" minimumVersion="2025.2">
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
            <hiddenFields><override_cache_name>One Sequence</override_cache_name></hiddenFields>
            <originalElement><XMLSerialisableRootElement>
              <nucleotideSequence type="DefaultNucleotideSequence">
                <name>Seq One</name>
                \(annotationsXML)
                <charSequence xmlFileData="fileData.0" fileSize="12" length="\(bases.count)" />
              </nucleotideSequence>
            </XMLSerialisableRootElement></originalElement>
          </geneiousDocument>
        </geneious>
        """
        try xml.write(to: source.appendingPathComponent("Example.geneious"), atomically: true, encoding: .utf8)
        try writePackedGeneiousSequence(bases, to: source.appendingPathComponent("fileData.0"))
        for (name, data) in extraFiles {
            try data.write(to: source.appendingPathComponent(name))
        }
        let archiveURL = root.appendingPathComponent("One.geneious")
        try runZip(workingDirectory: source, archiveURL: archiveURL, entries: ["Example.geneious", "fileData.0"] + extraFiles.keys.sorted())

        let imported = try await importRecordingFASTAAndGFF3(archiveURL: archiveURL, root: root)
        let fastaBases = imported.fasta.split(separator: "\n").filter { !$0.hasPrefix(">") }.joined()
        let rows = imported.gff3.split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        return (fastaBases, rows, imported.warnings)
    }

    /// One Geneious XML file of single-sequence GenBank documents, each with its residues inline in `<charSequence>`,
    /// in the shape of the real LACV archive (Geneious 2023.2.1).
    private static func inlineGenBankDocumentsXML(names: [String]) -> String {
        let documents = names.map { name in
            """
            <geneiousDocument class="com.biomatters.plugins.ncbi.documents.GenBankNucleotideSequence" version="1.3-11">
              <hiddenFields><cache_name>\(name)</cache_name></hiddenFields>
              <fields><sequence_length type="int">8</sequence_length></fields>
              <originalElement><XMLSerialisableRootElement>
                <name>\(name)</name>
                \(inlineAnnotationXML(type: "gene", name: "Test gene", minimum: 1, maximum: 4))
                <charSequence>ACGTACGT</charSequence>
              </XMLSerialisableRootElement></originalElement>
            </geneiousDocument>
            """
        }
        return #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<geneious version=\"2023.2.1\" minimumVersion=\"7.1\">\n"
            + documents.joined(separator: "\n") + "\n</geneious>\n"
    }

    static let alignmentClass = "com.biomatters.geneious.publicapi.implementations.DefaultAlignmentDocument"

    /// One Geneious XML file of alignment documents whose rows keep their residues inline, which the import never
    /// reads as sequences (GENEIOUS-INLINE-SEQUENCES-REFUSED).
    private static func inlineAlignmentDocumentsXML(count: Int) -> String {
        let documents = (0..<count).map { index in
            "<geneiousDocument class=\"\(alignmentClass)\" version=\"1.3-11\"><hiddenFields><cache_name>Aln \(index)"
                + "</cache_name></hiddenFields><originalElement><XMLSerialisableRootElement><nucleotideSequence>"
                + "<name>Row</name><charSequence>ACGT-ACGT</charSequence></nucleotideSequence>"
                + "</XMLSerialisableRootElement></originalElement></geneiousDocument>"
        }
        return #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<geneious version=\"2023.2.1\" minimumVersion=\"7.1\">\n"
            + documents.joined(separator: "\n") + "\n</geneious>\n"
    }

    /// One inline annotation with one interval, in the form Geneious writes it.
    private static func inlineAnnotationXML(type: String, name: String, minimum: Int, maximum: Int) -> String {
        "<sequenceAnnotations>"
            + annotationElementXML(type: type, name: name, minimum: "\(minimum)", maximum: "\(maximum)")
            + "</sequenceAnnotations>"
    }

    /// One `<annotation>` element with one interval whose two values are written as given.
    private static func annotationElementXML(type: String, name: String, minimum: String, maximum: String) -> String {
        """
        <annotation><description>\(name)</description><type>\(type)</type>
        <intervals><interval><minimumIndex>\(minimum)</minimumIndex><maximumIndex>\(maximum)</maximumIndex>
        <direction>leftToRight</direction></interval></intervals></annotation>
        """
    }

    /// A Java stream that holds one binary sidecar annotation with one left-to-right interval of Geneious values,
    /// in the form `GeneiousAnnotationSidecarParser` reads: a 9-byte head, the count, then type, name, location and
    /// no qualifiers.
    private static func annotationSidecar(type: String, name: String, minimum: Int, maximum: Int) -> Data {
        func uint32(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) } }
        func string(_ value: String) -> [UInt8] { [0] + uint32(value.utf8.count).suffix(2) + Array(value.utf8) }
        let payload = [UInt8](repeating: 0, count: 9) + uint32(1) + string(type) + string(name)
            + uint32(1) + [0x40] + uint32(minimum) + uint32(maximum) + uint32(0)
        return Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)] + payload)
    }

    /// The bases at the 1-based inclusive GFF3 range `[start, end]`, or an empty string when it leaves the sequence.
    private static func bases(_ sequence: String, _ range: [Int]) -> String {
        let characters = Array(sequence)
        guard range.count == 2, range[0] >= 1, range[1] <= characters.count, range[0] <= range[1] else { return "" }
        return String(characters[(range[0] - 1)...(range[1] - 1)])
    }

    private func makeService() -> GeneiousImportCollectionService {
        GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                let manifest = BundleManifest(
                    name: preferredName,
                    identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
                    source: SourceInfo(organism: "Synthetic", assembly: "test")
                )
                try manifest.save(to: bundle)
                try writeMinimalReferenceBundleProvenance(
                    bundleURL: bundle,
                    sourceURL: sourceURL,
                    outputDirectory: outputDirectory
                )
                return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
            }
        )
    }

    private func makeTempDirectory() throws -> URL {
        let url = fileManager.temporaryDirectory.appendingPathComponent("geneious-collection-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        tempRoots.append(url)
        return url
    }

    private func makeGeneiousArchive(root: URL, name: String) throws -> URL {
        let source = root.appendingPathComponent("source-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        try writeGeneiousXML(to: source.appendingPathComponent("Example.geneious"))
        try "sidecar".write(to: source.appendingPathComponent("fileData.0"), atomically: true, encoding: .utf8)
        try fileManager.createDirectory(at: source.appendingPathComponent("refs", isDirectory: true), withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("refs/reference.fa"), atomically: true, encoding: .utf8)
        try fileManager.createDirectory(at: source.appendingPathComponent("docs", isDirectory: true), withIntermediateDirectories: true)
        try "notes".write(to: source.appendingPathComponent("docs/notes.txt"), atomically: true, encoding: .utf8)
        let archiveURL = root.appendingPathComponent(name)
        try runZip(
            workingDirectory: source,
            archiveURL: archiveURL,
            entries: ["Example.geneious", "fileData.0", "refs/reference.fa", "docs/notes.txt"]
        )
        return archiveURL
    }

    private func writeGeneiousXML(to url: URL) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2026.0.2" minimumVersion="2025.2">
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
            <hiddenField name="cache_name">Example</hiddenField>
            <excludedDocument class="urn:local:test"/>
          </geneiousDocument>
        </geneious>
        """
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    private func writePackedGeneiousSequenceXML(to url: URL) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2026.0.2" minimumVersion="2025.2">
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
            <hiddenFields>
              <override_cache_name>Packed Haplotypes</override_cache_name>
            </hiddenFields>
            <originalElement>
              <XMLSerialisableRootElement>
                <nucleotideSequence type="DefaultNucleotideSequence">
                  <fields>
                    <cache_name>Seq One</cache_name>
                    <sequence_length type="int">8</sequence_length>
                  </fields>
                  <name>Seq One</name>
                  <sequenceAnnotations>
                    <annotation>
                      <description>Test gene</description>
                      <type>gene</type>
                      <intervals>
                        <interval>
                          <minimumIndex>1</minimumIndex>
                          <maximumIndex>4</maximumIndex>
                          <direction>leftToRight</direction>
                        </interval>
                      </intervals>
                      <qualifiers>
                        <qualifier>
                          <name>note</name>
                          <value>converted from Geneious</value>
                        </qualifier>
                      </qualifiers>
                    </annotation>
                    <annotation>
                      <description>Split CDS</description>
                      <type>CDS</type>
                      <intervals>
                        <interval>
                          <minimumIndex>1</minimumIndex>
                          <maximumIndex>2</maximumIndex>
                          <direction>leftToRight</direction>
                        </interval>
                        <interval>
                          <minimumIndex>5</minimumIndex>
                          <maximumIndex>6</maximumIndex>
                          <direction>leftToRight</direction>
                        </interval>
                      </intervals>
                    </annotation>
                  </sequenceAnnotations>
                  <charSequence xmlFileData="fileData.0" fileSize="12" length="8" />
                </nucleotideSequence>
                <nucleotideSequence type="DefaultNucleotideSequence">
                  <fields>
                    <cache_name>Seq Two</cache_name>
                    <sequence_length type="int">6</sequence_length>
                  </fields>
                  <name>Seq Two</name>
                  <charSequence xmlFileData="fileData.1" fileSize="12" length="6" />
                </nucleotideSequence>
              </XMLSerialisableRootElement>
            </originalElement>
          </geneiousDocument>
        </geneious>
        """
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    private func writePackedGeneiousSequence(_ sequence: String, to url: URL) throws {
        let values = sequence.map { base -> UInt8 in
            switch base {
            case "A": return 0
            case "C": return 1
            case "G": return 2
            case "T": return 3
            default: return 0
            }
        }
        var packed = Data()
        var index = 0
        while index < values.count {
            var byte: UInt8 = 0
            for offset in 0..<4 {
                let value = index + offset < values.count ? values[index + offset] : 0
                byte |= value << UInt8(6 - (offset * 2))
            }
            packed.append(byte)
            index += 4
        }

        var payload = Data([0x20])
        var packedLength = UInt32(packed.count).bigEndian
        payload.append(Data(bytes: &packedLength, count: MemoryLayout<UInt32>.size))
        payload.append(packed)

        var stream = Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)])
        stream.append(payload)
        try stream.write(to: url)
    }

    private func writeFourBitPackedGeneiousSequence(_ values: [UInt8], to url: URL) throws {
        var packed = Data()
        var index = 0
        while index < values.count {
            let first = values[index] & 0x0F
            let second = index + 1 < values.count ? values[index + 1] & 0x0F : 0
            packed.append((first << 4) | second)
            index += 2
        }

        var payload = Data([0x30])
        var packedLength = UInt32(packed.count).bigEndian
        payload.append(Data(bytes: &packedLength, count: MemoryLayout<UInt32>.size))
        payload.append(packed)

        var stream = Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)])
        stream.append(payload)
        try stream.write(to: url)
    }

    private func runZip(workingDirectory: URL, archiveURL: URL, entries: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = workingDirectory
        process.arguments = ["-q", archiveURL.path] + entries
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}

private actor ReferenceImportCapture {
    struct Call: Equatable {
        let sourceURL: URL
        let outputDirectory: URL
        let preferredName: String
        let fastaText: String?
    }

    private var storage: [Call] = []

    var calls: [Call] { storage }

    func record(
        sourceURL: URL,
        outputDirectory: URL,
        preferredName: String,
        fastaText: String? = nil
    ) {
        storage.append(Call(
            sourceURL: sourceURL,
            outputDirectory: outputDirectory,
            preferredName: preferredName,
            fastaText: fastaText
        ))
    }
}

private actor AnnotationImportCapture {
    struct Call: Equatable {
        let gffURL: URL
        let bundleURL: URL
        let gff3Text: String
    }

    private var storage: [Call] = []

    var calls: [Call] { storage }

    func record(gffURL: URL, bundleURL: URL) throws -> ReferenceBundleAnnotationImportResult {
        let gff3Text = try String(contentsOf: gffURL, encoding: .utf8)
        storage.append(Call(gffURL: gffURL, bundleURL: bundleURL, gff3Text: gff3Text))
        return ReferenceBundleAnnotationImportResult(
            bundleURL: bundleURL,
            track: AnnotationTrackInfo(
                id: "geneious_annotations",
                name: "Geneious annotations",
                path: "annotations/geneious_annotations.db",
                annotationType: .custom,
                featureCount: gff3Text.split(separator: "\n").filter { !$0.hasPrefix("#") }.count,
                source: gffURL.path
            ),
            featureCount: gff3Text.split(separator: "\n").filter { !$0.hasPrefix("#") }.count
        )
    }
}

private func writeMinimalReferenceBundleProvenance(
    bundleURL: URL,
    sourceURL: URL,
    outputDirectory: URL
) throws {
    let command = [
        "lungfish-cli", "import", "fasta", sourceURL.path,
        "--output-dir", outputDirectory.path,
    ]
    let input = ProvenanceRecorder.fileRecord(url: sourceURL, role: .input)
    let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
    let outputs = FileManager.default.fileExists(atPath: manifestURL.path)
        ? [ProvenanceRecorder.fileRecord(url: manifestURL, format: .json, role: .output)]
        : [ProvenanceRecorder.fileRecord(url: bundleURL, role: .output)]
    let step = StepExecution(
        toolName: "ReferenceBundleImportService",
        toolVersion: "test",
        command: command,
        inputs: [input],
        outputs: outputs,
        exitCode: 0,
        wallTime: 0.1,
        endTime: Date()
    )
    let run = WorkflowRun(
        name: "NativeBundleBuilder.build",
        status: .completed,
        steps: [step],
        parameters: [
            "source_url": .file(sourceURL),
            "input_files": .array([.file(sourceURL)]),
            "output_directory": .file(outputDirectory),
            "bundle_path": .file(bundleURL),
        ]
    )
    try ProvenanceWriter(signingProvider: nil).write(run.canonicalEnvelope(), to: bundleURL)
}
