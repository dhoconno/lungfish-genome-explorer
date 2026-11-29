// BlastSubmitCommand.swift - `blast submit`, BLAST the sequences of a query FASTA against NCBI
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import CryptoKit
import Foundation
import LungfishCore
import LungfishWorkflow

extension BlastCommand {

    /// BLASTs every sequence of a FASTA file and saves the result beside a copy of the query (Phase 2.11
    /// lane A65, plan decision C1). The viewers' BLAST actions write their reads or contigs to a query
    /// file and run this leaf, so the row of each one names a command. The query reaches NCBI from the
    /// file and never as command-line text. SIGTERM exits 125, as the app's other CLI routes do, and leaves
    /// the search as it stands with no record, since the search lives on (ARCH-BLAST-RESILIENCE item 14).
    struct SubmitSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "submit",
            abstract: "BLAST the sequences of a FASTA file against NCBI",
            discussion: """
            Submits every sequence of the query FASTA to NCBI BLAST and saves the result in the \
            --output folder, beside a copy of the query. The record names the copy's SHA-256 and \
            the lineage options, which say which result, sample, taxon or contig and which \
            subsample the sequences came from.

            \(BlastSearchWords.commandLineConsent(stays: "in --output"))

            \(BlastContactAddress.Words.commandHelp)
            """
        )

        static let workflowName = "lungfish blast submit"

        // MARK: - Options

        @Option(name: .customLong("query"), help: "FASTA file of the sequences to BLAST")
        var queryPath: String

        @Option(
            name: .customLong("output"),
            help: "Result folder to create, which gets query.fasta, blast-result.json and its provenance"
        )
        var outputPath: String

        @Option(name: .customLong("name"), help: "Label of the search in the result (default: the query's file name)")
        var label: String?

        @Option(
            name: .customLong("taxid"),
            help: "Taxon the sequences were assigned to, recorded. --accepted-taxid and --accepted-name judge hits, or else the --name label"
        )
        var taxId: Int?

        @Option(name: .customLong("contig"), help: "Contig the sequences are, or came from, recorded")
        var contig: String?

        @Option(name: .customLong("source-result"), help: "Result folder the sequences came from, recorded")
        var sourceResult: String?

        @Option(name: .customLong("sample"), help: "Sample the sequences came from, recorded")
        var sample: String?

        @Option(name: .customLong("subsample-count"), help: "Number of sequences a subsample drew, recorded")
        var subsampleCount: Int?

        @Option(name: .customLong("subsample-seed"), help: "Seed of that subsample, recorded")
        var subsampleSeed: UInt64?

        @Option(name: .customLong("database"), help: "BLAST database to search")
        var database: String = BlastDatabaseID.coreNT.rawValue

        @Option(name: .customLong("entrez-query"), help: "Entrez query that restricts the search, for example txid11320[Organism:exp]")
        var entrezQuery: String?

        @Option(name: .customLong("accepted-taxid"), help: "Taxon whose hits support the assignment (repeatable)")
        var acceptedTaxIds: [Int] = []

        @Option(name: .customLong("accepted-name"), help: "Organism name whose hits support the assignment (repeatable)")
        var acceptedNames: [String] = []

        @Option(name: .customLong("related-taxid"), help: "Taxon whose hits count as a relative (repeatable)")
        var relatedTaxIds: [Int] = []

        @Option(name: .customLong("related-name"), help: "Organism name whose hits count as a relative (repeatable)")
        var relatedNames: [String] = []

        @Option(name: .customLong("judged-at"), help: "What the verdicts were judged at, species, rowTaxId or names (recorded, shown beside the counts)")
        var judgedAt: String?

        @Option(
            name: .customLong("extra-args"),
            parsing: .unconditional,
            help: "Additional BLAST URL API parameters as KEY=VALUE tokens (for example WORD_SIZE=11)"
        )
        var extraArgs: String = ""

        @Flag(
            name: .customLong("park"),
            help: "Exit 75 with a waiting event once every send has been out long enough, and leave the search to blast resume"
        )
        var park = false

        @OptionGroup var globalOptions: GlobalOptions

        func validate() throws {
            if let subsampleCount, subsampleCount < 1 {
                throw ValidationError("--subsample-count must be at least 1")
            }
            if let judgedAt, BlastTaxonomyContext.Basis(rawValue: judgedAt) == nil {
                throw ValidationError("--judged-at must be species, rowTaxId or names, not \(judgedAt)")
            }
            _ = try BlastVerificationRequest.parseBlastURLAPIExtraParameters(extraArgs)
        }

        // MARK: - Run

        /// The message of the leaf's complete event. `reads` counts the rows, which are fragments when read pairs
        /// were sent, and ` sent=M` then says how many sequences went to NCBI. A result that was not judged gives
        /// `verdict=not-judged` in place of its counts (UX-BLAST-NOTAX item 6).
        static func completionSummary(for result: BlastVerificationResult) -> String {
            let counts = result.confidence == .notJudged
                ? "verdict=not-judged"
                : "supporting=\(result.supportingCount) contradicting=\(result.contradictingCount)"
            let summary = "rid=\(result.rid) \(counts) reads=\(result.totalReads)"
            return result.judgedSequenceCount == result.totalReads ? summary : summary + " sent=\(result.judgedSequenceCount)"
        }

        /// Whether the search behind `record` claimed no name and no tax ID, as a contig, a FASTA selection or a 12S read
        /// sends. It has no species for NCBI Taxonomy to give (BLAST-NOTAX-NOCLAIM-WORDS).
        static func namedNoSpecies(_ record: BlastSubmissionRecord) -> Bool {
            record.result.taxId == 0 && record.search.taxonomy.cladeTaxIds.isEmpty && record.search.taxonomy.cladeNames.isEmpty
        }

        /// The line the leaf prints after the summary of a result that was not judged, with the record at `recordPath`.
        /// A search that named no species says so and blames no lookup, in the words the collected row of the app uses.
        static func notJudgedLine(recordPath: String) -> String {
            if let record = try? BlastSubmissionRecord.load(URL(fileURLWithPath: recordPath)), namedNoSpecies(record) {
                return "Not judged: this search named no species to check, so its hits are listed without a verdict. "
                    + "The hits are saved in \(recordPath)."
            }
            return "Not judged: NCBI Taxonomy did not give this row's species, so a record of another species whose name holds the "
                + "row's name cannot be told apart. The hits are saved in \(recordPath). Install NCBI Taxonomy in the app's "
                + "Plugin Manager (Databases tab) and pass --judged-at species only with its lineage."
        }

        /// What the verdicts are recorded as judged at: the given `--judged-at`, or else `rowTaxId` when
        /// `--accepted-taxid` was given and `names` when not, as the app's own plans record it, so a new record is never
        /// nil (UX-BLAST-NOTAX item 6).
        var recordedJudgedAt: BlastTaxonomyContext.Basis {
            judgedAt.flatMap(BlastTaxonomyContext.Basis.init(rawValue:)) ?? (acceptedTaxIds.isEmpty ? .names : .rowTaxId)
        }

        func run() async throws {
            let eventsOn = globalOptions.outputFormat == .json
            let events = CLIEventEmitter(enabled: eventsOn) { printEventLine($0) }
            let chatty = !eventsOn && !globalOptions.quiet
            let runClock = ProvenanceRunClock()
            let output = URL(fileURLWithPath: outputPath).absoluteURL.standardizedFileURL
            events.emitStart("Preparing to BLAST \(URL(fileURLWithPath: queryPath).lastPathComponent)")

            let query: StagedQuery
            do {
                query = try stageQuery(into: output)
            } catch let refusal as SubmitRefusal {
                events.emitFailed(refusal.message)
                FileHandle.standardError.write(Data("Error: \(refusal.message)\n".utf8))
                throw refusal.exitCode.exitCode
            }

            let request = makeRequest(sequences: query.sequences)
            if chatty { print("\(BlastSearchWords.sending(query.sequences.count, noun: "sequences"))...") }
            let environment = ProcessInfo.processInfo.environment
            let clock = await BlastCommand.searchClock(environment: environment)
            let submitArgv = recordedCommandLine()
            let outcome = await runCancellingOnSIGTERM { [self] in
                try await BlastService.shared.search(
                    request: request,
                    in: output,
                    query: BlastSubmissionRecord.Query(
                        fileName: BlastSubmissionRecord.queryFileName,
                        sha256: query.sha256,
                        sequenceCount: query.sequences.count
                    ),
                    submitArgv: submitArgv,
                    lineage: lineage(recordAt: output.appendingPathComponent(BlastSubmissionRecord.recordFileName)),
                    sourceStamp: sourceResult.flatMap { BlastVerificationArchive.sourceStamp(ofResult: URL(fileURLWithPath: $0)) },
                    origin: BlastSearchFile.Origin(environment: environment),
                    clock: clock,
                    noun: "sequences",
                    pass: park ? .untilParked : .toAnEnding,
                    progress: { events.emitProgress($0, message: $1) },
                    publish: { result in
                        try publishRecord(result: result, request: request, query: query, in: output, runClock: runClock, argv: nil)
                    }
                )
            }

            switch outcome {
            case .success(let ending):
                try finishSearch(ending, output: output, query: query, events: events, chatty: chatty, startedAt: runClock.startedAt)
            case .failure(let error) where error is CancellationError:
                BlastCommand.sayLeftForLater(output: output)
                throw CLIExitCode.cancelled.exitCode
            case .failure(let error):
                let message = "BLAST search failed: \(error.localizedDescription)"
                writeFailedRecord(in: output, query: query, startedAt: runClock.startedAt, message: message)
                events.emitFailed(message)
                FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
                throw CLIExitCode.failure.exitCode
            }
        }
    }
}
