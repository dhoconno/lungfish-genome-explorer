// ONTGenotypeResultBundle+LocusDisplayOrder.swift - Reference locus display order that a genotype result bundle reads from its reference manifest
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of ONTGenotypeResultBundle.swift with no change to a line (lane FILESPLIT), so that file falls
// back under its row in scripts/ratchets/file-size.baseline.

import CryptoKit
import Darwin
import Foundation
import LungfishCore

extension ONTGenotypeResultBundle {

    public struct ReferenceGenotypeLocusDisplayOrderCapture: Sendable {
        public let order: [String]
        public let manifestURL: URL
        public let manifestData: Data

        public init(order: [String], manifestURL: URL, manifestData: Data) {
            self.order = order
            self.manifestURL = manifestURL.standardizedFileURL
            self.manifestData = manifestData
        }
    }

    /// Resolves the optional legacy reference-order fallback while retaining
    /// the exact reference-manifest bytes that supplied the order. Supplying
    /// provenance data binds resolution to an already-captured provenance
    /// witness instead of reopening that mutable file.
    public static func referenceGenotypeLocusDisplayOrderCapture(
        manifest: ONTGenotypeResultBundleManifest,
        in bundleURL: URL,
        provenanceData: Data? = nil
    ) throws -> ReferenceGenotypeLocusDisplayOrderCapture? {
        let data = try provenanceData
            ?? Data(contentsOf: resolvedURL(for: manifest.provenancePath, in: bundleURL))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let options = object["options"] as? [String: Any]
        let explicit = options?["explicit"] as? [String: Any] ?? options
        var referencePath: String?
        for key in ["reference", "referenceSource"] {
            if let value = explicit?[key] as? String { referencePath = value; break }
            if let value = explicit?[key] as? [String: Any], let path = value["value"] as? String {
                referencePath = path; break
            }
        }
        if referencePath == nil, let argv = object["argv"] as? [String],
           let index = argv.firstIndex(of: "--reference"), argv.indices.contains(index + 1) {
            referencePath = argv[index + 1]
        }
        guard let referencePath else { return nil }
        let referenceURL = referencePath.hasPrefix("/")
            ? URL(fileURLWithPath: referencePath) : bundleURL.appendingPathComponent(referencePath)
        guard MHCAmpliconReferenceBundle.isBundleURL(referenceURL) else { return nil }
        let referenceManifestURL = MHCAmpliconReferenceBundle.manifestURL(
            in: referenceURL
        ).standardizedFileURL
        let referenceManifestData = try Data(contentsOf: referenceManifestURL)
        let reference = try JSONDecoder().decode(
            MHCAmpliconReferenceBundleManifest.self,
            from: referenceManifestData
        )
        guard let order = reference.genotypeLocusDisplayOrder else { return nil }
        return .init(
            order: try MHCAlleleDisplayOrder.validatedLocusDisplayOrder(order),
            manifestURL: referenceManifestURL,
            manifestData: referenceManifestData
        )
    }

    public static func referenceGenotypeLocusDisplayOrder(
        manifest: ONTGenotypeResultBundleManifest,
        in bundleURL: URL
    ) -> [String]? {
        try? referenceGenotypeLocusDisplayOrderCapture(
            manifest: manifest,
            in: bundleURL
        )?.order
    }

}
