// ViewerViewController+FASTQDrawer.swift - FASTQ metadata drawer integration
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import LungfishIO
import LungfishWorkflow
import os.log

private let fastqDrawerLogger = Logger(subsystem: LogSubsystem.app, category: "ViewerFASTQDrawer")
private let fastqDrawerHeight: CGFloat = 360

/// Minimum visible content left above the FASTQ drawer during resize.
private let fastqDrawerVisibleHostStrip: CGFloat = 80

extension ViewerViewController: FASTQMetadataDrawerViewDelegate {

    public func toggleFASTQMetadataDrawer() {
        guard isDisplayingFASTQDataset else { return }

        if fastqMetadataDrawerView == nil {
            configureFASTQMetadataDrawer()
        }

        guard let bottomConstraint = fastqMetadataDrawerBottomConstraint else { return }
        let isOpen = isFASTQMetadataDrawerOpen
        let currentHeight = fastqMetadataDrawerHeightConstraint?.constant ?? fastqDrawerHeight
        let target: CGFloat = isOpen ? currentHeight : 0

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            bottomConstraint.animator().constant = target
            view.layoutSubtreeIfNeeded()
        }

        isFASTQMetadataDrawerOpen = !isOpen
        if isFASTQMetadataDrawerOpen {
            refreshFASTQMetadataDrawerContent()
        }
        fastqDrawerLogger.info("toggleFASTQMetadataDrawer: open=\(self.isFASTQMetadataDrawerOpen)")
    }

    func configureFASTQMetadataDrawer() {
        guard fastqMetadataDrawerView == nil else { return }

        let drawer = FASTQMetadataDrawerView(delegate: self)
        drawer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(drawer)

        let persistedHeight = UserDefaults.standard.double(forKey: "fastqMetadataDrawerHeight")
        let drawerHeight = persistedHeight > 0 ? CGFloat(persistedHeight) : fastqDrawerHeight
        let bottomConstraint = drawer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: drawerHeight)
        let heightConstraint = drawer.heightAnchor.constraint(equalToConstant: drawerHeight)

        NSLayoutConstraint.activate([
            drawer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drawer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
            bottomConstraint,
        ])

        fastqMetadataDrawerView = drawer
        fastqMetadataDrawerBottomConstraint = bottomConstraint
        fastqMetadataDrawerHeightConstraint = heightConstraint
        isFASTQMetadataDrawerOpen = false

        drawer.onDedupConfigChanged = { [weak self] preset, subs, optical, dist in
            self?.fastqDatasetController?.updateDedupConfig(
                preset: preset, substitutions: subs, optical: optical, opticalDistance: dist
            )
        }

        drawer.onDemultiplex = { [weak self] plan, kits in self?.openDemultiplexDialog(for: plan, kits: kits) }
        fastqDatasetContainer?.endDashboard(at: drawer.topAnchor)

        refreshFASTQMetadataDrawerContent()
    }

    func teardownFASTQMetadataDrawer() {
        keepWaitingFASTQDrawerEdit()
        // The drawer the close sheet spoke of goes now, and an edit made in the next one is the person's to hear of.
        fastqDrawerEditReportedByCloseSheet = false
        fastqMetadataDrawerView?.removeFromSuperview()
        fastqMetadataDrawerView = nil
        fastqMetadataDrawerBottomConstraint = nil
        fastqMetadataDrawerHeightConstraint = nil
        isFASTQMetadataDrawerOpen = false
    }

    func refreshFASTQMetadataDrawerContent() {
        guard let drawer = fastqMetadataDrawerView else { return }
        keepWaitingFASTQDrawerEdit()
        // Settings that exist and do not decode open an empty drawer that says so (FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP).
        var metadata: FASTQDemultiplexMetadata?
        var unreadable: UnkeptFASTQDrawerEdit?
        if let datasetURL = currentFASTQDatasetURL {
            do {
                metadata = try FASTQMetadataStore.loadIfPresent(for: datasetURL)?.demultiplexMetadata
            } catch {
                fastqDrawerLogger.warning("Cannot read the drawer settings of \(datasetURL.lastPathComponent, privacy: .public): \(error)")
                unreadable = UnkeptFASTQDrawerEdit(datasetURL: datasetURL, reason: error.localizedDescription, window: view.window)
            }
        }
        drawer.configure(fastqURL: currentFASTQDatasetURL, metadata: metadata)
        if let unreadable {
            drawer.updateScoutStatus(Self.unreadableFASTQDrawerSettingsLine(unreadable))
        } else if metadata == nil, let datasetURL = currentFASTQDatasetURL, let copy = Self.setAsideFASTQDrawerSettings(of: datasetURL) {
            // Refresh QC Summary sets settings it cannot read aside and writes new ones, so the drawer says where they went.
            drawer.updateScoutStatus(Self.setAsideFASTQDrawerSettingsLine(
                UnkeptFASTQDrawerEdit(datasetURL: datasetURL, reason: "", window: nil), copy: copy
            ))
        }
        syncDemuxConfigToController()
    }

    /// The newest copy of the dataset's settings that was set aside because it could not be read, as
    /// `<sidecar>.unreadable-<date>` beside the sidecar. The date sorts as text, so the greatest name is the newest.
    static func setAsideFASTQDrawerSettings(of datasetURL: URL) -> URL? {
        let sidecar = FASTQMetadataStore.metadataURL(for: datasetURL)
        let folder = sidecar.deletingLastPathComponent()
        let copies = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(sidecar.lastPathComponent + ".unreadable-") }
        return copies.max().map { folder.appendingPathComponent($0) }
    }

    /// The drawer's status line for settings that were set aside, naming the copy that holds them.
    static func setAsideFASTQDrawerSettingsLine(_ unkept: UnkeptFASTQDrawerEdit, copy: URL) -> String {
        "LGE could not read the saved drawer settings of \(unkept.name), so it set that file aside as \(copy.lastPathComponent) "
            + "and kept it with the dataset. The drawer starts with new settings."
    }

    public func fastqMetadataDrawerViewDidSave(
        _ drawer: FASTQMetadataDrawerView,
        fastqURL: URL?,
        metadata: FASTQDemultiplexMetadata
    ) {
        guard let targetURL = fastqURL ?? currentFASTQDatasetURL else { return }
        do {
            try writeFASTQDrawerMetadata(metadata, to: targetURL)
            drawer.markSettingsKept()
            fastqDrawerLogger.info("Saved FASTQ demultiplex metadata for \(targetURL.lastPathComponent, privacy: .public)")
        } catch let error as DecodingError {
            // Settings that do not decode are set aside, never deleted, and only when the person says so (UX-a item (b)).
            drawer.saveFailed = true
            let unreadable = UnkeptFASTQDrawerEdit(datasetURL: targetURL, reason: error.localizedDescription, window: view.window)
            Self.presentUnreadableFASTQDrawerSettings(Self.unreadableFASTQDrawerSettingsAlert(unreadable), view.window) {
                [weak self, weak drawer] response in
                guard let self, let drawer else { return }
                guard response == .alertFirstButtonReturn else {
                    drawer.updateScoutStatus(Self.unreadableFASTQDrawerSettingsLine(unreadable))
                    return
                }
                let earlier = Self.setAsideFASTQDrawerSettings(of: targetURL)
                do {
                    _ = try FASTQMetadataStore.loadSettingAsideUnreadable(for: targetURL)
                    try self.writeFASTQDrawerMetadata(metadata, to: targetURL)
                    drawer.markSettingsKept()
                } catch {
                    drawer.saveFailed = true
                    let unkept = UnkeptFASTQDrawerEdit(datasetURL: targetURL, reason: error.localizedDescription, window: self.view.window)
                    // A newer copy than before means the move went through and the write then failed (FASTQ-DRAWER-SAVE-MOVE-THEN-WRITE-FAIL-WORDS).
                    let moved = Self.setAsideFASTQDrawerSettings(of: targetURL).flatMap { $0 == earlier ? nil : $0 }
                    Self.presentUnkeptFASTQDrawerEdit(Self.unkeptFASTQDrawerEditAlert(unkept, setAside: moved, afterSetAside: true), self.view.window)
                }
                drawer.showSaveResult()
            }
        } catch {
            fastqDrawerLogger.warning("Failed to save FASTQ demultiplex metadata for \(targetURL.lastPathComponent, privacy: .public): \(error)")
            // The leave route's sheet, so a Save that was refused says why and does not only log.
            drawer.saveFailed = true
            let unkept = UnkeptFASTQDrawerEdit(datasetURL: targetURL, reason: error.localizedDescription, window: view.window)
            Self.presentUnkeptFASTQDrawerEdit(Self.unkeptFASTQDrawerEditAlert(unkept), view.window)
        }
    }

    /// Save's one path into the dataset's sidecar, also taken when the person leaves a drawer that holds an edit.
    func writeFASTQDrawerMetadata(_ metadata: FASTQDemultiplexMetadata, to targetURL: URL) throws {
        // A sidecar that exists and does not decode throws here, so the write never replaces what it could not read.
        var persisted = try FASTQMetadataStore.loadIfPresent(for: targetURL) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = metadata
        try FASTQMetadataStore.write(persisted, for: targetURL)
        // Only a write for the dataset the dashboard shows has its dashboard to sync. The leave route writes for the dataset just
        // left, when the controller is already the next one's (FASTQ-DRAWER-KEEP-SYNCS-CONTROLLER).
        if targetURL == currentFASTQDatasetURL {
            syncDemuxConfigToController()
        }
    }

    /// FASTQ-DRAWER-EDIT-LOST-ON-SELECT. The drawer goes, or loads another dataset, only after the person has selected
    /// something else, so an edit that waits in it is saved then, to the dataset it was made on, through Save's own
    /// path. A sheet could not offer Cancel here, since the selection has already moved. When the write fails, a sheet
    /// says that the edit was not saved and why. A drawer with no edit writes nothing.
    func keepWaitingFASTQDrawerEdit() {
        guard let unkept = keepWaitingFASTQDrawerEditReportingFailure() else { return }
        // The close sheet has said this edit was not saved. Only this step reads the mark, so Quit still asks.
        guard !fastqDrawerEditReportedByCloseSheet else { return }
        Self.presentUnkeptFASTQDrawerEdit(Self.unkeptFASTQDrawerEditAlert(unkept), view.window)
    }

    /// The keep step every way out of the drawer takes: leaving the dataset, Quit and the close of the window
    /// (FASTQ-DRAWER-EDIT-LOST-ON-QUIT). It saves a waiting edit through Save's own path and returns what could not be
    /// saved, for the caller's own sheet. It is nil when the edit was saved or none waits.
    func keepWaitingFASTQDrawerEditReportingFailure() -> UnkeptFASTQDrawerEdit? {
        guard let drawer = fastqMetadataDrawerView else { return nil }
        drawer.endCellEditing()
        guard drawer.hasWaitingEdit, let datasetURL = drawer.datasetURL else { return nil }
        do {
            try writeFASTQDrawerMetadata(drawer.currentMetadata(), to: datasetURL)
            drawer.markSettingsKept()
            fastqDrawerLogger.info("Kept the drawer's edit for \(datasetURL.lastPathComponent, privacy: .public) on leaving it")
            return nil
        } catch {
            fastqDrawerLogger.warning("Could not keep the drawer's edit for \(datasetURL.lastPathComponent, privacy: .public): \(error)")
            return UnkeptFASTQDrawerEdit(datasetURL: datasetURL, reason: error.localizedDescription, window: view.window)
        }
    }

    /// The sheet for a drawer edit that could not be saved on leaving, and for a Detect that cannot start. It goes
    /// through `FailurePresenter.show`, so with no window it opens on the key window, or app-modal when no window is
    /// open, and the words are never dropped (FASTQ-DRAWER-KEEP-NO-WINDOW-NO-SHEET). Tests replace it, so no test
    /// opens a real sheet.
    static var presentUnkeptFASTQDrawerEdit: @MainActor (NSAlert, NSWindow?) -> Void = { alert, window in
        FailurePresenter.show(alert, in: window, completion: nil)
    }

    /// The same sheet on a project window that is closing, and the close once the person has pressed OK, so the words
    /// are seen before the window goes. Tests replace it, so no test opens a real sheet.
    static var presentUnkeptFASTQDrawerEditBeforeClose: @MainActor (NSAlert, NSWindow, @escaping @MainActor () -> Void) -> Void = {
        alert, window, close in
        alert.beginSheetModal(for: window) { _ in
            Task { @MainActor in close() }
        }
    }

    /// The sheet for a Save on settings that do not decode, and the person's answer. Tests replace it, so no test opens a
    /// real sheet.
    static var presentUnreadableFASTQDrawerSettings: @MainActor (
        NSAlert, NSWindow?, @escaping @MainActor (NSApplication.ModalResponse) -> Void
    ) -> Void = { alert, window, answer in
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            Task { @MainActor in answer(response) }
        }
    }

    /// The drawer's status line for saved settings it cannot read, with the reason in brackets.
    static func unreadableFASTQDrawerSettingsLine(_ unreadable: UnkeptFASTQDrawerEdit) -> String {
        let reason = unreadable.reason.hasSuffix(".") ? String(unreadable.reason.dropLast()) : unreadable.reason
        return "LGE cannot read the saved drawer settings of \(unreadable.name) (\(reason))."
    }

    static func unreadableFASTQDrawerSettingsAlert(_ unreadable: UnkeptFASTQDrawerEdit) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "LGE cannot read the saved drawer settings of \(unreadable.name)."
        let file = FASTQMetadataStore.metadataURL(for: unreadable.datasetURL).lastPathComponent
        alert.informativeText = "\(unreadable.reason) Set Aside and Save keeps that file, \(file), with the dataset, renamed to "
            + "end in .unreadable- and the date and time, and then saves these settings. Cancel saves nothing, and your edits "
            + "stay in the drawer."
        alert.addButton(withTitle: "Set Aside and Save")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Whether the dataset's saved settings exist and do not decode. That tells a keep refused for the settings file
    /// from one refused for the folder, and it is the case Save answers with Set Aside and Save.
    static func fastqDrawerSettingsDoNotDecode(_ datasetURL: URL) -> Bool {
        do {
            _ = try FASTQMetadataStore.loadIfPresent(for: datasetURL)
            return false
        } catch {
            return error is DecodingError
        }
    }

    /// `setAside` is the copy a Save moved the earlier settings to before its write failed, which the words then name.
    /// `afterSetAside` is true on Set Aside and Save's own failure. Save's offer was just taken, so the folder advice stays.
    static func unkeptFASTQDrawerEditAlert(_ unkept: UnkeptFASTQDrawerEdit, closingWindow: Bool = false, setAside: URL? = nil, afterSetAside: Bool = false) -> NSAlert {
        let name = unkept.name
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The FASTQ drawer's edits for \(name) were not saved."
        let closes = closingWindow ? " The window closes when you press OK." : ""
        let next = closingWindow ? "then open the project, select it and make the edits again." : "then select it and make the edits again."
        // The reason ends with a full stop before the next sentence, as in the Quit sheet (FASTQDrawerEditQuitConfirmation.advice).
        let reason = unkept.reason.hasSuffix(".") ? unkept.reason : unkept.reason + "."
        let earlier = setAside.map {
            "The settings saved earlier were set aside as \($0.lastPathComponent) before the write, so that file holds them now "
                + "and the dataset has no settings file."
        } ?? "The settings saved earlier are unchanged."
        if !afterSetAside, Self.fastqDrawerSettingsDoNotDecode(unkept.datasetURL) {
            // The file is the reason and the folder is not, and Save is the way on (FASTQ-DRAWER-UNDECODABLE-LEAVE-SHEET).
            let then = closingWindow ? "Then open the project, select it, make the edits again" : "Select it again, make the edits again"
            alert.informativeText = "\(Self.unreadableFASTQDrawerSettingsLine(unkept)) Nothing was saved, and that file is as it was.\(closes) "
                + "\(then) and press Save, which offers to set that file aside."
        } else {
            alert.informativeText = "\(reason) \(earlier)\(closes) Check that \(name) "
                + "is still in the project and that its folder can be written, \(next)"
        }
        alert.addButton(withTitle: "OK")
        alert.applyLungfishBranding()
        return alert
    }

    /// The sheet for a Detect that cannot start, with OK only.
    static func detectRefusedAlert(_ message: String, _ advice: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = advice
        alert.addButton(withTitle: "OK")
        alert.applyLungfishBranding()
        return alert
    }

    public func fastqMetadataDrawerViewDidRequestScout(
        _ drawer: FASTQMetadataDrawerView,
        step: DemultiplexStep
    ) {
        // Both refusals say so in a sheet, so a Detect that cannot start never ends in a log line alone (DEMUX-DETECT-NO-DATASET-URL-NO-WORDS).
        guard let fastqURL = currentFASTQDatasetURL else {
            fastqDrawerLogger.warning("Scout requested but no FASTQ URL is set")
            Self.presentUnkeptFASTQDrawerEdit(Self.detectRefusedAlert(
                "Detect needs a FASTQ dataset.",
                "No FASTQ dataset is open in this drawer, so there are no reads to search for barcodes. Open a FASTQ dataset, then press Detect again."
            ), view.window)
            return
        }
        guard let kit = BarcodeKitRegistry.kit(byID: step.barcodeKitID) else {
            fastqDrawerLogger.warning("Scout requested but barcode kit '\(step.barcodeKitID)' not found")
            Self.presentUnkeptFASTQDrawerEdit(Self.detectRefusedAlert(
                "Detect cannot search this kit.",
                "Detect searches only the barcode kits built into LGE, and the chosen kit, \"\(step.barcodeKitID)\", is not one of them. Choose a built-in kit in the Kit list, then press Detect again."
            ), view.window)
            return
        }

        let pipeline = DemultiplexingPipeline()
        let detectedPlatform = LungfishIO.SequencingPlatform.detect(fromFASTQ: FASTQBundle.resolvePrimaryFASTQURL(for: fastqURL) ?? fastqURL)
        fastqDrawerLogger.info("Starting barcode scout for \(fastqURL.lastPathComponent, privacy: .public) with kit \(step.barcodeKitID, privacy: .public), detected platform: \(detectedPlatform?.displayName ?? "unknown", privacy: .public)")

        drawer.updateScoutStatus("Scouting barcodes...")

        Task.detached { [weak self] in
            do {
                let result = try await pipeline.scout(
                    inputURL: fastqURL,
                    kit: kit,
                    sourcePlatform: step.sourcePlatform ?? detectedPlatform,
                    errorRate: step.errorRate,
                    minimumOverlap: step.minimumOverlap,
                    searchReverseComplement: step.searchReverseComplement,
                    useNoIndels: !step.allowIndels,
                    readLimit: 10_000,
                    progress: { _, message in
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated {
                                self?.fastqMetadataDrawerView?.updateScoutStatus(message)
                            }
                        }
                    }
                )
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, let window = self.view.window else { return }
                        BarcodeScoutSheet.present(
                            on: window,
                            scoutResult: result,
                            kitDisplayName: kit.displayName,
                            onProceed: { [weak self] acceptedDetections, scoutResult in
                                self?.handleScoutProceed(
                                    acceptedDetections: acceptedDetections,
                                    scoutResult: scoutResult,
                                    kit: kit
                                )
                            }
                        )
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard self != nil else { return }
                        fastqDrawerLogger.error("Barcode scout failed: \(error)")
                        // The search ended, so its last progress line must not outlast the alert (W-18).
                        self?.fastqMetadataDrawerView?.updateScoutStatus("")
                        if let window = self?.view.window {
                            FailurePresenter.present(ViewerFailureReports.detectBarcodes(error, kit: kit), in: window)
                        }
                    }
                }
            }
        }
    }

    public func fastqMetadataDrawerViewDidChangeDemuxPlan(
        _ drawer: FASTQMetadataDrawerView,
        plan: DemultiplexPlan
    ) {
        syncDemuxConfigToController()
    }

    /// What the drawer says after a scout. The plan reaches a run through the Demux tab's Demultiplex…, which opens
    /// Demultiplex Barcodes with it, so the words name that control and promise no Run button here.
    /// After a count from the read names it says the run splits the reads by that index (UX condition 3, changed).
    static func scoutProceedWords(count: Int, source: BarcodeCountSource? = nil) -> String {
        let added = "\(count) barcode\(count == 1 ? "" : "s") added to the plan."
        guard source == .readNameIndex else { return added + " Demultiplex\u{2026} opens Demultiplex Barcodes with it." }
        return added + " Demultiplex\u{2026} opens Demultiplex Barcodes, which splits the reads by the index in their names."
    }

    /// Handles the user clicking "Proceed" in the BarcodeScoutSheet after reviewing scout results.
    /// Converts accepted detections into sample assignments and updates the drawer's plan. It starts no run, since
    /// Demultiplex… in the Demux tab opens the run.
    private func handleScoutProceed(
        acceptedDetections: [BarcodeDetection],
        scoutResult: BarcodeScoutResult,
        kit: BarcodeKitDefinition
    ) {
        let assignments = Self.scoutAssignments(acceptedDetections: acceptedDetections, scoutResult: scoutResult, kit: kit)

        // Update the drawer's demux step with sample assignments
        if let drawer = fastqMetadataDrawerView {
            drawer.updateSampleAssignments(assignments)
            drawer.applySampleAssignmentsToCurrentStep(assignments)
            drawer.updateScoutStatus(Self.scoutProceedWords(count: acceptedDetections.count, source: scoutResult.countSource))
        }

        // Sync the dashboard's primer trim settings. No run starts here, since Demultiplex… opens the run.
        syncDemuxConfigToController()

        fastqDrawerLogger.info("Scout proceed: \(acceptedDetections.count) barcodes accepted, ready for manual run")
    }

    /// The plan rows Proceed writes for the accepted barcodes. A barcode counted from the index in the read names
    /// carries its source and the header route in its metadata, so the plan's run splits by the read names and never
    /// searches the read bases for it (SWIFT condition 1, ARCH pin 6).
    static func scoutAssignments(
        acceptedDetections: [BarcodeDetection],
        scoutResult: BarcodeScoutResult,
        kit: BarcodeKitDefinition
    ) -> [FASTQSampleBarcodeAssignment] {
        let metadata = scoutResult.countSource == .readNameIndex ? FASTQSampleBarcodeAssignment.readNameIndexMetadata : [:]
        // Convert accepted detections to sample assignments.
        // For combinatorial kits, scout detection IDs are in pair format "bc1001--bc1096".
        // For fixedDual kits, scout detection IDs are single barcode IDs (no "--").
        return acceptedDetections.map { detection in
            if kit.pairingMode == .combinatorialDual {
                let parts = detection.barcodeID.components(separatedBy: "--")
                if parts.count == 2 {
                    let fwdID = parts[0]
                    let revID = parts[1]
                    let fwdBarcode = kit.barcodes.first { $0.id == fwdID }
                    let revBarcode = kit.barcodes.first { $0.id == revID }
                    return FASTQSampleBarcodeAssignment(
                        sampleID: detection.barcodeID,
                        sampleName: detection.sampleName,
                        forwardBarcodeID: fwdID,
                        forwardSequence: fwdBarcode?.i7Sequence,
                        reverseBarcodeID: revID,
                        reverseSequence: revBarcode?.i7Sequence,
                        metadata: metadata
                    )
                }
            }
            // Symmetric/single-end fallback
            let barcode = kit.barcodes.first { $0.id == detection.barcodeID }
            return FASTQSampleBarcodeAssignment(
                sampleID: detection.barcodeID,
                sampleName: detection.sampleName,
                forwardBarcodeID: detection.barcodeID,
                forwardSequence: barcode?.i7Sequence,
                reverseBarcodeID: detection.barcodeID,
                reverseSequence: barcode?.i5Sequence ?? barcode?.i7Sequence,
                metadata: metadata
            )
        }
    }

    /// Syncs the drawer's primer trim configuration to the dashboard. The demux plan reaches a run only through
    /// Demultiplex…, below.
    func syncDemuxConfigToController() {
        guard let drawer = fastqMetadataDrawerView else { return }
        fastqDatasetController?.currentPrimerTrimConfiguration = drawer.currentPrimerTrimConfiguration()
    }

    /// Demultiplex… in the Demux tab: writes the plan's definition into the project and opens Demultiplex Barcodes on
    /// it, where the person presses Run (ruling ARCH-DEMUX-PLAN-CONTROL). A refusal's words go to the drawer's status
    /// line. `projectURL` and `present` are for tests, which name the project and capture the launch.
    func openDemultiplexDialog(
        for plan: DemultiplexPlan,
        kits: [BarcodeKitDefinition] = BarcodeKitRegistry.builtinKits(),
        projectURL: URL? = nil,
        present: @MainActor (FASTQDemultiplexPlanLaunch) -> Void = { launch in
            AppDelegate.shared?.showFASTQOperationsDialog(
                nil, initialCategory: FASTQOperationToolID.demultiplexBarcodes.categoryID,
                initialToolID: .demultiplexBarcodes, preferredInputURLs: launch.inputURLs, configureState: launch.configure
            )
        }
    ) {
        let datasetURL = currentFASTQDatasetURL
        do {
            let launch = try FASTQDemultiplexPlanLaunch.make(
                plan: plan, kits: kits, datasetURL: datasetURL,
                projectURL: projectURL ?? datasetURL.flatMap { ProjectTempDirectory.findProjectRoot($0) }
            )
            present(launch)
        } catch {
            fastqMetadataDrawerView?.updateScoutStatus(error.localizedDescription)
        }
    }

    /// Opens the metadata drawer and selects the Demux tab.
    func openDemuxSetupDrawer() {
        if fastqMetadataDrawerView == nil {
            configureFASTQMetadataDrawer()
        }
        if !isFASTQMetadataDrawerOpen {
            toggleFASTQMetadataDrawer()
        }
        fastqMetadataDrawerView?.selectDemuxTab()
    }

    func openPrimerTrimDrawer() {
        if fastqMetadataDrawerView == nil {
            configureFASTQMetadataDrawer()
        }
        if !isFASTQMetadataDrawerOpen {
            toggleFASTQMetadataDrawer()
        }
        fastqMetadataDrawerView?.selectPrimerTrimTab()
    }

    func openDedupDrawer() {
        if fastqMetadataDrawerView == nil {
            configureFASTQMetadataDrawer()
        }
        if !isFASTQMetadataDrawerOpen {
            toggleFASTQMetadataDrawer()
        }
        fastqMetadataDrawerView?.selectDedupTab()
    }

    // MARK: - Drag-to-Resize

    public func fastqMetadataDrawerDidDragDivider(_ drawer: FASTQMetadataDrawerView, deltaY: CGFloat) {
        guard let heightConstraint = fastqMetadataDrawerHeightConstraint else { return }
        let newHeight = MetagenomicsPaneSizing.clampedDrawerExtent(
            proposed: heightConstraint.constant + deltaY,
            containerExtent: view.bounds.height,
            minimumDrawerExtent: 150,
            minimumSiblingExtent: fastqDrawerVisibleHostStrip
        )
        heightConstraint.constant = newHeight
        fastqMetadataDrawerBottomConstraint?.constant = 0  // Keep visible while dragging
        view.layoutSubtreeIfNeeded()
        // Defer UserDefaults write -- mouseDragged fires at 60+ Hz
        _fastqDrawerHeightSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let height = self.fastqMetadataDrawerHeightConstraint?.constant ?? fastqDrawerHeight
                UserDefaults.standard.set(Double(height), forKey: "fastqMetadataDrawerHeight")
            }
        }
        _fastqDrawerHeightSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    public func fastqMetadataDrawerDidFinishDraggingDivider(_ drawer: FASTQMetadataDrawerView) {
        // Flush the debounced save immediately on drag end
        _fastqDrawerHeightSaveWorkItem?.cancel()
        _fastqDrawerHeightSaveWorkItem = nil
        if let height = fastqMetadataDrawerHeightConstraint?.constant {
            UserDefaults.standard.set(Double(height), forKey: "fastqMetadataDrawerHeight")
        }
    }
}
