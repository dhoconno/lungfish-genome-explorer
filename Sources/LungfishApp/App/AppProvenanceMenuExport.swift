// AppProvenanceMenuExport.swift - Check the current loose file before File > Export > Provenance
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishWorkflow

/// Snapshot only the URLs on the main actor. A different selection invalidates the pending sheet.
struct AppProvenanceMenuSelection: Equatable, Sendable {
    let project: URL?
    let viewerCandidates: [URL?]
    let sidebarSelection: URL?

    func reading() -> (resolution: AppProvenanceExportResolution, shape: ProvenanceEnvelopeReader.RecordShape?) {
        var shape: ProvenanceEnvelopeReader.RecordShape?
        let resolution = AppProvenanceExportSourceResolver.resolve(
            viewerCandidates: viewerCandidates, sidebarSelection: sidebarSelection,
            findRecord: { url in
                guard let found = ProvenanceRecorder.findProvenanceReading(for: url) else { return nil }
                shape = found.reading.shape
                return (sidecarURL: found.sidecarURL, envelope: found.reading.envelope)
            }
        )
        return (resolution, shape)
    }
}

/// This check is for the File menu's sheets. The CLI independently checks the input it receives
/// and rechecks it after staging. No file hashing is added to selection or menu validation.
struct AppProvenanceMenuExport: Sendable {
    let request: ProvenanceExportRequest
    let gate: ProvenanceExportPinGate
    private let file: ProvenanceFileStamp?
    private let record: ProvenanceFileStamp?

    static func prepare(
        selection: AppProvenanceMenuSelection, format: ProvenanceExportFormat
    ) async throws -> Self? {
        try Task.checkCancellation()
        let current = selection.reading()
        switch current.resolution {
        case .resolved(let source):
            return try Self(source: source, shape: current.shape ?? .envelope, format: format)
        case .unresolvedSelection:
            return nil
        case .noCurrentSource:
            let envelopes = await ProvenanceRecorder.shared.canonicalEnvelopes()
            guard let envelope = envelopes.first(where: { $0.status == .completed }) else { return nil }
            try Task.checkCancellation()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lungfish-provenance-export-\(envelope.id.uuidString)")
                .appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            try ProvenanceWriter(signingProvider: nil).write(envelope, toSidecar: url)
            return try Self(
                source: .init(selectedURL: url, sourceSidecarURL: url, envelope: envelope),
                shape: .envelope, format: format
            )
        }
    }

    private static var changed: ProvenanceError {
        .exportFailed("The selected file or its record changed. Check both files and try the export again.")
    }

    init(
        source: AppProvenanceExportSource, shape: ProvenanceEnvelopeReader.RecordShape, format: ProvenanceExportFormat
    ) throws {
        try Task.checkCancellation()
        let input = source.selectedURL
        let sidecar = source.sourceSidecarURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: input.path, isDirectory: &directory) else { throw Self.changed }
        if input.standardizedFileURL.path == sidecar.standardizedFileURL.path || directory.boolValue {
            // A request for the record itself or for a bundle retains its historical meaning.
            file = nil
            record = nil
            request = .init(envelope: source.envelope, sourceSidecarURL: sidecar, selectedURL: input, shape: shape, format: format)
        } else {
            // The first lookup only identified a candidate. Use a fresh reading between stamps
            // for both the file check and the pin sheet, preserving the finder's typed records.
            guard let stamp = ProvenanceFileStamp(url: sidecar),
                  let current = ProvenanceRecorder.findProvenanceReading(for: input),
                  current.sidecarURL.standardizedFileURL.path == sidecar.standardizedFileURL.path,
                  ProvenanceFileStamp(url: sidecar) == stamp else { throw Self.changed }
            do {
                file = try current.reading.envelope.validateOutputFile(at: input, recordURL: sidecar) {
                    try Task.checkCancellation()
                }
            } catch let error as CancellationError {
                throw error
            } catch {
                throw ProvenanceError.exportFailed(
                    "Could not verify the selected file against the size and SHA-256 in its record. "
                    + "Restore the matching file and record or repeat the operation in a new location."
                )
            }
            record = stamp
            request = .init(
                envelope: current.reading.envelope, sourceSidecarURL: sidecar, selectedURL: input,
                shape: current.reading.shape, format: format
            )
        }
        try Task.checkCancellation()
        gate = request.pinGate(exporter: ProvenanceExporter())
        try checkCurrent()
    }

    /// Repeat after the panel. A new adjacent record can outrank an unchanged folder record.
    func checkCurrent() throws {
        try Task.checkCancellation()
        guard let file, let record, let sidecar = request.sourceSidecarURL else { return }
        let input = request.selectedURL
        guard let winner = ProvenanceRecorder.findProvenanceReading(for: input),
              winner.sidecarURL.standardizedFileURL.path == sidecar.standardizedFileURL.path,
              ProvenanceFileStamp(url: input) == file,
              ProvenanceFileStamp(url: sidecar) == record else { throw Self.changed }
    }
}
