import AppKit
import SwiftUI
import LungfishKit
import LungfishWorkflow

struct SavedCoverageButton: View {
    let bundle: URL
    let navigate: ((URL, SavedCoverageReport.Entry) -> Void)?
    let visibleTracks: Set<String>
    let reuse: (SavedCoverageReport) -> Void
    @State private var pending: SavedCoverageReport?
    @State private var showing = false
    @State private var catalog: SavedCoverageReport.Catalog?
    @State private var problem: String?
    @State private var preview: Table?

    private struct Table: Identifiable {
        let id: URL
        let digest: String?
    }

    var body: some View {
        Button("Saved Coverage Tables…") {
            catalog = nil
            problem = nil
            showing = true
        }
        .sheet(isPresented: $showing, onDismiss: {
            guard let pending else { return }
            self.pending = nil
            reuse(pending)
        }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Saved Coverage Tables").font(.headline)
                    Spacer()
                    Button("Done") { showing = false }.keyboardShortcut(.cancelAction)
                }
                if let problem {
                    Text(problem).textSelection(.enabled)
                } else if let catalog {
                    if !catalog.unavailable.isEmpty {
                        DisclosureGroup("\(catalog.unavailable.count) saved results unavailable") {
                            ScrollView {
                                Text(catalog.unavailable.joined(separator: "\n")).textSelection(.enabled)
                            }.frame(maxHeight: 70)
                        }
                    }
                    if catalog.entries.isEmpty && catalog.unavailable.isEmpty {
                        Text("No coverage regions have been saved for this mapping.")
                    } else {
                        List(catalog.entries) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.title).bold()
                                Text(entry.criteria)
                                if !entry.isCurrent {
                                    Text("Historical result. The source has changed or its evidence is unavailable.")
                                        .foregroundStyle(.orange)
                                }
                                HStack {
                                    Button("Intervals") {
                                        if let navigate, entry.isCurrent {
                                            showing = false
                                            navigate(bundle, entry)
                                        } else { preview = Table(id: entry.intervals, digest: entry.intervalSHA256) }
                                    }
                                    Button("Cumulative Breadth") { preview = Table(id: entry.breadth, digest: entry.breadthSHA256) }
                                }
                                if let report = entry.reusable {
                                    if visibleTracks.contains(entry.source) {
                                        Button("Recalculate as New Tracks…") {
                                            pending = report
                                            showing = false
                                        }
                                    } else {
                                        Text("Show the source alignment to reuse these settings.").foregroundStyle(.secondary)
                                    }
                                }
                            }.padding(.vertical, 6)
                        }
                    }
                } else {
                    ProgressView("Checking source alignments…")
                }
            }
            .padding(18).frame(width: 530, height: 390, alignment: .topLeading)
            .sheet(item: $preview) { item in ReportPreview(url: item.id, expectedDigest: item.digest) }
            .task(id: bundle) {
                do { catalog = try await SavedCoverageReport.browse(in: bundle) }
                catch is CancellationError {}
                catch { problem = error.localizedDescription }
            }
        }
    }
}

extension InspectorViewController {
    func openCoverage(in bundle: URL, entry: SavedCoverageReport.Entry) {
        guard entry.isCurrent, let split = parent as? MainSplitViewController,
              let parentWindow = split.view.window, let drawn = split.viewerController.drawnReferenceBundle,
              drawn.url.standardizedFileURL == bundle.standardizedFileURL else { return }
        let viewer = drawn.viewer
        let link = ReportIntervalLink(position: viewer.explicitAlignmentSelection, active: { [weak split, weak viewer] in
            guard let viewer, let current = split?.viewerController.drawnReferenceBundle else { return false }
            return current.viewer === viewer && current.url.standardizedFileURL == bundle.standardizedFileURL
        }) { [weak self, weak split, weak viewer] position in
            guard let self, let viewer, let view = viewer.viewerView, let active = split?.viewerController.drawnReferenceBundle,
                  entry.stillCurrent(), active.viewer === viewer, active.url.standardizedFileURL == bundle.standardizedFileURL,
                  self.viewModel.readStyleSectionViewModel.visibleAlignmentTrackOptions.contains(where: { $0.id == entry.source }),
                  let chromosome = viewer.currentBundleDataProvider?.chromosomeInfo(named: position.contig),
                  position.start >= 0, position.end <= Int(chromosome.length), position.end > position.start else {
                return false
            }
            viewer.navigateToChromosomeAndPosition(
                chromosome: chromosome.name, chromosomeLength: Int(chromosome.length),
                start: position.start, end: position.end
            )
            view.selectionRange = position.start..<position.end
            view.selectionStartBase = position.start
            view.isUserColumnSelection = true
            view.updateSelectionStatus()
            view.needsDisplay = true
            return true
        }
        viewer.coverageTableLinks.add(link)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 450),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = entry.title
        panel.contentViewController = NSHostingController(rootView: ReportPreview(
            url: entry.intervals, expectedDigest: entry.intervalSHA256, link: link, close: { [weak panel] in panel?.close() }
        ))
        panel.setContentSize(NSSize(width: 900, height: 450))
        panel.setFrameTopLeftPoint(NSPoint(x: parentWindow.frame.minX + 36, y: parentWindow.frame.midY))
        parentWindow.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }
}
