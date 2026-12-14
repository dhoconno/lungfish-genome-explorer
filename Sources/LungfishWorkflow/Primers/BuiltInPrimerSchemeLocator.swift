// BuiltInPrimerSchemeLocator.swift - The one place the app and the CLI find the built-in primer schemes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// Finds the folder of built-in `.lungfishprimers` bundles (F10 brief item 9). The bundles are a resource of
/// LungfishWorkflow, which the app, the CLI inside the app and a CLI built with `swift build` all carry, so there is
/// one copy and one lookup. Inside the app or a test bundle ``RuntimeResourceLocator`` finds the Workflow resources. A
/// CLI that runs outside any app (`swift build --product lungfish-cli`) finds the SwiftPM resource bundle that the
/// build writes beside its binary, without SwiftPM's generated module accessor, so a release build never reads a build-machine path.
public enum BuiltInPrimerSchemeLocator {
    /// The Workflow resources folder that holds the bundles.
    public static let folderName = "PrimerSchemes"

    /// The names SwiftPM gives the Workflow resource bundle, the package's name first.
    static let resourceBundleNames = [
        "LungfishGenomeBrowser_LungfishWorkflow.bundle",
        "LungfishWorkflow_LungfishWorkflow.bundle",
    ]

    /// The built-in schemes folder, nil when this build carries none.
    public static func folder() -> URL? {
        RuntimeResourceLocator.path(folderName, in: .workflow)
            ?? folderBeside(executableURL: Bundle.main.executableURL
                ?? CommandLine.arguments.first.map { URL(fileURLWithPath: $0) })
    }

    /// The schemes folder inside a Workflow resource bundle that sits beside `executableURL`, read through a link to
    /// the binary. Nil when the binary sits in an app, whose resources ``RuntimeResourceLocator`` reads.
    static func folderBeside(executableURL: URL?, fileManager: FileManager = .default) -> URL? {
        guard let binary = executableURL?.resolvingSymlinksInPath().standardizedFileURL,
              !binary.pathComponents.contains(where: { $0.hasSuffix(".app") }) else { return nil }
        let directory = binary.deletingLastPathComponent()
        for bundleName in resourceBundleNames {
            for inner in ["Contents/Resources/\(folderName)", folderName] {
                let candidate = directory.appendingPathComponent(bundleName).appendingPathComponent(inner)
                var isFolder: ObjCBool = false
                if fileManager.fileExists(atPath: candidate.path, isDirectory: &isFolder), isFolder.boolValue {
                    return candidate
                }
            }
        }
        return nil
    }

    /// The bundles in `folder` that load, sorted by name.
    public static func schemes(in folder: URL?) -> [PrimerSchemeBundle] {
        guard let folder, let contents = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        return contents
            .filter { $0.pathExtension == "lungfishprimers" }
            .compactMap { try? PrimerSchemeBundle.load(from: $0) }
            .sorted { $0.manifest.name < $1.manifest.name }
    }
}
