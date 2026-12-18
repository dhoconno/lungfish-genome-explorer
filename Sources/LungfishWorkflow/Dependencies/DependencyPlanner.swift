// DependencyPlanner.swift - Pure manifest-vs-machine diff
// Copyright (c) 2025 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Everything the planner needs to know about this machine.
///
/// The planner performs no IO: callers gather disk and registry state first and hand it over
/// as a snapshot, which keeps the diffing policy synchronous, deterministic, and testable.
public struct DependencyPlannerInputs: Sendable {
    public let manifest: ManagedToolLock
    public let receipt: DependencyReceipt
    /// Environment name -> packages read from its `conda-meta`. An empty array means the
    /// environment directory exists but carries no readable metadata.
    public let installedEnvironments: [String: [CondaMetaPackage]]
    /// Optional packs the user has installed; pack tools for other packs are not planned.
    public let installedPackIDs: Set<String>
    /// Every environment name the app itself knows about beyond this manifest (all
    /// `PluginPack.builtIn` package/requirement environments). Named here so an environment
    /// another Lungfish feature owns is never mistaken for a stale leftover.
    public let knownEnvironmentNames: Set<String>
    /// `DatabaseRegistry`-managed databases: id -> installed version. Installed entries only.
    public let registryDatabaseVersions: [String: String]
    /// Metagenomics catalog databases: catalog id -> installed version. Ready entries only.
    public let metagenomicsDatabaseVersions: [String: String]
    public let installedMicromambaVersion: String?
    /// Download-size estimate per environment, used for the plan's progress budget.
    public let estimatedEnvBytes: @Sendable (String) -> Int64
    /// Whether `bin/<executable>` exists and is executable inside the named environment.
    ///
    /// Consulted only for entries that opted into `preserveExistingInstall`: preserving an
    /// environment whose declared executables are gone would strand the user with a broken
    /// tool the app has promised never to repair. The default answers false, so a caller that
    /// does not wire this up never preserves anything.
    public let environmentExecutableExists: @Sendable (_ environment: String, _ executable: String) -> Bool
    /// Environment name -> every package its explicit lock installs
    /// (``ManagedToolLock/explicitLockPackages()``). An environment listed here is current only
    /// when its `conda-meta` holds exactly these packages, not merely the pinned one.
    public let explicitLockPackages: [String: [LockedCondaPackage]]

    public init(
        manifest: ManagedToolLock,
        receipt: DependencyReceipt,
        installedEnvironments: [String: [CondaMetaPackage]],
        installedPackIDs: Set<String>,
        registryDatabaseVersions: [String: String],
        metagenomicsDatabaseVersions: [String: String],
        installedMicromambaVersion: String?,
        estimatedEnvBytes: @escaping @Sendable (String) -> Int64 = { _ in 150 * 1_048_576 },
        knownEnvironmentNames: Set<String> = [],
        environmentExecutableExists: @escaping @Sendable (String, String) -> Bool = { _, _ in false },
        explicitLockPackages: [String: [LockedCondaPackage]] = [:]
    ) {
        self.manifest = manifest
        self.receipt = receipt
        self.installedEnvironments = installedEnvironments
        self.installedPackIDs = installedPackIDs
        self.knownEnvironmentNames = knownEnvironmentNames
        self.registryDatabaseVersions = registryDatabaseVersions
        self.metagenomicsDatabaseVersions = metagenomicsDatabaseVersions
        self.installedMicromambaVersion = installedMicromambaVersion
        self.estimatedEnvBytes = estimatedEnvBytes
        self.environmentExecutableExists = environmentExecutableExists
        self.explicitLockPackages = explicitLockPackages
    }
}

/// Diffs the dependency manifest against a snapshot of this machine, producing a
/// `ReconciliationPlan`. Pure: same inputs always yield the same plan, and output arrays are
/// sorted so plans are stable across runs.
public enum DependencyPlanner {
    /// Nextflow work-directory caches sit alongside managed environments and must never be
    /// proposed for removal: `env-<md5>` and bare hex names of hash length.
    private static let hexEnvPattern = try! NSRegularExpression(pattern: #"^(env-)?[0-9a-f]{32,64}$"#)

    static func isHexCacheEnvironment(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..., in: name)
        return hexEnvPattern.firstMatch(in: name, range: range) != nil
    }

    /// One environment the manifest wants present, with the pack that owns it.
    private struct DesiredEnvironment {
        let environment: String
        let spec: String
        let packID: String
        let isRequired: Bool
        /// This entry's `preserveExistingInstall` opt-in (absent means false).
        let preserveExistingInstall: Bool
        /// Executables the entry declares, used to judge whether a preserved install is usable.
        let executables: [String]
        /// Every package the entry's explicit lock installs, or nil when it has none.
        var lockedPackages: [LockedCondaPackage]? = nil
    }

    public static func plan(_ inputs: DependencyPlannerInputs) -> ReconciliationPlan {
        let manifest = inputs.manifest
        var plan = ReconciliationPlan(
            installEnvironments: [],
            reinstallEnvironments: [],
            removeEnvironments: [],
            databaseUpdates: [],
            pipelinePrefetch: [],
            bootstrapUpdate: nil,
            targetDependencySet: manifest.resolvedDependencySet,
            estimatedDownloadBytes: 0,
            preservedEnvironments: []
        )

        planEnvironments(inputs, into: &plan)
        planRemovals(inputs, into: &plan)
        planDatabases(inputs, into: &plan)
        planPipelines(inputs, into: &plan)
        planBootstrap(inputs, into: &plan)

        return plan
    }

    // MARK: - Environments

    private static func planEnvironments(_ inputs: DependencyPlannerInputs, into plan: inout ReconciliationPlan) {
        let manifest = inputs.manifest
        // Managed tools are always desired; pack tools only for packs the user installed.
        var desired = manifest.tools.map {
            // Managed tools never opt in: they are required, and the app is their only installer.
            DesiredEnvironment(environment: $0.environment, spec: $0.packageSpec, packID: manifest.packID,
                               isRequired: true, preserveExistingInstall: false, executables: $0.executables)
        }
        for packTool in manifest.packTools where inputs.installedPackIDs.contains(packTool.packID) {
            // Local builds are installed only from an explicit user selection.
            guard let spec = packTool.packageSpec else { continue }
            desired.append(DesiredEnvironment(environment: packTool.environment, spec: spec,
                                              packID: packTool.packID, isRequired: false,
                                              preserveExistingInstall: packTool.preserveExistingInstall ?? false,
                                              executables: packTool.executables,
                                              lockedPackages: inputs.explicitLockPackages[packTool.environment]))
        }

        for target in desired.sorted(by: { $0.environment < $1.environment }) {
            let receiptEntry = inputs.receipt.environments[target.environment]
            func change(_ reason: ReconciliationPlan.ChangeReason) -> ReconciliationPlan.EnvironmentChange {
                ReconciliationPlan.EnvironmentChange(
                    environment: target.environment,
                    packID: target.packID,
                    currentSpec: receiptEntry?.packageSpec,
                    targetSpec: target.spec,
                    reason: reason,
                    isRequired: target.isRequired
                )
            }

            guard let onDisk = inputs.installedEnvironments[target.environment] else {
                // No environment directory at all. Optional pack tools reach this only when the
                // pack is installed but its environment was removed underneath us.
                plan.installEnvironments.append(change(.missing))
                plan.estimatedDownloadBytes += inputs.estimatedEnvBytes(target.environment)
                continue
            }

            guard let reason = reinstallReason(target: target, onDisk: onDisk, receiptEntry: receiptEntry) else { continue }
            if shouldPreserveExistingInstall(target: target, reason: reason, receiptEntry: receiptEntry, inputs: inputs) {
                plan.preservedEnvironments.append(change(.localInstallPreserved))
                continue
            }
            plan.reinstallEnvironments.append(change(reason))
            plan.estimatedDownloadBytes += inputs.estimatedEnvBytes(target.environment)
        }

        plan.installEnvironments.sort { $0.environment < $1.environment }
        plan.reinstallEnvironments.sort { $0.environment < $1.environment }
        plan.preservedEnvironments.sort { $0.environment < $1.environment }
    }

    /// Whether an environment the planner would reinstall should instead be left exactly as it is.
    ///
    /// The narrow case this exists for: a tool whose pinned conda build is unusable on this
    /// architecture, where the working copy on a user's machine was built from source and so
    /// leaves no `conda-meta` record. Reinstalling from the pin would replace a working binary
    /// with a broken one, which is a strictly worse machine than the one we started with.
    ///
    /// Deliberately narrow, because the manifest is otherwise the authority:
    /// * only for entries that set `preserveExistingInstall`;
    /// * only for `.metadataMismatch`, never `.specChanged` or `.buildChanged` (those are real
    ///   upgrades the user asked for by taking a new dependency set);
    /// * only when the pinned package is ABSENT from `conda-meta`. A mismatch where the package
    ///   is present at some other version is legible provenance and gets the ordinary treatment;
    /// * only when the receipt does not record an install that never completed, because a
    ///   `.pending`/`.failed` entry describes a half-written environment, not a local build;
    /// * only when every declared executable is present and executable in the environment.
    private static func shouldPreserveExistingInstall(
        target: DesiredEnvironment,
        reason: ReconciliationPlan.ChangeReason,
        receiptEntry: DependencyReceipt.EnvironmentEntry?,
        inputs: DependencyPlannerInputs
    ) -> Bool {
        guard target.preserveExistingInstall, reason == .metadataMismatch else { return false }
        if let receiptEntry, receiptEntry.state != .installed { return false }
        guard let targetSpec = CondaSpec(spec: target.spec) else { return false }
        let onDisk = inputs.installedEnvironments[target.environment] ?? []
        // Only the "no record of the pinned package" flavour of mismatch is eligible.
        guard !onDisk.contains(where: { $0.name == targetSpec.name }) else { return false }
        // An environment with none of its executables named cannot be judged usable.
        guard !target.executables.isEmpty else { return false }
        return target.executables.allSatisfy { inputs.environmentExecutableExists(target.environment, $0) }
    }

    /// Why this existing environment needs reinstalling, or nil when it already satisfies the manifest.
    ///
    /// Disk is the authority: the receipt only refines *why* disk disagrees. When the receipt
    /// already claims the manifest spec but disk says otherwise, something outside the app
    /// changed the environment, which is a `.metadataMismatch` rather than a normal upgrade.
    private static func reinstallReason(
        target: DesiredEnvironment,
        onDisk: [CondaMetaPackage],
        receiptEntry: DependencyReceipt.EnvironmentEntry?
    ) -> ReconciliationPlan.ChangeReason? {
        // An unparsable pin cannot be checked against anything, so treat the environment as unverifiable.
        guard let targetSpec = CondaSpec(spec: target.spec) else { return .metadataMismatch }
        // Covers both an environment with no readable conda-meta at all (empty array) and one
        // whose metadata lacks the pinned package: either way the install cannot be confirmed.
        guard let primary = onDisk.first(where: { $0.name == targetSpec.name }) else { return .metadataMismatch }

        if targetSpec.matches(primary) {
            // Disk satisfies the manifest. A receipt entry stuck in pending/failed still means
            // the recorded install never completed cleanly, so redo it.
            if let receiptEntry, receiptEntry.state != .installed { return .metadataMismatch }
            // A locked tool is current only with exactly its locked packages.
            if let locked = target.lockedPackages,
               Set(locked) != Set(onDisk.map(LockedCondaPackage.init)) {
                return .lockMismatch
            }
            return nil
        }

        // Disk disagrees with the manifest. If the receipt already claims the manifest spec,
        // the receipt is lying about disk: tampering, not an upgrade.
        if receiptEntry?.packageSpec == target.spec { return .metadataMismatch }
        // Same version, different build string: a rebuild rather than a version bump.
        if primary.version == targetSpec.version { return .buildChanged }
        // A version bump the receipt recorded (or never recorded) is an ordinary spec change.
        return .specChanged
    }

    // MARK: - Retired environments

    private static func planRemovals(_ inputs: DependencyPlannerInputs, into plan: inout ReconciliationPlan) {
        let manifest = inputs.manifest
        // Every environment the manifest still wants, including pack tools for packs that are not
        // installed: an uninstalled pack's environment is absent, not retired.
        let pinned = Set(manifest.tools.map(\.environment) + manifest.packTools.map(\.environment))
        let retired = Set(manifest.retiredEnvironments)

        for name in inputs.installedEnvironments.keys.sorted() {
            // Still wanted, or owned by another part of the app.
            if pinned.contains(name) || inputs.knownEnvironmentNames.contains(name) { continue }
            // Hidden entries (e.g. `.env-<hex>.lock`) are bookkeeping files, not environments.
            if name.hasPrefix(".") { continue }
            // Nextflow work-directory caches.
            if isHexCacheEnvironment(name) { continue }

            // Removal must be positively licensed: the manifest retired this name, or our own
            // receipt shows Lungfish created it. Anything else is the user's own environment and
            // is left strictly alone -- an unrecognized name is not evidence of a leftover.
            let manifestRetired = retired.contains(name)
            let lungfishCreated = inputs.receipt.environments[name]?.packID != nil
            guard manifestRetired || lungfishCreated else { continue }

            plan.removeEnvironments.append(name)
        }
    }

    // MARK: - Databases

    private static func planDatabases(_ inputs: DependencyPlannerInputs, into plan: inout ReconciliationPlan) {
        for spec in inputs.manifest.databases.sorted(by: { $0.id < $1.id }) {
            let installed: (version: String, manager: ReconciliationPlan.DatabaseManager)?
            if let version = inputs.registryDatabaseVersions[spec.id] {
                installed = (version, .databaseRegistry)
            } else if let version = inputs.metagenomicsDatabaseVersions[spec.id] {
                installed = (version, .metagenomicsRegistry)
            } else {
                // Databases the user never downloaded are never planned: reconciliation
                // updates what is installed, it does not acquire new databases.
                installed = nil
            }
            guard let installed, installed.version != spec.version else { continue }

            let bytes = spec.sizeBytes ?? 0
            plan.databaseUpdates.append(ReconciliationPlan.DatabaseChange(
                id: spec.id,
                displayName: spec.displayName,
                installedVersion: installed.version,
                targetVersion: spec.version,
                policy: spec.effectiveUpdatePolicy,
                estimatedBytes: bytes,
                managedBy: installed.manager
            ))
            plan.estimatedDownloadBytes += bytes
        }
    }

    // MARK: - Pipelines

    private static func planPipelines(_ inputs: DependencyPlannerInputs, into plan: inout ReconciliationPlan) {
        for pipeline in inputs.manifest.pipelines.sorted(by: { $0.id < $1.id }) {
            // Only *recorded* drift is planned. A pipeline the receipt has never seen is not
            // stale, it is simply not prefetched yet, and Nextflow resolves it on first run;
            // planning those would mean no machine is ever fully reconciled.
            guard let current = inputs.receipt.pipelines[pipeline.id]?.revision,
                  current != pipeline.revision else { continue }
            plan.pipelinePrefetch.append(ReconciliationPlan.PipelineChange(
                id: pipeline.id,
                currentRevision: current,
                targetRevision: pipeline.revision
            ))
        }
    }

    // MARK: - Bootstrap

    private static func planBootstrap(_ inputs: DependencyPlannerInputs, into plan: inout ReconciliationPlan) {
        guard let target = inputs.manifest.bootstrap?.micromamba.version,
              needsBootstrapUpdate(installed: inputs.installedMicromambaVersion, target: target) else { return }
        plan.bootstrapUpdate = ReconciliationPlan.BootstrapChange(
            currentVersion: inputs.installedMicromambaVersion,
            targetVersion: target
        )
    }

    /// Whether the installed micromamba differs from the manifest's pin, comparing like with like.
    ///
    /// The two strings come from different worlds and are not directly comparable. The manifest
    /// pins the conda package the binary was cut from, which carries a build number
    /// (`2.0.5-0`); `micromamba --version` prints only the upstream version (`2.0.5`). A naive
    /// `!=` therefore reports drift on every launch of a perfectly current machine, and the
    /// bootstrap install is re-planned forever. Stripping the trailing `-<digits>` from the
    /// target is what puts both on the same footing.
    static func needsBootstrapUpdate(installed: String?, target: String) -> Bool {
        // Nothing installed (or nothing readable): the bootstrap has to be put in place.
        guard let installed, !installed.isEmpty else { return true }
        if installed == target { return false }
        // `2.0.5` against `2.0.5-0`: same version, the manifest just names the conda build too.
        // Only a numeric trailing component is a build number, so `2.0.5-rc1` stays a genuinely
        // different version rather than being read as a rebuild of `2.0.5`.
        return stripBuildSuffix(target) != installed
    }

    /// `2.0.5-0` -> `2.0.5`. Left untouched when the trailing component is not all digits, so a
    /// version whose own text contains a dash is never truncated.
    private static func stripBuildSuffix(_ version: String) -> String {
        guard let dash = version.lastIndex(of: "-") else { return version }
        let suffix = version[version.index(after: dash)...]
        guard !suffix.isEmpty, suffix.allSatisfy(\.isNumber) else { return version }
        return String(version[version.startIndex..<dash])
    }
}
