import Foundation
import LungfishCore
import LungfishIO

public typealias GeneiousImportProgress = @Sendable (Double, String) -> Void
public typealias GeneiousReferenceImporter = @Sendable (URL, URL, String) async throws -> ReferenceBundleImportResult
public typealias GeneiousAnnotationImporter = @Sendable (URL, URL) async throws -> ReferenceBundleAnnotationImportResult

public struct GeneiousImportCollectionService: Sendable {
    private let scanner: GeneiousImportScanner
    private let archiveTool: GeneiousArchiveTool
    private let referenceImporter: GeneiousReferenceImporter
    /// The importer the caller gave, or the default that attaches a track with ``ReferenceBundleAnnotationImportService``.
    /// Internal so a test can run the importer a caller built.
    let annotationImporter: GeneiousAnnotationImporter

    /// `toolName` and `toolKind` name the caller in the annotation records of the default importer (BIO-Q-A2 R2).
    /// `invocationArgv` is the command the process ran, which a CLI caller gives so those records name it and not an
    /// `annotation-import` command no leaf has (MD62). The app gives none, so its records start with the app's name.
    public init(
        toolName: String,
        toolKind: String,
        invocationArgv: [String]? = nil,
        scanner: GeneiousImportScanner = GeneiousImportScanner(),
        archiveTool: GeneiousArchiveTool = GeneiousArchiveTool(),
        referenceImporter: @escaping GeneiousReferenceImporter = { sourceURL, outputDirectory, preferredName in
            try await ReferenceBundleImportService.shared.importAsReferenceBundle(
                sourceURL: sourceURL,
                outputDirectory: outputDirectory,
                preferredBundleName: preferredName
            )
        },
        annotationImporter: GeneiousAnnotationImporter? = nil
    ) {
        self.scanner = scanner
        self.archiveTool = archiveTool
        self.referenceImporter = referenceImporter
        self.annotationImporter = annotationImporter ?? { sourceURL, bundleURL in
            let service = ReferenceBundleAnnotationImportService(toolName: toolName, toolKind: toolKind)
            return try await service.attachAnnotationTrack(sourceURL: sourceURL, bundleURL: bundleURL, invocationArgv: invocationArgv)
        }
    }

    public func importGeneiousExport(
        sourceURL: URL,
        projectURL: URL,
        options: GeneiousImportOptions = .default,
        progress: GeneiousImportProgress? = nil
    ) async throws -> GeneiousImportResult {
        let runClock = ProvenanceRunClock()
        let tempRunURL = try createProjectTempRunDirectory(projectURL: projectURL)
        defer { try? FileManager.default.removeItem(at: tempRunURL) }

        progress?(0.02, "Scanning Geneious export...")
        let scannedInventory = try await scanner.scan(
            sourceURL: sourceURL,
            temporaryDirectory: tempRunURL.appendingPathComponent("scan", isDirectory: true)
        )

        let materialized = try materializeSourceIfNeeded(
            sourceURL: sourceURL,
            sourceKind: scannedInventory.sourceKind,
            tempRunURL: tempRunURL
        )
        defer { materialized.cleanup() }

        progress?(0.16, "Decoding Geneious sequence payloads...")
        var inlineDocumentCounts: [String: [String: Int]] = [:]
        let decodedSequenceSets = try GeneiousPackedSequenceExtractor()
            .extractSequenceSets(rootURL: materialized.rootURL, inlineDocumentCounts: &inlineDocumentCounts)

        // GENEIOUS-INLINE-SEQUENCE-IMPORTS-NOTHING. The import refuses before it makes any output folder when it would
        // make nothing: no decoded sequence, no standalone reference it imports and no artifact it keeps. It says why,
        // by the kinds of document it found stored inline, or else by the kinds of document it could not read
        // (GENEIOUS-EMPTY-IMPORT-EXITS-0, GENEIOUS-INLINE-SEQUENCES-REFUSED).
        let inlineDocumentTotals = inlineDocumentCounts.values.reduce(into: [String: Int]()) { totals, counts in
            totals.merge(counts, uniquingKeysWith: +)
        }
        let importsAReference = options.importStandaloneReferences
            && scannedInventory.items.contains { $0.kind == .standaloneReferenceSequence }
        let keepsAnArtifact = options.preserveUnsupportedArtifacts && !scannedInventory.items.isEmpty
        if decodedSequenceSets.isEmpty, !importsAReference, !keepsAnArtifact {
            // GENEIOUS-RAW-SOURCE-REFUSAL-NO-FLAG. Only `--preserve-unsupported` keeps the files it found.
            let rawCopyOnly = options.preserveRawSource && !options.preserveUnsupportedArtifacts
                && !scannedInventory.items.isEmpty
            // GENEIOUS-NO-REFERENCES-FLAG-WORDS. The words count the reference files `--no-import-references` left out.
            let skippedReferences = options.importStandaloneReferences
                ? 0
                : scannedInventory.items.filter { $0.kind == .standaloneReferenceSequence }.count
            let documentCounts = scannedInventory.items.compactMap(\.geneiousDocumentCounts)
                .reduce(into: [String: Int]()) { totals, counts in totals.merge(counts, uniquingKeysWith: +) }
            throw !inlineDocumentTotals.isEmpty
                ? GeneiousImportScannerError.onlyInlineDocuments(documentKinds: inlineDocumentTotals)
                : GeneiousImportScannerError.nothingReadable(
                    documentKinds: documentCounts,
                    rawCopyOnly: rawCopyOnly,
                    skippedReferences: skippedReferences
                )
        }

        // GENEIOUS-HALF-BUILT-FOLDER. The collection is built in a hidden stage beside its final folder and moved there
        // as the last step, so a throw, a cancel or a kill leaves no folder that looks like an import. The records
        // name the final place, and each file is read where it is staged.
        let (finalURL, collectionURL) = try claimCollectionFolder(sourceURL: sourceURL, projectURL: projectURL, options: options)
        var isPublished = false
        defer { if !isPublished { try? FileManager.default.removeItem(at: collectionURL) } }
        func published(_ url: URL) -> URL { moved(url, from: collectionURL, to: finalURL) }
        let bundlesURL = collectionURL.appendingPathComponent("LGE Bundles", isDirectory: true)
        try FileManager.default.createDirectory(at: bundlesURL, withIntermediateDirectories: true)

        let artifactsURL = options.preserveUnsupportedArtifacts
            ? collectionURL.appendingPathComponent("Binary Artifacts", isDirectory: true)
            : nil
        if let artifactsURL {
            try FileManager.default.createDirectory(at: artifactsURL, withIntermediateDirectories: true)
        }

        let rawSourceURL = options.preserveRawSource
            ? collectionURL.appendingPathComponent("Source", isDirectory: true)
            : nil
        if let rawSourceURL {
            try FileManager.default.createDirectory(at: rawSourceURL, withIntermediateDirectories: true)
        }

        var sourceCopyOutputs: [URL] = []
        if options.preserveRawSource, let rawSourceURL {
            progress?(0.17, "Preserving original Geneious source...")
            let copied = try preserveRawSource(sourceURL: sourceURL, destinationDirectory: rawSourceURL)
            sourceCopyOutputs.append(copied)
        }

        let replayCommand = Self.replayCommand(sourceURL: sourceURL, projectURL: projectURL, options: options)
        let referenceImportProvenanceContext = ReferenceBundleImportProvenanceContext(
            workflowName: "Geneious Import",
            replayCommand: replayCommand,
            options: Self.provenanceOptions(
                sourceURL: sourceURL,
                projectURL: projectURL,
                collectionURL: finalURL,
                options: options,
                sourceKind: scannedInventory.sourceKind
            )
        )

        let stagingURL = tempRunURL.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingURL, withIntermediateDirectories: true)

        var nativeBundleURLs: [URL] = []
        var preservedArtifactURLs: [URL] = []
        let decodedFASTAURLs: [URL] = []
        var warnings = scannedInventory.warnings
        var processedItems: [GeneiousImportItem] = []
        var decodedDestinations: [String: String] = [:]

        // The inline documents of an XML that gave a bundle are counted with the documents left out beside it.
        let decodedPaths = Set(decodedSequenceSets.map(\.documentRelativePath))
        for (documentPath, counts) in inlineDocumentCounts where !decodedPaths.contains(documentPath) {
            appendUnique(Self.inlineDocumentsWarning(counts: counts, documentPath: documentPath), to: &warnings)
        }
        if !decodedSequenceSets.isEmpty {
            let decodedFASTARoot = stagingURL.appendingPathComponent("Decoded FASTA", isDirectory: true)
            let annotationRoot = stagingURL.appendingPathComponent("Geneious Annotations", isDirectory: true)
            try FileManager.default.createDirectory(at: decodedFASTARoot, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: annotationRoot, withIntermediateDirectories: true)
            for (index, sequenceSet) in decodedSequenceSets.enumerated() {
                progress?(
                    0.18 + (Double(index) / Double(max(decodedSequenceSets.count, 1))) * 0.10,
                    "Decoding \(sequenceSet.documentName)..."
                )
                let preferredName = Self.sanitizedBaseName(sequenceSet.documentName)
                let sequenceNames = Self.uniqueSequenceNames(sequenceSet.records)
                for (record, name) in zip(sequenceSet.records, sequenceNames) where name != Self.fastaEscapedHeader(record.name) {
                    appendUnique(
                        "The sequence \"\(record.name)\" in \(sequenceSet.documentRelativePath) would share its name with an earlier sequence, so it is imported as \(name).",
                        to: &warnings
                    )
                }
                let fastaURL = try writeDecodedFASTA(
                    sequenceSet,
                    sequenceNames: sequenceNames,
                    preferredName: preferredName,
                    outputDirectory: decodedFASTARoot
                )
                let result = try await referenceImporter(fastaURL, bundlesURL, preferredName)
                if let gffURL = try writeGeneiousAnnotationsGFF3(
                    sequenceSet,
                    sequenceNames: sequenceNames,
                    preferredName: preferredName,
                    outputDirectory: annotationRoot
                ) {
                    _ = try await annotationImporter(gffURL, result.bundleURL)
                }
                try rehydrateGeneiousBundleManifest(
                    bundleURL: result.bundleURL,
                    sourceURL: sourceURL,
                    topologies: zip(sequenceSet.records, sequenceNames).map { ($1, $0.isCircular) }
                )
                try ReferenceBundleImportProvenanceRehydrator.rehydrateSidecar(
                    bundleURL: result.bundleURL,
                    durableSourceURL: sourceURL,
                    sourceRelativePath: sequenceSet.documentRelativePath,
                    context: referenceImportProvenanceContext,
                    movingStage: (from: collectionURL, to: finalURL)
                )
                nativeBundleURLs.append(result.bundleURL)
                let destination = relativePath(from: collectionURL, to: result.bundleURL)
                decodedDestinations[sequenceSet.documentRelativePath] = destination
                for sidecarPath in sequenceSet.decodedSidecarPaths {
                    decodedDestinations[sidecarPath] = destination
                }
                warnings.append(contentsOf: sequenceSet.warnings)
                if (!sequenceSet.annotationSidecarPaths.isEmpty || sequenceSet.hasInlineAnnotations)
                    && sequenceSet.records.allSatisfy({ $0.annotations.isEmpty }) {
                    appendUnique(
                        "\(sequenceSet.documentRelativePath) contains Geneious sequence annotations that are not yet translated to LGE annotation tracks.",
                        to: &warnings
                    )
                }
            }
        }

        let totalItems = max(scannedInventory.items.count, 1)
        for (index, item) in scannedInventory.items.enumerated() {
            progress?(0.28 + (Double(index) / Double(totalItems)) * 0.54, "Processing \(item.sourceRelativePath)...")
            let sourceFileURL = sourceFileURL(for: item, sourceURL: sourceURL, materializedSource: materialized)
            var destination: String?

            if let decodedDestination = decodedDestinations[item.sourceRelativePath] {
                processedItems.append(item.copy(lgeDestination: decodedDestination, warnings: []))
                continue
            }

            if item.kind == .standaloneReferenceSequence && options.importStandaloneReferences {
                warnings.append(contentsOf: item.warnings)
                let preferredName = Self.sanitizedBaseName(
                    URL(fileURLWithPath: item.sourceRelativePath).deletingPathExtension().lastPathComponent
                )
                let result = try await referenceImporter(sourceFileURL, bundlesURL, preferredName)
                try rehydrateGeneiousBundleManifest(
                    bundleURL: result.bundleURL,
                    sourceURL: sourceURL
                )
                try ReferenceBundleImportProvenanceRehydrator.rehydrateSidecar(
                    bundleURL: result.bundleURL,
                    durableSourceURL: sourceURL,
                    sourceRelativePath: item.sourceRelativePath,
                    context: referenceImportProvenanceContext,
                    movingStage: (from: collectionURL, to: finalURL)
                )
                nativeBundleURLs.append(result.bundleURL)
                destination = relativePath(from: collectionURL, to: result.bundleURL)
            } else if options.preserveUnsupportedArtifacts {
                warnings.append(contentsOf: item.warnings)
                guard let artifactsURL else { continue }
                let artifactURL = artifactsURL.appendingPathComponent(item.sourceRelativePath)
                try copyReplacingExistingItem(from: sourceFileURL, to: artifactURL)
                preservedArtifactURLs.append(artifactURL)
                destination = relativePath(from: collectionURL, to: artifactURL)
                appendUnique(warning(forPreservedItem: item), to: &warnings)
            }

            processedItems.append(item.copy(lgeDestination: destination))
        }

        // GENEIOUS-PARTIAL-IMPORT-NO-DROPPED-KINDS and GENEIOUS-MULTI-DOC-XML-SILENT-DROP. The app passes no flags, so
        // one warning counts each Geneious document the import left out, beside a decoded sequence list too, and the
        // Operations row ends Completed with Warnings (GeneiousImportCollectionService+LeftOutDocuments.swift).
        warnings.append(contentsOf: Self.leftOutDocumentsWarnings(
            items: processedItems,
            decodedDocumentCounts: Dictionary(
                decodedSequenceSets.map { ($0.documentRelativePath, $0.decodedDocumentCounts) },
                uniquingKeysWith: { first, _ in first }
            ),
            inlineDocumentCounts: inlineDocumentCounts
        ))

        let inventory = GeneiousImportInventory(
            sourceURL: scannedInventory.sourceURL,
            sourceKind: scannedInventory.sourceKind,
            sourceName: scannedInventory.sourceName,
            createdAt: scannedInventory.createdAt,
            geneiousVersion: scannedInventory.geneiousVersion,
            geneiousMinimumVersion: scannedInventory.geneiousMinimumVersion,
            items: processedItems,
            documentClasses: scannedInventory.documentClasses,
            unresolvedURNs: scannedInventory.unresolvedURNs,
            warnings: uniqueSorted(warnings)
        )

        progress?(0.86, "Writing Geneious inventory...")
        let inventoryURL = collectionURL.appendingPathComponent("inventory.json")
        try writeJSON(inventory, to: inventoryURL)

        progress?(0.9, "Writing Geneious import report...")
        let reportURL = collectionURL.appendingPathComponent("import-report.md")
        try writeReport(
            inventory: inventory,
            nativeBundleURLs: nativeBundleURLs.map(published),
            preservedArtifactURLs: preservedArtifactURLs.map(published),
            warnings: inventory.warnings,
            to: reportURL
        )

        progress?(0.94, "Writing Geneious import provenance...")
        let provenanceURL = collectionURL.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let provenance = makeProvenance(
            sourceURL: sourceURL,
            projectURL: projectURL,
            collectionURL: collectionURL,
            finalURL: finalURL,
            inventoryURL: inventoryURL,
            reportURL: reportURL,
            rawSourceOutputs: sourceCopyOutputs,
            preservedArtifactURLs: preservedArtifactURLs,
            decodedFASTAURLs: decodedFASTAURLs,
            nativeBundleURLs: nativeBundleURLs,
            options: options,
            sourceKind: scannedInventory.sourceKind,
            tempRunURL: tempRunURL,
            runClock: runClock
        )
        try writeProvenance(provenance, to: provenanceURL)

        try Task.checkCancellation()
        _ = try PortableRename.exclusive(collectionURL, to: finalURL)
        isPublished = true

        progress?(1.0, "Geneious import complete.")
        return GeneiousImportResult(
            collectionURL: finalURL,
            inventoryURL: published(inventoryURL),
            reportURL: published(reportURL),
            provenanceURL: published(provenanceURL),
            nativeBundleURLs: nativeBundleURLs.map(published),
            preservedArtifactURLs: preservedArtifactURLs.map(published),
            warnings: inventory.warnings
        )
    }

    private func materializeSourceIfNeeded(
        sourceURL: URL,
        sourceKind: GeneiousImportSourceKind,
        tempRunURL: URL
    ) throws -> MaterializedGeneiousSource {
        switch sourceKind {
        case .geneiousArchive:
            let tempRoot = tempRunURL.appendingPathComponent("archive", isDirectory: true)
            try archiveTool.extract(archiveURL: sourceURL, to: tempRoot)
            return MaterializedGeneiousSource(rootURL: tempRoot, cleanupURL: nil)
        case .folder:
            return MaterializedGeneiousSource(rootURL: sourceURL, cleanupURL: nil)
        case .file:
            return MaterializedGeneiousSource(rootURL: sourceURL, cleanupURL: nil)
        }
    }

    private func createProjectTempRunDirectory(projectURL: URL) throws -> URL {
        // GENEIOUS-MISSING-PROJECT-WORDS. A project folder that is not there is missing, not unsafe.
        guard FileManager.default.fileExists(atPath: projectURL.path) else {
            throw GeneiousImportScannerError.projectFolderMissing(path: projectURL.path)
        }
        return try ProjectTempDirectory.create(
            prefix: "geneious-import-",
            contextURL: projectURL,
            policy: .requireProjectContext
        )
    }

    private func sourceFileURL(
        for item: GeneiousImportItem,
        sourceURL: URL,
        materializedSource: MaterializedGeneiousSource
    ) -> URL {
        if isDirectory(materializedSource.rootURL) {
            return materializedSource.rootURL.appendingPathComponent(item.sourceRelativePath)
        }
        return sourceURL
    }

    /// The folder the finished collection takes, which no other folder holds yet, and the hidden stage it is built in
    /// until then. The stage has one name for each final name and is made exclusively, so it also claims the name. Of
    /// two imports that choose one name at once, the one whose stage exists first keeps it, and the other takes the
    /// next free name (GENEIOUS-CONCURRENT-SAME-NAME). It makes only `Geneious Imports`.
    private func claimCollectionFolder(
        sourceURL: URL,
        projectURL: URL,
        options: GeneiousImportOptions
    ) throws -> (finalURL: URL, stageURL: URL) {
        let importsRoot = projectURL.appendingPathComponent("Geneious Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)

        let baseSourceName = options.collectionName ?? Self.defaultCollectionBaseName(for: sourceURL)
        let sanitizedBase = Self.sanitizedBaseName(baseSourceName)
        let collectionBase = "\(sanitizedBase.isEmpty ? "Geneious Export" : sanitizedBase) Geneious Import"
        var number = 1
        while true {
            let name = number == 1 ? collectionBase : "\(collectionBase) \(number)"
            number += 1
            let finalURL = importsRoot.appendingPathComponent(name, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: finalURL.path) else { continue }
            let stageURL = importsRoot.appendingPathComponent(".\(name).building-claim", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: stageURL, withIntermediateDirectories: false)
            } catch {
                // The stage is there when another import holds this name. Any other failure stops this import.
                guard FileManager.default.fileExists(atPath: stageURL.path) else { throw error }
                continue
            }
            // Another import may have moved its stage to this name between the check and the claim.
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try? FileManager.default.removeItem(at: stageURL)
                continue
            }
            return (finalURL, stageURL)
        }
    }

    /// Where a file staged under `stageURL` lies once the stage is moved to `finalURL`.
    private func moved(_ url: URL, from stageURL: URL, to finalURL: URL) -> URL {
        let path = url.standardizedFileURL.path
        let root = stageURL.standardizedFileURL.path
        guard path.hasPrefix(root) else { return url }
        return URL(fileURLWithPath: finalURL.path + String(path.dropFirst(root.count)), isDirectory: url.hasDirectoryPath)
    }

    private func preserveRawSource(sourceURL: URL, destinationDirectory: URL) throws -> URL {
        let destination = destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: isDirectory(sourceURL))
        try copyReplacingExistingItem(from: sourceURL, to: destination)
        return destination
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func copyReplacingExistingItem(from sourceURL: URL, to destinationURL: URL) throws {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    }

    private func writeDecodedFASTA(
        _ sequenceSet: GeneiousDecodedSequenceSet,
        sequenceNames: [String],
        preferredName: String,
        outputDirectory: URL
    ) throws -> URL {
        let fastaURL = try uniqueFileURL(
            baseName: preferredName.isEmpty ? "Geneious Sequences" : preferredName,
            extension: "fasta",
            in: outputDirectory
        )
        var text = ""
        for (record, name) in zip(sequenceSet.records, sequenceNames) {
            text += ">\(name)\n"
            text += Self.wrapFASTASequence(record.sequence)
            text += "\n"
        }
        try text.write(to: fastaURL, atomically: true, encoding: .utf8)
        return fastaURL
    }

    private func writeGeneiousAnnotationsGFF3(
        _ sequenceSet: GeneiousDecodedSequenceSet,
        sequenceNames: [String],
        preferredName: String,
        outputDirectory: URL
    ) throws -> URL? {
        var lines = ["##gff-version 3"]
        var featureIndex = 1

        for (record, sequenceName) in zip(sequenceSet.records, sequenceNames) {
            // `String.count` walks the whole sequence, so read it once per record, and only where a cut can apply.
            let cutLength = record.isCircular == true ? record.sequence.count : 0
            for annotation in record.annotations where !annotation.intervals.isEmpty {
                let annotationID = "geneious-\(featureIndex)"
                let featureType = Self.gff3FeatureType(annotation.type)
                let parts = Self.intervalsOnTheSequence(
                    annotation.intervals,
                    length: cutLength,
                    isCircular: record.isCircular == true
                )
                for (partIndex, interval) in parts.enumerated() {
                    let start = min(interval.minimumIndex, interval.maximumIndex) + 1
                    let end = max(interval.minimumIndex, interval.maximumIndex) + 1
                    guard start > 0, end >= start else { continue }

                    var attributes: [(String, String)] = [
                        ("ID", annotationID),
                    ]
                    if parts.count > 1 {
                        attributes.append(("part", "\(partIndex + 1)"))
                    }
                    if !annotation.description.isEmpty {
                        attributes.append(("Name", annotation.description))
                    }
                    if featureType != annotation.type {
                        attributes.append(("geneious_type", annotation.type))
                    }
                    for qualifier in annotation.qualifiers {
                        let key = Self.gff3AttributeKey(qualifier.name)
                        guard !key.isEmpty, key != "ID", key != "Parent", key != "Name" else { continue }
                        attributes.append((key, qualifier.value))
                    }

                    let attributeText = attributes
                        .map { "\($0.0)=\(Self.gff3EscapedAttributeValue($0.1))" }
                        .joined(separator: ";")
                    lines.append([
                        sequenceName,
                        "Geneious",
                        featureType,
                        "\(start)",
                        "\(end)",
                        ".",
                        Self.gff3Strand(interval.direction),
                        ".",
                        attributeText,
                    ].joined(separator: "\t"))
                }
                featureIndex += 1
            }
        }

        guard lines.count > 1 else { return nil }
        let gffURL = try uniqueFileURL(
            baseName: "\(preferredName.isEmpty ? "Geneious Sequences" : preferredName) annotations",
            extension: "gff3",
            in: outputDirectory
        )
        try (lines.joined(separator: "\n") + "\n").write(to: gffURL, atomically: true, encoding: .utf8)
        return gffURL
    }

    /// `topologies` names each sequence of the bundle with its Geneious circular flag. The bundle keeps each known
    /// topology in the group `Sequence topology`, and, when every sequence has the same one, in the `Record` group's
    /// `Topology`, which the viewer reads when it copies a feature (GENEIOUS-INLINE-SEQUENCES-REFUSED, BIO).
    private func rehydrateGeneiousBundleManifest(
        bundleURL: URL,
        sourceURL: URL,
        topologies: [(name: String, isCircular: Bool?)] = []
    ) throws {
        guard let manifest = try? BundleManifest.load(from: bundleURL) else {
            return
        }
        var metadata = manifest.metadata ?? []
        let known = topologies.compactMap { entry in entry.isCircular.map { (entry.name, $0 ? "circular" : "linear") } }
        if !known.isEmpty {
            metadata.removeAll { $0.name == "Sequence topology" }
            metadata.append(MetadataGroup(
                name: "Sequence topology",
                items: known.map { MetadataItem(label: $0.0, value: $0.1) }
            ))
            let values = Set(known.map(\.1))
            if known.count == topologies.count, values.count == 1, let value = values.first,
               !metadata.contains(where: { $0.name == "Record" }) {
                metadata.append(MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: value)]))
            }
        }

        let source = SourceInfo(
            organism: manifest.source.organism,
            commonName: manifest.source.commonName,
            taxonomyId: manifest.source.taxonomyId,
            assembly: manifest.source.assembly,
            assemblyAccession: manifest.source.assemblyAccession,
            database: "Geneious Export",
            sourceURL: sourceURL,
            downloadDate: manifest.source.downloadDate,
            notes: "Imported from Geneious export \(sourceURL.lastPathComponent)"
        )

        let annotations = manifest.annotations.map { track in
            AnnotationTrackInfo(
                id: track.id,
                name: track.name,
                description: track.description,
                path: track.path,
                databasePath: track.databasePath,
                annotationType: track.annotationType,
                featureCount: track.featureCount,
                source: sourceURL.path,
                version: track.version
            )
        }

        let updated = BundleManifest(
            formatVersion: manifest.formatVersion,
            name: manifest.name,
            identifier: manifest.identifier,
            description: manifest.description,
            originBundlePath: manifest.originBundlePath,
            createdDate: manifest.createdDate,
            modifiedDate: Date(),
            source: source,
            genome: manifest.genome,
            annotations: annotations,
            variants: manifest.variants,
            tracks: manifest.tracks,
            alignments: manifest.alignments,
            metadata: metadata.isEmpty ? manifest.metadata : metadata,
            browserSummary: manifest.browserSummary
        )
        try updated.save(to: bundleURL)
    }

    private func uniqueFileURL(baseName: String, extension fileExtension: String, in directory: URL) throws -> URL {
        var candidate = directory.appendingPathComponent("\(Self.sanitizedBaseName(baseName)).\(fileExtension)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(Self.sanitizedBaseName(baseName)) \(index).\(fileExtension)")
            index += 1
        }
        return candidate
    }

    private static func gff3FeatureType(_ value: String) -> String {
        let sanitized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars
            .map { scalar -> Character in
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._:-")).contains(scalar)
                    ? Character(scalar)
                    : "_"
            }
        let collapsed = String(sanitized)
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        return collapsed.isEmpty ? "region" : collapsed
    }

    private static func gff3AttributeKey(_ value: String) -> String {
        let sanitized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars
            .map { scalar -> Character in
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).contains(scalar)
                    ? Character(scalar)
                    : "_"
            }
        return String(sanitized)
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
    }

    private static func gff3EscapedAttributeValue(_ value: String) -> String {
        var escaped = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case " ", ";", "=", "\t", "\n", "\r", "%", ",":
                escaped += String(format: "%%%02X", scalar.value)
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    private static func gff3Strand(_ direction: String) -> String {
        switch direction {
        case "leftToRight":
            return "+"
        case "rightToLeft":
            return "-"
        default:
            return "."
        }
    }

    /// The warning for the documents one Geneious XML file keeps inline that the import does not decode, such as
    /// alignments and trees (GENEIOUS-INLINE-SEQUENCES-REFUSED).
    private static func inlineDocumentsWarning(counts: [String: Int], documentPath: String) -> String {
        let counted = countedDocumentKinds(counts)
        let was = counted.total == 1 ? "was" : "were"
        let them = counted.total == 1 ? "it" : "them"
        return "\(counted.list) in \(documentPath) \(was) not imported because the file stores \(them) inline, a layout "
            + "Lungfish cannot read yet. Export \(them) from Geneious in another format, \(formatForEachKind), and "
            + "import that file."
    }

    /// GENEIOUS-INLINE-SEQUENCES-REFUSED (BIO, ruling R-GENEIOUS item 4). Geneious writes a feature across the origin of
    /// a circular sequence as one interval whose end passes the sequence's last base, as GFF3 does, and the bundle clips
    /// each feature to its sequence. So on a circular sequence such an interval is cut at the origin into the part up to
    /// the last base and the part from the first, and one wholly past the end is moved back by the length. Every other
    /// interval, and every interval of a linear sequence, is kept as written.
    static func intervalsOnTheSequence(
        _ intervals: [GeneiousDecodedAnnotationInterval],
        length: Int,
        isCircular: Bool
    ) -> [GeneiousDecodedAnnotationInterval] {
        guard isCircular, length > 0 else { return intervals }
        return intervals.flatMap { interval -> [GeneiousDecodedAnnotationInterval] in
            let low = min(interval.minimumIndex, interval.maximumIndex)
            let high = max(interval.minimumIndex, interval.maximumIndex)
            guard high >= length, high - low < length, low < 2 * length else { return [interval] }
            if low >= length {
                return [GeneiousDecodedAnnotationInterval(
                    minimumIndex: low - length, maximumIndex: high - length, direction: interval.direction
                )]
            }
            return [
                GeneiousDecodedAnnotationInterval(minimumIndex: low, maximumIndex: length - 1, direction: interval.direction),
                GeneiousDecodedAnnotationInterval(minimumIndex: 0, maximumIndex: high - length, direction: interval.direction),
            ]
        }
    }

    private func warning(forPreservedItem item: GeneiousImportItem) -> String {
        switch item.kind {
        case .geneiousXML, .geneiousSidecar:
            return "\(item.sourceRelativePath) contains native Geneious data that is preserved but not decoded in the no-Geneious baseline."
        case .annotationTrack, .variantTrack, .alignmentTrack, .fastq, .signalTrack, .treeOrAlignment, .report:
            return "\(item.sourceRelativePath) is recognized as \(item.kind.rawValue) but is not auto-routed in the no-Geneious baseline; preserved as a binary artifact."
        case .standaloneReferenceSequence:
            return "\(item.sourceRelativePath) is a standalone reference sequence but reference import was disabled; preserved as a binary artifact."
        case .binaryArtifact, .unsupported:
            return "\(item.sourceRelativePath) is not supported directly by LGE; preserved as a binary artifact."
        }
    }

    private func writeReport(
        inventory: GeneiousImportInventory,
        nativeBundleURLs: [URL],
        preservedArtifactURLs: [URL],
        warnings: [String],
        to reportURL: URL
    ) throws {
        let counts = Dictionary(grouping: inventory.items, by: \.kind)
            .mapValues(\.count)
            .sorted { $0.key.rawValue < $1.key.rawValue }
        var lines: [String] = [
            "# Geneious Import Report",
            "",
            "- Source: \(inventory.sourceURL.path)",
            "- Source kind: \(inventory.sourceKind.rawValue)",
            "- Geneious version: \(inventory.geneiousVersion ?? "unknown")",
            "- Items: \(inventory.items.count)",
            "",
            "## Counts",
            "",
        ]
        lines += counts.map { "- \($0.key.rawValue): \($0.value)" }
        lines += ["", "## Native bundles", ""]
        lines += nativeBundleURLs.isEmpty ? ["- None"] : nativeBundleURLs.map { "- \($0.path)" }
        lines += ["", "## Preserved artifacts", ""]
        lines += preservedArtifactURLs.isEmpty ? ["- None"] : preservedArtifactURLs.map { "- \($0.path)" }
        lines += ["", "## Warnings", ""]
        lines += warnings.isEmpty ? ["- None"] : warnings.map { "- \($0)" }
        try (lines.joined(separator: "\n") + "\n").write(to: reportURL, atomically: true, encoding: .utf8)
    }

    private func makeProvenance(
        sourceURL: URL,
        projectURL: URL,
        collectionURL: URL,
        finalURL: URL,
        inventoryURL: URL,
        reportURL: URL,
        rawSourceOutputs: [URL],
        preservedArtifactURLs: [URL],
        decodedFASTAURLs: [URL],
        nativeBundleURLs: [URL],
        options: GeneiousImportOptions,
        sourceKind: GeneiousImportSourceKind,
        tempRunURL: URL,
        runClock: ProvenanceRunClock
    ) -> WorkflowRun {
        let scanStarted = runClock.startedAt
        let preserveStarted = runClock.now
        let referenceStarted = runClock.now
        let completedAt = runClock.now
        let sourceRecord = ProvenanceRecorder.fileOrDirectoryRecord(url: sourceURL, format: .unknown, role: .input)
        // An output is hashed where it is staged (`collectionURL`) and named where the stage is moved to (`finalURL`).
        func staged(_ url: URL, _ format: FileFormat, _ role: FileRole) -> FileRecord {
            let record = ProvenanceRecorder.fileOrDirectoryRecord(url: url, format: format, role: role)
            return FileRecord(
                path: moved(url, from: collectionURL, to: finalURL).standardizedFileURL.path,
                sha256: record.sha256,
                sizeBytes: record.sizeBytes,
                format: record.format,
                role: record.role
            )
        }
        let inventoryRecord = staged(inventoryURL, .json, .output)
        let reportRecord = staged(reportURL, .text, .report)
        let collectionRecord = staged(collectionURL, .unknown, .output)
        let rawSourceRecords = rawSourceOutputs.map { staged($0, .unknown, .output) }
        let artifactRecords = preservedArtifactURLs.map { staged($0, .unknown, .output) }
        let decodedFASTARecords = decodedFASTAURLs.map { staged($0, .fasta, .output) }
        let bundleRecords = nativeBundleURLs.map { staged($0, .unknown, .output) }
        let replayCommand = Self.replayCommand(sourceURL: sourceURL, projectURL: projectURL, options: options)

        let scanStep = StepExecution(
            toolName: "Geneious Import",
            toolVersion: WorkflowRun.currentAppVersion,
            command: replayCommand,
            inputs: [sourceRecord],
            outputs: [inventoryRecord, reportRecord],
            exitCode: 0,
            wallTime: preserveStarted.timeIntervalSince(scanStarted),
            startTime: scanStarted,
            endTime: preserveStarted
        )

        let preserveCommand: [String]
        let preserveToolName: String
        let preserveToolVersion: String
        if sourceKind == .geneiousArchive {
            preserveToolName = "unzip"
            preserveToolVersion = Self.unzipVersion()
            preserveCommand = [
                "/usr/bin/unzip", "-qq", sourceURL.path,
                "-d", tempRunURL.appendingPathComponent("archive", isDirectory: true).path,
            ]
        } else {
            preserveToolName = "Geneious Import"
            preserveToolVersion = WorkflowRun.currentAppVersion
            preserveCommand = replayCommand
        }
        let preserveStep = StepExecution(
            toolName: preserveToolName,
            toolVersion: preserveToolVersion,
            command: preserveCommand,
            inputs: [sourceRecord],
            outputs: rawSourceRecords + artifactRecords + decodedFASTARecords,
            exitCode: 0,
            wallTime: referenceStarted.timeIntervalSince(preserveStarted),
            dependsOn: [scanStep.id],
            startTime: preserveStarted,
            endTime: referenceStarted
        )

        let referenceStep = StepExecution(
            toolName: "ReferenceBundleImportService",
            toolVersion: WorkflowRun.currentAppVersion,
            command: replayCommand,
            inputs: [sourceRecord],
            outputs: [collectionRecord] + bundleRecords,
            exitCode: 0,
            wallTime: completedAt.timeIntervalSince(referenceStarted),
            dependsOn: [preserveStep.id],
            startTime: referenceStarted,
            endTime: completedAt
        )

        return WorkflowRun(
            name: "Geneious Import",
            startTime: runClock.startedAt,
            endTime: completedAt,
            status: .completed,
            steps: [scanStep, preserveStep, referenceStep],
            parameters: Self.provenanceOptions(
                sourceURL: sourceURL,
                projectURL: projectURL,
                collectionURL: finalURL,
                options: options,
                sourceKind: sourceKind
            ).explicit
        )
    }

    private static func provenanceOptions(
        sourceURL: URL,
        projectURL: URL,
        collectionURL: URL,
        options: GeneiousImportOptions,
        sourceKind: GeneiousImportSourceKind
    ) -> ProvenanceOptions {
        let resolved: [String: ParameterValue] = [
            "source": .file(sourceURL),
            "project": .file(projectURL),
            "collection": .file(collectionURL),
            "sourceKind": .string(sourceKind.rawValue),
            "preserveRawSource": .boolean(options.preserveRawSource),
            "importStandaloneReferences": .boolean(options.importStandaloneReferences),
            "preserveUnsupportedArtifacts": .boolean(options.preserveUnsupportedArtifacts),
            "collectionName": options.collectionName.map(ParameterValue.string) ?? .null,
        ]
        return ProvenanceOptions(
            explicit: resolved,
            defaults: [
                "collectionName": .null,
                "preserveRawSource": .boolean(false),
                "importStandaloneReferences": .boolean(true),
                "preserveUnsupportedArtifacts": .boolean(false),
            ],
            resolvedDefaults: resolved
        )
    }

    private static func replayCommand(
        sourceURL: URL,
        projectURL: URL,
        options: GeneiousImportOptions
    ) -> [String] {
        var command = [
            CLICommandIdentity.executableName, "import", "geneious", sourceURL.path,
            "--project", projectURL.path,
        ]
        if let collectionName = options.collectionName,
           !collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            command.append(contentsOf: ["--collection-name", collectionName])
        }
        if options.preserveRawSource {
            command.append("--preserve-raw-source")
        }
        if !options.importStandaloneReferences {
            command.append("--no-import-references")
        }
        if options.preserveUnsupportedArtifacts {
            command.append("--preserve-unsupported")
        }
        return command
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    private func writeProvenance(_ provenance: WorkflowRun, to url: URL) throws {
        try ProvenanceWriter().write(provenance.canonicalEnvelope(), toSidecar: url)
    }

    private func appendUnique(_ value: String, to values: inout [String]) {
        guard !values.contains(value) else { return }
        values.append(value)
    }

    private func uniqueSorted(_ values: [String]) -> [String] {
        Array(Set(values)).sorted()
    }

    private func relativePath(from rootURL: URL, to fileURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return fileURL.lastPathComponent }
        return String(filePath.dropFirst(prefix.count))
    }

    private static func defaultCollectionBaseName(for sourceURL: URL) -> String {
        if sourceURL.pathExtension.lowercased() == "geneious" {
            return sourceURL.deletingPathExtension().lastPathComponent
        }
        return sourceURL.lastPathComponent
    }

    private static func sanitizedBaseName(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: " -_")
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " }
        let collapsed = String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "Geneious Export" : collapsed
    }

    private static func unzipVersion() -> String {
        let spec = ToolProcessSpec(
            executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
            arguments: ["-v"],
            environment: ToolProcessSpec.inheritedEnvironment(),
            stderr: .discard,
            label: "unzip"
        )
        guard let result = try? ToolProcess.runBlocking(spec) else { return "system" }
        return result.stdoutText.split(separator: "\n").first.map(String.init) ?? "system"
    }

    /// A record's name with each whitespace run made `_`, before `uniqueSequenceNames` numbers a repeat. The bundle
    /// builder names a sequence by the first word of its header, so a name with a space would lose its features.
    private static func fastaEscapedHeader(_ value: String) -> String {
        let name = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: "_")
        return name.isEmpty ? "Geneious_Sequence" : name
    }

    /// The one name each record has in the FASTA header and in the GFF3 seqid, in record order. A repeat of an earlier
    /// name takes `_2`, `_3` and so on, and never a name another record has, so the bundle keeps every sequence and
    /// each feature stays on its own.
    static func uniqueSequenceNames(_ records: [GeneiousDecodedSequenceRecord]) -> [String] {
        let names = records.map { Self.fastaEscapedHeader($0.name) }
        var taken = Set(names)
        var seen = Set<String>()
        // GENEIOUS-REPEAT-NUMBERING-QUADRATIC. A repeat goes on from the number its name was last given, since every
        // number below that is taken, so n repeats of a name cost n probes and not n squared over two.
        var nextNumber: [String: Int] = [:]
        return names.map { name in
            if seen.insert(name).inserted { return name }
            var number = nextNumber[name] ?? 2
            while taken.contains("\(name)_\(number)") { number += 1 }
            taken.insert("\(name)_\(number)")
            nextNumber[name] = number + 1
            return "\(name)_\(number)"
        }
    }

    private static func wrapFASTASequence(_ sequence: String, width: Int = 80) -> String {
        guard !sequence.isEmpty else { return "" }
        var lines: [String] = []
        var index = sequence.startIndex
        while index < sequence.endIndex {
            let end = sequence.index(index, offsetBy: width, limitedBy: sequence.endIndex) ?? sequence.endIndex
            lines.append(String(sequence[index..<end]))
            index = end
        }
        return lines.joined(separator: "\n")
    }
}

private struct MaterializedGeneiousSource {
    let rootURL: URL
    let cleanupURL: URL?

    func cleanup() {
        if let cleanupURL {
            try? FileManager.default.removeItem(at: cleanupURL)
        }
    }
}

private extension GeneiousImportItem {
    func copy(lgeDestination: String?, warnings: [String]? = nil) -> GeneiousImportItem {
        GeneiousImportItem(
            id: id,
            sourceRelativePath: sourceRelativePath,
            stagedRelativePath: stagedRelativePath,
            kind: kind,
            lgeDestination: lgeDestination,
            sizeBytes: sizeBytes,
            sha256: sha256,
            geneiousDocumentClass: geneiousDocumentClass,
            geneiousDocumentName: geneiousDocumentName,
            geneiousDocumentCounts: geneiousDocumentCounts,
            warnings: warnings ?? self.warnings
        )
    }
}
