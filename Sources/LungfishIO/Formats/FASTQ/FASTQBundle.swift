// FASTQBundle.swift - FASTQ package helper utilities
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// Helpers for `.lungfishfastq` package directories.
///
/// A FASTQ package is a directory that keeps the FASTQ payload and sidecars
/// (`.fai`, `.lungfish-meta.json`) together so they travel as one unit.
public enum FASTQBundle {
    /// Directory extension for FASTQ packages.
    public static let directoryExtension = "lungfishfastq"

    /// Derived dataset manifest filename.
    public static let derivedManifestFilename = "derived.manifest.json"

    /// Trim positions filename for trim derivative bundles.
    public static let trimPositionFilename = "trim-positions.tsv"

    /// Returns a URL for a manifest path only if it is a safe member of the FASTQ bundle.
    ///
    /// This accepts files that do not exist yet so callers can use it before writes.
    /// Existing symlink escapes are rejected by default, but source-file manifests
    /// may opt out because they intentionally support in-bundle symlinks to original
    /// FASTQ chunks while still requiring the manifest path string itself to remain
    /// inside the bundle.
    public static func validatedBundleMemberURL(
        for relativePath: String,
        in bundleURL: URL,
        field: String = "path",
        allowExistingSymlinkEscape: Bool = false
    ) throws -> URL {
        guard isSafeBundleMemberPath(relativePath) else {
            throw FASTQBundlePathError.invalidPath(field: field, path: relativePath)
        }

        let standardizedBundle = bundleURL.standardizedFileURL
        let candidate = standardizedBundle
            .appendingPathComponent(relativePath)
            .standardizedFileURL
        guard isDescendant(candidate, of: standardizedBundle) else {
            throw FASTQBundlePathError.invalidPath(field: field, path: relativePath)
        }

        if !allowExistingSymlinkEscape, FileManager.default.fileExists(atPath: candidate.path) {
            let resolvedBundle = standardizedBundle.resolvingSymlinksInPath()
            let resolvedCandidate = candidate.resolvingSymlinksInPath()
            guard isDescendant(resolvedCandidate, of: resolvedBundle) else {
                throw FASTQBundlePathError.invalidPath(field: field, path: relativePath)
            }
        }

        return candidate
    }

    /// Returns `true` when the URL is a `.lungfishfastq` directory.
    public static func isBundleURL(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == directoryExtension else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Returns `true` when the URL points to a FASTQ/FQ file
    /// (including gzip-compressed `.fastq.gz` / `.fq.gz`).
    public static func isFASTQFileURL(_ url: URL) -> Bool {
        if url.lastPathComponent.hasPrefix("._") {
            return false
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return false
        }

        var checkURL = url
        if checkURL.pathExtension.lowercased() == "gz" {
            checkURL = checkURL.deletingPathExtension()
        }
        let ext = checkURL.pathExtension.lowercased()
        return ext == "fastq" || ext == "fq"
    }

    /// Resolves the primary FASTQ file for a candidate URL.
    ///
    /// - Returns: The FASTQ file URL when `candidateURL` is a FASTQ file or
    ///   a FASTQ bundle with a physical FASTQ payload; otherwise `nil`.
    public static func resolvePrimaryFASTQURL(for candidateURL: URL) -> URL? {
        if isFASTQFileURL(candidateURL) {
            return candidateURL
        }
        guard isBundleURL(candidateURL) else { return nil }

        // Multi-file bundles: return first chunk from source-files.json
        if FASTQSourceFileManifest.exists(in: candidateURL) {
            if let first = resolveSourceManifestFASTQURLs(for: candidateURL)?.first,
               FileManager.default.fileExists(atPath: first.path) {
                return first
            }
        }

        return findPhysicalFASTQFiles(in: candidateURL, recursive: false).first
    }

    /// Resolves the primary sequence file (FASTQ or FASTA) for a candidate URL.
    ///
    /// This extends ``resolvePrimaryFASTQURL(for:)`` to support FASTA-backed
    /// `.lungfishfastq` bundles such as `.fullFASTA` derivatives.
    public static func resolvePrimarySequenceURL(for candidateURL: URL) -> URL? {
        if let fastqURL = resolvePrimaryFASTQURL(for: candidateURL) {
            return fastqURL
        }

        if SequenceFormat.from(url: candidateURL) == .fasta {
            return candidateURL
        }

        guard isBundleURL(candidateURL) else {
            return nil
        }

        if let manifest = loadDerivedManifest(in: candidateURL),
           case .fullFASTA(let fastaFilename) = manifest.payload {
            guard let fastaURL = try? validatedBundleMemberURL(
                for: fastaFilename,
                in: candidateURL,
                field: "payload.fullFASTA.fastaFilename"
            ) else {
                return nil
            }
            if FileManager.default.fileExists(atPath: fastaURL.path) {
                return fastaURL
            }
        }

        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: candidateURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let fastaFiles = contents
                .filter { SequenceFormat.from(url: $0) == .fasta }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            return fastaFiles.first
        } catch {
            return nil
        }
    }

    /// Whether a bundle uses virtual concatenation (multiple source files).
    public static func isMultiFileBundle(_ bundleURL: URL) -> Bool {
        FASTQSourceFileManifest.exists(in: bundleURL)
    }

    /// Resolves all constituent FASTQ file URLs for a bundle.
    ///
    /// Returns the ordered list of chunk file URLs from `source-files.json`.
    /// A root that no manifest describes, with no `source-files.json` and no derived manifest, is every physical
    /// FASTQ it holds, preview excluded and sorted as ``resolvePrimaryFASTQURL(for:)`` sorts them, so the R1 and R2
    /// files that `extract reads --by-id --source R1 --source R2 --bundle` writes both resolve and R1 comes first.
    /// ``isMultiFileBundle(_:)`` stays a question about `source-files.json` alone.
    /// A single-file root, a derived bundle and a FASTQ file return the primary FASTQ URL in an array.
    /// Returns `nil` if neither source manifest nor primary FASTQ can be resolved.
    public static func resolveAllFASTQURLs(for bundleURL: URL) -> [URL]? {
        if let manifestURLs = resolveSourceManifestFASTQURLs(for: bundleURL) {
            return manifestURLs
        }
        if isBundleURL(bundleURL), !isMultiFileBundle(bundleURL), !isDerivedBundle(bundleURL) {
            let physicalURLs = findPhysicalFASTQFiles(in: bundleURL, recursive: false)
            if physicalURLs.count > 1 { return physicalURLs }
        }
        if let primary = resolvePrimaryFASTQURL(for: bundleURL) {
            return [primary]
        }
        return nil
    }

    /// The sequence files of a root bundle that a derived manifest's
    /// `rootFASTQFilename` names, in the order a tool reads them.
    ///
    /// A single-file root is its one recorded file. A root that holds several
    /// files (`source-files.json`, an ONT import or a merged bundle) is every
    /// member in manifest order when the recorded file is one of them, by
    /// path or, when the recorded value has no folder and no file of that
    /// name exists, by name (the dashboard recorded `run_0.fastq` for
    /// `chunks/run_0.fastq` before lane 1x). A root missing a member is never
    /// read as a shorter bundle: it throws ``FASTQBundlePathError/missingMember(bundle:path:)``.
    /// The one recorded file of a single-file root may not exist, and the
    /// caller checks that, so a wrong record fails loudly rather than silently.
    ///
    /// Reading every member for a sidecar keyed by read ID (a read-ID list,
    /// an orientation map, a trim table keyed by `id#ordinal`) selects the
    /// same records as reading the one file the sidecar was made from, plus
    /// any record in another member that repeats a listed ID, which is the
    /// rule a single file that repeats an ID already follows (R3).
    ///
    /// A deinterleaved or mixed derived root is its payload files in role
    /// order (``derivedPayloadRootSequenceURLs(in:)``), whatever file is
    /// recorded. That list is not a read order, so the materializer reads such
    /// a root materialized instead (D1, Phase 1.5 lane A7).
    public static func rootSequenceURLs(rootFASTQFilename: String, in rootBundleURL: URL) throws -> [URL] {
        // A deinterleaved or mixed derived root is every payload file, in role order (D1).
        if let payloadURLs = try derivedPayloadRootSequenceURLs(in: rootBundleURL) {
            return payloadURLs
        }
        let recordedURL = try validatedBundleMemberURL(
            for: rootFASTQFilename,
            in: rootBundleURL,
            field: "rootFASTQFilename",
            allowExistingSymlinkEscape: true
        )
        let fm = FileManager.default
        guard isMultiFileBundle(rootBundleURL),
              let members = resolveAllFASTQURLs(for: rootBundleURL),
              !members.isEmpty else {
            return [recordedURL]
        }
        if let missing = members.first(where: { !fm.fileExists(atPath: $0.path) }) {
            throw FASTQBundlePathError.missingMember(
                bundle: rootBundleURL.lastPathComponent,
                path: bundleRelativePath(of: missing, in: rootBundleURL) ?? missing.lastPathComponent
            )
        }
        let memberPaths = Set(members.map { $0.standardizedFileURL.path })
        if memberPaths.contains(recordedURL.standardizedFileURL.path) {
            return members
        }
        if !fm.fileExists(atPath: recordedURL.path),
           !rootFASTQFilename.contains("/"),
           members.contains(where: { $0.lastPathComponent == rootFASTQFilename }) {
            return members
        }
        return [recordedURL]
    }

    /// `fileURL`'s path inside `bundleURL`, the form `rootFASTQFilename`
    /// records (`chunks/run_0.fastq` for a member of a multi-file bundle), or
    /// nil when the file is the bundle itself or lies outside it.
    public static func bundleRelativePath(of fileURL: URL, in bundleURL: URL) -> String? {
        guard let relative = CanonicalFilePath.relativePath(of: fileURL, within: bundleURL),
              !relative.isEmpty else {
            return nil
        }
        return relative
    }

    /// Returns true when a bundle stores a derived pointer manifest.
    public static func isDerivedBundle(_ bundleURL: URL) -> Bool {
        guard isBundleURL(bundleURL) else { return false }
        let manifestURL = bundleURL.appendingPathComponent(derivedManifestFilename)
        return FileManager.default.fileExists(atPath: manifestURL.path)
    }

    /// Returns URL to the derived manifest in a bundle.
    public static func derivedManifestURL(in bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent(derivedManifestFilename)
    }

    /// Loads a derived bundle manifest, if present and valid.
    public static func loadDerivedManifest(in bundleURL: URL) -> FASTQDerivedBundleManifest? {
        let manifestURL = derivedManifestURL(in: bundleURL)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return nil }
        do {
            let data = try Data(contentsOf: manifestURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(FASTQDerivedBundleManifest.self, from: data)
        } catch {
            return nil
        }
    }

    /// Saves a derived manifest in a bundle.
    public static func saveDerivedManifest(_ manifest: FASTQDerivedBundleManifest, in bundleURL: URL) throws {
        let manifestURL = derivedManifestURL(in: bundleURL)
        try encodedDerivedManifest(manifest).write(to: manifestURL, options: .atomic)
    }

    /// Publishes a derived manifest through ``DurableReplace``, with the bytes ``saveDerivedManifest(_:in:)`` writes.
    /// The name never holds a partial manifest, and the manifest, its folder and the volume are flushed before this
    /// returns. A writer whose bundle holds its reads as files of its own syncs them first, so after a crash the bundle
    /// holds either no manifest or one whose reads are on disk (lane L5).
    public static func publishDerivedManifest(_ manifest: FASTQDerivedBundleManifest, in bundleURL: URL) throws {
        try DurableReplace.replace(encodedDerivedManifest(manifest), named: derivedManifestFilename, in: bundleURL)
    }

    /// The bytes of a derived manifest: ISO 8601 dates, sorted keys, pretty printed.
    static func encodedDerivedManifest(_ manifest: FASTQDerivedBundleManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(manifest)
    }

    /// Resolves the read ID list URL for a derived bundle (subset derivatives only).
    public static func readIDListURL(forDerivedBundle bundleURL: URL) -> URL? {
        guard let manifest = loadDerivedManifest(in: bundleURL),
              case .subset(let filename) = manifest.payload else { return nil }
        return try? validatedBundleMemberURL(
            for: filename,
            in: bundleURL,
            field: "payload.subset.readIDListFilename"
        )
    }

    /// Resolves the trim positions URL for a derived bundle (trim derivatives only).
    public static func trimPositionsURL(forDerivedBundle bundleURL: URL) -> URL? {
        guard let manifest = loadDerivedManifest(in: bundleURL),
              case .trim(let filename) = manifest.payload else { return nil }
        return try? validatedBundleMemberURL(
            for: filename,
            in: bundleURL,
            field: "payload.trim.trimPositionFilename"
        )
    }

    /// Resolves paired R1/R2 FASTQ URLs for a fullPaired payload derived bundle.
    public static func pairedFASTQURLs(forDerivedBundle bundleURL: URL) -> (r1: URL, r2: URL)? {
        guard let manifest = loadDerivedManifest(in: bundleURL),
              case .fullPaired(let r1, let r2) = manifest.payload else { return nil }
        guard let r1URL = try? validatedBundleMemberURL(
            for: r1,
            in: bundleURL,
            field: "payload.fullPaired.r1Filename"
        ), let r2URL = try? validatedBundleMemberURL(
            for: r2,
            in: bundleURL,
            field: "payload.fullPaired.r2Filename"
        ) else {
            return nil
        }
        return (r1URL, r2URL)
    }

    /// Resolves the materialized FASTQ URL for a full payload derived bundle.
    public static func fullPayloadFASTQURL(forDerivedBundle bundleURL: URL) -> URL? {
        guard let manifest = loadDerivedManifest(in: bundleURL),
              case .full(let filename) = manifest.payload else { return nil }
        return try? validatedBundleMemberURL(
            for: filename,
            in: bundleURL,
            field: "payload.full.fastqFilename"
        )
    }

    /// Resolves role-based FASTQ file URLs for a multi-file bundle.
    ///
    /// Checks for a `read-manifest.json` first, then falls back to the derived
    /// manifest's `.fullMixed` payload. Returns nil for homogeneous bundles.
    public static func classifiedFileURLs(for bundleURL: URL) -> [ReadClassification.FileRole: URL]? {
        // Try standalone read manifest first
        if let readManifest = ReadManifest.load(from: bundleURL) {
            return buildRoleMap(from: readManifest.classification, in: bundleURL)
        }
        // Try derived bundle manifest with fullMixed payload
        if let manifest = loadDerivedManifest(in: bundleURL),
           case .fullMixed(let classification) = manifest.payload {
            return buildRoleMap(from: classification, in: bundleURL)
        }
        return nil
    }

    /// Builds a role → URL map from a ReadClassification, filtering to files that exist.
    private static func buildRoleMap(
        from classification: ReadClassification,
        in bundleURL: URL
    ) -> [ReadClassification.FileRole: URL]? {
        var result: [ReadClassification.FileRole: URL] = [:]
        for entry in classification.files {
            guard let url = try? validatedBundleMemberURL(
                for: entry.filename,
                in: bundleURL,
                field: "readClassification.files[].filename"
            ) else {
                return nil
            }
            if FileManager.default.fileExists(atPath: url.path) {
                result[entry.role] = url
            }
        }
        return result
    }

    private static func resolveSourceManifestFASTQURLs(for bundleURL: URL) -> [URL]? {
        guard let manifest = try? FASTQSourceFileManifest.load(from: bundleURL) else {
            return nil
        }

        let manifestURLs = manifest.resolveFileURLs(relativeTo: bundleURL)
        guard manifestURLs.count == manifest.fileCount else {
            return nil
        }
        let fm = FileManager.default
        if manifestURLs.allSatisfy({ fm.fileExists(atPath: $0.path) }) {
            return manifestURLs
        }

        let physicalURLs = findPhysicalFASTQFiles(in: bundleURL, recursive: true)
        if physicalURLs.count == manifestURLs.count {
            return physicalURLs
        }

        return manifestURLs
    }

    private static func findPhysicalFASTQFiles(in bundleURL: URL, recursive: Bool) -> [URL] {
        let fm = FileManager.default
        let urls: [URL]

        if recursive {
            guard let enumerator = fm.enumerator(
                at: bundleURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                return []
            }

            var discovered: [URL] = []
            for case let url as URL in enumerator {
                if url.lastPathComponent.hasPrefix("._") {
                    continue
                }

                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    if url.pathExtension.lowercased() == directoryExtension {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if isFASTQFileURL(url) {
                    discovered.append(url)
                }
            }
            urls = discovered
        } else {
            guard let contents = try? fm.contentsOfDirectory(
                at: bundleURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return []
            }
            urls = contents.filter { isFASTQFileURL($0) }
        }

        let nonPreview = urls.filter { $0.lastPathComponent != "preview.fastq" }
        let preferred = nonPreview.isEmpty ? urls : nonPreview
        return preferred.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    private static func isSafeBundleMemberPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed == path,
              !path.hasPrefix("/"),
              !path.hasPrefix("~") else {
            return false
        }

        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            return false
        }

        return !isReservedBundleControlPath(path)
    }

    private static func isReservedBundleControlPath(_ path: String) -> Bool {
        path == derivedManifestFilename
            || path == FASTQSourceFileManifest.filename
            || path == ReadManifest.filename
            || path == ".lungfish-provenance.json"
            || path == "provenance"
            || path.hasPrefix("provenance/")
    }

    private static func isDescendant(_ url: URL, of directory: URL) -> Bool {
        let directoryPath = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        return url.path.hasPrefix(directoryPath)
    }

    /// Finds the `.lungfish` project root directory by walking up from a bundle URL.
    ///
    /// Delegates to ``ProjectTempDirectory/findProjectRoot(_:)`` which handles
    /// deeply nested paths (up to 20 levels for multi-step recipe outputs).
    public static func findProjectRoot(from url: URL) -> URL? {
        ProjectTempDirectory.findProjectRoot(url)
    }

    /// Computes a path relative to the `.lungfish` project root.
    ///
    /// Project-relative paths are prefixed with `@/` to distinguish them from
    /// legacy `../`-style relative paths. For example:
    /// `@/FBC38282...extraction.lungfishfastq`
    ///
    /// Returns `nil` if no project root can be found from either URL.
    public static func projectRelativePath(for targetURL: URL, from anyBundleURL: URL) -> String? {
        guard let projectRoot = findProjectRoot(from: anyBundleURL) ?? findProjectRoot(from: targetURL) else {
            return nil
        }
        let rootPath = projectRoot.standardizedFileURL.path
        let normalizedRoot = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let targetPath = targetURL.standardizedFileURL.path
        guard targetPath.hasPrefix(normalizedRoot) else { return nil }
        return "@/" + String(targetPath.dropFirst(normalizedRoot.count))
    }

    /// Resolves a relative bundle path from an anchor bundle URL.
    ///
    /// Supports two path formats:
    /// - **Project-relative** (`@/path/to/bundle.lungfishfastq`): resolved from
    ///   the `.lungfish` project root found by walking up from the anchor URL.
    /// - **Legacy relative** (`../../bundle.lungfishfastq`): resolved directly
    ///   relative to the anchor bundle URL.
    public static func resolveBundle(relativePath: String, from anchorBundleURL: URL) -> URL {
        if relativePath.hasPrefix("@/") {
            let innerPath = String(relativePath.dropFirst(2))
            if let projectRoot = findProjectRoot(from: anchorBundleURL) {
                return projectRoot.appendingPathComponent(innerPath).standardizedFileURL
            }
        }
        return URL(fileURLWithPath: relativePath, relativeTo: anchorBundleURL).standardizedFileURL
    }

    /// Searches the project root for a `.lungfishfastq` bundle containing a specific FASTQ file.
    ///
    /// Used as a recovery path when legacy `../../` relative paths no longer resolve
    /// (e.g. after bundles were moved within the project). Searches top-level bundles
    /// in the project root directory.
    ///
    /// - Parameters:
    ///   - fastqFilename: The FASTQ filename expected inside the root bundle.
    ///   - anchorURL: Any URL within the project (used to find the project root).
    /// - Returns: The one bundle containing the file, or `nil` when none or several do. Chunked ONT bundles share
    ///   names like `chunks/run_0.fastq`, so the first of several in directory order could be another sample's reads
    ///   (L5 BIO review, F4). A caller that recovers a root checks the bundle's reads too.
    public static func findBundleContaining(fastqFilename: String, from anchorURL: URL) -> URL? {
        let candidates = bundlesContaining(fastqFilename: fastqFilename, from: anchorURL)
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Every top-level bundle of the project that holds `fastqFilename`, by name.
    public static func bundlesContaining(fastqFilename: String, from anchorURL: URL) -> [URL] {
        guard let projectRoot = findProjectRoot(from: anchorURL) else { return [] }
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: projectRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return contents.filter { url in
            guard url.pathExtension == directoryExtension,
                  let candidateFASTQ = try? validatedBundleMemberURL(
                      for: fastqFilename,
                      in: url,
                      field: "fastqFilename",
                      allowExistingSymlinkEscape: true
                  ) else {
                return false
            }
            return FileManager.default.fileExists(atPath: candidateFASTQ.path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Derives a stable base name by stripping known FASTQ/compression extensions.
    ///
    /// Only removes `.fastq`, `.fq`, `.gz`, `.bz2`, `.zst`, and `.lungfishfastq`
    /// extensions rather than stripping all extensions, so filenames like
    /// `patient.42.sample.fastq.gz` become `patient.42.sample` (not `patient`).
    public static func deriveBaseName(from fastqURL: URL) -> String {
        let knownExtensions: Set<String> = ["fastq", "fq", "gz", "bz2", "zst", "lungfishfastq"]
        var url = fastqURL
        while knownExtensions.contains(url.pathExtension.lowercased()) {
            url = url.deletingPathExtension()
        }
        return url.lastPathComponent
    }

    // MARK: - Processing State

    /// Sentinel filename written inside a `.lungfishfastq` bundle to indicate
    /// that the bundle is still being processed (ingestion, post-import recipe, etc.).
    ///
    /// Delegates to the shared ``OperationMarker`` utility.
    public static var processingMarkerFilename: String { OperationMarker.filename }

    /// Processing state of a FASTQ bundle.
    public enum ProcessingState: Sendable, Equatable {
        /// Bundle is fully ready for use.
        case ready
        /// Bundle is being imported or preprocessed. The associated string
        /// is a human-readable description (e.g. "Importing...", "Running VSP2 recipe...").
        case processing(detail: String)
    }

    /// Reads the processing state of a bundle by checking for the sentinel file.
    public static func processingState(of bundleURL: URL) -> ProcessingState {
        let markerURL = bundleURL.appendingPathComponent(OperationMarker.filename)
        guard let data = try? Data(contentsOf: markerURL),
              let detail = String(data: data, encoding: .utf8) else {
            return .ready
        }
        return .processing(detail: detail.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Returns `true` when the bundle has a `.processing` marker file.
    public static func isProcessing(_ bundleURL: URL) -> Bool {
        OperationMarker.isInProgress(bundleURL)
    }

    /// Writes the `.processing` sentinel file into the bundle.
    public static func markProcessing(_ bundleURL: URL, detail: String = "Processing\u{2026}") {
        OperationMarker.markInProgress(bundleURL, detail: detail)
    }

    /// Removes the `.processing` sentinel file, marking the bundle as ready.
    public static func clearProcessing(_ bundleURL: URL) {
        OperationMarker.clearInProgress(bundleURL)
    }

    // MARK: - Derivatives Directory

    /// Subdirectory name for non-demux derivative bundles.
    public static let derivativesDirectoryName = "derivatives"

    /// Returns the URL for the `derivatives/` subdirectory inside a bundle.
    public static func derivativesDirectoryURL(in bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent(derivativesDirectoryName, isDirectory: true)
    }

    /// Ensures the `derivatives/` subdirectory exists inside a bundle.
    @discardableResult
    public static func ensureDerivativesDirectory(in bundleURL: URL) throws -> URL {
        let url = derivativesDirectoryURL(in: bundleURL)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Scans the `derivatives/` subdirectory for child `.lungfishfastq` bundles.
    ///
    /// Returns an array of `(bundleURL, manifest)` pairs sorted by creation date,
    /// skipping bundles with missing or invalid manifests.
    public static func scanDerivatives(in bundleURL: URL) -> [(url: URL, manifest: FASTQDerivedBundleManifest)] {
        let derivDir = derivativesDirectoryURL(in: bundleURL)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: derivDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return contents
            .filter { $0.pathExtension.lowercased() == directoryExtension }
            .compactMap { url -> (url: URL, manifest: FASTQDerivedBundleManifest)? in
                guard let manifest = loadDerivedManifest(in: url) else { return nil }
                return (url, manifest)
            }
            .sorted { $0.manifest.createdAt < $1.manifest.createdAt }
    }
}

/// Validation errors for FASTQ bundle member paths.
public enum FASTQBundlePathError: Error, LocalizedError, Sendable, Equatable {
    /// Manifest path is absolute, escapes the bundle, or targets reserved control metadata.
    case invalidPath(field: String, path: String)
    /// A file that `source-files.json` lists is not on disk, so the bundle
    /// cannot be read as the whole it describes.
    case missingMember(bundle: String, path: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let field, let path):
            return "Manifest path '\(field)' is not a safe FASTQ bundle-relative path: '\(path)'"
        case .missingMember(let bundle, let path):
            return "\(bundle) lists '\(path)' in source-files.json, but the file is missing"
        }
    }
}
