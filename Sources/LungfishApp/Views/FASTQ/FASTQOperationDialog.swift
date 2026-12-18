import SwiftUI

enum FASTQOperationDialogRunPresentation {
    static func shouldRunAfterEmbeddedRequestCapture(
        selectedToolID: FASTQOperationToolID,
        hasPendingViralReconRequest: Bool
    ) -> Bool {
        selectedToolID == .viralRecon && hasPendingViralReconRequest
    }

    /// The Kraken2, EsViritu and TaxTriage panes run once their wizard captures its configs, which
    /// sets `FASTQOperationDialogState.embeddedClassifierCapture` and leaves no launch request.
    static func shouldRunAfterClassifierCapture(
        selectedToolID: FASTQOperationToolID,
        hasCapture: Bool
    ) -> Bool {
        switch selectedToolID {
        case .kraken2, .esViritu, .taxTriage:
            return hasCapture
        default:
            return false
        }
    }
}

struct FASTQOperationDialog: View {
    @Bindable var state: FASTQOperationDialogState
    let primaryActionTitle: String
    let onCancel: () -> Void
    let onRun: () -> Void

    init(
        state: FASTQOperationDialogState,
        primaryActionTitle: String = "Run",
        onCancel: @escaping () -> Void,
        onRun: @escaping () -> Void
    ) {
        self.state = state
        self.primaryActionTitle = primaryActionTitle
        self.onCancel = onCancel
        self.onRun = onRun
    }

    var body: some View {
        DatasetOperationsDialog(
            title: state.dialogTitle,
            subtitle: "",
            datasetLabel: state.datasetLabel,
            tools: state.sidebarItems,
            selectedToolID: state.selectedToolID.rawValue,
            statusText: statusText,
            isRunEnabled: state.isRunEnabled,
            statusNeedsAttention: state.readinessNeedsAttention,
            primaryActionTitle: primaryActionTitle,
            accessibilityNamespace: accessibilityNamespace(),
            onSelectTool: selectTool(named:),
            onCancel: onCancel,
            onRun: handleRun
        ) {
            FASTQOperationToolPanes(state: state)
        }
        .onChange(of: state.pendingLaunchRequest) { _, request in
            guard state.selectedToolID.usesEmbeddedConfiguration, request != nil else {
                return
            }

            onRun()
        }
        .onChange(of: state.embeddedClassifierCapture) { _, capture in
            guard FASTQOperationDialogRunPresentation.shouldRunAfterClassifierCapture(
                selectedToolID: state.selectedToolID,
                hasCapture: capture != nil
            ) else {
                return
            }

            onRun()
        }
        .onChange(of: state.pendingPangenomeRequest != nil) { _, captured in
            if captured && state.selectedToolID == .giraffe { onRun() }
        }
        .onChange(of: state.pendingViralReconRequest) { _, request in
            guard FASTQOperationDialogRunPresentation.shouldRunAfterEmbeddedRequestCapture(
                selectedToolID: state.selectedToolID,
                hasPendingViralReconRequest: request != nil
            ) else {
                return
            }

            onRun()
        }
        .task(id: state.selectedToolID) {
            await state.refreshSavontRuntimeReadiness()
        }
        .task {
            await state.refreshProjectBarcodeDefinitionCandidates()
        }
    }

    private var statusText: String {
        state.readinessText
    }

    private func handleRun() {
        state.prepareForRun()

        guard !state.selectedToolID.usesEmbeddedConfiguration else {
            return
        }

        onRun()
    }

    private func selectTool(named rawValue: String) {
        guard let toolID = FASTQOperationToolID(rawValue: rawValue) else {
            return
        }

        state.selectTool(toolID)
    }

    private func accessibilityNamespace() -> String? {
        if state.isFASTAInputMode {
            return "fasta-operations"
        }

        switch state.selectedToolID.categoryID {
        case .assembly:
            return "fastq-operations-assembly"
        case .mapping, .variantCalling:
            // Viral Recon moved from mapping to variant calling. Its dialog keeps
            // the mapping namespace so the identifiers automation already uses
            // for it do not change.
            return "fastq-operations-mapping"
        default:
            return nil
        }
    }
}
