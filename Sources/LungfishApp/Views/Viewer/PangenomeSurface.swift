// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishPangenomeUI
import LungfishWorkflow
import SwiftUI

/// Registered project result. The shell retains its project sidebar, inspector tabs and toolbar.
@MainActor
final class PangenomeSurface: ResultViewport {
    /// Revisit a sidebar item without retaining a graph or writing temporary choices to disk.
    struct Visit: Sendable {
        let digest: String
        let saved: PanDocument.Session
        let current: PanDocument.Session
    }

    private weak var viewer: ViewerViewController?
    private weak var inspector: InspectorViewModel?
    private var model: PangenomeWorkspace?
    private(set) var features: PanAnnotationController?
    var featureIndex: AnnotationSearchIndex? { features?.currentIndex }
    var currentContig: String? { model?.featureContig }
    var isDrawerOpen: Bool { model?.wantsAnnotations == true }
    func toggleDrawer() { model?.toggleAnnotations() }
    func canShow(_ row: AnnotationSearchIndex.SearchResult) -> Bool { features?.canShow(row) == true }
    @discardableResult func showFeature(_ row: AnnotationSearchIndex.SearchResult) -> Bool {
        features?.show(row) == true
    }

    private(set) var viewController = NSViewController()
    let surfaceKind = SurfaceKind.bundle(.pangenome)
    let pinsTopToSafeArea = true

    init(viewer: ViewerViewController?) { self.viewer = viewer }

    func load(input: Any, token: AsyncRequestToken<SurfaceRequest>) async throws {
        let url = try expectInput(input, as: URL.self)
        guard let viewer,
              let split = (viewer.parent as? MainSplitViewController)
                ?? (viewer.view.window?.windowController as? MainWindowController)?.mainSplitViewController,
              let root = split.projectSession.projectURL, !split.projectSession.isFilesystemUnavailable else {
            throw PanError("Open the project that contains this pangenome.")
        }
        let inspector = split.inspectorController.viewModel
        let (doc, warning, savedView, current) = try await Self.read(
            url, project: root, prior: inspector.pangenomeViews[url.standardizedFileURL.path]
        )
        try Task.checkCancellation()
        guard split.projectSession.projectURL == root else { throw CancellationError() }
        let model = PangenomeWorkspace(doc, project: root, readOnly: split.projectSession.isReadOnlyRecommended,
                                       window: viewer.view.window, savedView: savedView, warning: warning) { [weak inspector] in
            inspector?.setAppTab(.selectedItem)
        }
        model.session = current
        self.model = model
        self.inspector = inspector
        let features = PanAnnotationController(model: model)
        self.features = features
        let host = NSHostingController(rootView: PangenomeViewport(model: model, features: features))
        host.sizingOptions = []
        viewController = host
        viewer.contentMode = .preview
        inspector.pangenome = model
        inspector.setContentTab(.selectedItem)
    }

    @concurrent private static func read(_ url: URL, project: URL, prior: Visit?) async throws
        -> (PanDocument, String?, PanDocument.Session, PanDocument.Session) {
        guard PangenomeBundle.contains(url, in: project) else {
            throw PanError("The pangenome bundle must be inside the project and contain its manifest and data.")
        }
        let doc = try PangenomeBundle.read(url)
        do {
            let restored = try doc.restoringView()
            if let prior, prior.digest == restored.digest, prior.saved == restored.session {
                let mapped = prior.current.delimiter == restored.session.delimiter ? restored : try doc.remap(prior.current)
                return (mapped, nil, restored.session, prior.current)
            }
            return (restored, nil, restored.session, restored.session)
        }
        catch is CancellationError { throw CancellationError() }
        catch { return (doc, "The saved view could not be restored. Showing the original dataset. \(error.localizedDescription)", doc.session, doc.session) }
    }

    func willDeactivate(replacedBy next: SurfaceKind?) {
        if let model, let inspector {
            let key = model.bundleURL.standardizedFileURL.path
            inspector.pangenomeViews[key] = model.saved == model.session ? nil :
                Visit(digest: model.digest, saved: model.saved, current: model.session)
        }
        features?.detach()
        features = nil
        model?.deactivate()
        if inspector?.pangenome === model {
            inspector?.pangenome = nil
            inspector?.reconcileSelectedTab()
        }
        model = nil
    }
}
