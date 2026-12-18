// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension PluginPack {
    static var pangenomicsPack: PluginPack {
        let lock = ManagedToolLock.bundled
        let names = ["vg", "gfatools", "minigraph", "odgi"]
        let requirements = names.map { name in
            let probe = ManagedToolVersionProbe.probe(for: ManagedToolID(rawValue: name))
            let version = lock.packTool(packID: "pangenomics", id: name)?.version
            return PackToolRequirement.fromManifest(
                lock, packID: "pangenomics", id: name, displayName: name, executables: [name],
                smokeTest: .command(executable: name, arguments: probe?.arguments ?? [],
                                    requiredOutputSubstring: name == "gfatools" ? "gfatools:" : version)
            )
        }
        return PluginPack(
            id: "pangenomics", name: "Pangenomics",
            description: "Map reads to GBZ graphs with vg Giraffe. Includes gfatools, minigraph and odgi.",
            sfSymbol: "point.3.connected.trianglepath.dotted", packages: names, category: "Mapping",
            isActive: true, requirements: requirements, estimatedSizeMB: 350
        )
    }

    package var localVGRequirement: PackToolRequirement? {
        toolRequirements.first { $0.isLocalVG }
    }
}

extension PackToolRequirement {
    var isLocalVG: Bool {
        id == "vg" && environment == "vg" && installPackages.isEmpty
    }
}
