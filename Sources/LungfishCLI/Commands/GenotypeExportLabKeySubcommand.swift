import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Export a `.lungfishgenotype` bundle's finalized analyst results as a set
/// of LabKey-ready CSV files.
///
/// The WNPRC team imports analyst-reviewed genotype results into a LabKey
/// server through CSV ingestion (preferred over API authentication because
/// CSVs are easier to debug when an upload fails). Each file is "long-format"
/// (one row per fact, not per sample) with a stable header row, UTF-8 +
/// Unix line endings, and RFC 4180 escaping.
///
/// The five files produced under `--output-dir`:
///
///   * `haplotype_calls.csv`     — final, post-override H1/H2 haplotype calls
///   * `allele_read_counts.csv`  — one row per sample and allele, whose
///                                 `unique_reads` are the reads supporting
///                                 that allele
///   * `overrides.csv`           — analyst overrides (audit-friendly subset)
///   * `audit_log.csv`           — full audit trail
///   * `smart_cohorts.csv`       — saved smart cohorts in the bundle, each
///                                 under a `cohort_id` that never changes
///                                 when another cohort is deleted, restored
///                                 or renamed
///
/// Two smart cohorts that resolve to one `cohort_id` would be exported twice
/// under it, and a reader of the table could not tell them apart. The command
/// then writes no file, not even the output folder, prints each shared id with
/// its cohorts on standard error and exits with status 3 (panel decision R2).
///
/// The haplotype calls are the workbook's effective calls, resolved by
/// `GenotypeExcelSnapshotBuilder.effectiveCalls`, so LabKey, the Excel report
/// and the `genotype export` matrix report one set of calls (finding SF2).
/// An analyst override applies under the precedence of the result's
/// workflow, a manual assignment applies under the legacy precedence, and a
/// homozygous locus (one matched haplotype, status `called` or
/// `homozygous`) exports the same name in the `h1` and `h2` rows. `-` in `h2`
/// means an analyst marked the second haplotype absent and `?` means it is
/// unresolved. Bundle files themselves are never modified. This is a
/// provenance-`inspectOnly` (`cli.genotype` policy) command, peer to the
/// existing `export-xlsx` subcommand.
struct GenotypeExportLabKeySubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export-labkey",
        abstract: "Export the genotype bundle's analyst-reviewed results as LabKey-ready CSV files."
    )

    @Option(name: [.long, .customShort("b")], help: "Path to the `.lungfishgenotype` bundle.")
    var bundle: String

    @Option(name: [.long, .customShort("o")], help: "Directory to write the LabKey CSV files into. Created if missing.")
    var outputDir: String

    func validate() throws {
        if bundle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError("--bundle must not be empty.")
        }
        if outputDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError("--output-dir must not be empty.")
        }
    }

    func run() async throws {
        let runClock = ProvenanceRunClock()
        let bundleURL = URL(fileURLWithPath: bundle, isDirectory: true)
        let outputDirURL = URL(fileURLWithPath: outputDir, isDirectory: true)

        let sidecar = try ONTGenotypeResultBundleData
            .loadAnnotationSidecarIfPresent(forBundleAt: bundleURL)

        // The refusal comes before the output folder exists, so it leaves no
        // file at all (panel decision R2).
        try LabKeyExporter.refuseCollidingCohortIDs(in: sidecar)
        try FileManager.default.createDirectory(at: outputDirURL, withIntermediateDirectories: true)

        // Loading the result is best-effort: when only the annotation
        // sidecar is present (no pipeline artifacts), still emit the
        // override / audit / cohort CSVs so the analyst can ship the
        // sidecar fragments. The haplotype and allele tables degrade to
        // header-only files in that case.
        let result = try? ONTGenotypeResultBundle.loadResult(from: bundleURL)
        GenotypeExportBasisDisclosure.disclose(result)
        GenotypeExportBasisDisclosure.discloseManualHaplotypes(
            in: result, sidecar: sidecar, route: GenotypeExportBasisDisclosure.labKeyRoute)

        let exporter = LabKeyExporter(
            outputDir: outputDirURL,
            bundleURL: bundleURL,
            result: result,
            sidecar: sidecar
        )
        let written = try exporter.writeAll()
        try await GenotypeExportProvenanceSupport.record(
            workflowName: "genotype.export.labkey",
            toolName: "lungfish genotype export-labkey",
            command: [
                CLICommandIdentity.executableName, "genotype", "export-labkey",
                "--bundle", bundleURL.path,
                "--output-dir", outputDirURL.path,
            ],
            bundleURL: bundleURL,
            outputURLs: written.map(\.url),
            outputDirectory: outputDirURL,
            optionPaths: [
                "bundle": bundleURL,
                "outputDir": outputDirURL,
            ],
            additionalInputURLs: result.flatMap {
                GenotypeActiveHaplotypeAnalysisResolver.activeDefinitionFileURL(
                    for: $0,
                    bundleURL: bundleURL,
                    sidecar: sidecar
                )
            }.map { [$0] } ?? [],
            runClock: runClock
        )

        let summary: [String: Any] = [
            "bundle": bundleURL.path,
            "outputDir": outputDirURL.path,
            "files": written.map { $0.url.path },
            "rowCounts": Dictionary(uniqueKeysWithValues: written.map { ($0.label, $0.rowCount) })
        ]
        let summaryData = try JSONSerialization.data(
            withJSONObject: summary,
            options: [.prettyPrinted, .sortedKeys]
        )
        FileHandle.standardOutput.write(summaryData)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}

// MARK: - Exporter

/// Plain-data record describing one of the five LabKey CSV files this
/// subcommand writes. Exposed at file scope so unit tests can introspect
/// the exporter without booting the CLI runner.
struct GenotypeLabKeyExportFile: Equatable {
    let label: String
    let filename: String
    let url: URL
    let rowCount: Int
}

/// Pure-Swift CSV writer for the five LabKey files. No third-party CSV
/// library: every field flows through `csvField(_:)` for RFC 4180 escaping
/// and rows are joined with the Unix line ending the LabKey importer
/// expects.
struct LabKeyExporter {
    let outputDir: URL
    let bundleURL: URL
    let result: ONTGenotypeResultBundleData?
    let sidecar: GenotypeAnnotationSidecar

    static let filenames: [String: String] = [
        "haplotype_calls": "haplotype_calls.csv",
        "allele_read_counts": "allele_read_counts.csv",
        "overrides": "overrides.csv",
        "audit_log": "audit_log.csv",
        "smart_cohorts": "smart_cohorts.csv"
    ]

    func writeAll() throws -> [GenotypeLabKeyExportFile] {
        // `run` has refused such a sidecar before it created the folder. This is
        // the last guard before a CSV is written, for any other caller.
        try Self.refuseCollidingCohortIDs(in: sidecar)
        let haplotypeRows = try buildHaplotypeRows()
        let alleleRows = buildAlleleRows()
        let overrideRows = buildOverrideRows()
        let auditRows = buildAuditRows()
        let cohortRows = buildCohortRows()

        return [
            try writeCSV(
                label: "haplotype_calls",
                header: [
                    "animal_id", "gs_id", "locus", "slot", "called_haplotype",
                    "status", "reads_supporting", "is_override", "notes"
                ],
                rows: haplotypeRows
            ),
            try writeCSV(
                label: "allele_read_counts",
                header: [
                    "animal_id", "gs_id", "allele", "locus_group",
                    "unique_reads", "passed_unique_reads", "passed_alignments"
                ],
                rows: alleleRows
            ),
            try writeCSV(
                label: "overrides",
                header: [
                    "animal_id", "locus", "slot", "original_call", "override_call",
                    "reason_tag", "rationale", "author", "timestamp"
                ],
                rows: overrideRows
            ),
            try writeCSV(
                label: "audit_log",
                header: [
                    "action", "animal_id", "locus", "slot", "before", "after",
                    "color", "reason", "rationale", "author", "timestamp"
                ],
                rows: auditRows
            ),
            try writeCSV(
                label: "smart_cohorts",
                header: [
                    "cohort_id", "cohort_name", "predicate_json",
                    "created_at", "sample_count"
                ],
                rows: cohortRows
            )
        ]
    }

    // MARK: Haplotype calls

    /// The slot source the shared builder writes for a value the analyst
    /// chose, by an override or, under the legacy precedence, a manual
    /// assignment.
    private static let analystOverrideSource = "analystOverride"

    /// Build the final haplotype call rows from the workbook's effective calls.
    ///
    /// Each `(sample, locus)` of the active analysis gives an `h1` and an `h2`
    /// row in analysis order. `called_haplotype` is the workbook's Effective
    /// H1 or H2 and `is_override` says whether the analyst chose it. The
    /// status column reports the pipeline's status string for transparency
    /// (analysts can still see when the raw call was `no_haplotype` even
    /// after an override sets a final call). A result without an analysis
    /// writes no rows.
    func buildHaplotypeRows() throws -> [[String]] {
        guard let result,
              let analysis = GenotypeActiveHaplotypeAnalysisResolver.activeAnalysis(
                  for: result,
                  bundleURL: bundleURL,
                  sidecar: sidecar
              ) else { return [] }
        let effective = try GenotypeExcelSnapshotBuilder.effectiveCalls(
            result: result,
            sidecar: sidecar,
            authority: .init(analysis: analysis)
        )
        let effectiveByCall = Dictionary(
            effective.map { ([$0.sampleID, $0.locus], $0) },
            uniquingKeysWith: { _, last in last }
        )
        let callsBySample = Dictionary(uniqueKeysWithValues: result.samples.map { ($0.sample, $0) })

        var rows: [[String]] = []
        for sampleAnalysis in analysis.samples {
            let sampleCalls = callsBySample[sampleAnalysis.sample]?.calls ?? []
            for call in sampleAnalysis.calls {
                guard let resolved = effectiveByCall[[sampleAnalysis.sample, call.locus]] else { continue }
                for (slot, value) in [(HaplotypeSlot.h1, resolved.h1), (.h2, resolved.h2)] {
                    rows.append(haplotypeRow(
                        sample: sampleAnalysis.sample,
                        locus: call.locus,
                        slot: slot,
                        finalCall: value.effective,
                        isOverride: value.source == Self.analystOverrideSource,
                        status: call.status,
                        notes: call.notes,
                        locusCall: call,
                        sampleCalls: sampleCalls
                    ))
                }
            }
        }
        return rows
    }

    private func haplotypeRow(
        sample: String,
        locus: String,
        slot: HaplotypeSlot,
        finalCall: String,
        isOverride: Bool,
        status: GenotypeHaplotypeCallStatus,
        notes: String,
        locusCall: GenotypeHaplotypeLocusCall,
        sampleCalls: [ONTGenotypeCall]
    ) -> [String] {
        let reads = readsSupporting(haplotype: finalCall, locusCall: locusCall, sampleCalls: sampleCalls)
        return [
            sample,
            sample,
            locus,
            slot.rawValue,
            finalCall,
            statusString(status),
            reads.map(String.init) ?? "",
            isOverride ? "true" : "false",
            notes
        ]
    }

    /// "Reads supporting" the called haplotype is the sum of unique reads
    /// over the sample's allele calls at the row's own locus that stand for
    /// the haplotype (`alleleCall(_:names:in:)`), the analyzer's `readSupport`
    /// (LABKEY-READS-SUPPORTING-SUBSTRING, ruling PRB5-D, panel P5 P1). A call
    /// is at the locus when the analysis counted it there (`observedGenotypes`)
    /// or its reference's `haplotype_groups`, else its allele name, names the
    /// locus (`GenotypeHaplotypeLocusResolver.haplotypeEvidenceLocus(for:)`),
    /// so the reads of another locus never count. Each call counts once.
    /// Returns 0 for a value that names no haplotype (`-`, `?`, `ERR: ...`)
    /// and for samples missing from the call CSV. Returns nil, an empty cell,
    /// for a haplotype the analysis did not match at the locus, such as an
    /// analyst's override, since the analysis holds no count for it (P5-BIO:51).
    private func readsSupporting(
        haplotype: String,
        locusCall: GenotypeHaplotypeLocusCall,
        sampleCalls: [ONTGenotypeCall]
    ) -> Int? {
        let name = haplotype.trimmingCharacters(in: .whitespacesAndNewlines)
        guard GenotypeHaplotypeLocusCall.isSingleHaplotypeName(name) else { return 0 }
        guard locusCall.matchedHaplotypes.contains(where: { $0.name == name }) else { return nil }
        let rowLocus = GenotypeHaplotypeLocusResolver.canonicalLocusName(locusCall.locus)
        let countedAtLocus = Set(locusCall.observedGenotypes)
        return sampleCalls
            .filter {
                (countedAtLocus.contains($0.genotype)
                    || GenotypeHaplotypeLocusResolver.canonicalLocusName(
                        GenotypeHaplotypeLocusResolver.haplotypeEvidenceLocus(for: $0)
                    ) == rowLocus) && Self.alleleCall($0, names: name, in: locusCall)
            }
            .map { max(0, $0.passedUniqueReads) }
            .reduce(0, +)
    }

    /// Whether an allele call stands for the haplotype `name` of `locusCall`,
    /// the one place the match source lives (panel P5 P1, P5-BIO). It does
    /// when its genotype matches one of the diagnostic alleles the analysis
    /// observed for the matched haplotype of that name, under the matcher the
    /// analyzer used, so a name is never read inside a genotype string or
    /// inside a longer name (`M1` in `M10`).
    private static func alleleCall(_ call: ONTGenotypeCall, names name: String, in locusCall: GenotypeHaplotypeLocusCall) -> Bool {
        guard let matched = locusCall.matchedHaplotypes.first(where: { $0.name == name }) else { return false }
        return matched.observedDiagnosticAlleles.contains {
            GenotypeHaplotypeDiagnosticMatcher.matches(genotype: call.genotype, diagnosticAllele: $0)
        }
    }

    private func statusString(_ status: GenotypeHaplotypeCallStatus) -> String {
        switch status {
        case .called: return "called"
        case .notAssayed: return "not_assayed"
        case .noHaplotype: return "no_haplotype"
        case .tooManyHaplotypes: return "too_many_haplotypes"
        case .tooManyGenotypes: return "too_many_genotypes"
        case .specialCase: return "special_case"
        case .ambiguous: return "ambiguous"
        case .homozygous: return "homozygous"
        case .unresolvedSecondHaplotype: return "unresolved_second_haplotype"
        }
    }

    // MARK: Allele read counts

    /// LabKey reads `unique_reads` as the reads supporting the allele, so it
    /// holds the allele's own count, the same as `passed_unique_reads`. The
    /// sample's retained unique reads stay in the genotype result and are not
    /// part of this file.
    func buildAlleleRows() -> [[String]] {
        guard let result else { return [] }
        var rows: [[String]] = []
        for sample in result.samples {
            for call in sample.calls {
                rows.append([
                    sample.sample,
                    sample.sample,
                    call.genotype,
                    call.locusGroup,
                    String(call.passedUniqueReads),
                    String(call.passedUniqueReads),
                    String(call.passedAlignments)
                ])
            }
        }
        return rows
    }

    // MARK: Overrides

    func buildOverrideRows() -> [[String]] {
        sidecar.callOverrides.map { override in
            [
                override.sample,
                override.locus,
                override.slot.rawValue,
                override.originalCall,
                override.overrideCall,
                override.reasonTag.rawValue,
                override.rationale,
                override.author,
                override.timestamp
            ]
        }
    }

    // MARK: Audit log

    func buildAuditRows() -> [[String]] {
        sidecar.auditLog.map { entry in
            [
                entry.action,
                entry.sample,
                entry.locus ?? "",
                entry.slot?.rawValue ?? "",
                entry.before ?? "",
                entry.after ?? "",
                entry.color ?? "",
                entry.reason ?? "",
                entry.rationale ?? "",
                entry.author,
                entry.timestamp
            ]
        }
    }

    // MARK: Smart cohorts

    /// `cohort_id` names the cohort and not its place in the file (plan
    /// decision O2), so deleting, dismissing, restoring or renaming one cohort
    /// never renumbers another. It is the id the sidecar stores with the
    /// cohort, else the id derived from the cohort's scope and name (decision
    /// G2), written as a UUID in lower case. A sidecar saved before Phase 2.8
    /// stores none, this command never writes the file, and the next save by
    /// the app or by `genotype apply-annotations` stores the derived value. The
    /// predicate is serialized
    /// as JSON exactly as it lives in the sidecar so analysts can round-trip
    /// it into Lungfish. `sample_count` is the number of bundle samples the
    /// predicate currently matches, useful for sanity-checking the cohort
    /// before LabKey ingestion.
    func buildCohortRows() -> [[String]] {
        let subjects: [GenotypeCohortSubject]
        if let result {
            let sampleIds = Set(result.sampleNames + result.samples.map(\.sample) + result.calls.map(\.sample))
            let metadata = SampleMetadataStore.load(from: result.bundleURL, knownSampleIds: sampleIds)
            subjects = GenotypeCohortSubjectBuilder.buildSubjects(
                result: result,
                sidecar: sidecar,
                metadataBySample: metadata?.records ?? [:]
            )
        } else {
            subjects = []
        }
        let createdAt = sidecar.generatedAt
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let cohortIDs = sidecar.resolvedSmartCohortIDs
        return sidecar.smartCohorts.enumerated().map { (offset, cohort) -> [String] in
            let predicateJSON: String
            if let data = try? encoder.encode(cohort.predicate),
               let json = String(data: data, encoding: .utf8) {
                predicateJSON = json
            } else {
                predicateJSON = ""
            }
            let count = subjects.filter { cohort.predicate.evaluate($0) }.count
            return [
                cohortIDs[offset].uuidString.lowercased(),
                cohort.name,
                predicateJSON,
                createdAt,
                String(count)
            ]
        }
    }

    // MARK: CSV writing

    private func writeCSV(
        label: String,
        header: [String],
        rows: [[String]]
    ) throws -> GenotypeLabKeyExportFile {
        let filename = Self.filenames[label]!
        let url = outputDir.appendingPathComponent(filename)
        var output = header.map(Self.csvField).joined(separator: ",") + "\n"
        for row in rows {
            output += row.map(Self.csvField).joined(separator: ",") + "\n"
        }
        try output.write(to: url, atomically: true, encoding: .utf8)
        return GenotypeLabKeyExportFile(
            label: label,
            filename: filename,
            url: url,
            rowCount: rows.count
        )
    }

    /// RFC 4180 escaping: wrap in double quotes when the field contains
    /// a comma, double quote, CR, or LF; double up any embedded quotes.
    /// Empty strings stay empty (LabKey treats unquoted empty fields as
    /// NULL — what we want for missing optional values).
    static func csvField(_ value: String) -> String {
        let needsQuoting = value.contains(",")
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        if needsQuoting {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }
}

// MARK: - Cohort identity

/// Smart cohorts of one sidecar that resolve to one `cohort_id` (panel
/// decision R2).
struct GenotypeLabKeyCohortIDCollision: Equatable {
    /// One of the cohorts.
    struct Cohort: Equatable {
        /// Its place in the sidecar's `smartCohorts`, counting from 1, which is
        /// its row in `genotype list-cohorts`.
        let place: Int
        let name: String
        let scope: String
    }

    /// The id the cohorts share.
    let id: UUID
    /// The cohorts that resolve to `id`, in sidecar order. There are two or more.
    let cohorts: [Cohort]
}

extension LabKeyExporter {
    /// Every id that two or more smart cohorts of `sidecar` resolve to, in the
    /// order the ids first appear.
    ///
    /// A cohort that stores no id derives one that no other cohort of the
    /// sidecar has (`resolvedIDs`), so only cohorts that store one id collide.
    static func cohortIDCollisions(in sidecar: GenotypeAnnotationSidecar) -> [GenotypeLabKeyCohortIDCollision] {
        let ids = sidecar.resolvedSmartCohortIDs
        var order: [UUID] = []
        var cohortsByID: [UUID: [GenotypeLabKeyCohortIDCollision.Cohort]] = [:]
        for (offset, cohort) in sidecar.smartCohorts.enumerated() {
            let id = ids[offset]
            if cohortsByID[id] == nil {
                order.append(id)
            }
            cohortsByID[id, default: []].append(.init(place: offset + 1, name: cohort.name, scope: cohort.scope))
        }
        return order.compactMap { id in
            guard let cohorts = cohortsByID[id], cohorts.count > 1 else { return nil }
            return GenotypeLabKeyCohortIDCollision(id: id, cohorts: cohorts)
        }
    }

    /// What the refusal prints on standard error. Each cohort is named by its
    /// place, name and scope, because two cohorts can share a scope and a name.
    static func cohortIDRefusalText(_ collisions: [GenotypeLabKeyCohortIDCollision]) -> String {
        var lines = [
            "Cannot export because smart cohorts share a cohort_id, and a reader of smart_cohorts.csv "
                + "could not tell them apart. No file was written."
        ]
        for collision in collisions {
            let named = collision.cohorts.map { "cohort \($0.place) \"\($0.name)\" (scope \($0.scope))" }
            let list = named.count > 1
                ? named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1]
                : named.joined()
            lines.append("  \(collision.id.uuidString.lowercased()) is the id of \(list).")
        }
        lines.append(
            "To export, delete the cohorts named above in Lungfish, "
                + "save each one you still need again from its filter, then export again. "
                + "A delete removes every cohort with the same name and scope."
        )
        return lines.joined(separator: "\n")
    }

    /// Prints the refusal and exits with status 3 (`CLIExitCode.inputError`)
    /// when two smart cohorts of `sidecar` resolve to one id. Nothing has been
    /// written when it throws.
    static func refuseCollidingCohortIDs(in sidecar: GenotypeAnnotationSidecar) throws {
        let collisions = cohortIDCollisions(in: sidecar)
        guard !collisions.isEmpty else { return }
        printStatusLine(cohortIDRefusalText(collisions))
        throw CLIExitCode.inputError.exitCode
    }
}
