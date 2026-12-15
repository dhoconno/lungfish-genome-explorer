// RecipeRegistry.swift
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import os.log
import LungfishCore

// MARK: - RecipeRegistryV2

/// Loads built-in and user-defined recipes.
///
/// Named `RecipeRegistryV2` to avoid collision with the legacy `RecipeRegistry`
/// enum in `LungfishIO/Formats/FASTQ/ProcessingRecipe.swift`.
public enum RecipeRegistryV2 {

    private static let logger = Logger(
        subsystem: LogSubsystem.workflow,
        category: "RecipeRegistryV2"
    )

    // MARK: - Built-in recipes

    /// Load built-in recipes from bundled workflow resources.
    public static func builtinRecipes() -> [Recipe] {
        guard let recipesDir = RecipeBundleAccessor.recipesDirectoryURL() else {
            logger.error("RecipeRegistryV2: Recipes directory not found in LungfishWorkflow bundle")
            return []
        }

        return loadRecipes(from: recipesDir).recipes
    }

    // MARK: - User recipes

    /// Load user recipes from the current app identity's Application Support directory.
    public static func userRecipes(
        appIdentity: LungfishAppIdentity = .current,
        fileManager: FileManager = .default,
        applicationSupportDirectory: URL? = nil
    ) -> [Recipe] {
        let userRecipesDir = userRecipesDirectoryURL(
            appIdentity: appIdentity,
            applicationSupportDirectory: applicationSupportDirectory,
            fileManager: fileManager
        )
        guard fileManager.fileExists(atPath: userRecipesDir.path) else {
            return []
        }
        return loadRecipes(from: userRecipesDir, fileManager: fileManager).recipes
    }

    /// The recipe files, bundled and the user's, that did not load: a newer `formatVersion`, a switch that names no
    /// step, or bytes that are not a recipe. A name such a file holds then reads as refused, never as unknown (QA
    /// review of ruling BIO-PRESET, point 6). A given `applicationSupportDirectory` reads only that folder.
    public static func refusedRecipeFiles(
        appIdentity: LungfishAppIdentity = .current,
        fileManager: FileManager = .default,
        applicationSupportDirectory: URL? = nil
    ) -> [RefusedRecipeFile] {
        var refused: [RefusedRecipeFile] = []
        if applicationSupportDirectory == nil, let recipesDir = RecipeBundleAccessor.recipesDirectoryURL() {
            refused += loadRecipes(from: recipesDir).refused
        }
        let userRecipesDir = userRecipesDirectoryURL(
            appIdentity: appIdentity,
            applicationSupportDirectory: applicationSupportDirectory,
            fileManager: fileManager
        )
        if fileManager.fileExists(atPath: userRecipesDir.path) {
            refused += loadRecipes(from: userRecipesDir, fileManager: fileManager).refused
        }
        return refused
    }

    public static func userRecipesDirectoryURL(
        appIdentity: LungfishAppIdentity = .current,
        applicationSupportDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let appSupport = applicationSupportDirectory
            ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Application Support",
                isDirectory: true
            )
        return appSupport
            .appendingPathComponent(appIdentity.applicationSupportDirectoryName)
            .appendingPathComponent("recipes")
    }

    // MARK: - Combined access

    /// All recipes (built-in + user), optionally filtered by platform.
    ///
    /// - Parameter platform: When non-nil, only recipes that list this platform
    ///   are returned.
    public static func allRecipes(platform: IngestionPlatform? = nil) -> [Recipe] {
        var recipes = builtinRecipes() + userRecipes()
        if let platform {
            recipes = recipes.filter { $0.platforms.contains(platform) }
        }
        return recipes
    }

    /// Find a recipe by its unique ID.
    ///
    /// Searches both built-in and user recipes; user recipes shadow built-in
    /// ones if their IDs collide.
    public static func recipe(id: String) -> Recipe? {
        allRecipes().first { $0.id == id }
    }

    // MARK: - Import protocols

    /// The import protocols of the bundled `*.protocols.json` files, read as the built-in recipes are read: from the
    /// recipes folder, in file-name order, each file's SHA-256 kept. A file that does not load is logged and skipped,
    /// so the sheet then offers only ``ImportProtocol/standard``.
    public static func importProtocols() -> [ImportProtocol] {
        guard let directory = RecipeBundleAccessor.recipesDirectoryURL(),
              let contents = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
              ) else {
            logger.error("RecipeRegistryV2: Recipes directory not found, so only Standard import is offered")
            return []
        }
        var protocols: [ImportProtocol] = []
        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where url.lastPathComponent.lowercased().hasSuffix(ImportProtocol.fileSuffix) {
            do {
                let data = try Data(contentsOf: url)
                let file = try JSONDecoder().decode(ImportProtocol.File.self, from: data)
                guard file.formatVersion == ImportProtocol.formatVersion else {
                    throw RecipeFormatVersionError(formatVersion: file.formatVersion)
                }
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                protocols += file.protocols.map { item in
                    var item = item
                    item.sourceSHA256 = digest
                    return item
                }
            } catch {
                logger.warning("RecipeRegistryV2: \(url.lastPathComponent, privacy: .public) could not be read: \(error.localizedDescription, privacy: .public)")
            }
        }
        return protocols
    }

    /// The import protocol of an id, nil when no bundled file holds it.
    public static func importProtocol(id: String) -> ImportProtocol? {
        importProtocols().first { $0.id == id }
    }

    // MARK: - Private helpers

    private static func loadRecipes(
        from directory: URL,
        fileManager: FileManager = .default
    ) -> (recipes: [Recipe], refused: [RefusedRecipeFile]) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else {
            return ([], [])
        }

        let decoder = JSONDecoder()
        var recipes: [Recipe] = []
        var refused: [RefusedRecipeFile] = []

        // Sorted by file name, so the help and the sheet list the recipes in one order on every volume.
        // A file of import protocols (``ImportProtocol``) sits beside the recipes and is no recipe.
        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where url.pathExtension.lowercased() == "json"
            && !url.lastPathComponent.lowercased().hasSuffix(ImportProtocol.fileSuffix) {
            var data = Data()
            do {
                data = try Data(contentsOf: url)
                var recipe = try decoder.decode(Recipe.self, from: data)
                recipe.sourceSHA256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                recipes.append(recipe)
            } catch {
                let refusal = refusal(of: url.lastPathComponent, data: data, error: error)
                logger.warning("RecipeRegistryV2: \(refusal.reason, privacy: .public)")
                refused.append(refusal)
            }
        }

        return (recipes, refused)
    }

    /// The words a refused file reads with: its version when that is what refused it, otherwise the decoder's reason.
    private static func refusal(of fileName: String, data: Data, error: any Error) -> RefusedRecipeFile {
        struct Header: Decodable {
            let formatVersion: Int?
            let id: String?
        }
        let header = try? JSONDecoder().decode(Header.self, from: data)
        let reason: String
        if let versionError = error as? RecipeFormatVersionError {
            let versions = Recipe.supportedFormatVersions
            let advice = versionError.formatVersion > versions.upperBound
                ? "Update the app." : "No version of it reads this file."
            reason = "Recipe file \(fileName) has formatVersion \(versionError.formatVersion). This version of "
                + "Lungfish Genome Explorer reads formatVersion \(versions.lowerBound) to \(versions.upperBound). \(advice)"
        } else {
            reason = "Recipe file \(fileName) could not be read: \(error.localizedDescription)"
        }
        return RefusedRecipeFile(
            fileName: fileName, recipeID: header?.id, formatVersion: header?.formatVersion, reason: reason
        )
    }
}

// MARK: - ImportProtocol

extension RecipeRegistryV2 {
    /// What an import does as a whole, chosen in the Import FASTQ sheet's Import Protocol popup (lane L4 TILED-PROTOCOL).
    /// A protocol is data in the recipes folder (`import.protocols.json`), kept apart from a recipe's `steps`: steps change
    /// what the import stores, and a protocol says which recipe, duplicate removal and binning the import may run, then
    /// which operations run after a good import. Each of those runs as its own recorded command, so the import and the
    /// follow-up are two commands a script can run (CLI-EQUIVALENCE).
    public struct ImportProtocol: Codable, Sendable, Equatable, Identifiable {
        /// The id of the protocol that runs no operation after the import, the sheet's default.
        public static let standardID = "standard"
        /// The id of the tiled amplicon protocol: no recipe, no duplicate removal, every quality score kept, and Downsample
        /// per Amplicon after the import when its box is ticked.
        public static let tiledAmpliconsID = "tiledAmplicons"
        /// The end of a protocols file's name. The recipe loader skips such a file.
        static let fileSuffix = ".protocols.json"
        /// The one `formatVersion` a protocols file has.
        static let formatVersion = 1

        /// An operation that runs after a good import, as its own recorded `lungfish-cli` command.
        public struct AfterImportOperation: Codable, Sendable, Equatable {
            /// The command's words after `lungfish-cli`, such as `fastq amplicon-downsample`.
            public let command: [String]
            /// True when it runs only once the person chose it in the sheet, as the Downsample per Amplicon box does.
            public let whenChosen: Bool
        }

        struct File: Decodable {
            let formatVersion: Int
            let protocols: [ImportProtocol]
        }

        public let id: String
        /// The popup's item title.
        public let name: String
        public let description: String
        /// Whether a processing recipe may run with the protocol. The tiled protocol and the recipes are either/or.
        public let allowsRecipe: Bool
        /// Whether the import removes duplicate reads, nil when the recipe decides. Tiled amplicons are expected duplicates.
        public let removesDuplicates: Bool?
        /// The binning the import runs, nil when the sheet's Quality Binning decides.
        public let qualityBinning: QualityBinningScheme?
        /// The operations that run after a good import, in order.
        public let afterImport: [AfterImportOperation]
        /// The SHA-256 of the file the protocol was read from.
        public var sourceSHA256: String?

        private enum CodingKeys: String, CodingKey {
            case id, name, description, allowsRecipe, removesDuplicates, qualityBinning, afterImport
        }

        public init(
            id: String, name: String, description: String, allowsRecipe: Bool, removesDuplicates: Bool? = nil,
            qualityBinning: QualityBinningScheme? = nil, afterImport: [AfterImportOperation] = []
        ) {
            self.id = id
            self.name = name
            self.description = description
            self.allowsRecipe = allowsRecipe
            self.removesDuplicates = removesDuplicates
            self.qualityBinning = qualityBinning
            self.afterImport = afterImport
        }

        /// Standard import, which the sheet offers even when no protocols file loads.
        public static let standard = ImportProtocol(
            id: standardID, name: "Standard import",
            description: "Imports the reads with the sheet's settings. A processing recipe may run after the import.",
            allowsRecipe: true
        )

        /// The free bytes a tiled import of `inputFiles` and its Downsample per Amplicon need together, asked once before
        /// the import writes anything. The import's part is the reads stored once, or clumpify's work
        /// (``ClumpifyDiskNeed``) when it optimizes storage. The follow-up's part is the need it asks when it starts
        /// (``StagingScratchNeed``, route `ampliconDownsample`). The sum stops at `Int64.max`.
        public static func tiledImportNeedBytes(inputFiles: [URL], optimizesStorage: Bool) -> Int64 {
            let inputBytes = ClumpifyDiskNeed.inputBytes(of: inputFiles)
            let importNeed = optimizesStorage ? ClumpifyDiskNeed.needBytes(inputBytes: inputBytes) : inputBytes
            return sum(importNeed, StagingScratchNeed.needBytes(inputFiles: inputFiles, route: .ampliconDownsample))
        }

        /// The free bytes a tiled download of one SRA run and its Downsample per Amplicon need together, asked once
        /// before the download starts (lane L4 fix round, BIO F1). `downloadBytes` is the size the archive states for the
        /// run's reads, counted as ``tiledImportNeedBytes(inputFiles:optimizesStorage:)`` counts read files of that size
        /// in gzip that state no text: the import's part on the bytes, the follow-up's on
        /// ``StagingScratchNeed/gzipExpansion`` times them. The sum stops at `Int64.max`.
        public static func tiledDownloadNeedBytes(downloadBytes: Int64, optimizesStorage: Bool) -> Int64 {
            let bytes = max(0, downloadBytes)
            let importNeed = optimizesStorage ? ClumpifyDiskNeed.needBytes(inputBytes: bytes) : bytes
            let (text, overflow) = bytes.multipliedReportingOverflow(by: StagingScratchNeed.gzipExpansion)
            return sum(importNeed, StagingScratchNeed.needBytes(textBytes: overflow ? Int64.max : text, route: .ampliconDownsample))
        }

        /// Refuses a tiled import with downsampling on when the disk that holds `destination` has less free space than
        /// ``tiledImportNeedBytes(inputFiles:optimizesStorage:)``. It throws ``TiledImportRefusal`` and writes nothing. A
        /// volume that does not answer lets the import go ahead with one log line.
        public static func requireFreeSpaceForTiledImport(
            inputFiles: [URL],
            optimizesStorage: Bool,
            destination: URL,
            freeSpace: ClumpifyDiskNeed.FreeSpaceReader = ClumpifyDiskNeed.volumeFreeSpace
        ) throws {
            try require(
                tiledImportNeedBytes(inputFiles: inputFiles, optimizesStorage: optimizesStorage),
                destination: destination, downloads: false, freeSpace: freeSpace)
        }

        /// Refuses a tiled download of one SRA run with downsampling on when the disk that holds `destination` has less
        /// free space than ``tiledDownloadNeedBytes(downloadBytes:optimizesStorage:)``, before anything downloads. It
        /// throws ``TiledImportRefusal`` in the words of a download. A volume that does not answer lets the run go ahead
        /// with one log line.
        public static func requireFreeSpaceForTiledDownload(
            downloadBytes: Int64,
            optimizesStorage: Bool,
            destination: URL,
            freeSpace: ClumpifyDiskNeed.FreeSpaceReader = ClumpifyDiskNeed.volumeFreeSpace
        ) throws {
            try require(
                tiledDownloadNeedBytes(downloadBytes: downloadBytes, optimizesStorage: optimizesStorage),
                destination: destination, downloads: true, freeSpace: freeSpace)
        }

        private static func require(
            _ need: Int64, destination: URL, downloads: Bool, freeSpace: ClumpifyDiskNeed.FreeSpaceReader
        ) throws {
            guard let free = freeSpace(StagingScratchNeed.existingFolder(for: destination)) else {
                importProtocolLogger.warning(
                    "Could not read the free space of the disk that holds \(destination.path, privacy: .public), so the free-disk check before a tiled import is skipped."
                )
                return
            }
            if free < need {
                throw TiledImportRefusal(needBytes: need, freeBytes: free, folder: destination, downloads: downloads)
            }
        }

        private static func sum(_ first: Int64, _ second: Int64) -> Int64 {
            let (total, overflow) = first.addingReportingOverflow(second)
            return overflow ? Int64.max : total
        }

        /// The refusal of a tiled import whose disk has too little room. Its words name the import and the follow-up
        /// together, since the need counts both, and the way out of an import: a project on a disk with more room (lane
        /// L4, UX review SF3). A download of an SRA run says so, since nothing downloads.
        public struct TiledImportRefusal: Error, LocalizedError, Equatable {
            public let needBytes: Int64
            public let freeBytes: Int64
            public let folder: URL
            /// True for an SRA run refused before its download.
            public let downloads: Bool

            public var errorDescription: String? {
                let need = ByteCountFormatter.string(fromByteCount: needBytes, countStyle: .file)
                var free = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
                if free == need { free = "just under " + free }
                if downloads {
                    return "Downloading this run, importing it and downsampling it per amplicon needs about \(need) free, "
                        + "and the disk that holds \(folder.path) has \(free) free, so nothing was downloaded. Free up space "
                        + "on that disk or keep the project on a disk with more room, then download it again."
                }
                return "Importing these reads and downsampling them per amplicon needs about \(need) free, and the disk that "
                    + "holds \(folder.path) has \(free) free, so nothing was imported. Free up space on that disk or keep the "
                    + "project on a disk with more room, then import again."
            }
        }
    }
}

private let importProtocolLogger = Logger(subsystem: LogSubsystem.workflow, category: "ImportProtocol")
