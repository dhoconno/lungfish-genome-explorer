// SPDX-License-Identifier: MIT
import Darwin
import Foundation
import LungfishCore

extension PanDocument {
    private struct ViewState: Codable {
        let version: Int
        let sourceSHA256: String
        let session: Session
    }

    package func remember(_ state: Session, in project: URL) throws {
        let bundle = location.deletingLastPathComponent()
        guard isProject, PangenomeBundle.contains(bundle, in: project) else {
            throw PanError("This pangenome no longer belongs to the open project.")
        }
        let bytes = try JSONEncoder().encode(ViewState(version: 1, sourceSHA256: digest, session: state))
        guard bytes.count <= 1_048_576 else { throw PanError("Too many bookmarks to save. Remove some and try again.") }
        try DurableReplace.replace(bytes, named: ".viewstate.json", in: bundle,
                                   beforePublish: { _ in try Task.checkCancellation() })
    }

    /// A bad preference file must not hide a valid scientific dataset.
    package func restoringView() throws -> Self {
        let root = location.deletingLastPathComponent()
        let fd = try NoFollowFileSystem.openDirectoryHierarchy(root)
        defer { Darwin.close(fd) }
        let bytes: Data
        do {
            bytes = try NoFollowFileSystem.readRegularFile(named: ".viewstate.json", inDirectory: fd, displayPath: root.path)
        } catch let error as POSIXError where error.code == .ENOENT { return self }
        let view = try JSONDecoder().decode(ViewState.self, from: bytes)
        guard view.version == 1, view.sourceSHA256 == digest else { throw PanError("This view belongs to a different dataset.") }
        if view.session == session { return self }
        return try remap(view.session)
    }
}
