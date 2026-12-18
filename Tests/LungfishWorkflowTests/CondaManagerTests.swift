// CondaManagerTests.swift - Tests for the conda/micromamba plugin system
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow
import LungfishCore
import LungfishTestSupport

/// Tests for CondaManager, CondaPackageInfo, PluginPack, and related types.
///
/// Note: Tests that actually install packages require network access and
/// are marked with XCTSkip guards. The model and configuration tests run
/// without network.
final class CondaManagerTests: XCTestCase {

    // MARK: - CondaPackageInfo Tests

    func testCondaPackageInfoCreation() {
        let pkg = CondaPackageInfo(
            name: "samtools",
            version: "1.23.1",
            channel: "bioconda",
            buildString: "hc612e98_0",
            subdir: "osx-arm64"
        )

        XCTAssertEqual(pkg.name, "samtools")
        XCTAssertEqual(pkg.version, "1.23.1")
        XCTAssertEqual(pkg.channel, "bioconda")
        XCTAssertTrue(pkg.isNativeMacOS)
    }

    func testCondaPackageInfoLinuxOnly() {
        let pkg = CondaPackageInfo(
            name: "pbaa",
            version: "1.0.3",
            channel: "bioconda",
            subdir: "linux-64"
        )

        XCTAssertFalse(pkg.isNativeMacOS, "linux-64 packages should not be native macOS")
    }

    func testCondaPackageInfoNoarchIsNative() {
        let pkg = CondaPackageInfo(
            name: "multiqc",
            version: "1.20",
            channel: "bioconda",
            subdir: "noarch"
        )

        XCTAssertTrue(pkg.isNativeMacOS, "noarch packages should be considered native")
    }

    func testCondaPackageInfoIdentifiable() {
        let pkg1 = CondaPackageInfo(name: "samtools", version: "1.23", channel: "bioconda")
        let pkg2 = CondaPackageInfo(name: "samtools", version: "1.22", channel: "bioconda")

        XCTAssertNotEqual(pkg1.id, pkg2.id, "Different versions should have different IDs")
    }

    func testCondaPackageInfoCodable() throws {
        let original = CondaPackageInfo(
            name: "bwa-mem2",
            version: "2.2.1",
            channel: "bioconda",
            buildString: "h123_0",
            subdir: "osx-arm64",
            license: "MIT",
            description: "Fast sequence mapper",
            sizeBytes: 5_000_000
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CondaPackageInfo.self, from: data)

        XCTAssertEqual(decoded.name, original.name)
        XCTAssertEqual(decoded.version, original.version)
        XCTAssertEqual(decoded.license, "MIT")
        XCTAssertEqual(decoded.sizeBytes, 5_000_000)
    }

    // MARK: - CondaEnvironment Tests

    func testCondaEnvironmentCreation() {
        let env = CondaEnvironment(
            name: "samtools",
            path: URL(fileURLWithPath: "/tmp/test/envs/samtools"),
            packageCount: 18
        )

        XCTAssertEqual(env.id, "samtools")
        XCTAssertEqual(env.name, "samtools")
        XCTAssertEqual(env.packageCount, 18)
    }

    func testCondaEnvironmentHashable() {
        let env1 = CondaEnvironment(name: "a", path: URL(fileURLWithPath: "/a"))
        let env2 = CondaEnvironment(name: "b", path: URL(fileURLWithPath: "/b"))
        let env3 = CondaEnvironment(name: "a", path: URL(fileURLWithPath: "/a"))

        var set = Set<CondaEnvironment>()
        set.insert(env1)
        set.insert(env2)
        set.insert(env3)

        XCTAssertEqual(set.count, 2)
    }

    // MARK: - PluginPack Tests

    func testBuiltInPacksExist() {
        XCTAssertFalse(PluginPack.builtIn.isEmpty)
        XCTAssertEqual(PluginPack.builtIn.count, 20, "Should include the required setup pack plus 19 optional packs")
        XCTAssertEqual(PluginPack.activeOptionalPacks.map(\.id), [
            "read-mapping",
            "pangenomics",
            "full-length-mhc-genotyping",
            "pcr-primer-design",
            "variant-calling",
            "assembly",
            "multiple-sequence-alignment",
            "phylogenetics",
            "metagenomics",
            "rna-seq",
            "single-cell",
        ])
    }

    func testReinstallRemovesExistingEnvironmentBeforeCreate() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let bundledMicromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("bundled-micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let envURL = await manager.environmentURL(named: "bbtools")
        let staleFile = envURL.appendingPathComponent("conda-meta/stale.json")
        try FileManager.default.createDirectory(at: staleFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: staleFile.path, contents: Data("stale".utf8))

        try await manager.reinstall(packages: ["bbmap"], environment: "bbtools")

        XCTAssertFalse(FileManager.default.fileExists(atPath: staleFile.path))
    }

    func testInstallPackageSpecPassesExactSpecThrough() async throws {
        let recorder = try RecordingMicromamba()
        let micromambaURL = recorder.url
        let manager = CondaManager(
            rootPrefix: recorder.root,
            bundledMicromambaProvider: { micromambaURL },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        try await manager.install(
            packageSpec: "bioconda::samtools=1.23.1=hc612e98_0",
            environment: "samtools"
        )

        let installArgs = try XCTUnwrap(recorder.firstInstallArgs())
        XCTAssertTrue(installArgs.contains("bioconda::samtools=1.23.1=hc612e98_0"))
        XCTAssertTrue(installArgs.contains("samtools"))
        XCTAssertTrue(
            installArgs.contains("--override-channels"),
            "managed installs must ignore user-level channels that can change transitive ABIs"
        )
    }

    func testReinstallPackageSpecPassesExactSpecThrough() async throws {
        let recorder = try RecordingMicromamba()
        let micromambaURL = recorder.url
        let manager = CondaManager(
            rootPrefix: recorder.root,
            bundledMicromambaProvider: { micromambaURL },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        try await manager.reinstall(
            packageSpec: "bioconda::fastp=1.3.2=ha1d0559_0",
            environment: "fastp"
        )

        let installArgs = try XCTUnwrap(recorder.firstInstallArgs())
        XCTAssertTrue(installArgs.contains("bioconda::fastp=1.3.2=ha1d0559_0"))
        XCTAssertTrue(installArgs.contains("fastp"))
    }

    func testToolVersionsManifestIncludesMicromamba() throws {
        let manifestURL = Self.toolVersionsManifestURL()
        let data = try Data(contentsOf: manifestURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let tools = json?["tools"] as? [[String: Any]]

        XCTAssertEqual(tools?.count, 1)
        XCTAssertEqual(tools?.first?["name"] as? String, "micromamba")
    }

    func testManagedToolLockLoadsPinnedPackageSpecsFromWorkflowResources() throws {
        let lock = try ManagedToolLock.loadFromBundle()

        XCTAssertEqual(lock.packID, "lungfish-tools")
        XCTAssertEqual(lock.displayName, "Third-Party Tools")
        XCTAssertEqual(lock.version, LungfishAppVersion.short)
        // Pinned on purpose, as the size of the shipped lock: 19 since lane 13.17 added zstd and xz to `tools`.
        XCTAssertEqual(lock.tools.count, 19)
        XCTAssertEqual(lock.managedData.count, 2)

        // Each managed tool's packageSpec must parse as `channel::name=version=build`,
        // and its `version` field must equal the `=version=` component of that spec.
        // This checks structure rather than duplicating the manifest's literal pins here.
        let specPattern = try NSRegularExpression(pattern: #"^(bioconda|conda-forge)::[a-z0-9_.-]+=([0-9][a-zA-Z0-9_.-]*)=[A-Za-z0-9_.]+$"#)
        for tool in lock.tools {
            let spec = tool.packageSpec
            let range = NSRange(spec.startIndex..., in: spec)
            guard let match = specPattern.firstMatch(in: spec, range: range),
                  let versionRange = Range(match.range(at: 2), in: spec) else {
                XCTFail("\(tool.id) packageSpec '\(spec)' does not match channel::name=version=build")
                continue
            }
            XCTAssertEqual(String(spec[versionRange]), tool.version, "\(tool.id) version should match the =version= component of its packageSpec")
        }
        XCTAssertEqual(lock.managedData.map(\.id), ["deacon-panhuman", "deacon-ribokmers"])
        XCTAssertEqual(lock.managedData.map(\.displayName), ["Human Read Removal Data", "Ribosomal RNA Removal Data"])
    }

    func testMicromambaBundledResourceIsResolvable() throws {
        let micromambaURL = Self.micromambaBundledResourceURL()
        let fileManager = FileManager.default

        XCTAssertTrue(fileManager.fileExists(atPath: micromambaURL.path))
        XCTAssertTrue(fileManager.isExecutableFile(atPath: micromambaURL.path))
    }

    func testBundledToolsDirectoryContainsMicromambaAndMetadataOnly() throws {
        let toolsDirectoryURL = Self.bundledToolsDirectoryURL()
        let entries = try FileManager.default.contentsOfDirectory(atPath: toolsDirectoryURL.path).sorted()

        // fastp-known-adapters.fasta is the list a single-read trim names so fastp guesses no adapter (BIO-PROBES-E).
        XCTAssertEqual(entries, ["VERSIONS.txt", "fastp-known-adapters.fasta", "micromamba", "tool-versions.json"])
    }

    private static func toolVersionsManifestURL() -> URL {
        if let bundleURL = Bundle.module.resourceURL?
            .appendingPathComponent("Tools")
            .appendingPathComponent("tool-versions.json"),
           FileManager.default.fileExists(atPath: bundleURL.path)
        {
            return bundleURL
        }

        var candidate = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            let manifestURL = candidate
                .appendingPathComponent("Sources/LungfishWorkflow/Resources/Tools/tool-versions.json")
            if FileManager.default.fileExists(atPath: manifestURL.path) {
                return manifestURL
            }
            candidate = candidate.deletingLastPathComponent()
        }

        fatalError("Cannot locate Sources/LungfishWorkflow/Resources/Tools/tool-versions.json")
    }

    private static func micromambaBundledResourceURL() -> URL {
        if let bundleURL = Bundle.module.resourceURL?
            .appendingPathComponent("Tools")
            .appendingPathComponent("micromamba"),
           FileManager.default.fileExists(atPath: bundleURL.path)
        {
            return bundleURL
        }

        var candidate = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            let resourceURL = candidate
                .appendingPathComponent("Sources/LungfishWorkflow/Resources/Tools/micromamba")
            if FileManager.default.fileExists(atPath: resourceURL.path) {
                return resourceURL
            }
            candidate = candidate.deletingLastPathComponent()
        }

        fatalError("Cannot locate Sources/LungfishWorkflow/Resources/Tools/micromamba")
    }

    private static func bundledToolsDirectoryURL() -> URL {
        if let bundleURL = Bundle.module.resourceURL?
            .appendingPathComponent("Tools"),
           FileManager.default.fileExists(atPath: bundleURL.path)
        {
            return bundleURL
        }

        var candidate = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            let toolsURL = candidate
                .appendingPathComponent("Sources/LungfishWorkflow/Resources/Tools")
            if FileManager.default.fileExists(atPath: toolsURL.path) {
                return toolsURL
            }
            candidate = candidate.deletingLastPathComponent()
        }

        fatalError("Cannot locate Sources/LungfishWorkflow/Resources/Tools")
    }

    func testBuiltInPacksHaveUniqueIDs() {
        let ids = PluginPack.builtIn.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Pack IDs should be unique")
    }

    func testBuiltInPacksHavePackages() {
        for pack in PluginPack.builtIn {
            XCTAssertFalse(pack.packages.isEmpty, "Pack '\(pack.name)' should have packages")
            XCTAssertFalse(pack.name.isEmpty, "Pack should have a name")
            XCTAssertFalse(pack.description.isEmpty, "Pack '\(pack.name)' should have a description")
            XCTAssertFalse(pack.sfSymbol.isEmpty, "Pack '\(pack.name)' should have an SF Symbol")
        }
    }

    func testIlluminaQCPack() {
        let pack = PluginPack.builtIn.first { $0.id == "illumina-qc" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("fastqc"))
        XCTAssertTrue(pack!.packages.contains("multiqc"))
        XCTAssertTrue(pack!.packages.contains("trimmomatic"))
        // fastp moved to the required setup pack and should not appear here
        XCTAssertFalse(pack!.packages.contains("fastp"))
    }

    func testReadMappingPack() {
        let pack = PluginPack.builtIn.first { $0.id == "read-mapping" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("minimap2"))
        XCTAssertTrue(pack!.packages.contains("bwa-mem2"))
        XCTAssertTrue(pack!.packages.contains("bowtie2"))
        XCTAssertFalse(pack!.packages.contains("hisat2"))
    }

    func testMetagenomicsPack() {
        let pack = PluginPack.builtIn.first { $0.id == "metagenomics" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("kraken2"))
        XCTAssertTrue(pack!.packages.contains("bracken"))
        XCTAssertFalse(pack!.packages.contains("metaphlan"))
        XCTAssertFalse(pack!.packages.contains("nextflow"))
        // freyja moved to wastewater-surveillance pack
        XCTAssertFalse(pack!.packages.contains("freyja"))
    }

    func testRequiredSetupPackIncludesDeacon() {
        let pack = PluginPack.requiredSetupPack
        XCTAssertTrue(pack.packages.contains("deacon"))
        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.environment == "deacon" })?.executables,
            ["deacon"]
        )
    }

    func testWastewaterSurveillancePack() {
        let pack = PluginPack.builtIn.first { $0.id == "wastewater-surveillance" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("freyja"))
        XCTAssertTrue(pack!.packages.contains("ivar"))
        XCTAssertTrue(pack!.packages.contains("pangolin"))
        XCTAssertTrue(pack!.packages.contains("nextclade"))
        XCTAssertTrue(pack!.packages.contains("minimap2"))
        XCTAssertFalse(pack!.packages.contains("nextflow"))
        // Should have post-install hooks for freyja update and pangolin update
        XCTAssertEqual(pack!.postInstallHooks.count, 2)
        XCTAssertTrue(pack!.postInstallHooks.contains { $0.environment == "freyja" })
        XCTAssertTrue(pack!.postInstallHooks.contains { $0.environment == "pangolin" })
    }

    func testAmpliconGenotypingPackIsNotBuiltIn() {
        let pack = PluginPack.builtIn.first { $0.id == "amplicon-genotyping" }
        XCTAssertNil(pack)
    }

    func testRNASeqPack() {
        let pack = PluginPack.builtIn.first { $0.id == "rna-seq" }
        XCTAssertNotNil(pack)
        // ADJ-PACK (Q-A3) holds the pack to the two tools the lock pins, so it names no tool a record could not pin.
        XCTAssertEqual(pack?.packages, ["salmon", "gffread"])
        XCTAssertFalse(pack!.packages.contains("star"))
        XCTAssertFalse(pack!.packages.contains("subread"))
        XCTAssertFalse(pack!.packages.contains("stringtie"))
    }

    func testSingleCellPack() throws {
        let pack = try XCTUnwrap(PluginPack.builtIn.first { $0.id == "single-cell" })
        // 5.5 C9 holds the pack to the four packages of the cell map route's environment. STAR and scvi-tools belong
        // to no route that 5.5 ships, so the pack names neither.
        XCTAssertEqual(pack.packages, ["scanpy", "python-igraph", "leidenalg", "umap-learn"])
        XCTAssertFalse(pack.packages.contains("star"))
        XCTAssertFalse(pack.packages.contains("scvi-tools"))
        XCTAssertTrue(pack.isActive)
        XCTAssertEqual(pack.toolRequirements.map(\.id), pack.packages)
        XCTAssertEqual(Set(pack.toolRequirements.map(\.environment)), ["sc-embed"], "one environment holds the route's packages")
        XCTAssertEqual(pack.toolRequirements.map(\.version), ["1.11.5", "1.0.0", "0.12.0", "0.6.0"])
        XCTAssertEqual(
            pack.toolRequirements.map(\.license),
            ["BSD-3-Clause", "GPL-2.0-or-later", "GPL-3.0-or-later", "BSD-3-Clause"])
    }

    /// The installer runs one requirement after another, and a reinstall deletes the environment before each one
    /// (`CondaManager.reinstallPackageSpecs`). So every requirement of the four installs the same bundled lock, and a
    /// reinstall rebuilds the same environment four times, never one package alone.
    func testSingleCellPackRequirementsAllInstallTheBundledLockThatPinsThem() throws {
        let pack = try XCTUnwrap(PluginPack.builtIn.first { $0.id == "single-cell" })
        var resources: Set<String> = []
        for requirement in pack.toolRequirements {
            let lock = try XCTUnwrap(requirement.explicitLock, "\(requirement.id) has no explicit lock")
            XCTAssertEqual(lock.packID, "single-cell")
            XCTAssertEqual(lock.platform, "osx-arm64")
            resources.insert(lock.resource)
            let text = try String(contentsOf: try lock.validatedResourceURL(), encoding: .utf8)
            // `conda-forge::name=version=build` is the file's `/name-version-build.` in the lock's URL column.
            let spec = try XCTUnwrap(requirement.installPackages.first)
            let parts = try XCTUnwrap(spec.components(separatedBy: "::").last).components(separatedBy: "=")
            XCTAssertEqual(parts.count, 3, spec)
            XCTAssertTrue(text.contains("/\(parts[0])-\(parts[1])-\(parts[2])."), "\(spec) is not in \(lock.resource)")
        }
        XCTAssertEqual(resources, ["sc-embed-osx-arm64-explicit.txt"])
    }

    func testAmpliconAnalysisPack() {
        let pack = PluginPack.builtIn.first { $0.id == "amplicon-analysis" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("ivar"))
        XCTAssertTrue(pack!.packages.contains("pangolin"))
        XCTAssertTrue(pack!.packages.contains("nextclade"))
        XCTAssertEqual(pack!.postInstallHooks.count, 1)
    }

    func testGenomeAnnotationPack() {
        let pack = PluginPack.builtIn.first { $0.id == "genome-annotation" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("prokka"))
        XCTAssertTrue(pack!.packages.contains("bakta"))
        XCTAssertTrue(pack!.packages.contains("snpeff"))
        XCTAssertEqual(pack!.postInstallHooks.count, 1)
        XCTAssertTrue(pack!.postInstallHooks[0].environment == "bakta")
    }

    func testDataFormatUtilsPack() {
        let pack = PluginPack.builtIn.first { $0.id == "data-format-utils" }
        XCTAssertNotNil(pack)
        XCTAssertTrue(pack!.packages.contains("bedtools"))
        XCTAssertTrue(pack!.packages.contains("picard"))
    }

    func testOptionalPacksDoNotContainNativeTierOneTools() {
        // These tools are bundled natively and should not appear in optional conda packs.
        let nativeTools = ["samtools", "bcftools", "seqkit", "cutadapt",
                           "pigz", "bgzip", "tabix"]
        for pack in PluginPack.builtIn where !pack.isRequiredBeforeLaunch {
            for tool in nativeTools {
                XCTAssertFalse(pack.packages.contains(tool),
                    "Pack '\(pack.id)' should not contain native tool '\(tool)'")
            }
        }
    }

    func testPostInstallHooksHaveValidStructure() {
        for pack in PluginPack.builtIn {
            for hook in pack.postInstallHooks {
                XCTAssertFalse(hook.description.isEmpty,
                    "Hook in pack '\(pack.id)' should have a description")
                XCTAssertFalse(hook.environment.isEmpty,
                    "Hook in pack '\(pack.id)' should have an environment")
                XCTAssertFalse(hook.command.isEmpty,
                    "Hook in pack '\(pack.id)' should have a command")
                // The hook's environment must be one of the pack's packages
                XCTAssertTrue(pack.packages.contains(hook.environment),
                    "Hook environment '\(hook.environment)' must be a package in pack '\(pack.id)'")
            }
        }
    }

    func testEstimatedSizesAreSet() {
        for pack in PluginPack.builtIn {
            XCTAssertGreaterThan(pack.estimatedSizeMB, 0,
                "Pack '\(pack.id)' should have a non-zero estimated size")
        }
    }

    func testPluginPackCodable() throws {
        let original = PluginPack(
            id: "test-pack",
            name: "Test Pack",
            description: "A test pack",
            sfSymbol: "star",
            packages: ["tool1", "tool2"],
            category: "Testing"
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(PluginPack.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.packages, original.packages)
    }

    // MARK: - CondaManager Configuration Tests

    func testCondaManagerRootPrefix() async {
        let manager = CondaManager.shared
        let rootPrefix = manager.rootPrefix

        let configuredRoot = await ManagedStorageConfigStore.shared.currentCondaRootURL()
        XCTAssertEqual(rootPrefix.standardizedFileURL,
                       configuredRoot.standardizedFileURL,
                       "The shared manager must honor the configured managed storage root")
        XCTAssertFalse(rootPrefix.path.contains("Application Support"),
                       "Root prefix should NOT contain 'Application Support' (spaces break tools)")
    }

    func testCondaManagerMicromambaPath() async {
        let manager = CondaManager.shared
        let path = await manager.micromambaPath

        XCTAssertTrue(path.path.hasSuffix("bin/micromamba"))
    }

    func testCondaManagerDefaultChannels() async {
        let manager = CondaManager.shared
        let channels = await manager.defaultChannels

        XCTAssertEqual(channels, ["conda-forge", "bioconda"])
    }

    func testCondaManagerUsesConfiguredManagedStorageRoot() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(
            "conda-manager-home-\(UUID().uuidString)",
            isDirectory: true
        )
        let configuredRoot = home.appendingPathComponent("custom-storage", isDirectory: true)
        let store = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try store.setActiveRoot(configuredRoot)

        let manager = CondaManager(
            storageConfigStore: store,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let rootPrefix = manager.rootPrefix
        let environmentURL = await manager.environmentURL(named: "sra-tools")

        XCTAssertEqual(rootPrefix.standardizedFileURL.path, configuredRoot.appendingPathComponent("conda").standardizedFileURL.path)
        XCTAssertEqual(
            environmentURL.standardizedFileURL.path,
            configuredRoot
                .appendingPathComponent("conda/envs/sra-tools", isDirectory: true)
                .standardizedFileURL.path
        )
    }

    func testCondaManagerDefaultRootPrefixHonorsEnvironmentOverride() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(
            "conda-manager-env-home-\(UUID().uuidString)",
            isDirectory: true
        )
        let override = home.appendingPathComponent("shared-conda-root", isDirectory: true)

        let rootPrefix = CondaManager.defaultRootPrefix(
            homeDirectory: home,
            environment: ["LUNGFISH_CONDA_ROOT": override.path]
        )

        XCTAssertEqual(rootPrefix.standardizedFileURL.path, override.standardizedFileURL.path)
    }

    func testCondaMutationLockReportsPidAndBlocksUntilReleased() throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let root = sandbox.appendingPathComponent("conda", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let messages = LockedStrings()
        let completed = LockedFlag()

        let held = try CondaRootMutationLock.acquire(root: root, waitMessageWriter: { message in
            XCTFail("First lock acquisition should not wait: \(message)")
        })
        let expectedMessage = "waiting for conda lock held by pid \(getpid())"
        let started = expectation(description: "waiting acquisition started")
        let reported = expectation(description: "waiting acquisition reported the holder")
        reported.assertForOverFulfill = false
        let acquired = expectation(description: "waiting acquisition acquired lock")

        DispatchQueue.global(qos: .userInitiated).async {
            started.fulfill()
            do {
                let waiting = try CondaRootMutationLock.acquire(root: root) { message in
                    messages.append(message)
                    if message.contains(expectedMessage) { reported.fulfill() }
                }
                waiting.release()
                completed.set()
                acquired.fulfill()
            } catch {
                XCTFail("Waiting lock acquisition failed: \(error)")
            }
        }

        // The wait message, not a fixed sleep, shows the second acquisition
        // reached the held lock. The 30 s timeouts leave room for the
        // parallel unit tier and return as soon as the lock moves.
        wait(for: [started, reported], timeout: 30)
        XCTAssertFalse(completed.value, "Waiting lock acquisition should block while the first lock is held")
        XCTAssertTrue(
            messages.snapshot().contains { $0.contains(expectedMessage) },
            "Expected waiting process message with the lock holder pid"
        )

        held.release()
        wait(for: [acquired], timeout: 30)
    }

    func testCondaMutationLockRejectsReadOnlyRoot() throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let root = sandbox.appendingPathComponent("conda", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }

        XCTAssertThrowsError(
            try CondaRootMutationLock.withExclusiveLock(root: root, waitMessageWriter: { _ in })
        ) { error in
            // The words name the root, since a shared `LUNGFISH_CONDA_ROOT` is no longer the account's own folder.
            // They fit a run that prepares a tool as well as an install (CONDA-ROOT-READONLY-RUN-WORDS).
            XCTAssertEqual(
                error.localizedDescription,
                "Lungfish cannot write to the tool folder \(root.standardizedFileURL.path), so it cannot install or "
                    + "prepare a tool there. Ask the admin user to install the tool, or choose a storage location you "
                    + "can write to in Settings."
            )
        }
    }

    /// Installs reach the per-environment lock first (S2a review B-1). On a read-only root it must give the same
    /// refusal as the root lock, naming the conda root and not a lock folder inside it.
    func testEnvironmentMutationTransactionRejectsReadOnlyRootNamingTheRoot() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let root = sandbox.appendingPathComponent("conda", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }

        do {
            _ = try await CondaEnvironmentMutationTransaction.acquire(root: root, environments: ["samtools"])
            XCTFail("An install into a read-only root must be refused")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "Lungfish cannot write to the tool folder \(root.standardizedFileURL.path), so it cannot install or "
                    + "prepare a tool there. Ask the admin user to install the tool, or choose a storage location you "
                    + "can write to in Settings."
            )
        }
    }

    func testNextflowCondaConfig() async {
        let manager = CondaManager.shared
        let config = await manager.nextflowCondaConfig()

        XCTAssertNotNil(config["NXF_CONDA_CACHEDIR"])
        XCTAssertNotNil(config["MAMBA_ROOT_PREFIX"])
        XCTAssertEqual(config["NXF_CONDA_ENABLED"], "true")
    }

    func testNextflowCondaConfigString() async {
        let manager = CondaManager.shared
        let configStr = await manager.nextflowCondaConfigString()

        XCTAssertTrue(configStr.contains("conda {"))
        XCTAssertTrue(configStr.contains("enabled = true"))
        XCTAssertTrue(configStr.contains("useMicromamba = true"))
        XCTAssertTrue(configStr.contains("cacheDir"))
        XCTAssertTrue(configStr.contains("channels = ['conda-forge', 'bioconda']"))
        XCTAssertTrue(configStr.contains("createOptions = '--override-channels'"))
        XCTAssertTrue(configStr.contains("MAMBA_ROOT_PREFIX"))
    }

    // MARK: - CondaError Tests

    func testCondaErrorDescriptions() {
        let errors: [CondaError] = [
            .micromambaNotFound,
            .micromambaDownloadFailed("timeout"),
            .environmentCreationFailed("conflict"),
            .environmentNotFound("test-env"),
            .packageInstallFailed("network"),
            .packageNotFound("nonexistent"),
            .toolNotFound(tool: "samtools", environment: "test"),
            .executionFailed(tool: "bwa", exitCode: 1, stderr: "error"),
            .linuxOnlyPackage("linux-only-tool"),
            .networkError("timeout"),
            .diskSpaceError("insufficient"),
            .timeout(tool: "kraken2", seconds: 3600),
        ]

        for error in errors {
            XCTAssertNotNil(error.errorDescription, "Error \(error) should have a description")
            XCTAssertFalse(error.errorDescription!.isEmpty)
        }
    }

    func testTimeoutErrorDescription() {
        let error = CondaError.timeout(tool: "kraken2", seconds: 60)
        XCTAssertEqual(
            error.errorDescription,
            "Tool 'kraken2' was stopped after 60 seconds by its time limit. If you started the run with --time-limit, run it again without that option or with a longer time. Otherwise report this so the limit can be lifted."
        )
    }

    func testMicromambaNotFoundErrorDescription() {
        XCTAssertEqual(
            CondaError.micromambaNotFound.errorDescription,
            "Micromamba binary not found in the bundled resources."
        )
    }

    func testEnsureMicromambaCopiesBundledBinaryWhenMissing() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let bundledMicromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("bundled-micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let installedPath = try await manager.ensureMicromamba()
        let expectedPath = await manager.micromambaPath
        let installedContents = try readRepositorySource(installedPath)
        let installedVersion = try await readMicromambaVersion(at: installedPath)
        let permissions = try FileManager.default.attributesOfItem(atPath: installedPath.path)[.posixPermissions] as? NSNumber

        XCTAssertEqual(installedPath, expectedPath)
        XCTAssertEqual(installedVersion, "2.0.5-0")
        XCTAssertTrue(installedContents.contains("2.0.5-0"))
        XCTAssertEqual(permissions?.intValue, 0o755)
    }

    func testEnsureMicromambaReplacesInstalledBinaryWhenBundledVersionChanges() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        let bundledMicromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("bundled-micromamba"),
            version: "2.0.5-0"
        )
        let installedMicromamba = try makeFakeMicromamba(
            at: rootPrefix.appendingPathComponent("bin/micromamba"),
            version: "2.0.4"
        )
        let oldContents = try readRepositorySource(installedMicromamba)

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let installedPath = try await manager.ensureMicromamba()
        let newContents = try readRepositorySource(installedPath)
        let installedVersion = try await readMicromambaVersion(at: installedPath)

        XCTAssertEqual(installedVersion, "2.0.5-0")
        XCTAssertNotEqual(newContents, oldContents)
        XCTAssertTrue(newContents.contains("2.0.5-0"))
    }

    // MARK: - Micromamba bootstrap must never replace a working binary with a dead one

    /// Regression for 2026-08-22: a debug build shipped a micromamba whose code
    /// signature had been invalidated, so macOS SIGKILLed it. `ensureMicromamba`
    /// could not read its version, fell back to the lock string ("2.9.0-0"),
    /// saw a "mismatch" against the installed "2.9.0", and copied the dead
    /// binary over the user's working one. Every later micromamba call failed
    /// with the bare "Failed to install package: ".
    func testEnsureMicromambaKeepsWorkingInstalledBinaryWhenBundledCannotRun() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        let deadBundled = try makeSignalKilledMicromamba(at: sandbox.appendingPathComponent("bundled-micromamba"))
        let installedMicromamba = try makeFakeMicromamba(
            at: rootPrefix.appendingPathComponent("bin/micromamba"),
            version: "2.9.0"
        )
        let oldContents = try readRepositorySource(installedMicromamba)

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { deadBundled },
            bundledMicromambaVersionProvider: { "2.9.0-0" }
        )

        let installedPath = try await manager.ensureMicromamba()
        let newContents = try readRepositorySource(installedPath)

        XCTAssertEqual(installedPath, installedMicromamba)
        XCTAssertEqual(newContents, oldContents, "a working installed micromamba must not be replaced by a bundled one that cannot run")
        let reportedVersion = try await readMicromambaVersion(at: installedPath)
        XCTAssertEqual(reportedVersion, "2.9.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installedPath.appendingPathExtension("previous").path))
    }

    func testEnsureMicromambaThrowsWhenBundledCannotRunAndNothingIsInstalled() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let deadBundled = try makeSignalKilledMicromamba(at: sandbox.appendingPathComponent("bundled-micromamba"))
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { deadBundled },
            bundledMicromambaVersionProvider: { "2.9.0-0" }
        )

        do {
            _ = try await manager.ensureMicromamba()
            XCTFail("expected micromambaUnusable")
        } catch let error as CondaError {
            guard case .micromambaUnusable(_, let reason) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(reason.contains("does not run"), reason)
        }
        let installedPath = await manager.micromambaPath
        XCTAssertFalse(FileManager.default.fileExists(atPath: installedPath.path), "no dead binary may be left behind")
    }

    func testMicromambaVersionsMatchIgnoresCondaBuildSuffix() {
        XCTAssertTrue(CondaManager.micromambaVersionsMatch("2.9.0", "2.9.0-0"))
        XCTAssertTrue(CondaManager.micromambaVersionsMatch("2.9.0-0", "2.9.0\n"))
        XCTAssertFalse(CondaManager.micromambaVersionsMatch("2.8.0", "2.9.0-0"))
        XCTAssertFalse(CondaManager.micromambaVersionsMatch("", ""))
    }

    func testMicromambaFailureMessageNamesCommandSignalAndHintWhenThereIsNoOutput() {
        let message = CondaManager.micromambaFailureMessage(
            executable: URL(fileURLWithPath: "/root/bin/micromamba"),
            arguments: ["env", "list"],
            status: 9,
            reason: .uncaughtSignal,
            stdout: "",
            stderr: ""
        )
        XCTAssertTrue(message.contains("killed by signal 9"), message)
        XCTAssertTrue(message.contains("/root/bin/micromamba env list"), message)
        XCTAssertTrue(message.contains("no output was produced"), message)
        XCTAssertTrue(message.contains("code signature"), message)

        let plain = CondaManager.micromambaFailureMessage(
            executable: URL(fileURLWithPath: "/root/bin/micromamba"),
            arguments: ["install", "-n", "bracken", "--yes", "x"],
            status: 1,
            reason: .exit,
            stdout: "",
            stderr: "error: package not found"
        )
        XCTAssertTrue(plain.contains("exited with status 1"), plain)
        XCTAssertTrue(plain.contains("output: error: package not found"), plain)
        XCTAssertFalse(plain.contains("code signature"), plain)
        XCTAssertEqual(
            CondaError.packageInstallFailed(plain).errorDescription,
            "Failed to install package: \(plain)"
        )
    }

    // MARK: - Micromamba fallback to an already-installed binary

    /// The bundled micromamba lives inside the app bundle, so it is absent in
    /// any context that is not a running app: `swift test`, the CLI, and the
    /// toolset-conformance CI job. Throwing there ignored a perfectly good
    /// micromamba already installed at <rootPrefix>/bin/micromamba, which is
    /// what made ClassificationPipelineIntegrationTests fail under
    /// LUNGFISH_REQUIRE_TOOLS=1 on a machine that had micromamba installed.
    func testEnsureMicromambaUsesInstalledBinaryWhenBundledIsUnavailable() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        let installedMicromamba = try makeFakeMicromamba(
            at: rootPrefix.appendingPathComponent("bin/micromamba"),
            version: "2.0.4"
        )
        let installedContents = try readRepositorySource(installedMicromamba)

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let resolvedPath = try await manager.ensureMicromamba()
        let expectedPath = await manager.micromambaPath

        XCTAssertEqual(resolvedPath, expectedPath)
        let resolvedVersion = try await readMicromambaVersion(at: resolvedPath)
        XCTAssertEqual(resolvedVersion, "2.0.4")
        // The installed binary is used as-is, never replaced, since there is
        // no bundled copy to replace it with.
        XCTAssertEqual(try readRepositorySource(resolvedPath), installedContents)

        let permissions = try FileManager.default
            .attributesOfItem(atPath: resolvedPath.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o755)
    }

    /// A bundled path that is provided but does not exist on disk takes the
    /// same fallback: what matters is whether a usable binary is reachable.
    func testEnsureMicromambaUsesInstalledBinaryWhenBundledPathIsMissing() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        _ = try makeFakeMicromamba(
            at: rootPrefix.appendingPathComponent("bin/micromamba"),
            version: "2.0.4"
        )
        let missingBundled = sandbox.appendingPathComponent("does-not-exist/micromamba")

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { missingBundled },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let resolvedPath = try await manager.ensureMicromamba()
        let resolvedVersion = try await readMicromambaVersion(at: resolvedPath)
        XCTAssertEqual(resolvedVersion, "2.0.4")
    }

    /// Neither bundled nor installed: still the original error, so a genuinely
    /// unprovisioned machine is reported rather than silently proceeding.
    func testEnsureMicromambaThrowsWhenNeitherBundledNorInstalledExists() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        do {
            _ = try await manager.ensureMicromamba()
            XCTFail("expected micromambaNotFound when no micromamba is reachable")
        } catch let error as CondaError {
            guard case .micromambaNotFound = error else {
                return XCTFail("expected micromambaNotFound, got \(error)")
            }
        }
    }

    /// An installed file that cannot report a version is not a usable
    /// fallback, so it must not be silently accepted.
    func testEnsureMicromambaThrowsWhenInstalledBinaryIsUnusableAndBundledIsUnavailable() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        let binDir = rootPrefix.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        // Not an executable program: exec will fail, so no version is readable.
        try Data("not a real binary".utf8)
            .write(to: binDir.appendingPathComponent("micromamba"))

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        do {
            _ = try await manager.ensureMicromamba()
            XCTFail("expected micromambaNotFound for an unusable installed binary")
        } catch let error as CondaError {
            guard case .micromambaNotFound = error else {
                return XCTFail("expected micromambaNotFound, got \(error)")
            }
        }
    }

    /// The bundled binary still wins when it is available: the fallback must
    /// not change the normal app path, where a version bump replaces the
    /// installed copy.
    func testBundledBinaryStillReplacesInstalledCopyWhenAvailable() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let rootPrefix = sandbox.appendingPathComponent("conda")
        let bundledMicromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("bundled-micromamba"),
            version: "2.0.5-0"
        )
        _ = try makeFakeMicromamba(
            at: rootPrefix.appendingPathComponent("bin/micromamba"),
            version: "2.0.4"
        )

        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let resolvedPath = try await manager.ensureMicromamba()
        let resolvedVersion = try await readMicromambaVersion(at: resolvedPath)
        XCTAssertEqual(resolvedVersion, "2.0.5-0")
    }

    // MARK: - Integration Tests (require network)

    func testListEnvironments() async throws {
        let manager = CondaManager.shared
        // This should not throw even if no environments exist
        let envs = try await manager.listEnvironments()
        XCTAssertGreaterThanOrEqual(envs.count, 0)
    }

    // MARK: - Concurrent Pipe Reading Tests

    /// Verifies that runTool does not deadlock when the subprocess produces
    /// more than 64 KB of output on stdout. The old implementation called
    /// `waitUntilExit()` before reading pipes, which deadlocked because the
    /// OS pipe buffer (64 KB) filled up and the child process blocked on
    /// write, never exiting.
    ///
    /// Uses `/bin/dd` to generate exactly 128 KB of zero bytes, which is
    /// double the pipe buffer size. If the implementation reads pipes
    /// concurrently, this completes in well under the timeout.
    func testRunToolDoesNotDeadlockWithLargeOutput() async throws {
        // We bypass micromamba by directly testing the pattern with a known
        // system command. Since runTool requires an environment, we instead
        // test the same continuation+readabilityHandler pattern directly
        // using /bin/dd which produces >64KB output.
        let result = try await runProcessWithConcurrentPipes(
            executablePath: "/bin/dd",
            arguments: ["if=/dev/zero", "bs=1024", "count=128"],
            timeout: 10
        )

        // dd writes 128 * 1024 = 131072 bytes of zeros to stdout.
        // stderr will contain the dd summary line.
        XCTAssertEqual(result.exitCode, 0, "dd should exit cleanly")
        XCTAssertEqual(result.stdoutData.count, 131_072,
                       "Should have received exactly 128 KB of stdout data")
        XCTAssertFalse(result.stderr.isEmpty,
                       "dd should write a summary to stderr")
    }

    /// Verifies that the timeout mechanism works: a long-running process
    /// is terminated when the timeout expires.
    func testRunToolTimeout() async throws {
        // Use `sleep 60` which will be killed by our 1-second timeout.
        do {
            _ = try await runProcessWithConcurrentPipes(
                executablePath: "/bin/sleep",
                arguments: ["60"],
                timeout: 1
            )
            XCTFail("Should have thrown a timeout error")
        } catch {
            // Verify we got a timeout-related termination (SIGTERM = 15).
            // The process was killed, so we expect a non-zero exit.
            let nsError = error as NSError
            XCTAssertTrue(
                nsError.localizedDescription.contains("timed out")
                || nsError.domain == "ProcessTimeout",
                "Error should indicate timeout, got: \(error)"
            )
        }
    }

    /// Verifies that concurrent pipe reading handles mixed stdout/stderr
    /// output correctly without data corruption.
    func testRunToolConcurrentPipeReading() async throws {
        // Use a shell command that writes to both stdout and stderr
        // in an interleaved pattern. We use /bin/sh to run a script
        // that echoes numbered lines to both streams.
        let script = """
        i=0; while [ $i -lt 500 ]; do echo "stdout-line-$i"; echo "stderr-line-$i" >&2; i=$((i+1)); done
        """

        let result = try await runProcessWithConcurrentPipes(
            executablePath: "/bin/sh",
            arguments: ["-c", script],
            timeout: 10
        )

        XCTAssertEqual(result.exitCode, 0)

        let stdoutLines = result.stdout.split(separator: "\n")
        let stderrLines = result.stderr.split(separator: "\n")

        XCTAssertEqual(stdoutLines.count, 500,
                       "Should have 500 stdout lines, got \(stdoutLines.count)")
        XCTAssertEqual(stderrLines.count, 500,
                       "Should have 500 stderr lines, got \(stderrLines.count)")

        // Verify ordering is preserved within each stream.
        for i in 0..<500 {
            XCTAssertEqual(String(stdoutLines[i]), "stdout-line-\(i)")
            XCTAssertEqual(String(stderrLines[i]), "stderr-line-\(i)")
        }
    }

    func testRunToolPreservesHomeDirectoryForManagedLaunchers() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let bundledMicromamba = sandbox.appendingPathComponent("bundled-micromamba")
        try FileManager.default.createDirectory(
            at: bundledMicromamba.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "2.0.5-0"
                exit 0
                ;;
            run)
                printf '%s' "${HOME:-}"
                exit 0
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: bundledMicromamba, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: bundledMicromamba.path
        )

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let result = try await manager.runTool(
            name: "nextflow",
            arguments: ["-version"],
            environment: "nextflow"
        )

        XCTAssertEqual(
            result.stdout,
            FileManager.default.homeDirectoryForCurrentUser.path
        )
    }

    /// `runTool`'s termination handler used to read the accumulated
    /// stdout/stderr buffers 100ms after the process exited, on the theory
    /// that any in-flight `readabilityHandler` callback would have finished
    /// by then. That is a race, not a guarantee, and output still sitting in
    /// the pipe past the delay was silently dropped. This drives a fake
    /// micromamba that writes more than the ~64 KB kernel pipe buffer to
    /// stdout and exits immediately, and asserts `runTool` returns every
    /// byte -- proving the fix waits for real EOF rather than a timer.
    func testRunToolReturnsFullStdoutPastPipeBufferSizeOnFastExit() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let bundledMicromamba = sandbox.appendingPathComponent("bundled-micromamba")
        try FileManager.default.createDirectory(
            at: bundledMicromamba.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        // 200,000 bytes: well past the ~64 KB kernel pipe buffer, so the
        // parent must keep draining while the child is still writing, and the
        // child exits immediately after its last write with nothing left to
        // "settle" during any grace period.
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "2.0.5-0"
                exit 0
                ;;
            run)
                yes "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcd" | head -c 200000
                exit 0
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: bundledMicromamba, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: bundledMicromamba.path
        )

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for _ in 0..<20 {
            let result = try await manager.runTool(
                name: "bigoutput",
                environment: "bigoutput"
            )
            XCTAssertEqual(result.stdout.utf8.count, 200_000)
        }
    }

    func testRunToolCancellationTerminatesMicromambaProcessTree() async throws {
        let sandbox = try makeMicromambaSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let readyURL = sandbox.appendingPathComponent("ready")
        let rootPIDURL = sandbox.appendingPathComponent("root.pid")
        let childPIDURL = sandbox.appendingPathComponent("child.pid")
        let bundledMicromamba = sandbox.appendingPathComponent("bundled-micromamba")
        try FileManager.default.createDirectory(
            at: bundledMicromamba.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "2.0.5-0"
                exit 0
                ;;
            run)
                echo $$ > '\(rootPIDURL.path)'
                /bin/sh -c 'trap "" TERM HUP; sleep 120 & wait' &
                child=$!
                echo "$child" > '\(childPIDURL.path)'
                touch '\(readyURL.path)'
                wait "$child"
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: bundledMicromamba, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: bundledMicromamba.path
        )

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let task = Task {
            try await manager.runTool(
                name: "long-tool",
                environment: "long-env",
                timeout: 30
            )
        }

        try await waitForFile(readyURL)
        let rootPID = try readPID(rootPIDURL)
        let childPID = try readPID(childPIDURL)
        defer {
            ProcessTreeTerminator.terminate(rootPID: rootPID, gracePeriod: 0)
            ProcessTreeTerminator.terminate(rootPID: childPID, gracePeriod: 0)
        }

        let start = Date()
        task.cancel()
        let result = await task.result
        let cancelElapsed = Date().timeIntervalSince(start)

        guard case .failure(let error) = result else {
            return XCTFail("Expected cancellation to throw")
        }
        XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        // The child sleeps 120 s, so the bound shows cancellation did not wait
        // for it and leaves room for the parallel unit tier.
        XCTAssertLessThan(cancelElapsed, 30, "CondaManager cancellation should not wait for the child process to finish naturally")
        try await waitForProcessExit(pid: childPID)
    }

    // MARK: - runTool on ToolProcess (R7, Phase 2.2 lane 2B)

    /// A fake micromamba whose `run` executes `runBody`, on a CondaManager
    /// rooted in a fresh sandbox.
    private func makeScriptedRunManager(runBody: String) async throws -> (manager: CondaManager, sandbox: URL) {
        let sandbox = try makeMicromambaSandbox()
        let bundledMicromamba = sandbox.appendingPathComponent("bundled-micromamba")
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "2.0.5-0"
                exit 0
                ;;
            run)
        \(runBody)
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: bundledMicromamba, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundledMicromamba.path)
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { bundledMicromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()
        return (manager, sandbox)
    }

    /// A child that inherits micromamba's stdout and outlives it used to hang
    /// runTool forever. ToolProcess bounds the wait, stops the child and
    /// reports the output as incomplete, which runTool turns into an error.
    func testRunToolThrowsWhenAChildKeepsOutputOpenAfterMicromambaExits() async throws {
        let childPIDURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lingering-child-\(UUID().uuidString).pid")
        defer { try? FileManager.default.removeItem(at: childPIDURL) }
        let (manager, sandbox) = try await makeScriptedRunManager(runBody: """
                sleep 60 &
                echo "$!" > '\(childPIDURL.path)'
                echo "finished"
                exit 0
        """)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let start = Date()
        do {
            _ = try await manager.runTool(name: "lingering", environment: "lingering-env", timeout: 120)
            XCTFail("Expected incomplete output to throw")
        } catch CondaError.executionFailed(let tool, let exitCode, let stderr) {
            XCTAssertEqual(tool, "lingering")
            XCTAssertEqual(exitCode, 0)
            XCTAssertTrue(
                stderr.hasPrefix("The output of lingering is incomplete because a child process kept it open after lingering exited, so LGE stopped it."),
                stderr
            )
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 30, "runTool must not wait for the lingering child")

        let childPID = try readPID(childPIDURL)
        defer { ProcessTreeTerminator.terminate(rootPID: childPID, gracePeriod: 0) }
        try await waitForProcessExit(pid: childPID)
    }

    /// More than 64 KB on both streams at once, with blank lines, reaches the
    /// result and both line handlers in full.
    func testRunToolDrainsMoreThan64KBOnBothStreamsAndDeliversEveryLine() async throws {
        let (manager, sandbox) = try await makeScriptedRunManager(runBody: """
                i=0
                while [ $i -lt 3000 ]; do
                    echo "stdout-line-$i-abcdefghijklmnopqrstuvwxyz"
                    echo "stderr-line-$i-abcdefghijklmnopqrstuvwxyz" >&2
                    i=$((i+1))
                done
                printf 'a\\n\\nb\\n'
                printf 'c\\n\\nd\\n' >&2
                exit 0
        """)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let stdoutLines = LockedStrings()
        let stderrLines = LockedStrings()
        let result = try await manager.runTool(
            name: "chatty",
            environment: "chatty-env",
            stdoutHandler: { stdoutLines.append($0) },
            stderrHandler: { stderrLines.append($0) }
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertGreaterThan(result.stdout.utf8.count, 64 * 1024)
        XCTAssertGreaterThan(result.stderr.utf8.count, 64 * 1024)
        let expectedStdout = (0..<3000).map { "stdout-line-\($0)-abcdefghijklmnopqrstuvwxyz" } + ["a", "", "b"]
        let expectedStderr = (0..<3000).map { "stderr-line-\($0)-abcdefghijklmnopqrstuvwxyz" } + ["c", "", "d"]
        XCTAssertEqual(stdoutLines.snapshot(), expectedStdout)
        XCTAssertEqual(stderrLines.snapshot(), expectedStderr)
        XCTAssertEqual(result.stdout, expectedStdout.joined(separator: "\n") + "\n")
        XCTAssertEqual(result.stderr, expectedStderr.joined(separator: "\n") + "\n")
    }

    /// ToolProcess reports LGE's own timeouts, so micromamba ended by an
    /// uncaught SIGTERM from outside LGE is an execution failure that names
    /// the signal, no longer a timeout (Phase 2.2 lane 5A).
    func testRunToolReportsAnUncaughtSIGTERMAsAFailureNamingTheSignal() async throws {
        let (manager, sandbox) = try await makeScriptedRunManager(runBody: """
                echo "before the signal" >&2
                kill -TERM $$
                sleep 5
        """)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        do {
            _ = try await manager.runTool(name: "terminated", environment: "terminated-env", timeout: 42)
            XCTFail("Expected SIGTERM to throw")
        } catch CondaError.executionFailed(let tool, let exitCode, let stderr) {
            XCTAssertEqual(tool, "terminated")
            XCTAssertEqual(exitCode, SIGTERM)
            XCTAssertTrue(stderr.hasPrefix("terminated was ended by signal 15 (SIGTERM) from outside LGE."), stderr)
            XCTAssertTrue(stderr.hasSuffix("\nbefore the signal\n"), stderr)
        }
    }

    func testRunToolTimeoutStopsMicromambaAndThrowsCondaTimeout() async throws {
        let (manager, sandbox) = try await makeScriptedRunManager(runBody: """
                sleep 60
        """)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let start = Date()
        do {
            _ = try await manager.runTool(name: "slow", environment: "slow-env", timeout: 0.5)
            XCTFail("Expected a timeout")
        } catch CondaError.timeout(let tool, let seconds) {
            XCTAssertEqual(tool, "slow")
            XCTAssertEqual(seconds, 0.5)
        }
        // Well short of the 60 s sleep, with room for the parallel unit tier.
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
    }

    func testRunToolReturnsNonzeroExitWithOutput() async throws {
        let (manager, sandbox) = try await makeScriptedRunManager(runBody: """
                echo "partial"
                echo "bad input" >&2
                exit 3
        """)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let result = try await manager.runTool(name: "failing", environment: "failing-env")
        XCTAssertEqual(result.exitCode, 3)
        XCTAssertEqual(result.stdout, "partial\n")
        XCTAssertEqual(result.stderr, "bad input\n")
    }

    // MARK: - Private Test Helper

    /// Result from running a process with concurrent pipe reading.
    private struct ProcessResult {
        let stdout: String
        let stderr: String
        let stdoutData: Data
        let exitCode: Int32
    }

    /// Runs a process using the same continuation + readabilityHandler pattern
    /// as the fixed CondaManager.runTool / runMicromamba methods.
    ///
    /// This helper allows testing the pipe-reading and timeout logic without
    /// requiring micromamba to be installed.
    private func runProcessWithConcurrentPipes(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        struct ProcessTimeoutError: Error, LocalizedError {
            let tool: String
            let seconds: TimeInterval
            var errorDescription: String? {
                "Process '\(tool)' timed out after \(Int(seconds)) seconds"
            }
            var domain: String { "ProcessTimeout" }
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            nonisolated(unsafe) let stdoutBuffer = NSMutableData()
            nonisolated(unsafe) let stderrBuffer = NSMutableData()
            nonisolated(unsafe) var continuationResumed = false
            // Each pipe leaves the group when it reaches end of file, so the
            // result waits for the whole output, not a fixed delay that the
            // parallel unit tier can outlast.
            let drained = DispatchGroup()
            drained.enter()
            drained.enter()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    drained.leave()
                } else {
                    stdoutBuffer.append(data)
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    drained.leave()
                } else {
                    stderrBuffer.append(data)
                }
            }

            let toolName = URL(fileURLWithPath: executablePath).lastPathComponent
            nonisolated(unsafe) let timeoutItem = DispatchWorkItem { [weak process] in
                guard let process, process.isRunning else { return }
                process.terminate()
            }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout,
                execute: timeoutItem
            )

            process.terminationHandler = { terminatedProcess in
                timeoutItem.cancel()

                drained.notify(queue: .global()) {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    guard !continuationResumed else { return }
                    continuationResumed = true

                    let stdout = String(data: stdoutBuffer as Data, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrBuffer as Data, encoding: .utf8) ?? ""

                    if terminatedProcess.terminationReason == .uncaughtSignal
                        && (terminatedProcess.terminationStatus == 15
                            || terminatedProcess.terminationStatus == 143) {
                        continuation.resume(
                            throwing: ProcessTimeoutError(tool: toolName, seconds: timeout)
                        )
                    } else {
                        continuation.resume(
                            returning: ProcessResult(
                                stdout: stdout,
                                stderr: stderr,
                                stdoutData: stdoutBuffer as Data,
                                exitCode: terminatedProcess.terminationStatus
                            )
                        )
                    }
                }
            }

            do {
                try process.run()
            } catch {
                timeoutItem.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                guard !continuationResumed else { return }
                continuationResumed = true
                continuation.resume(throwing: error)
            }
        }
    }

    private func makeMicromambaSandbox() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A "micromamba" that dies by SIGKILL on every invocation, the way a
    /// binary with an invalid code signature does on macOS.
    private func makeSignalKilledMicromamba(at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        kill -9 $$
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    private func makeFakeMicromamba(at url: URL, version: String) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "\(version)"
                exit 0
                ;;
            create|install)
                while [ "$#" -gt 0 ]; do
                    case "$1" in
                        -n)
                            shift
                            env_name="$1"
                            ;;
                    esac
                    shift
                done
                if [ -z "$MAMBA_ROOT_PREFIX" ] || [ -z "$env_name" ]; then
                    echo "missing root prefix or env name" >&2
                    exit 1
                fi
                mkdir -p "$MAMBA_ROOT_PREFIX/envs/$env_name/bin"
                mkdir -p "$MAMBA_ROOT_PREFIX/envs/$env_name/conda-meta"
                exit 0
                ;;
            remove)
                exit 0
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private final class RecordingMicromamba {
        let root: URL
        let url: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            url = root.appendingPathComponent("micromamba")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let script = """
            #!/bin/sh
            if [ "$1" = "--version" ]; then
                echo "2.0.5-0"
                exit 0
            fi
            printf '%s\n' "$*" >> "$MAMBA_ROOT_PREFIX/install-log.txt"
            exit 0
            """
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        func firstInstallArgs() -> [String]? {
            let logURL = root.appendingPathComponent("install-log.txt")
            guard let data = try? Data(contentsOf: logURL) else { return nil }
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            return lines.first?.split(separator: " ").map(String.init)
        }
    }

    /// The 30 s timeouts of this and waitForProcessExit leave room for the
    /// parallel unit tier, and both return as soon as their condition holds.
    private func waitForFile(_ url: URL, timeout: TimeInterval = 30) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: url.path) {
                return
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Timed out waiting for \(url.path)")
        throw CocoaError(.fileReadNoSuchFile)
    }

    private func waitForProcessExit(pid: Int32, timeout: TimeInterval = 30) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !ProcessTreeTerminator.processExists(pid: pid) {
                return
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Process \(pid) was still running after cancellation")
    }

    private func readPID(_ url: URL) throws -> Int32 {
        let text = try readRepositorySource(url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return try XCTUnwrap(Int32(text), "Expected pid in \(url.path)")
    }

    private final class LockedStrings: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []

        func append(_ value: String) {
            lock.lock()
            values.append(value)
            lock.unlock()
        }

        func snapshot() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var storedValue = false

        var value: Bool {
            lock.lock()
            defer { lock.unlock() }
            return storedValue
        }

        func set() {
            lock.lock()
            storedValue = true
            lock.unlock()
        }
    }

    private func readMicromambaVersion(at url: URL) async throws -> String {
        let process = Process()
        process.executableURL = url
        process.arguments = ["--version"]

        let output = Pipe()
        process.standardOutput = output

        try process.run()
        process.waitUntilExit()

        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
