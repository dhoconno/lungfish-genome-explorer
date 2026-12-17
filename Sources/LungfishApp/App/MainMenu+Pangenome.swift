// SPDX-License-Identifier: MIT
import AppKit

extension MainMenu {
    static func addPangenomeGuide(to helpMenu: NSMenu) {
        helpMenu.addItem(
            withTitle: "Pangenome Explorer Guide",
            action: #selector(AppDelegate.showPangenomeGuide(_:)),
            keyEquivalent: ""
        ).identifier = NSUserInterfaceItemIdentifier("help-menu-pangenome-explorer-guide")
    }

    static func addPangenomeExplorer(to fileMenu: NSMenu) {
        let pangenome = fileMenu.addItem(
            withTitle: "Import Pangenome…",
            action: #selector(AppDelegate.openPangenomeExplorer(_:)),
            keyEquivalent: "p"
        )
        pangenome.keyEquivalentModifierMask = [.command, .option, .shift]
        pangenome.identifier = NSUserInterfaceItemIdentifier("file.pangenomeExplorer")
    }
}
