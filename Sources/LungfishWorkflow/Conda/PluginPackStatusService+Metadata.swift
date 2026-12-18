// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension PluginPackStatusService {
    func packageMetadataFailure(
        for requirement: PackToolRequirement,
        envURL: URL
    ) -> String? {
        guard requirement.sourceOverlay == nil, requirement.pythonRuntime == nil,
              let requiredVersion = requirement.version else { return nil }
        let requiredPackageNames = Set(requiredPackageNames(for: requirement))
        guard !requiredPackageNames.isEmpty else { return nil }

        let spec = requirement.installPackages.first.flatMap { CondaSpec(spec: $0) }

        let packages = CondaMetaReader.packages(inEnvironment: envURL).filter { requiredPackageNames.contains($0.name) }
        if packages.isEmpty, requirement.id == "gfatools" {
            // The executable reports stale component revisions, so this pin needs its metadata.
            return "Missing gfatools package metadata. Reinstall Pangenomics."
        }
        for package in packages {
            if let spec {
                if !spec.matches(package) {
                    if package.version != spec.version {
                        return "\(requirement.displayName) is version \(package.version), but Lungfish requires \(spec.version). Reinstall this tool."
                    }
                    if let requiredBuild = spec.build {
                        return "\(requirement.displayName) is build \(package.build ?? "?"), but Lungfish requires \(requiredBuild). Reinstall this tool."
                    }
                }
            } else if package.version != requiredVersion {
                return "\(requirement.displayName) is version \(package.version), but Lungfish requires \(requiredVersion). Reinstall this tool."
            }

            if let subdir = package.subdir, !subdir.isEmpty, !packageSubdirIsCompatible(subdir) {
                return "\(requirement.displayName) was installed for \(subdir), which is not compatible with this Mac. Reinstall this tool."
            }
        }

        return nil
    }

    private func requiredPackageNames(for requirement: PackToolRequirement) -> [String] {
        requirement.installPackages.compactMap { packageName(fromPackageSpec: $0) }
    }

    private func packageName(fromPackageSpec packageSpec: String) -> String? {
        var spec = packageSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        if let channelRange = spec.range(of: "::") {
            spec = String(spec[channelRange.upperBound...])
        }
        let name = spec.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }

    private func packageSubdirIsCompatible(_ subdir: String) -> Bool {
        #if arch(arm64)
        return subdir == "osx-arm64" || subdir == "noarch"
        #elseif arch(x86_64)
        return subdir == "osx-64" || subdir == "noarch"
        #else
        return true
        #endif
    }
}
