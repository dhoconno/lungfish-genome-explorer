// AmpliconPrimerSchemeResolver.swift - The primer BED and reference of a run, from a scheme bundle or two files
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// The primer BED and reference FASTA a downsampling run uses, and the scheme bundle they came from.
public struct AmpliconPrimerInputs: Sendable, Equatable {
    public let bed: URL
    public let reference: URL
    /// The bundle's name, nil for a loose BED.
    public let schemeName: String?
    /// How a refusal names the BED: its file name, or for a bundle the bundle's folder and `primers.bed`, since every
    /// bundle's BED has that name.
    public let bedLabel: String

    public init(bed: URL, reference: URL, schemeName: String?, bedLabel: String? = nil) {
        self.bed = bed
        self.reference = reference
        self.schemeName = schemeName
        self.bedLabel = bedLabel ?? bed.lastPathComponent
    }
}

/// Finds the primer BED and reference of a run from a `.lungfishprimers` bundle. The CLI's `--primer-scheme`, the
/// Search & Subsetting tool and the import sheet all resolve through it, so a bundle that gains a `reference.fasta`
/// is used with no code change.
///
/// A bundle's reference is the FASTA given with it, else the `reference.fasta` the bundle holds. Nothing is fetched.
/// Built-in bundles are read from `PrimerSchemes` in the Workflow resources through ``BuiltInPrimerSchemeLocator``,
/// which the app and every CLI build reach (F10).
public enum AmpliconPrimerSchemeResolver {
    /// The reference FASTA a bundle may hold beside `primers.bed`.
    public static let referenceFilename = PrimerSchemeBundle.referenceFilename
    /// The folder extension of a primer scheme bundle.
    public static let bundleExtension = "lungfishprimers"
    /// The resources folder that holds the built-in bundles.
    public static let builtInFolderName = "PrimerSchemes"

    /// Why a scheme gives no BED and reference, a usage error (exit 64) on the CLI.
    public enum Problem: Error, LocalizedError, Equatable, Sendable {
        /// No built-in bundle has the name, and it is no `.lungfishprimers` folder.
        case unknownScheme(name: String, builtIn: [String])
        /// The bundle holds no reference FASTA and none was given.
        case noReference(scheme: String)
        /// The folder is no primer scheme bundle.
        case notABundle(path: String, reason: String)

        public var errorDescription: String? {
            switch self {
            case .unknownScheme(let name, let builtIn):
                return "No primer scheme is named \(name). \(AmpliconPrimerSchemeResolver.knownNames(builtIn, near: name))"
            case .noReference(let scheme):
                return "The primer scheme \(scheme) holds no reference sequence. Give --reference with the FASTA its "
                    + "primers sit on."
            case .notABundle(let path, let reason):
                return "\(path) is not a primer scheme bundle. \(reason)"
            }
        }
    }

    /// The folder of built-in bundles, the Workflow resources that the app and every CLI build carry.
    public static func builtInFolders() -> [URL] {
        [BuiltInPrimerSchemeLocator.folder()].compactMap { $0 }
    }

    /// The words after "No primer scheme is named X.": every built-in name when there are few, else the names that hold
    /// X, else how many there are with one example.
    static func knownNames(_ builtIn: [String], near name: String) -> String {
        if builtIn.isEmpty { return "No built-in primer schemes were found, so give the path of a .lungfishprimers folder." }
        if builtIn.count <= 12 { return "Built-in schemes are \(builtIn.joined(separator: ", "))." }
        let close = builtIn.filter { $0.range(of: name, options: .caseInsensitive) != nil }
        if !close.isEmpty { return "Built-in schemes with that in their name are \(close.prefix(12).joined(separator: ", "))." }
        let example = builtIn.contains("ARTIC-SARS-CoV-2-V5.3.2") ? "ARTIC-SARS-CoV-2-V5.3.2" : builtIn[0]
        return "There are \(builtIn.count) built-in schemes, such as \(example), or give the path of a .lungfishprimers folder."
    }

    /// The built-in bundles sorted by name, read once. The pickers ask for them on every redraw, and the folder does not
    /// change while LGE runs.
    public static func builtInSchemes() -> [PrimerSchemeBundle] { cachedBuiltInSchemes }

    private static let cachedBuiltInSchemes = builtInSchemes(in: builtInFolders())

    /// The bundles in `folders` sorted by name. When two folders hold one name, the first folder's bundle is kept.
    public static func builtInSchemes(in folders: [URL]) -> [PrimerSchemeBundle] {
        var byName: [String: PrimerSchemeBundle] = [:]
        for folder in folders {
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []
            for url in contents where url.pathExtension == bundleExtension {
                guard let bundle = try? PrimerSchemeBundle.load(from: url), byName[bundle.manifest.name] == nil else { continue }
                byName[bundle.manifest.name] = bundle
            }
        }
        return byName.values.sorted { $0.manifest.name < $1.manifest.name }
    }

    /// The reference FASTA inside a bundle, nil when it holds none.
    public static func bundledReference(of scheme: PrimerSchemeBundle) -> URL? {
        scheme.referenceURL
    }

    /// The bundle `--primer-scheme` names: the path of a `.lungfishprimers` folder, else a built-in bundle's name.
    public static func scheme(named value: String, builtIn: [PrimerSchemeBundle]) throws -> PrimerSchemeBundle {
        if value.lowercased().hasSuffix(".bed") {
            throw Problem.notABundle(
                path: value,
                reason: "It is a BED file. Give it with --primer-bed, and the FASTA its primers sit on with --reference."
            )
        }
        let folder = URL(fileURLWithPath: value)
        var isFolder: ObjCBool = false
        if value.contains("/") || folder.pathExtension == bundleExtension,
           FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue {
            do {
                return try PrimerSchemeBundle.load(from: folder)
            } catch {
                throw Problem.notABundle(path: folder.path, reason: error.localizedDescription)
            }
        }
        if let match = builtIn.first(where: { $0.manifest.name == value }) { return match }
        // A catalogue id or another alias, such as artic-sars-cov-2/400/v5.3.2 for ARTIC-SARS-CoV-2-V5.3.2.
        if let match = builtIn.first(where: { $0.manifest.catalogue?.id == value || $0.manifest.catalogue?.aliases.contains(value) == true }) {
            return match
        }
        throw Problem.unknownScheme(name: value, builtIn: builtIn.map(\.manifest.name))
    }

    /// The BED and reference of a bundle: the given reference, else the bundle's own `reference.fasta`.
    public static func inputs(scheme: PrimerSchemeBundle, reference: URL?) throws -> AmpliconPrimerInputs {
        guard let resolved = reference ?? bundledReference(of: scheme) else {
            throw Problem.noReference(scheme: scheme.manifest.name)
        }
        return AmpliconPrimerInputs(
            bed: scheme.bedURL, reference: resolved, schemeName: scheme.manifest.name,
            bedLabel: "\(scheme.url.lastPathComponent)/\(scheme.bedURL.lastPathComponent)"
        )
    }
}
