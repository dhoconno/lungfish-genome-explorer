// ONTBarcodeDemuxGenotypingPipeline+ReviewableReference.swift - Reviewable reference authority of the ONT barcode demux genotyping pipeline
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of ONTBarcodeDemuxGenotypingPipeline.swift with no change to a line (lane FILESPLIT), so that file falls
// back under its row in scripts/ratchets/file-size.baseline.

import Foundation
import Darwin
import LungfishCore
import LungfishIO

private struct GenotypeReviewableReferenceManifestProjection: Decodable {
    struct Genome: Decodable {
        let path: String
    }

    struct RecordStore: Decodable {
        let databasePath: String

        enum CodingKeys: String, CodingKey {
            case databasePath = "database_path"
        }
    }

    struct Annotation: Decodable {
        let id: String?
        let databasePath: String?

        enum CodingKeys: String, CodingKey {
            case id
            case databasePath = "database_path"
        }
    }

    let genome: Genome?
    let recordStore: RecordStore?
    let annotations: [Annotation]?

    enum CodingKeys: String, CodingKey {
        case genome
        case recordStore = "record_store"
        case annotations
    }
}

extension ONTBarcodeDemuxGenotypingPipeline {

    static func reviewableReferenceAuthority(
        referenceFASTAURL: URL,
        sourceReferenceBundleURL: URL?,
        authorityObserver:
            @Sendable (GenotypeReviewableReferenceAuthorityPhase) throws -> Void = { _ in }
    ) throws -> GenotypeReviewableReferenceAuthority {
        let catalogBundleURL: URL?
        var authorityURLs = [referenceFASTAURL.standardizedFileURL]
        var preCapturedSnapshots:
            [String: GenotypeReviewAuthorityFileSnapshot] = [:]
        if let source = sourceReferenceBundleURL,
           MHCAmpliconReferenceBundle.isBundleURL(source) {
            authorityURLs.append(
                MHCAmpliconReferenceBundle.manifestURL(in: source)
                    .standardizedFileURL
            )
            catalogBundleURL = MHCAmpliconReferenceBundle.referenceBundleURL(in: source)
        } else if sourceReferenceBundleURL?.pathExtension.lowercased()
            == "lungfishref" {
            catalogBundleURL = sourceReferenceBundleURL
        } else {
            catalogBundleURL = nil
        }
        if let catalogBundleURL {
            let manifestURL = catalogBundleURL
                .appendingPathComponent(BundleManifest.filename)
                .standardizedFileURL
            let manifestSnapshot = try GenotypeReviewAuthorityFileSnapshot.capture(
                manifestURL
            )
            preCapturedSnapshots[manifestURL.path] = manifestSnapshot
            let manifest = try JSONDecoder().decode(
                GenotypeReviewableReferenceManifestProjection.self,
                from: manifestSnapshot.data
            )
            authorityURLs.append(manifestURL)
            if let genomePath = manifest.genome?.path {
                authorityURLs.append(try BundleManifest.validatedBundleMemberURL(
                    for: genomePath,
                    in: catalogBundleURL,
                    field: "genome.path"
                ))
            }
            if let databasePath = manifest.recordStore?.databasePath {
                let databaseURL = try BundleManifest.validatedBundleMemberURL(
                    for: databasePath,
                    in: catalogBundleURL,
                    field: "record_store.database_path"
                )
                authorityURLs.append(databaseURL)
                authorityURLs.append(contentsOf: existingSQLiteSidecarURLs(for: databaseURL))
            }
            // `MHCReferenceRecordCatalog.load` also opens every annotation
            // track's SQLite store read-only, so each one must be part of the
            // checksummed snapshot the catalog is parsed from.
            for annotation in manifest.annotations ?? [] {
                guard let databasePath = annotation.databasePath,
                      !databasePath.isEmpty else { continue }
                let databaseURL = try BundleManifest.validatedBundleMemberURL(
                    for: databasePath,
                    in: catalogBundleURL,
                    field: "annotations[\(annotation.id ?? "")].database_path"
                )
                authorityURLs.append(databaseURL)
                authorityURLs.append(contentsOf: existingSQLiteSidecarURLs(for: databaseURL))
            }
        }
        var seenPaths = Set<String>()
        let snapshots = try authorityURLs
            .map(\.standardizedFileURL)
            .filter { seenPaths.insert($0.path).inserted }
            .map {
                if let captured = preCapturedSnapshots[$0.path] {
                    return captured
                }
                return try GenotypeReviewAuthorityFileSnapshot.capture($0)
            }
        try authorityObserver(.afterSnapshotBeforeSemanticLoad)
        let records: [MHCReferenceRecord]
        if let catalogBundleURL {
            records = try recordsFromRetainedCatalogSnapshots(
                snapshots,
                catalogBundleURL: catalogBundleURL
            )
        } else {
            guard let fastaSnapshot = snapshots.first(where: {
                $0.url.standardizedFileURL
                    == referenceFASTAURL.standardizedFileURL
            }) else {
                throw GenotypeReviewableRowCatalogPublisherError
                    .invalidInputDescriptor(referenceFASTAURL.path)
            }
            records = try recordsFromRetainedFASTASnapshot(fastaSnapshot)
        }
        try authorityObserver(.beforeFinalVerification)
        for snapshot in snapshots {
            try snapshot.requireUnchanged()
        }
        let descriptors = snapshots.map {
            $0.descriptor(
                    format: $0.url.pathExtension.lowercased() == "json"
                        ? .json
                        : ($0.url.pathExtension.lowercased().contains("fa") ? .fasta : nil),
                    role: .reference
                )
        }
        return GenotypeReviewableReferenceAuthority(
            records: records,
            descriptors: descriptors,
            snapshots: snapshots
        )
    }

    private static func recordsFromRetainedCatalogSnapshots(
        _ snapshots: [GenotypeReviewAuthorityFileSnapshot],
        catalogBundleURL: URL
    ) throws -> [MHCReferenceRecord] {
        let manifestURL = catalogBundleURL.appendingPathComponent(BundleManifest.filename).standardizedFileURL
        if let manifestSnapshot = snapshots.first(where: { $0.url.standardizedFileURL == manifestURL }) {
            let manifest = try JSONDecoder().decode(
                GenotypeReviewableReferenceManifestProjection.self, from: manifestSnapshot.data
            )
            // A FASTA imported as .lungfishref has no allele record store. Its
            // names remain valid genotyping identities, just as with bare FASTA.
            // Annotated MHC references retain the strict catalog validation below.
            if manifest.recordStore == nil, let genomePath = manifest.genome?.path {
                let genomeURL = try BundleManifest.validatedBundleMemberURL(
                    for: genomePath, in: catalogBundleURL, field: "genome.path"
                ).standardizedFileURL
                guard let fastaSnapshot = snapshots.first(where: { $0.url.standardizedFileURL == genomeURL }) else {
                    throw GenotypeReviewableRowCatalogPublisherError.invalidInputDescriptor(genomeURL.path)
                }
                return try recordsFromRetainedFASTASnapshot(fastaSnapshot)
            }
        }
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "lungfish-review-reference-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: temporaryRoot) }
        let bundleRoot = catalogBundleURL.standardizedFileURL
        let bundlePrefix = bundleRoot.path.hasSuffix("/")
            ? bundleRoot.path
            : bundleRoot.path + "/"
        for snapshot in snapshots {
            let sourcePath = snapshot.url.standardizedFileURL.path
            guard sourcePath.hasPrefix(bundlePrefix) else { continue }
            let relativePath = String(sourcePath.dropFirst(bundlePrefix.count))
            guard !relativePath.isEmpty else { continue }
            let destination = temporaryRoot.appendingPathComponent(relativePath)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try snapshot.data.write(to: destination, options: .atomic)
            // The copy is an immutable image of the verified authority file.
            try fileManager.setAttributes(
                [.posixPermissions: 0o444],
                ofItemAtPath: destination.path
            )
        }
        return try MHCReferenceRecordCatalog.load(from: temporaryRoot).records
    }

    /// SQLite sidecars that can hold committed rows the main database file
    /// does not yet contain. A WAL-mode store keeps committed pages in its
    /// `-wal` file until a checkpoint, so a nonempty WAL travels with the
    /// database into the snapshot and the read-only copy sees the same rows.
    /// The `-shm` index is rebuilt from the WAL and is not snapshotted.
    private static func existingSQLiteSidecarURLs(for databaseURL: URL) -> [URL] {
        ["-wal"].compactMap { suffix in
            let sidecar = databaseURL.deletingLastPathComponent()
                .appendingPathComponent(databaseURL.lastPathComponent + suffix)
            var status = stat()
            guard Darwin.lstat(sidecar.path, &status) == 0,
                  status.st_mode & S_IFMT == S_IFREG,
                  status.st_size > 0 else {
                return nil
            }
            return sidecar
        }
    }

    private static func recordsFromRetainedFASTASnapshot(
        _ snapshot: GenotypeReviewAuthorityFileSnapshot
    ) throws -> [MHCReferenceRecord] {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "lungfish-review-fasta-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: temporaryRoot) }
        let fastaURL = temporaryRoot.appendingPathComponent(
            snapshot.url.lastPathComponent
        )
        try snapshot.data.write(to: fastaURL, options: .atomic)
        return try FASTAReader(url: fastaURL).readAllSync().map {
                let locus = ONTGenotypeCall(
                    sample: "catalog-projection",
                    genotype: $0.name,
                    passedAlignments: 0,
                    passedUniqueReads: 0,
                    sampleTotalReads: nil,
                    sampleUniqueRetainedReads: nil,
                    sampleUniqueRetainedPercent: nil,
                    overallInputReads: nil,
                    overallUniqueRetainedReads: nil,
                    overallUniqueRetainedPercent: nil
                ).locusGroup
                return MHCReferenceRecord(
                    sequenceID: $0.name,
                    alleleName: $0.name,
                    locus: locus,
                    moleculeClass: .genomicDNA,
                    classEvidence: .lengthThresholdFallback,
                    sequenceLength: $0.length
                )
            }
    }

}
