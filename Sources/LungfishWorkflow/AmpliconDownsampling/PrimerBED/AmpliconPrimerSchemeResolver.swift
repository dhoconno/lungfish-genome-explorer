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
/// Built-in bundles are read from `PrimerSchemes` in the Workflow resources and then in the app's resources
/// (``RuntimeResourceLocator``). The CLI reaches the app's resources only when it runs from the app
/// (`Lungfish.app/Contents/MacOS/lungfish-cli`) or beside a built app resource bundle.
public enum AmpliconPrimerSchemeResolver {
    /// The reference FASTA a bundle may hold beside `primers.bed`.
    public static let referenceFilename = "reference.fasta"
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
                let known = builtIn.isEmpty
                    ? "No built-in primer schemes were found, so give the path of a .lungfishprimers folder."
                    : "Built-in schemes are \(builtIn.joined(separator: ", "))."
                return "No primer scheme is named \(name). \(known)"
            case .noReference(let scheme):
                return "The primer scheme \(scheme) holds no reference sequence. Give --reference with the FASTA its "
                    + "primers sit on."
            case .notABundle(let path, let reason):
                return "\(path) is not a primer scheme bundle. \(reason)"
            }
        }
    }

    /// The folders searched for built-in bundles, in order: the Workflow resources, which every CLI build carries, then
    /// the app's.
    public static func builtInFolders() -> [URL] {
        [RuntimeResourceLocator.path(builtInFolderName, in: .workflow),
         RuntimeResourceLocator.path(builtInFolderName, in: .app)].compactMap { $0 }
    }

    /// The built-in bundles sorted by name. When two folders hold one name, the first folder's bundle is kept.
    public static func builtInSchemes(in folders: [URL] = builtInFolders()) -> [PrimerSchemeBundle] {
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
        let url = scheme.url.appendingPathComponent(referenceFilename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The bundle `--primer-scheme` names: the path of a `.lungfishprimers` folder, else a built-in bundle's name.
    public static func scheme(named value: String, builtIn: [PrimerSchemeBundle]) throws -> PrimerSchemeBundle {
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
