// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishKit
import LungfishWorkflow

extension PluginPackStatus {
    var needsLocalVG: Bool {
        guard let vg = pack.localVGRequirement else { return false }
        return shouldReinstall || !toolStatuses.contains { $0.requirement == vg && $0.isReady }
    }
}

extension PluginManagerViewModel {
    func installFromCard(_ status: PluginPackStatus) {
        var executable: URL?
        if status.needsLocalVG {
            let panel = NSOpenPanel()
            panel.title = "Choose the vg executable"
            panel.message = "Choose bin/vg from a trusted Apple Silicon build. LGE will copy and run it to verify the installation."
            panel.prompt = "Install Pangenomics"
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            executable = url
        }
        installPack(status.pack, reinstall: status.shouldReinstall, vgBinary: executable)
    }
}

struct PackInstallGuidance: View {
    let pack: PluginPack
    let offlineGuidance: OfflinePackCommandGuidance
    let onCopyOfflineCommands: () -> Void

    var body: some View {
        if let vg = pack.localVGRequirement {
            Text("Use a trusted local build of vg \(vg.version ?? "") for Apple Silicon. Keep bin/vg, lib and manifest.json together when installing. Each Mac needs its own copy.")
                .font(.caption)
                .foregroundStyle(Color.lungfishSecondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "externaldrive")
                    .font(.caption)
                    .foregroundStyle(Color.lungfishSecondaryText)
                    .frame(width: 14, height: 14)

                VStack(alignment: .leading, spacing: 3) {
                    Text(offlineGuidance.exportCommand)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Color.lungfishSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(offlineGuidance.installCommand)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Color.lungfishSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Button("Copy") {
                    onCopyOfflineCommands()
                }
                .controlSize(.mini)
                .help("Copy offline export and install commands")
                .accessibilityIdentifier(PluginManagerAccessibilityID.packCopyOfflineCommandsButton(pack.id))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
