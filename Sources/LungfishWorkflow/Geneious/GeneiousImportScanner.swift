import Foundation
import LungfishIO

public struct GeneiousImportScanner: Sendable {
    private let archiveTool: GeneiousArchiveTool

    public init(archiveTool: GeneiousArchiveTool = GeneiousArchiveTool()) {
        self.archiveTool = archiveTool
    }

    private var fileManager: FileManager { .default }

    public func scan(sourceURL: URL, temporaryDirectory: URL? = nil) async throws -> GeneiousImportInventory {
        let sourceKind = try sourceKind(for: sourceURL)
        var warnings: [String] = []
        let scanRoot: URL
        let cleanupRoot: URL?

        switch sourceKind {
        case .geneiousArchive:
            guard let tempRoot = temporaryDirectory else {
                throw GeneiousImportScannerError.temporaryDirectoryRequired
            }
            try archiveTool.extract(archiveURL: sourceURL, to: tempRoot)
            scanRoot = tempRoot
            cleanupRoot = tempRoot
        case .folder:
            scanRoot = sourceURL
            cleanupRoot = nil
        case .file:
            scanRoot = sourceURL
            cleanupRoot = nil
        }

        defer {
            if let cleanupRoot {
                try? fileManager.removeItem(at: cleanupRoot)
            }
        }

        let items = try scanItems(rootURL: scanRoot, sourceKind: sourceKind)
        let xmlMetadata = items.compactMap(\.geneiousMetadata)
        let geneiousVersion = xmlMetadata.compactMap(\.version).first
        let geneiousMinimumVersion = xmlMetadata.compactMap(\.minimumVersion).first
        let documentClasses = uniqueSorted(xmlMetadata.flatMap(\.documentClasses))
        let unresolvedURNs = uniqueSorted(xmlMetadata.flatMap(\.unresolvedURNs))
        if sourceKind == .geneiousArchive && items.isEmpty {
            warnings.append("The Geneious archive did not contain any importable file entries.")
        }

        return GeneiousImportInventory(
            sourceURL: sourceURL,
            sourceKind: sourceKind,
            sourceName: sourceURL.lastPathComponent,
            geneiousVersion: geneiousVersion,
            geneiousMinimumVersion: geneiousMinimumVersion,
            items: items.map(\.item),
            documentClasses: documentClasses,
            unresolvedURNs: unresolvedURNs,
            warnings: warnings
        )
    }

    private func sourceKind(for sourceURL: URL) throws -> GeneiousImportSourceKind {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        if isDirectory.boolValue {
            return .folder
        }
        // A Geneious archive is a zip file. A file with that name that is not one is a plain export
        // (GENEIOUS-PLAIN-XML-UNZIP-WORDS).
        if sourceURL.pathExtension.lowercased() == "geneious" {
            return Self.isZipFile(sourceURL) ? .geneiousArchive : .file
        }
        return .file
    }

    /// Whether `url` starts with the two bytes `PK` that every zip file starts with. A file that cannot be opened
    /// counts as one, so the archive tool says why it cannot read it.
    private static func isZipFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2)) == Data("PK".utf8)
    }

    private func scanItems(rootURL: URL, sourceKind: GeneiousImportSourceKind) throws -> [ScannedItem] {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) else {
            return []
        }

        if !isDirectory.boolValue {
            let relativePath = rootURL.lastPathComponent
            return [try scanFile(url: rootURL, relativePath: relativePath, sourceKind: sourceKind)]
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isHiddenKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var scanned: [ScannedItem] = []
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: Set(keys))
            if values.isHidden == true {
                if values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let relativePath = Self.relativePath(from: rootURL, to: fileURL)
            scanned.append(try scanFile(url: fileURL, relativePath: relativePath, sourceKind: sourceKind))
        }

        return scanned.sorted { $0.item.sourceRelativePath.localizedStandardCompare($1.item.sourceRelativePath) == .orderedAscending }
    }

    private func scanFile(url: URL, relativePath: String, sourceKind: GeneiousImportSourceKind) throws -> ScannedItem {
        let metadata = parseGeneiousXMLMetadataIfPresent(url: url)
        let kind = classify(url: url, relativePath: relativePath, xmlMetadata: metadata)
        let sizeBytes = Self.fileSizeBytes(url: url)
        let sha256 = ProvenanceRecorder.sha256(of: url)
        let documentName = metadata?.cacheName ?? metadata?.overrideCacheName

        let item = GeneiousImportItem(
            sourceRelativePath: relativePath,
            stagedRelativePath: sourceKind == .geneiousArchive ? relativePath : nil,
            kind: kind,
            sizeBytes: sizeBytes,
            sha256: sha256,
            geneiousDocumentClass: metadata?.documentClasses.first,
            geneiousDocumentName: documentName,
            geneiousDocumentCounts: metadata?.documentCounts,
            warnings: warnings(for: kind)
        )
        return ScannedItem(item: item, geneiousMetadata: metadata)
    }

    private func classify(url: URL, relativePath: String, xmlMetadata: GeneiousXMLMetadata?) -> GeneiousImportItemKind {
        if Self.isGeneiousSidecar(relativePath) {
            return .geneiousSidecar
        }
        if xmlMetadata != nil {
            return .geneiousXML
        }
        if FASTQBundle.isFASTQFileURL(url) {
            return .fastq
        }

        switch ReferenceBundleImportService.classify(url) {
        case .standaloneReferenceSequence:
            return .standaloneReferenceSequence
        case .annotationTrack:
            return .annotationTrack
        case .variantTrack:
            return .variantTrack
        case .alignmentTrack:
            return .alignmentTrack
        case .unsupported:
            break
        }

        let normalizedExtension = ReferenceBundleImportService.normalizedExtension(for: url)
        if Self.treeOrAlignmentExtensions.contains(normalizedExtension) {
            return .treeOrAlignment
        }
        if Self.signalTrackExtensions.contains(normalizedExtension) {
            return .signalTrack
        }
        if Self.reportExtensions.contains(normalizedExtension) {
            return .report
        }
        return .unsupported
    }

    private func parseGeneiousXMLMetadataIfPresent(url: URL) -> GeneiousXMLMetadata? {
        guard isGeneiousXMLMemberName(url) else { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= Self.maximumXMLBytes else {
            return nil
        }
        guard let prefix = String(data: data.prefix(4096), encoding: .utf8),
              prefix.localizedCaseInsensitiveContains("<geneious") else {
            return nil
        }

        let parser = XMLParser(data: data)
        let delegate = GeneiousXMLMetadataParser()
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.metadata
    }

    private func warnings(for kind: GeneiousImportItemKind) -> [String] {
        switch kind {
        case .geneiousXML, .geneiousSidecar:
            return ["Native Geneious data is preserved but not decoded in the no-Geneious baseline."]
        default:
            return []
        }
    }

    private static func relativePath(from rootURL: URL, to fileURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return fileURL.lastPathComponent }
        return String(filePath.dropFirst(prefix.count))
    }

    private static func isGeneiousSidecar(_ relativePath: String) -> Bool {
        let name = URL(fileURLWithPath: relativePath).lastPathComponent
        guard name.hasPrefix("fileData.") else { return false }
        return name.dropFirst("fileData.".count).allSatisfy(\.isNumber)
    }

    private static func fileSizeBytes(url: URL) -> UInt64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let value = attributes[.size] else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.uint64Value
        }
        return value as? UInt64
    }

    private func uniqueSorted(_ values: [String]) -> [String] {
        Array(Set(values)).sorted()
    }

    private static let maximumXMLBytes = 16 * 1024 * 1024
    private static let treeOrAlignmentExtensions: Set<String> = [
        "aln", "clustal", "maf", "msf", "nex", "nexus", "newick", "nwk", "phy", "phylip", "sto", "stockholm", "tree", "tre",
    ]
    private static let signalTrackExtensions: Set<String> = ["bigwig", "bw", "tdf", "wig", "wiggle"]
    private static let reportExtensions: Set<String> = ["csv", "html", "htm", "log", "md", "pdf", "tsv", "txt"]
}

private struct ScannedItem {
    let item: GeneiousImportItem
    let geneiousMetadata: GeneiousXMLMetadata?
}

private struct GeneiousXMLMetadata: Equatable {
    var version: String?
    var minimumVersion: String?
    var documentClasses: [String] = []
    /// The number of documents of each class, since one XML holds every document of a real export.
    var documentCounts: [String: Int] = [:]
    var cacheName: String?
    var overrideCacheName: String?
    var unresolvedURNs: [String] = []
}

private final class GeneiousXMLMetadataParser: NSObject, XMLParserDelegate {
    private(set) var metadata = GeneiousXMLMetadata()
    private var activeHiddenFieldName: String?
    private var activeHiddenFieldText = ""
    private var isCollectingExcludedURN = false
    private var activeExcludedURNText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "geneious":
            metadata.version = attributeDict["version"] ?? metadata.version
            metadata.minimumVersion = attributeDict["minimumVersion"] ?? metadata.minimumVersion
        case "geneiousDocument":
            appendUnique(attributeDict["class"], to: &metadata.documentClasses)
            if let documentClass = attributeDict["class"] {
                metadata.documentCounts[documentClass, default: 0] += 1
            }
        case "excludedDocument":
            if let value = attributeDict["class"], value.hasPrefix("urn:") {
                appendUnique(value, to: &metadata.unresolvedURNs)
            } else if attributeDict["class"] == "urn" {
                isCollectingExcludedURN = true
                activeExcludedURNText = ""
            }
        case "hiddenField":
            activeHiddenFieldName = attributeDict["name"]
            activeHiddenFieldText = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeHiddenFieldName != nil {
            activeHiddenFieldText += string
        }
        if isCollectingExcludedURN {
            activeExcludedURNText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "excludedDocument", isCollectingExcludedURN {
            let value = activeExcludedURNText.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("urn:") {
                appendUnique(value, to: &metadata.unresolvedURNs)
            }
            isCollectingExcludedURN = false
            activeExcludedURNText = ""
            return
        }

        guard elementName == "hiddenField", let name = activeHiddenFieldName else { return }
        let value = activeHiddenFieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            switch name {
            case "cache_name":
                metadata.cacheName = metadata.cacheName ?? value
            case "override_cache_name":
                metadata.overrideCacheName = metadata.overrideCacheName ?? value
            default:
                break
            }
        }
        activeHiddenFieldName = nil
        activeHiddenFieldText = ""
    }

    private func appendUnique(_ value: String?, to values: inout [String]) {
        guard let value, !values.contains(value) else { return }
        values.append(value)
    }
}

public enum GeneiousImportScannerError: LocalizedError, Sendable, Equatable {
    case temporaryDirectoryRequired
    /// The export decoded no sequence, and its documents keep residues inline that the import does not decode, such
    /// as alignments and trees, so it would make nothing (GENEIOUS-INLINE-SEQUENCE-IMPORTS-NOTHING,
    /// GENEIOUS-INLINE-SEQUENCES-REFUSED). `documentKinds` counts those documents by Geneious class.
    case onlyInlineDocuments(documentKinds: [String: Int])
    /// The export holds nothing the import reads, so it would make no bundle and keep no artifact
    /// (GENEIOUS-EMPTY-IMPORT-EXITS-0). `documentKinds` counts the Geneious documents the scan found by class.
    /// `rawCopyOnly` says the command asked to keep the raw source but not the files it cannot read, so the words name
    /// the flag that keeps them (GENEIOUS-RAW-SOURCE-REFUSAL-NO-FLAG). Only the CLI sets it. `skippedReferences` counts
    /// the reference sequence files that `--no-import-references` left out (GENEIOUS-NO-REFERENCES-FLAG-WORDS).
    case nothingReadable(documentKinds: [String: Int], rawCopyOnly: Bool = false, skippedReferences: Int = 0)
    /// The project folder the import was told to write into is not there (GENEIOUS-MISSING-PROJECT-WORDS).
    case projectFolderMissing(path: String)

    public var errorDescription: String? {
        switch self {
        case .temporaryDirectoryRequired:
            return "Scanning a Geneious archive requires a project-local temporary directory."
        case .onlyInlineDocuments(let documentKinds):
            // The app matches `stored inline in this Geneious export` (AppDelegate+FailureReports.swift).
            let counted = GeneiousImportCollectionService.countedDocumentKinds(documentKinds)
            let them = counted.total == 1 ? "it" : "them"
            return "Nothing was imported. Lungfish found \(counted.list) stored inline in this Geneious export, a layout "
                + "it cannot read yet. Export \(them) from Geneious in another format, "
                + "\(GeneiousImportCollectionService.formatForEachKind), and import that file."
        case .nothingReadable(let documentKinds, let rawCopyOnly, let skippedReferences):
            let kinds = GeneiousImportCollectionService.namedDocumentKinds(documentKinds)
            let found = kinds.isEmpty
                ? "Lungfish found no Geneious documents it can read in this export."
                : "Lungfish cannot read these kinds of Geneious documents yet: \(kinds)."
            let files = skippedReferences == 1
                ? "1 reference sequence file was"
                : "\(skippedReferences) reference sequence files were"
            let skipped = skippedReferences > 0
                ? " \(files) skipped because of --no-import-references. Leave that flag out to import them." : ""
            let keep = rawCopyOnly ? " To keep these files, add --preserve-unsupported." : ""
            let them = kinds.isEmpty ? "the documents" : "them"
            return "Nothing was imported. \(found)\(skipped) Export \(them) from Geneious in another format, "
                + "\(GeneiousImportCollectionService.formatForEachKind), and import that file.\(keep)"
        case .projectFolderMissing(let path):
            return "The project folder \(path) does not exist. Create the project first, or give the path of an existing project."
        }
    }
}
