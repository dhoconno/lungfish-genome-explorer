// BAMPrimerTrimSubcommand.swift - lungfish-cli bam primer-trim
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension BAMCommand {
    /// Errors raised by `bam primer-trim` before delegating to the pipeline. Conforms
    /// to `LocalizedError` so `error.localizedDescription` carries the message text
    /// (ArgumentParser's `ValidationError` does not).
    struct PrimerTrimRuntimeError: Error, LocalizedError, Sendable {
        let message: String
        var errorDescription: String? { message }
    }

    /// Result returned by `executeForTesting`. Mirrors the CLI's `runComplete`
    /// payload but is consumable from Swift tests without re-parsing JSON.
    struct PrimerTrimAdoptionResult: Sendable {
        let trackInfo: AlignmentTrackInfo
        let bamURL: URL
        let indexURL: URL
        let provenanceSidecarURL: URL
    }

    /// One step of the run. JSON mode writes it as a shared `CLIEvent` line
    /// through `CLIEventEmitter`, and text mode prints its message, so this
    /// type never reaches the wire itself.
    struct PrimerTrimEvent: Codable, Sendable {
        let event: String
        let progress: Double?
        let message: String
        let bundlePath: String?
        let sourceAlignmentTrackID: String?
        let outputAlignmentTrackID: String?
        let outputAlignmentTrackName: String?
        let bamPath: String?
        let baiPath: String?
        let provenanceSidecarPath: String?
    }

    struct PrimerTrimSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "primer-trim",
            abstract: "Trim amplicon primers from a bundle BAM and adopt the result as a new alignment track"
        )

        @Option(name: .customLong("bundle"), help: "Path to the reference bundle directory (.lungfishref)")
        var bundlePath: String

        @Option(name: .customLong("alignment-track"), help: "Source alignment track identifier")
        var alignmentTrackID: String

        @Option(name: .customLong("scheme"), help: "Path to the .lungfishprimers bundle directory")
        var schemePath: String

        @Option(name: .customLong("name"), help: "Display name for the new primer-trimmed alignment track")
        var outputTrackName: String

        @Option(
            name: .customLong("target-reference"),
            help: "Override the @SQ SN used to resolve the primer scheme (defaults to the primer scheme's canonical accession)"
        )
        var targetReferenceName: String?

        @Option(name: .customLong("ivar-min-quality"), help: "Minimum Phred quality for the sliding-window trim")
        var ivarMinQuality: Int = 20

        @Option(name: .customLong("ivar-min-length"), help: "Minimum read length to retain after trimming")
        var ivarMinLength: Int = 30

        @Option(name: .customLong("ivar-sliding-window"), help: "Sliding-window width for ivar trim")
        var ivarSlidingWindow: Int = 4

        @Option(name: .customLong("ivar-primer-offset"), parsing: .unconditional, help: "Primer coordinate offset (bp)")
        var ivarPrimerOffset: Int = 0

        @OptionGroup var globalOptions: TextAndJSONGlobalOptions

        static func parse(_ arguments: [String]) throws -> Self {
            let trimmed = arguments.first == configuration.commandName
                ? Array(arguments.dropFirst())
                : arguments
            guard let parsed = try Self.parseAsRoot(trimmed) as? Self else {
                throw ValidationError("Failed to parse bam primer-trim arguments.")
            }
            return parsed
        }

        func validate() throws {
            if bundlePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError("--bundle must not be empty.")
            }
            if alignmentTrackID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError("--alignment-track must not be empty.")
            }
            if schemePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError("--scheme must not be empty.")
            }
            if outputTrackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError("--name must not be empty.")
            }
        }

        /// Runs the trim so that SIGTERM cancels it instead of ending the command (Phase 2.11 lane S61,
        /// decisions P2 and C5). The Primer Trim row stops this command with SIGTERM and gives it
        /// `operationGrace`. Cancelling the task stops ivar and samtools through `NativeToolRunner`, the
        /// staging folder goes, and the bundle is not changed. The run is recorded as cancelled under
        /// the bundle's `provenance/cancelled` folder, the stream ends with one `failed` line, and the
        /// command exits 125. A second SIGTERM ends the command at once.
        func run() async throws {
            let resolvedGlobalOptions = try globalOptions.resolved(with: ProcessInfo.processInfo.arguments)
            let format = resolvedGlobalOptions.outputFormat
            let quiet = resolvedGlobalOptions.quiet
            let emit: @Sendable (String) -> Void = { line in
                if format == .text && quiet {
                    return
                }
                printEventLine(line)
            }
            let startedAt = Date()
            let ran = await runCancellingOnSIGTERM { [self] in
                try await execute(
                    emit: emit, format: format,
                    cancelling: { Task.isCancelled || SIGTERMCancellation.signalCaught }
                )
            }
            guard case .failure(let error) = ran else { return }
            if error is CancellationError || SIGTERMCancellation.signalCaught {
                let output = AlignmentWorkflowLeafOutput(eventsOn: format == .json, quiet: quiet, emit: emit)
                throw output.cancelled(
                    "Primer trim cancelled. The bundle was not changed.",
                    record: cancelledRecord(startedAt: startedAt)
                )
            }
            throw error
        }

        /// The record of a run that SIGTERM cancelled, in the bundle's `provenance/cancelled` folder. It
        /// names the command and claims no output.
        private func cancelledRecord(startedAt: Date) -> CancelledAlignmentWorkflowRecord {
            let bundleURL = URL(fileURLWithPath: bundlePath)
            var argv = [
                CLICommandIdentity.executableName, "bam", "primer-trim",
                "--bundle", bundleURL.path,
                "--alignment-track", alignmentTrackID,
                "--scheme", URL(fileURLWithPath: schemePath).path,
                "--name", outputTrackName,
                "--ivar-min-quality", String(ivarMinQuality),
                "--ivar-min-length", String(ivarMinLength),
                "--ivar-sliding-window", String(ivarSlidingWindow),
                "--ivar-primer-offset", String(ivarPrimerOffset),
            ]
            if let targetReferenceName, !targetReferenceName.isEmpty {
                argv += ["--target-reference", targetReferenceName]
            }
            return CancelledAlignmentWorkflowRecord(
                workflow: "lungfish bam primer-trim",
                argv: argv,
                explicit: ["alignmentTrack": .string(alignmentTrackID), "outputTrackName": .string(outputTrackName)],
                note: "Cancelled before the trimmed alignment was adopted. The bundle was not changed.",
                startedAt: startedAt,
                url: CancelledAlignmentWorkflowRecord.newURL(
                    in: CancelledAlignmentWorkflowRecord.folder(in: bundleURL),
                    workflow: "lungfish bam primer-trim"
                )
            )
        }

        func executeForTesting(emit: @escaping (String) -> Void) async throws -> BAMCommand.PrimerTrimAdoptionResult {
            try await execute(emit: emit, format: .text)
        }

        /// - Parameter cancelling: Whether the run is being cancelled. A failure that a cancel causes
        ///   writes no `failed` line, since `run()` ends the stream with the cancelled one.
        private func execute(
            emit: @escaping (String) -> Void,
            format: OutputFormat,
            cancelling: @escaping @Sendable () -> Bool = { false }
        ) async throws -> BAMCommand.PrimerTrimAdoptionResult {
            let bundleURL = URL(fileURLWithPath: bundlePath)
            let schemeURL = URL(fileURLWithPath: schemePath)

            let events = CLIEventEmitter(enabled: format == .json, emit: emit)
            let emitEvent: (BAMCommand.PrimerTrimEvent) -> Void = { event in
                if event.event == "runFailed", cancelling() { return }
                switch format {
                case .json:
                    events.emit(cliEvent(from: event), artifacts: artifacts(from: event))
                case .text:
                    emit(event.message)
                default:
                    // OutputFormat has cases beyond .text/.json (e.g. .yaml) that this command
                    // does not produce a structured form for. Mirror .text so the user still
                    // sees progress lines.
                    emit(event.message)
                }
            }

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "runStart",
                progress: 0.0,
                message: "Starting primer trim",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))

            // Resolve the bundle and source alignment track.
            let manifest: BundleManifest
            do {
                manifest = try BundleManifest.load(from: bundleURL)
            } catch {
                let wrapped = BAMCommand.PrimerTrimRuntimeError(
                    message: "Failed to load bundle manifest at \(bundleURL.path): \(error.localizedDescription)"
                )
                emitFailure(error: wrapped, emitEvent: emitEvent, bundleURL: bundleURL)
                throw wrapped
            }
            guard let sourceTrack = manifest.alignments.first(where: { $0.id == alignmentTrackID }) else {
                let err = BAMCommand.PrimerTrimRuntimeError(message: "Alignment track '\(alignmentTrackID)' not found in bundle manifest.")
                emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                throw err
            }
            // The bundle's resolver finds a BAM linked by an absolute path or by its bookmark (ALIGNMENT-SOURCEPATH-JOIN-SITES).
            // A file that is not there keeps its words. Any other refusal, such as a path that leaves the bundle, gives the resolver's own.
            let sourceBAMPath: String
            do {
                sourceBAMPath = try ReferenceBundle(url: bundleURL, manifest: manifest).resolveAlignmentPath(sourceTrack)
            } catch ReferenceBundleError.missingFile {
                let err = BAMCommand.PrimerTrimRuntimeError(message: "Source BAM missing on disk at \(sourceTrack.sourcePath).")
                emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                throw err
            } catch {
                let err = BAMCommand.PrimerTrimRuntimeError(
                    message: "The source BAM of alignment track '\(sourceTrack.id)' cannot be used. \(error.localizedDescription)"
                )
                emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                throw err
            }
            let sourceBAMURL = URL(fileURLWithPath: sourceBAMPath)

            // Reject name collisions deterministically before touching disk.
            if manifest.alignments.contains(where: { $0.name == outputTrackName }) {
                let err = BAMCommand.PrimerTrimRuntimeError(message: "An alignment track named '\(outputTrackName)' already exists in this bundle.")
                emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                throw err
            }

            // Load the primer scheme.
            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "preflightStart",
                progress: 0.02,
                message: "Resolving primer scheme",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))
            let scheme: PrimerSchemeBundle
            do {
                scheme = try PrimerSchemeBundle.load(from: schemeURL)
            } catch {
                emitFailure(error: error, emitEvent: emitEvent, bundleURL: bundleURL)
                throw error
            }

            // Read the BAM's own @SQ names first, whatever `--target-reference` says (F12, KNOWN-ISSUES-BIO-2 Q2). iVar
            // matches primers to reads by position and ignores sequence names, so a trim of a BAM of several sequences
            // clips the reads on the other sequences with this scheme's primers, with no words. Such a BAM is refused
            // here, before iVar runs, and a scheme of several sequences is refused by `PrimerSchemeResolver` (REV-F10 B2).
            let bamReferences: [String]
            do {
                bamReferences = try await BAMRegionMatcher.readBAMReferences(
                    bamURL: sourceBAMURL,
                    runner: NativeToolRunner.shared
                )
            } catch {
                let wrapped = BAMCommand.PrimerTrimRuntimeError(
                    message: "Failed to read the BAM header of \(sourceBAMURL.path), which primer trim checks before it runs: \(error.localizedDescription)"
                )
                emitFailure(error: wrapped, emitEvent: emitEvent, bundleURL: bundleURL)
                throw wrapped
            }
            if let refusal = Self.severalSequencesRefusal(bamReferences) {
                let err = BAMCommand.PrimerTrimRuntimeError(message: refusal)
                emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                throw err
            }

            // Determine the target reference name.
            //
            // An explicit `--target-reference` override is trusted as-is.
            // Otherwise, defaulting blindly to the scheme's canonical accession is
            // wrong whenever the BAM was mapped against an *equivalent* accession
            // (e.g. scheme keyed on `MN908947.3`, BAM `@SQ SN:NC_045512.2`):
            // `PrimerSchemeResolver.resolve` would see `targetReferenceName ==
            // canonical`, treat it as a canonical match, and hand `ivar trim` a BED
            // whose chromosome column names nothing in the BAM -- silently
            // trimming zero primers. Resolve the scheme's canonical/equivalent
            // accessions against the BAM's own `@SQ SN` names first (exact, then
            // version-suffix-insensitive via `PrimerSchemeResolver.accessionsMatch`),
            // and use the BAM's own name so the resolver's equivalent-accession BED
            // rewrite actually fires. Fail loudly if nothing matches at all.
            let trimmedOverride = (targetReferenceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let targetReference: String
            if !trimmedOverride.isEmpty {
                targetReference = trimmedOverride
            } else {
                let knownAccessions = scheme.manifest.knownReferenceNames
                if let exactMatch = bamReferences.first(where: { knownAccessions.contains($0) }) {
                    targetReference = exactMatch
                } else if let aliasMatch = bamReferences.first(where: { bamName in
                    knownAccessions.contains { PrimerSchemeResolver.accessionsMatch($0, bamName) }
                }) {
                    targetReference = aliasMatch
                } else {
                    let err = BAMCommand.PrimerTrimRuntimeError(
                        message: "Primer scheme '\(scheme.manifest.name)' targets \(knownAccessions.joined(separator: ", ")), " +
                            "but the BAM's @SQ reference names are \(bamReferences.isEmpty ? "empty" : bamReferences.joined(separator: ", ")). " +
                            "Pass --target-reference to override."
                    )
                    emitFailure(error: err, emitEvent: emitEvent, bundleURL: bundleURL)
                    throw err
                }
            }
            let workflowCommand = [
                CLICommandIdentity.executableName, "bam", "primer-trim",
                "--bundle", bundleURL.path,
                "--alignment-track", alignmentTrackID,
                "--scheme", schemeURL.path,
                "--name", outputTrackName,
                "--target-reference", targetReference,
                "--ivar-min-quality", String(ivarMinQuality),
                "--ivar-min-length", String(ivarMinLength),
                "--ivar-sliding-window", String(ivarSlidingWindow),
                "--ivar-primer-offset", String(ivarPrimerOffset)
            ]

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "preflightComplete",
                progress: 0.08,
                message: "Scheme: \(scheme.manifest.name) (\(scheme.manifest.primerCount) primers)",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))

            // Stage outputs in a temp directory. Adoption moves them into the bundle on success.
            let stagingRoot = try ProjectTempDirectory.create(
                prefix: "primer-trim-",
                contextURL: bundleURL,
                policy: .systemOnly
            )
            defer { try? FileManager.default.removeItem(at: stagingRoot) }
            let stagedBAMURL = stagingRoot.appendingPathComponent("trimmed.bam")

            let request = BAMPrimerTrimRequest(
                sourceBAMURL: sourceBAMURL,
                primerSchemeBundle: scheme,
                outputBAMURL: stagedBAMURL,
                minReadLength: ivarMinLength,
                minQuality: ivarMinQuality,
                slidingWindow: ivarSlidingWindow,
                primerOffset: ivarPrimerOffset,
                workflowCommand: workflowCommand
            )

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "stageStart",
                progress: 0.10,
                message: "ivar trim",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))

            let pipelineResult: BAMPrimerTrimResult
            let emitterBox = PrimerTrimEventEmitter(emitEvent)
            let bundlePathString = bundleURL.path
            let sourceTrackID = alignmentTrackID
            let outputName = outputTrackName
            do {
                pipelineResult = try await BAMPrimerTrimPipeline.run(
                    request,
                    targetReferenceName: targetReference,
                    runner: NativeToolRunner.shared,
                    progress: { progress, message in
                        emitterBox.emit(BAMCommand.PrimerTrimEvent(
                            event: "stageProgress",
                            progress: 0.10 + (progress * 0.70),  // map pipeline 0–1 onto 0.10–0.80
                            message: message,
                            bundlePath: bundlePathString,
                            sourceAlignmentTrackID: sourceTrackID,
                            outputAlignmentTrackID: nil,
                            outputAlignmentTrackName: outputName,
                            bamPath: nil,
                            baiPath: nil,
                            provenanceSidecarPath: nil
                        ))
                    }
                )
            } catch {
                emitFailure(error: error, emitEvent: emitEvent, bundleURL: bundleURL)
                throw error
            }

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "stageComplete",
                progress: 0.80,
                message: "Pipeline complete; adopting into bundle",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))

            // Adopt the trimmed BAM as a new alignment track.
            //
            // Rollback discipline: the provenance sidecar is NOT a known artifact to
            // PreparedAlignmentAttachmentService, so we have to land it ourselves.
            // We compute the final BAM path up-front from the pre-generated outputTrackID
            // (PreparedAlignmentAttachmentService names the BAM "<trackID>.bam" inside
            // <bundle>/<relativeDirectory>) and write the sidecar to its final location
            // BEFORE invoking attach. If attach then fails, the catch removes the orphan
            // sidecar — leaving the bundle fully unchanged. If attach succeeds, the
            // sidecar is already in place with final bundle paths; a later rewrite only
            // refreshes those records from the final files.
            let outputTrackID = Self.makeTrackID()
            let relativeDirectory = "alignments/primer-trimmed"
            let finalBAMURL = bundleURL
                .appendingPathComponent(relativeDirectory, isDirectory: true)
                .appendingPathComponent("\(outputTrackID).bam")
            let finalSidecarURL = PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: finalBAMURL)

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "attachStart",
                progress: 0.90,
                message: "Adopting trimmed BAM into bundle",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: outputTrackID,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))

            // Land a final-path sidecar BEFORE attach so a failed attach can be
            // cleanly rolled back, and so any post-attach rewrite failure still
            // leaves provenance pointing at the bundle-owned payload paths. The
            // checksum and size values are preserved from the staged outputs here;
            // after attach succeeds, the sidecar is refreshed from the final files.
            do {
                try FileManager.default.createDirectory(
                    at: finalSidecarURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let finalIndexURL = URL(fileURLWithPath: finalBAMURL.path + ".bai")
                let provisionalFinalProvenance = pipelineResult.provenance.relocatingFinalOutputs(
                    outputBAMURL: finalBAMURL,
                    outputBAMIndexURL: finalIndexURL
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(provisionalFinalProvenance).write(to: finalSidecarURL, options: .atomic)
            } catch {
                emitFailure(error: error, emitEvent: emitEvent, bundleURL: bundleURL)
                throw error
            }

            let attachmentService = PreparedAlignmentAttachmentService()
            let attachmentRequest = PreparedAlignmentAttachmentRequest(
                bundleURL: bundleURL,
                stagedBAMURL: pipelineResult.outputBAMURL,
                stagedIndexURL: pipelineResult.outputBAMIndexURL,
                outputTrackID: outputTrackID,
                outputTrackName: outputTrackName,
                relativeDirectory: relativeDirectory
            )
            let attachment: PreparedAlignmentAttachmentResult
            do {
                attachment = try await attachmentService.attach(request: attachmentRequest)
            } catch {
                // Rollback: attach failed, so the manifest was not updated and the BAM/BAI
                // were not promoted. Remove the orphan sidecar so the bundle is fully
                // unchanged (no half-state).
                try? FileManager.default.removeItem(at: finalSidecarURL)
                emitFailure(error: error, emitEvent: emitEvent, bundleURL: bundleURL)
                throw error
            }

            do {
                let finalProvenance = pipelineResult.provenance.relocatingFinalOutputs(
                    outputBAMURL: attachment.bamURL,
                    outputBAMIndexURL: attachment.indexURL
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(finalProvenance).write(to: finalSidecarURL, options: .atomic)
            } catch {
                // A final-path sidecar was already written before attach. Keep the
                // successful attachment rather than reporting a failed command with a
                // valid bundle state.
            }

            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "attachComplete",
                progress: 0.97,
                message: "Adopted track \(attachment.trackInfo.name)",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: attachment.trackInfo.id,
                outputAlignmentTrackName: attachment.trackInfo.name,
                bamPath: attachment.bamURL.path,
                baiPath: attachment.indexURL.path,
                provenanceSidecarPath: finalSidecarURL.path
            ))
            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "runComplete",
                progress: 1.0,
                message: "Primer trim complete",
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: attachment.trackInfo.id,
                outputAlignmentTrackName: attachment.trackInfo.name,
                bamPath: attachment.bamURL.path,
                baiPath: attachment.indexURL.path,
                provenanceSidecarPath: finalSidecarURL.path
            ))

            return BAMCommand.PrimerTrimAdoptionResult(
                trackInfo: attachment.trackInfo,
                bamURL: attachment.bamURL,
                indexURL: attachment.indexURL,
                provenanceSidecarURL: finalSidecarURL
            )
        }

        private func emitFailure(
            error: Error,
            emitEvent: (BAMCommand.PrimerTrimEvent) -> Void,
            bundleURL: URL
        ) {
            emitEvent(BAMCommand.PrimerTrimEvent(
                event: "runFailed",
                progress: nil,
                message: error.localizedDescription,
                bundlePath: bundleURL.path,
                sourceAlignmentTrackID: alignmentTrackID,
                outputAlignmentTrackID: nil,
                outputAlignmentTrackName: outputTrackName,
                bamPath: nil,
                baiPath: nil,
                provenanceSidecarPath: nil
            ))
        }

        private static func makeTrackID() -> String {
            "aln_\(String(UUID().uuidString.prefix(8)))"
        }

        /// The words that refuse a BAM whose header lists more than one sequence, naming the first five and counting the
        /// rest, or nil for a BAM of one sequence or none (F12, KNOWN-ISSUES-BIO-2 item 2). The header rule also refuses a
        /// BAM whose other sequences hold no reads, whose trim would be right. BIO's ruling takes that refusal in words as
        /// the safe side, and the rule closes every route of its table, `--target-reference` included.
        static func severalSequencesRefusal(_ references: [String]) -> String? {
            guard references.count > 1 else { return nil }
            let named = references.prefix(5).joined(separator: ", ")
            let listed = references.count > 5 ? "\(named) and \(references.count - 5) more" : named
            return "Primer trim did not run. The BAM is mapped to a reference of \(references.count) sequences (\(listed)). "
                + "iVar matches primers to reads by position and ignores sequence names, so one trim would clip reads on "
                + "the other sequences with this scheme's primers. " + PrimerSchemeResolver.oneSequenceAtATimeAdvice
        }
    }
}

/// Maps a step onto the shared `CLIEvent` wire schema, which
/// `CLIEventEmitter` writes as a version 2 line, instead of
/// `PrimerTrimEvent`'s own ad hoc JSON shape. The completion folds the
/// trimmed BAM, its index and its record into `complete`'s `outputs` in the
/// fixed version 1 order `[bamPath, baiPath, provenanceSidecarPath]`, and the
/// track into a `"trackID=… trackName=…"` message, matching `VariantsCommand`'s
/// pattern. A version 1 `CLIPrimerTrimRunner` finds each file by its place
/// in `outputs`, so that order never changes.
private func cliEvent(from event: BAMCommand.PrimerTrimEvent) -> CLIEvent {
    switch event.event {
    case "runStart":
        return .start(message: event.message)
    case "stageProgress":
        return .progress(fraction: event.progress ?? 0, message: event.message)
    case "attachComplete":
        let trackID = event.outputAlignmentTrackID ?? ""
        let trackName = event.outputAlignmentTrackName ?? ""
        return .log(level: .info, message: "trackID=\(trackID) trackName=\(trackName): \(event.message)")
    case "runComplete":
        let outputs = [event.bamPath, event.baiPath, event.provenanceSidecarPath].compactMap { $0 }
        let trackID = event.outputAlignmentTrackID ?? ""
        let trackName = event.outputAlignmentTrackName ?? ""
        return .complete(outputs: outputs, message: "trackID=\(trackID) trackName=\(trackName)")
    case "runFailed":
        return .failed(message: event.message, detail: nil)
    default:
        // Every other named step (preflightStart, preflightComplete,
        // stageStart, stageComplete, attachStart) is a plain narration line.
        return .log(level: .info, message: event.message)
    }
}

/// The typed artifacts of the completion, one each for the trimmed BAM, its
/// index and its record, which a version 2 `CLIPrimerTrimRunner` reads by
/// role. Every other step carries none.
private func artifacts(from event: BAMCommand.PrimerTrimEvent) -> [CLIEventArtifact] {
    guard event.event == "runComplete",
          let bamPath = event.bamPath,
          let baiPath = event.baiPath,
          let recordPath = event.provenanceSidecarPath else {
        return []
    }
    return [
        CLIEventArtifact(
            kind: FormatIdentifier.bam.id,
            path: bamPath,
            role: CLIEventArtifact.Role.alignment,
            provenancePath: recordPath
        ),
        CLIEventArtifact(
            kind: FormatIdentifier.bai.id,
            path: baiPath,
            role: CLIEventArtifact.Role.alignmentIndex,
            provenancePath: recordPath
        ),
        CLIEventArtifact(kind: "provenance", path: recordPath, role: CLIEventArtifact.Role.provenance),
    ]
}

private final class PrimerTrimEventEmitter: @unchecked Sendable {
    let emit: (BAMCommand.PrimerTrimEvent) -> Void

    init(_ emit: @escaping (BAMCommand.PrimerTrimEvent) -> Void) {
        self.emit = emit
    }
}
