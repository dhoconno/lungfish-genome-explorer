// CrossProjectItemCopier.swift - One copy path for Lungfish items dropped into a project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Every Lungfish bundle and every analysis result folder can be copied between
// projects: sidebar to sidebar across two project windows, or Finder into a
// project. Before this service existed, a dropped result folder such as
// `kraken2-<timestamp>` had no extension, so the import planner exploded it
// into loose files and copied those into the project root, where nothing
// recognised them. This service keeps the item whole, lands it in the folder
// the target project expects, rewrites the source-project links it can
// resolve, and records the rest so the Inspector can say what is missing.

import Foundation
import LungfishCore
import LungfishIO
import os.log

private let copierLogger = Logger(subsystem: "com.lungfish.app", category: "CrossProjectItemCopier")

package enum CrossProjectItemCopier {

    // MARK: - Kinds

    /// What kind of project item is being copied. Decided from the item alone.
    package enum ItemKind: Equatable, Sendable {
        case fastqBundle
        case referenceBundle
        case multipleSequenceAlignmentBundle
        case phylogeneticTreeBundle
        case primerSchemeBundle
        case primerAnalysisBundle
        case genotypeResultBundle
        case twelveSResultBundle
        case rnaseqResultBundle
        case pangenomeBundle
        case czIdResult
        case workflowBundle
        case otherNativeBundle
        case analysisResult(tool: String, isBatch: Bool)

        /// Project folder that holds saved `.lungfishflow` workflow bundles.
        package static let workflowsDirectoryName = "Workflows"
        /// Directory extension of a saved workflow bundle. `kind(of:)` now finds that kind through
        /// `BundleKindRegistry`, so only `BundleKindParityTests` reads this constant.
        package static let workflowBundleExtension = "lungfishflow"

        /// Items that carry `analysis-metadata.json` are hidden by the sidebar
        /// anywhere except under `Analyses/`, so they must land there.
        package var mustLiveUnderAnalyses: Bool {
            switch self {
            case .analysisResult, .genotypeResultBundle: return true
            default: return false
            }
        }

        /// Where a Finder drop of this kind lands when the source gives no hint.
        package var defaultRelativeFolder: String {
            switch self {
            case .fastqBundle, .pangenomeBundle: return "Imports"
            case .referenceBundle: return ReferenceSequenceFolder.folderName
            case .multipleSequenceAlignmentBundle: return "\(AnalysesFolder.directoryName)/Multiple Sequence Alignments"
            case .phylogeneticTreeBundle: return "Phylogenetic Trees"
            case .primerSchemeBundle: return PrimerSchemesFolder.folderName
            case .czIdResult: return "Classifications"
            case .workflowBundle: return ItemKind.workflowsDirectoryName
            case .analysisResult, .genotypeResultBundle, .primerAnalysisBundle, .twelveSResultBundle,
                 .rnaseqResultBundle:
                return AnalysesFolder.directoryName
            case .otherNativeBundle: return ""
            }
        }

        package var displayName: String {
            switch self {
            case .fastqBundle: return "read bundle"
            case .pangenomeBundle: return "pangenome"
            case .referenceBundle: return "reference bundle"
            case .multipleSequenceAlignmentBundle: return "multiple sequence alignment"
            case .phylogeneticTreeBundle: return "tree bundle"
            case .primerSchemeBundle: return "primer scheme"
            case .primerAnalysisBundle: return "primer analysis"
            case .genotypeResultBundle: return "genotype result"
            case .twelveSResultBundle: return "12S result"
            case .rnaseqResultBundle: return "RNA-seq result"
            case .czIdResult: return "CZ ID result"
            case .workflowBundle: return "workflow"
            case .otherNativeBundle: return "bundle"
            case .analysisResult(let tool, _): return "\(AnalysesFolder.displayName(for: tool)) result"
            }
        }
    }

    /// Decides whether `url` is a Lungfish item this copier handles.
    ///
    /// Projects, workflow packages and MHC reference databases keep their own
    /// dedicated import paths and return nil here. `BundleKindRegistry` names
    /// them by the copy fact of the kind that the lowercased folder extension
    /// finds, as this copier always lowercased the extension.
    ///
    /// The kind comes from IO facts alone, the registry's kind and its manifest
    /// rule, so the copier needs no sidebar type. A CZ ID folder without its
    /// manifest, a 12S reference database, a run bundle and any other folder
    /// whose extension starts with `lungfish` copy as an other native bundle,
    /// as the sidebar's bundle classification made them before.
    package static func kind(of url: URL, fileManager: FileManager = .default) -> ItemKind? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        if let descriptor = BundleKindRegistry.descriptor(forLowercasedExtensionOf: url) {
            if case .refused = descriptor.copy {
                return nil
            }
            switch descriptor.id {
            case .workflowBundle: return .workflowBundle
            case .fastq: return .fastqBundle
            case .pangenome: return .pangenomeBundle
            case .reference: return .referenceBundle
            case .multipleSequenceAlignment: return .multipleSequenceAlignmentBundle
            case .phylogeneticTree: return .phylogeneticTreeBundle
            case .primerScheme: return .primerSchemeBundle
            case .primerAnalysis: return .primerAnalysisBundle
            case .genotypeResult: return .genotypeResultBundle
            case .twelveSResult: return .twelveSResultBundle
            case .rnaseqResult: return .rnaseqResultBundle
            case .czIdResult:
                return descriptor.recognizes(folder: url, fileManager: fileManager) ? .czIdResult : .otherNativeBundle
            default: return .otherNativeBundle
            }
        }
        if url.pathExtension.lowercased().hasPrefix("lungfish") {
            return .otherNativeBundle
        }
        if let info = AnalysesFolder.analysisInfo(for: url) {
            return .analysisResult(tool: info.tool, isBatch: info.isBatch)
        }
        return nil
    }

    package static func isCopyableProjectItem(_ url: URL) -> Bool {
        kind(of: url) != nil
    }

    // MARK: - Outcome

    package struct Outcome: Sendable {
        package let sourceURL: URL
        package let destinationURL: URL
        package let kind: ItemKind
        package let record: ProjectItemCopyRecord
    }

    package enum CopyError: Error, LocalizedError {
        case notAProjectItem(URL)
        case destinationInsideSource(URL)
        /// The provenance record inside the item is missing or cannot be read.
        case recordUnreadable(item: String)
        /// A file the record lists differs from the file in the copy.
        case recordDoesNotMatch(item: String, file: String)
        /// The record lists a file without a checksum or a size.
        case recordLacksChecksum(item: String, file: String)
        /// The record lists no file that lies inside the item.
        case recordListsNoFile(item: String)
        /// A file the record lists is not in the folder.
        case recordFileMissing(item: String, file: String)
        /// A file of the copy does not match the original.
        case copyDiffers(item: String, file: String)
        /// A link inside the item points to a folder, which the copy cannot follow.
        case folderLink(item: String, link: String)

        package var errorDescription: String? {
            switch self {
            case .folderLink(let item, let link):
                return [
                    "\(item) was not copied.",
                    "\(link) in \(item) is a link to a folder, and Lungfish copies a link to a file but not a link to a folder.",
                    "This copy changed nothing in the original.",
                    "Replace the link with a copy of the folder it points to, or remove the link, then copy it again."
                ].joined(separator: " ")
            case .recordFileMissing(let item, let file):
                // The cause is BIO's (ruling BIO-COPY-CHANGED-FILES section 3). The record cannot say who removed the file,
                // and Lungfish removes files of its own when it builds a result's database.
                return [
                    "\(item) was not copied.",
                    "\(file) is listed in the provenance record of \(item) but is not in \(item), so the copy could not be checked "
                        + "against that record.",
                    "A person or another program may have removed it, or Lungfish may have removed it when it built the result's "
                        + "database without noting that in the record.",
                    "This copy changed nothing in the original, and it can still be opened where it is.",
                    "If you have a backup of its project from before that file went, restore the file and copy it again.",
                    "Otherwise run the analysis or import again in the project you want it in."
                ].joined(separator: " ")
            case .copyDiffers(let item, let file):
                return [
                    "\(item) was not copied.",
                    "\(file) in the copy does not match the original, so the partial copy was removed.",
                    "This copy changed nothing in the original.",
                    "Check that the project you are copying into has room on its disk and that nothing is writing to \(item), "
                        + "then copy it again."
                ].joined(separator: " ")
            case .notAProjectItem(let url):
                return "\(url.lastPathComponent) is not a Lungfish bundle or analysis result."
            case .destinationInsideSource(let url):
                return "\(url.lastPathComponent) cannot be copied into itself."
            case .recordUnreadable(let item):
                return [
                    "\(item) was not copied.",
                    "Its provenance record, the file .lungfish-provenance.json inside it, is missing or cannot be read, so the "
                        + "copy could not carry its record.",
                    "This copy changed nothing in the original.",
                    "Restore \(item) from a backup of its project or run the analysis or import again, then copy it again."
                ].joined(separator: " ")
            case .recordDoesNotMatch(let item, let file):
                // The cause is BIO's. The record cannot say who changed the file, and an earlier version of Lungfish marked
                // the BAM of a TaxTriage run in place without noting it at the run level.
                return [
                    "\(item) was not copied.",
                    "\(file) in \(item) is not the file that the provenance record of \(item) describes, so the copy could not be "
                        + "checked against that record.",
                    "A person or another program may have changed it, or an earlier version of Lungfish may have changed it "
                        + "without noting that in the record.",
                    "This copy changed nothing in the original, and it can still be opened where it is.",
                    "If you have a backup of its project from before that file changed, restore the file and copy it again.",
                    "Otherwise run the analysis or import again in the project you want it in."
                ].joined(separator: " ")
            case .recordLacksChecksum(let item, let file):
                return [
                    "\(item) was not copied.",
                    "Its provenance record lists \(file) without a checksum, so the copy cannot be checked against the record.",
                    "This copy changed nothing in the original.",
                    "Run the analysis or import again to write a complete record, then copy it again."
                ].joined(separator: " ")
            case .recordListsNoFile(let item):
                return [
                    "\(item) was not copied.",
                    "Its provenance record lists no file that lies inside it, so the copy cannot be checked against the record.",
                    "This copy changed nothing in the original.",
                    "Run the analysis or import again to write a new record, then copy it again."
                ].joined(separator: " ")
            }
        }
    }

    // MARK: - Destination

    /// Where the copy lands inside `targetProjectURL`.
    ///
    /// - A folder the user dropped onto wins, unless the item must live under
    ///   `Analyses/` and that folder is elsewhere.
    /// - Otherwise an item that came from another project keeps its
    ///   project-relative parent folder, so `Analyses/Reviewed/` stays grouped
    ///   and `Reference Sequences/` stays where references go.
    /// - A Finder drop from outside any project uses the kind's convention.
    /// - An item in a project's temp folder, such as a ZIP the sidebar just
    ///   unpacked, is staged work and not a place the item lives. The folder it
    ///   sits in goes when the work ends, so the item uses the kind's convention
    ///   too, and the copy outlives the staging folder.
    package static func destinationFolder(
        for kind: ItemKind,
        sourceURL: URL,
        sourceProjectURL: URL?,
        targetProjectURL: URL,
        requestedFolder: URL?
    ) -> URL {
        let target = targetProjectURL.standardizedFileURL
        let analysesURL = target.appendingPathComponent(AnalysesFolder.directoryName, isDirectory: true)

        if let requestedFolder {
            let requested = requestedFolder.standardizedFileURL
            let underAnalyses = ProjectItemLinkRewriter.relative(
                path: requested.path,
                toAny: ProjectItemLinkRewriter.pathVariants(of: analysesURL)
            ) != nil
            if !kind.mustLiveUnderAnalyses || underAnalyses {
                return requested
            }
            copierLogger.info("Retargeting \(sourceURL.lastPathComponent, privacy: .public) to Analyses/ because analysis results are only shown there")
            return analysesURL
        }

        if let sourceProjectURL,
           let relativeParent = ProjectItemLinkRewriter.relative(
               path: sourceURL.standardizedFileURL.deletingLastPathComponent().path,
               toAny: ProjectItemLinkRewriter.pathVariants(of: sourceProjectURL)
           ) {
            let components = relativeParent.split(separator: "/").map(String.init)
            let crossesBundle = components.contains { URL(fileURLWithPath: $0).pathExtension.lowercased().hasPrefix("lungfish") }
            let mirrored = components.reduce(target) { $0.appendingPathComponent($1, isDirectory: true) }
            let mirroredUnderAnalyses = components.first == AnalysesFolder.directoryName
            let staged = isInProjectTempFolder(relativePath: relativeParent, project: sourceProjectURL)
            if !crossesBundle, !staged, !kind.mustLiveUnderAnalyses || mirroredUnderAnalyses {
                return mirrored
            }
        }

        let relative = kind.defaultRelativeFolder
        return relative.isEmpty ? target : target.appendingPathComponent(relative, isDirectory: true)
    }

    /// Whether `relativePath`, a path inside `project`, starts in the project's temp folder. An item there is
    /// staged work, such as a ZIP the sidebar just unpacked, and it came from no project.
    package static func isInProjectTempFolder(relativePath: String, project: URL) -> Bool {
        relativePath.split(separator: "/").first.map(String.init)
            == ProjectTempDirectory.tempRoot(for: project).lastPathComponent
    }

    /// `name.ext`, then `name-2.ext`, `name-3.ext`, ... until free.
    package static func uniqueDestinationURL(for sourceURL: URL, in folder: URL, fileManager: FileManager = .default) -> URL {
        let ext = sourceURL.pathExtension
        let base = ext.isEmpty ? sourceURL.lastPathComponent : sourceURL.deletingPathExtension().lastPathComponent
        var counter = 1
        while true {
            let name = counter == 1 ? base : "\(base)-\(counter)"
            let candidate = folder.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)", isDirectory: true)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    // MARK: - Copy

    /// Copies one item into the target project and returns where it landed
    /// together with its missing-source record. `identity` is the command the
    /// item's records name. The caller gives it, since no default could say
    /// which command made the copy.
    package static func copy(
        itemAt sourceURL: URL,
        intoProject targetProjectURL: URL,
        requestedFolder: URL? = nil,
        now: Date = Date(),
        identity: ProjectCopyRecordIdentity,
        checkCancellation: () throws -> Void = {}
    ) throws -> Outcome {
        let fileManager = FileManager.default
        let source = sourceURL.standardizedFileURL
        guard let kind = kind(of: source, fileManager: fileManager) else {
            throw CopyError.notAProjectItem(source)
        }
        let sourceProjectURL = ProjectTempDirectory.findProjectRoot(source.deletingLastPathComponent())
        let folder = destinationFolder(
            for: kind,
            sourceURL: source,
            sourceProjectURL: sourceProjectURL,
            targetProjectURL: targetProjectURL,
            requestedFolder: requestedFolder
        )
        let destination = uniqueDestinationURL(for: source, in: folder, fileManager: fileManager)
        let sourcePath = source.resolvingSymlinksInPath().path
        if resolvedThroughExistingAncestor(destination, fileManager: fileManager).path.hasPrefix(sourcePath + "/") {
            throw CopyError.destinationInsideSource(source)
        }
        let sourceFiles = try readSourceFiles(of: source, checkCancellation: checkCancellation)

        // The item is built whole in the target's `.tmp` folder and renamed into place once.
        let stage = try ProjectTempDirectory.create(prefix: "project-copy-", in: targetProjectURL)
        defer { try? fileManager.removeItem(at: stage) }
        let staged = stage.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        do {
            try copyBytes(
                kind: kind, from: source, to: staged, recordedAs: destination, identity: identity,
                checkCancellation: checkCancellation
            )
        } catch {
            throw recordProblem(in: error, item: source) ?? error
        }
        // A plain result folder is compared whole against the listing taken above, before the link and stage rewrites
        // change JSON on purpose (ruling BIO-COPY-DIGESTLESS items 6 and 7).
        if GUIImportedProvenanceRehydrator.foldersHoldTheirOwnRecord(source: source, destination: staged) {
            try verifyStagedBytes(sourceFiles, in: staged, item: source, checkCancellation: checkCancellation)
        }
        try checkCancellation()

        let links = try ProjectItemLinkRewriter.rewrite(context: .init(
            sourceItemURL: source,
            destinationItemURL: staged,
            sourceProjectURL: sourceProjectURL,
            targetProjectURL: targetProjectURL
        ))
        try ProjectItemCopyRecord(
            copiedAt: now,
            sourceItemPath: source.path,
            sourceProjectPath: sourceProjectURL?.standardizedFileURL.path,
            targetProjectPath: targetProjectURL.standardizedFileURL.path,
            links: links,
            sourceItemRelativePath: sourceProjectURL.flatMap {
                ProjectItemLinkRewriter.relative(path: source.path, toAny: ProjectItemLinkRewriter.pathVariants(of: $0))
            },
            sourceItemFiles: sourceFiles,
            sourceItemDigest: sourceItemDigest(of: sourceFiles)
        ).save(to: staged)
        try rewriteStagePaths(in: staged, to: destination, targetProjectURL: targetProjectURL)
        try refreshRecordedDigests(in: staged, publishedAs: destination)
        guard let record = ProjectItemCopyRecord.load(from: staged) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: staged.appendingPathComponent(ProjectItemCopyRecord.filename).path])
        }
        try checkCancellation()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try PortableRename.exclusive(staged, to: destination)

        if case .analysisResult(let tool, _) = kind {
            registerInSourceBundleHistory(
                tool: tool,
                analysisURL: destination,
                targetProjectURL: targetProjectURL,
                record: record,
                now: now
            )
        }

        copierLogger.info(
            "Copied \(kind.displayName, privacy: .public) '\(source.lastPathComponent, privacy: .public)' to \(destination.path, privacy: .public); \(record.unresolvedLinks.count) unresolved source link(s)"
        )
        return Outcome(sourceURL: source, destinationURL: destination, kind: kind, record: record)
    }

    /// The item's own provenance record could not be carried to the copy (row COPY-PLAIN-FOLDER-SIDECAR). The copy
    /// refuses in the person's words, which name the item and the file and say what to try, and the technical error
    /// with its hidden stage path goes to the developer log only. Any other error is not this one and returns nil.
    private static func recordProblem(in error: any Error, item: URL) -> CopyError? {
        let name = item.lastPathComponent
        let problem: CopyError
        switch error {
        case let rehydration as ProvenanceRehydrationError:
            switch rehydration {
            case .missingSourceProvenance: problem = .recordUnreadable(item: name)
            case .outputPathNotMapped: problem = .recordListsNoFile(item: name)
            }
        case let integrity as GUIImportedProvenanceRehydratorError:
            switch integrity {
            case .sourceOutputIntegrityMismatch(let path): problem = .recordDoesNotMatch(item: name, file: pathInside(item, path))
            case .sourceOutputIntegrityMissing(let path): problem = .recordLacksChecksum(item: name, file: pathInside(item, path))
            case .sourceOutputMissing(let path): problem = .recordFileMissing(item: name, file: pathInside(item, path))
            case .unsupportedSourceProvenance: return nil
            }
        case let native as NativeProjectCopyImportError:
            // A link to a folder inside the item (finding 3 of the COPYFOLDER-2 report) is refused in the same voice.
            switch native {
            case .folderLink(let link): problem = .folderLink(item: name, link: link)
            }
        default:
            return nil
        }
        copierLogger.error("Copy of \(name, privacy: .public) refused: \(String(describing: error), privacy: .private)")
        return problem
    }

    /// `path` as the person knows it, inside the item, or its file name when it lies elsewhere.
    private static func pathInside(_ item: URL, _ path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let root = item.standardizedFileURL.path + "/"
        if standardized.hasPrefix(root) { return String(standardized.dropFirst(root.count)) }
        if let range = standardized.range(of: "/\(item.lastPathComponent)/") { return String(standardized[range.upperBound...]) }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    /// Read bundles go through the FASTQ copy workflow, which materialises
    /// symlinked reads and rewrites bundle provenance. Everything else uses
    /// the native copy service, which clones the tree and writes a receipt.
    /// A read bundle without provenance falls back to the native copy rather
    /// than refusing the drop.
    ///
    /// The bytes land at `staged`, and the read bundle's command names the
    /// final place, `destination`, which the stage rewrite gives every path.
    /// Both branches name the command of `identity`, and both take `checkCancellation` while they hash and before
    /// they copy (2.13 row COPY-CANCEL-CHECKS).
    private static func copyBytes(
        kind: ItemKind, from source: URL, to staged: URL, recordedAs destination: URL,
        identity: ProjectCopyRecordIdentity, checkCancellation: () throws -> Void
    ) throws {
        let command: ProjectCopyCommandIdentity
        switch identity {
        case .command(let named):
            command = named
        }
        if kind == .fastqBundle {
            do {
                _ = try FASTQBundleCopyImportWorkflow().importBundle(
                    sourceBundleURL: source, outputURL: staged, context: command.fastqContext(destination: destination),
                    checkCancellation: checkCancellation
                )
                return
            } catch FASTQBundleCopyImportError.sourceProvenanceMissing {
                copierLogger.info("Read bundle \(source.lastPathComponent, privacy: .public) has no provenance; using native copy")
            }
        }
        _ = try NativeProjectCopyImportService.copy(
            from: source, to: staged, receipt: command.nativeReceipt, checkCancellation: checkCancellation
        )
    }

    /// When the reads a result came from are present in the target project,
    /// add the copied result to that bundle's analysis history so it shows
    /// up in the bundle's Inspector like a run made here.
    private static func registerInSourceBundleHistory(
        tool: String,
        analysisURL: URL,
        targetProjectURL: URL,
        record: ProjectItemCopyRecord,
        now: Date
    ) {
        let resolvedReadPaths = record.links.compactMap { link -> String? in
            guard link.isResolved, link.pointsIntoReadBundle else { return nil }
            return link.resolvedPath
        }
        var seenBundles = Set<String>()
        for path in resolvedReadPaths {
            guard let bundleURL = enclosingReadBundle(of: URL(fileURLWithPath: path)),
                  seenBundles.insert(bundleURL.path).inserted else { continue }
            let info = AnalysesFolder.analysisInfo(for: analysisURL)
            let entry = AnalysisManifestEntry(
                tool: tool,
                timestamp: info?.timestamp ?? now,
                analysisDirectoryName: AnalysisManifestStore.analysisDirectoryPath(for: analysisURL, projectURL: targetProjectURL)
                    ?? analysisURL.lastPathComponent,
                displayName: "\(AnalysesFolder.displayName(for: tool)) (copied)",
                parameters: [:],
                summary: record.sourceProjectName.map { "Copied from project \($0)" } ?? "Copied from another project",
                status: .completed
            )
            do {
                try AnalysisManifestStore.recordAnalysis(entry, bundleURL: bundleURL)
            } catch {
                copierLogger.warning("Could not record copied analysis in \(bundleURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func enclosingReadBundle(of url: URL) -> URL? {
        var current = url.standardizedFileURL
        while current.pathComponents.count > 1 {
            if current.pathExtension.lowercased() == FASTQBundle.directoryExtension {
                return current
            }
            current = current.deletingLastPathComponent()
        }
        return nil
    }
}
