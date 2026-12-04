// FASTQDemultiplexPlanLaunch.swift - The Demux tab's plan as the custom definition Demultiplex Barcodes runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 3.3 lane DEMUXPLAN (D1b, L8, ruling ARCH-DEMUX-PLAN-CONTROL). The Demux tab built a plan that no run read
// (DEMUX-PLAN-NO-RUN). Demultiplex… writes the plan's one step into the project as a custom definition that keeps the
// plan kit's platform (a `# kit:` line), and opens Demultiplex Barcodes on it, where the person presses Run. The layout
// is in `docs/formats/barcode-definition.md`.

import CryptoKit
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// A plan that cannot run as one definition, in words a person reads.
struct DemultiplexPlanRefusal: LocalizedError, Equatable {
    let words: String
    var errorDescription: String? { words }
}

/// The plan's one step written as a custom barcode definition. Each row's ID is its output name, and its sample name
/// column keeps the name as typed.
struct DemultiplexPlanDefinition {
    let csvText: String

    /// The typed name of a row, trimmed, or nil when it is empty (ruling C4).
    private static func typedName(of assignment: FASTQSampleBarcodeAssignment) -> String? {
        let typed = assignment.sampleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return typed.isEmpty ? nil : typed
    }

    /// The output a row makes: the one sample-name sanitizer applied to its typed name, or to its sample ID.
    static func outputName(for assignment: FASTQSampleBarcodeAssignment) -> String {
        ONTPacBioBarcodeSampleNameResolver.sanitizedSampleIdentifier(typedName(of: assignment) ?? assignment.sampleID)
    }

    init(step: DemultiplexStep, kit: BarcodeKitDefinition) throws {
        // The table of the IDT UD kit is not the kit's, so a definition written from it holds false pairs. The plan
        // refuses in the words the CLI prints for the kit id, before any file is written (IDT-UD-SEQUENCES).
        if kit.id == BarcodeKitRegistry.idtUDIndexes.id {
            throw DemultiplexError.kitSequencesUnderCheck(kitName: kit.displayName)
        }
        guard !step.sampleAssignments.isEmpty else {
            throw DemultiplexPlanRefusal(words: "The plan has no samples. Add your samples' barcodes to the table, or press Detect to find them, then press Demultiplex\u{2026} again.")
        }
        let hasSecondary = kit.barcodes.contains { $0.i5Sequence != nil }
        var lines = BarcodeKitRegistry.kit(byID: kit.id) == nil ? [] : ["# kit: \(kit.id)"]
        lines.append(hasSecondary ? "id,sequence,secondary_sequence,sample_name" : "id,sequence,sample_name")
        var outputs: [String: String] = [:]
        for row in step.sampleAssignments {
            let typed = Self.typedName(of: row)
            let label = typed.map { "The sample name \($0)" } ?? "The unnamed sample of barcode \(row.sampleID)"
            if let typed, typed.contains(where: \.isNewline) {
                throw DemultiplexPlanRefusal(words: "The sample name \(typed.replacingOccurrences(of: "\n", with: " ")) holds a line break. Type the name on one line.")
            }
            if let forward = row.forwardBarcodeID, let reverse = row.reverseBarcodeID, forward != reverse {
                throw DemultiplexPlanRefusal(words: "\(label) pairs barcode \(forward) with \(reverse). Demultiplex\u{2026} runs samples that each carry one barcode. Give each sample one barcode, or run the kit from Demultiplex Barcodes, which names its outputs by barcode and not by the names in this table.")
            }
            let output = Self.outputName(for: row)
            if output.lowercased() == "unassigned" {
                throw DemultiplexPlanRefusal(words: "\(label) makes the output name \(output), the output that holds reads with no barcode. Choose another name.")
            }
            if let other = outputs[output.lowercased()] {
                throw DemultiplexPlanRefusal(words: "\(other) and \(label.prefix(1).lowercased() + label.dropFirst()) both make the output name \(output), so two samples would share one output. Change one of the names.")
            }
            outputs[output.lowercased()] = label
            let barcode = (row.forwardBarcodeID ?? row.reverseBarcodeID).flatMap { id in kit.barcodes.first { $0.id == id } }
            // The 5' and 3' Sequence cells the person typed are the run's, and the kit's sequence fills an untyped one
            // (DEMUXPLAN K5). A cell that holds another barcode's sequence of the kit refuses (ruling BIO-DEMUX item 10).
            let i7s = kit.barcodes.map { (id: $0.id, sequence: $0.i7Sequence) }
            let typedFirst = try Self.typedSequence(
                row.forwardSequence, end: "5'", label: label, barcode: barcode, kitSequence: barcode?.i7Sequence,
                kitSequences: i7s
            )
            var first = typedFirst ?? barcode?.i7Sequence ?? row.forwardSequence
            if !hasSecondary,
               let typedLast = try Self.typedSequence(
                   row.reverseSequence, end: "3'", label: label, barcode: barcode, kitSequence: barcode?.i7Sequence,
                   kitSequences: i7s
               ) {
                if let typedFirst, typedFirst != typedLast {
                    throw DemultiplexPlanRefusal(words: "\(label) has the 5' sequence \(typedFirst) and the 3' sequence \(typedLast). \(kit.displayName) gives each sample one barcode, so the run searches one sequence. Type the same sequence in both cells.")
                }
                first = typedLast
            }
            guard let sequence = first, !sequence.isEmpty else {
                // An ID that is no barcode of the kit has no kit sequence to fall back on, so its cell is the one to fill
                // (ruling R-1, X7-9). A row with no ID at all keeps the words that send the person to the table.
                if let id = (row.forwardBarcodeID ?? row.reverseBarcodeID)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                    throw DemultiplexPlanRefusal(words: "\(label) has barcode \(id), which is not in \(kit.displayName), and no sequence. Type its sequence in the 5' Sequence cell, or choose one of the kit's barcodes.")
                }
                throw DemultiplexPlanRefusal(words: "\(label) has no barcode sequence. Choose its barcode in the table.")
            }
            var fields = [output, sequence]
            if hasSecondary {
                let i5s = kit.barcodes.compactMap { entry in entry.i5Sequence.map { (id: entry.id, sequence: $0) } }
                let singles = kit.barcodes.filter { $0.i5Sequence == nil }.map { (id: $0.id, sequence: $0.i7Sequence) }
                let typedLast = try Self.typedSequence(
                    row.reverseSequence, end: "3'", label: label, barcode: barcode, kitSequence: barcode?.i5Sequence,
                    kitSequences: i5s, singleFirstIndexes: singles
                )
                guard let secondary = typedLast ?? barcode?.i5Sequence else {
                    throw DemultiplexPlanRefusal(words: "\(label) has no second index in \(kit.displayName). Choose one of the kit's barcodes in the table.")
                }
                fields.append(secondary)
            }
            fields.append(typed ?? "")
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        csvText = lines.joined(separator: "\n") + "\n"
    }

    /// The sequence the person typed in a row's `end` cell, or nil when the cell is empty or holds the kit's sequence of
    /// the row's barcode. A cell that holds another barcode's sequence of the kit refuses in words: the drawer keeps a
    /// cell's sequence when the person changes the row's barcode ID, and a person may type another barcode's sequence on
    /// purpose, and the plan cannot tell the two apart (ruling BIO-DEMUX item 10). A row with no barcode of the kit gives
    /// its cell as it is.
    private static func typedSequence(
        _ cell: String?, end: String, label: String, barcode: BarcodeEntry?, kitSequence: String?,
        kitSequences: [(id: String, sequence: String)], singleFirstIndexes: [(id: String, sequence: String)] = []
    ) throws -> String? {
        guard let cell = cell?.uppercased(), !cell.isEmpty else { return nil }
        guard let barcode else { return cell }
        // A barcode with no second index has no kit sequence for the 3' cell, and the drawer fills that cell with its first
        // index, so a cell equal to the first index is no sequence the person typed (DEMUX-PLAN-TYPED-CELL-NO-I5). A cell
        // that holds another barcode's second index is that barcode's stale cell, and it refuses, since the run would pair
        // this barcode's first index with it (DEMUX-NO-I5-STALE-3PRIME-CELL-TYPED, ruling 6 of the W3-3 review). So does a
        // cell that holds the first index of another barcode with no second index, `singleFirstIndexes`, which the drawer
        // filled for that barcode (DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX).
        guard let kitSequence else {
            if cell == barcode.i7Sequence.uppercased() { return nil }
            if kitSequences.contains(where: { $0.sequence.uppercased() == cell }) {
                throw DemultiplexPlanRefusal(words: "\(label) has the barcode \(barcode.id), which has no second index in the kit, and its \(end) Sequence cell holds \(cell), the second index of another barcode. Type the second index this sample's reads carry in that cell, or choose a barcode with a second index in the table.")
            }
            if let other = singleFirstIndexes.first(where: { $0.sequence.uppercased() == cell }) {
                throw DemultiplexPlanRefusal(words: "\(label) has the barcode \(barcode.id), which has no second index in the kit, and its \(end) Sequence cell holds \(cell), the first index of barcode \(other.id), which has no second index either. Type the second index this sample's reads carry in that cell, or choose a barcode with a second index in the table. To pair \(barcode.id) with \(cell) on purpose, give \(barcode.id) that sequence as its second index in the kit.")
            }
            return cell
        }
        if cell == kitSequence.uppercased() { return nil }
        let others = kitSequences.filter { $0.id != barcode.id && $0.sequence.uppercased() == cell }
        if let other = others.first {
            // One barcode with the sequence is the one to choose. An index several barcodes share (a TruSeq HT Dual index
            // is shared by 8 or 12) names the first and counts the rest, and the right barcode is the one with the
            // person's pair of indexes (DEMUX-K5-WORDS-NAME-FIRST-OF-SHARED-INDEX).
            let rest = others.count - 1
            let owners = rest == 0 ? other.id : "\(other.id) and \(rest) other barcode\(rest == 1 ? "" : "s")"
            let advice = rest == 0 ? "Choose \(other.id) as its barcode" : "Choose the barcode with your pair of indexes"
            throw DemultiplexPlanRefusal(words: "\(label) has the barcode \(barcode.id), and its \(end) Sequence cell holds \(cell), the sequence of \(owners). \(advice), or clear the cell to use \(barcode.id)'s sequence.")
        }
        return cell
    }

    /// A CSV field, quoted as RFC 4180 quotes one when it holds a comma, a quote or a tab.
    private static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\t" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// What Demultiplex… opens: the plan's definition in the project and the dataset it splits.
@MainActor
struct FASTQDemultiplexPlanLaunch {
    let definitionURL: URL
    let inputURLs: [URL]
    let step: DemultiplexStep

    /// Writes the plan's definition into `<project>/Barcode Definitions/` only after every check passes. The file name
    /// carries the first 12 hex digits of the definition's SHA-256, so a definition is never rewritten: two datasets
    /// with one name get two files, and the same plan reuses its file (ruling C2).
    static func make(
        plan: DemultiplexPlan, kits: [BarcodeKitDefinition], datasetURL: URL?, projectURL: URL?
    ) throws -> Self {
        let steps = plan.steps.sorted { $0.ordinal < $1.ordinal }
        guard steps.count <= 1 else {
            throw DemultiplexPlanRefusal(words: "This dataset's saved plan holds \(steps.count) steps, and the Demux tab shows only the first. Demultiplex\u{2026} runs a plan of one step, so run each step from Demultiplex Barcodes with its own kit.")
        }
        guard plan.compositeSampleNames.isEmpty else {
            throw DemultiplexPlanRefusal(words: "This dataset's saved plan names samples across steps, which the Demux tab cannot show. Demultiplex\u{2026} runs a plan of one step, so run each step from Demultiplex Barcodes with its own kit.")
        }
        guard let step = steps.first, let datasetURL else {
            throw DemultiplexPlanRefusal(words: "There is no plan or dataset to demultiplex. Open a FASTQ dataset, set its plan in the Demux tab, then press Demultiplex\u{2026} again.")
        }
        guard let projectURL else {
            throw DemultiplexPlanRefusal(words: "This dataset is outside a project, so there is no project folder to keep the plan's barcode definition in. Add the dataset to a project, then press Demultiplex\u{2026} again.")
        }
        // A kit that left the picker, as the unchecked IDT UD kit did, still resolves, so an older plan on it meets the
        // kit's own refusal and not "not a kit this version knows" (IDT-UD-TABLE-UNVERIFIED, rulings BIO-a.md:35).
        guard let kit = kits.first(where: { $0.id == step.barcodeKitID })
            ?? BarcodeKitRegistry.kit(byID: step.barcodeKitID) else {
            throw DemultiplexPlanRefusal(words: "The plan's kit \(step.barcodeKitID) is not a kit this version knows. Choose a kit in the Demux tab.")
        }
        let data = Data(try DemultiplexPlanDefinition(step: step, kit: kit).csvText.utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(12)
        let folder = projectURL.appendingPathComponent("Barcode Definitions", isDirectory: true)
        let name = "\(datasetURL.deletingPathExtension().lastPathComponent) demux plan \(digest).csv"
        let url = folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try DurableReplace.replace(data, named: name, in: folder)
        }
        return Self(definitionURL: url, inputURLs: [datasetURL], step: step)
    }

    /// Sets Demultiplex Barcodes to the plan's definition, location, error rate, distances, trim, Min Overlap and Allow
    /// indels. When a row of the
    /// plan records the read-name route, as Detect's Proceed writes it for a count from the read names, the engine is
    /// Read Names, which writes `--engine header-index`, so the plan's route no longer rests on the probe (ruling
    /// ARCH-DEMUX-PLAN-CONTROL C5, ARCH pin 6). Otherwise the engine stays at the dialog's default, which writes no
    /// `--engine`, so the route owner chooses the route (L4).
    func configure(_ state: FASTQOperationDialogState) {
        state.demultiplexBarcodeSource = .customDefinition
        state.setAuxiliaryInput(definitionURL, for: .barcodeDefinition)
        if step.sampleAssignments.contains(where: { $0.recordedDemultiplexRoute == .headerIndex }) {
            state.demultiplexEngine = .headerIndex
        }
        switch step.barcodeLocation {
        // The Location picker's own tags, which the chance caption reads too. The CLI takes them as `--location`.
        case .fivePrime: state.demultiplexLocation = "fiveprime"
        case .threePrime: state.demultiplexLocation = "threeprime"
        case .bothEnds: state.demultiplexLocation = "bothends"
        }
        state.demultiplexErrorRate = step.errorRate
        state.demultiplexMaxDistanceFrom5Prime = step.maxSearchDistance5Prime
        state.demultiplexMaxDistanceFrom3Prime = step.maxSearchDistance3Prime
        state.demultiplexTrimBarcodes = step.trimBarcodes
        // The Demux tab's Min Overlap and Allow indels (ruling BIO-DEMUX item 8). The step's reverse complement is no
        // setting a person chose, so it is not carried (BIO-DEMUX Question 3).
        state.demultiplexMinimumOverlap = step.minimumOverlap
        state.demultiplexAllowIndels = step.allowIndels
    }
}
