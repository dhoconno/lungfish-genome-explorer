import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishIO

public enum PrimerOrderExportError: Error, LocalizedError {
  case invalid(String)
  public var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

/// Creates an ordering derivative of saved evidence, never a newly optimized scheme.
public struct PrimerOrderExportService: Sendable {
  public init() {}

  /// Captures a frozen order selection from a saved analysis. The GUI passes its live view
  /// settings and MSA compatibility; the CLI uses the defaults. Nothing is redesigned.
  public static func captureSelection(
    snapshot: PrimerAnalysisViewerSnapshot, scope: PrimerOrderScope,
    settings: PrimerAnalysisDisplaySettings = .init(), compatibilityReady: Bool = false,
    compatibilitySummaries: [String: PrimerMSACompatibilitySummary] = [:], capturedAt: Date = Date()
  ) throws -> PrimerOrderSelection {
    let assayIDs: [String]?
    let selectedPrimerIDs: [String]
    var allReportedAssays = false
    switch scope {
    case .primer3CandidatePairs(let includedPairIDs):
      guard snapshot.primer3Results != nil else {
        throw PrimerOrderExportError.invalid(
          "Candidate pairs can only be ordered from a Primer3 analysis. This analysis orders \(availableScopeDescription(snapshot)).")
      }
      let candidates = snapshot.designReview.filter { $0.presentation == .primer3Template && !$0.intervals.isEmpty }
      let requested = try includedPairIDs.map { value -> UUID in
        guard let id = UUID(uuidString: value) else {
          throw PrimerOrderExportError.invalid("Candidate pair ID \(value) is not a UUID.")
        }
        return id
      }
      guard Set(requested).count == requested.count else {
        throw PrimerOrderExportError.invalid("The candidate pair selection contains duplicates.")
      }
      let known = Set(candidates.compactMap { UUID(uuidString: $0.id) })
      if let unknown = requested.first(where: { !known.contains($0) }) {
        throw PrimerOrderExportError.invalid(
          "Candidate pair \(unknown.uuidString) is not part of this saved analysis.")
      }
      // Pairs keep the saved candidate order, whatever order they were named in.
      let included = candidates.filter { candidate in
        UUID(uuidString: candidate.id).map { requested.contains($0) } ?? false
      }
      guard !included.isEmpty else {
        throw PrimerOrderExportError.invalid("Include at least one candidate pair to export an order.")
      }
      // A Primer3 order names candidate pairs. Every oligo of an included pair is ordered.
      assayIDs = included.map(\.id)
      let roleOrder: [PrimerOligoRole: Int] = [.forward: 0, .probe: 1, .reverse: 2]
      selectedPrimerIDs = included.flatMap { candidate in
        candidate.primers.sorted { roleOrder[$0.role, default: 3] < roleOrder[$1.role, default: 3] }.map(\.id)
      }
    case .selectedAssays, .allReportedAssays:
      guard let document = snapshot.primerSchemeResultsDocument else {
        throw PrimerOrderExportError.invalid(
          "Saved assays can only be ordered from an Olivar or varVAMP analysis. This analysis orders \(availableScopeDescription(snapshot)).")
      }
      allReportedAssays = scope == .allReportedAssays
      // Normalized scheme orders are explicit assay selections from saved records.
      // View filters only affect the viewport and must not redefine that membership.
      let assays = document.results.flatMap { $0.targets.flatMap(\.assays) }
        .filter { allReportedAssays || $0.status == .selected }
      assayIDs = assays.map { $0.id.uuidString.lowercased() }
      selectedPrimerIDs = try PrimerSchemeOrderSheet.rows(from: document,
        selection: .selectedAssays(Set(assays.map(\.id)))).map(\.id)
    case .displayed:
      guard snapshot.primer3Results == nil, snapshot.primerSchemeResultsDocument == nil else {
        throw PrimerOrderExportError.invalid(
          "Displayed oligos can only be ordered from a PrimalScheme analysis. This analysis orders \(availableScopeDescription(snapshot)).")
      }
      if settings.filterByCompatibility && !compatibilityReady {
        throw PrimerOrderExportError.invalid("Complete the MSA comparison before exporting the filtered order.")
      }
      let visibility = PrimerAnalysisVisibility(settings: settings, summaries: compatibilitySummaries,
        compatibilityReady: compatibilityReady)
      assayIDs = nil
      selectedPrimerIDs = snapshot.designReview.filter { $0.presentation == .schemeReference }
        .flatMap { visibility.visiblePrimers(in: $0).map(\.id) }
      guard !selectedPrimerIDs.isEmpty else {
        throw PrimerOrderExportError.invalid("Show at least one oligo to export an order.")
      }
    }
    let isPrimer3 = snapshot.primer3Results != nil
    return PrimerOrderSelection(capturedAt: capturedAt, analysisURL: snapshot.bundle.url,
      manifest: snapshot.bundle.manifest, settings: settings, compatibilityReady: compatibilityReady,
      compatibilitySummaries: compatibilityReady ? compatibilitySummaries : [:],
      selectedPrimerIDs: selectedPrimerIDs, selectedAssayIDs: assayIDs,
      includesAllReportedAssays: snapshot.primerSchemeResultsDocument == nil ? nil : allReportedAssays,
      primer3CandidatePairs: isPrimer3 ? true : nil)
  }

  /// The scope a saved analysis orders when none is named: candidate pairs for Primer3,
  /// selected assays for Olivar and varVAMP, displayed oligos for PrimalScheme.
  public static func defaultScope(for snapshot: PrimerAnalysisViewerSnapshot) -> PrimerOrderScope {
    if snapshot.primer3Results != nil {
      return .primer3CandidatePairs(includedPairIDs: snapshot.designReview
        .filter { $0.presentation == .primer3Template && !$0.intervals.isEmpty }.map(\.id))
    }
    return snapshot.primerSchemeResultsDocument != nil ? .selectedAssays : .displayed
  }

  /// The order name offered before the user edits it.
  public static func defaultOrderName(analysisURL: URL, scope: PrimerOrderScope) -> String {
    let suffix: String
    switch scope {
    case .primer3CandidatePairs: suffix = " candidate pairs order"
    case .allReportedAssays: suffix = " all reported assays order"
    case .selectedAssays, .displayed: suffix = " order"
    }
    return analysisURL.deletingPathExtension().lastPathComponent + suffix
  }

  private static func availableScopeDescription(_ snapshot: PrimerAnalysisViewerSnapshot) -> String {
    if snapshot.primer3Results != nil { return "Primer3 candidate pairs" }
    if snapshot.primerSchemeResultsDocument != nil { return "selected or all reported assays" }
    return "displayed oligos"
  }

  public static func prepare(snapshot: PrimerAnalysisViewerSnapshot, selection: PrimerOrderSelection) throws -> [PrimerOrderOligo] {
    guard snapshot.bundle.url.standardizedFileURL == selection.analysisURL.standardizedFileURL,
      snapshot.bundle.manifest == selection.manifest,
      (snapshot.primer3Results == nil) != selection.isPrimer3CandidateSelection else {
      throw PrimerOrderExportError.invalid("The source analysis changed. Reopen it and capture a new order.")
    }
    if let primer3 = snapshot.primer3Results {
      return try preparePrimer3(results: primer3, snapshot: snapshot, selection: selection)
    }
    if let document = snapshot.primerSchemeResultsDocument {
      return try prepareNormalized(document: document, snapshot: snapshot, selection: selection)
    }
    guard !selection.settings.filterByCompatibility || selection.compatibilityReady else {
      throw PrimerOrderExportError.invalid("Complete the MSA comparison before exporting the filtered order.")
    }
    guard selection.settings.minimumCompatibilityPercent.isFinite,
      (0...100).contains(selection.settings.minimumCompatibilityPercent),
      selection.compatibilitySummaries.values.allSatisfy({
        $0.matchingRows >= 0 && $0.matchingRows <= $0.assessableRows && $0.assessableRows <= $0.totalRows
      }) else { throw PrimerOrderExportError.invalid("The captured display measurements are invalid.") }
    let targets = snapshot.designReview.filter { $0.presentation == .schemeReference }
    let visibility = PrimerAnalysisVisibility(settings: selection.settings,
      summaries: selection.compatibilitySummaries, compatibilityReady: selection.compatibilityReady)
    let displayed = targets.flatMap { target in visibility.visiblePrimers(in: target).map { (target, $0) } }
    guard !displayed.isEmpty, displayed.map({ $0.1.id }) == selection.selectedPrimerIDs,
      Set(selection.selectedPrimerIDs).count == selection.selectedPrimerIDs.count else {
      throw PrimerOrderExportError.invalid("The order does not match the captured displayed oligos.")
    }
    // Stable scheme ordinals are derived from the entire saved analysis, not the subset.
    var resultIDs: [String] = []
    for target in targets where !resultIDs.contains(target.sourceResultID) { resultIDs.append(target.sourceResultID) }
    return try displayed.map { target, primer in
      guard let pool = primer.pool, pool > 0, ["+", "-"].contains(primer.strand),
        !primer.sequence.isEmpty, primer.sequence.utf8.allSatisfy({ "ACGTRYSWKMBDHVNacgtryswkmbdhvn".utf8.contains($0) }),
        primer.start >= 0, primer.end > primer.start, primer.end <= target.referenceLength,
        let result = snapshot.bundle.manifest.results.first(where: { $0.artifactPaths.contains(target.sourceResultID) }),
        let index = resultIDs.firstIndex(of: target.sourceResultID) else {
        throw PrimerOrderExportError.invalid("A displayed oligo has no verified sequence, coordinates or pool membership.")
      }
      return .init(primerID: primer.id, targetID: target.id, sourceResultID: target.sourceResultID,
        schemeLabel: result.label ?? "Scheme \(index + 1)", poolName: "Scheme_\(index + 1)_Pool_\(pool)",
        pool: pool, referenceID: target.referenceID, name: primer.name, sequence: primer.sequence,
        start: primer.start, end: primer.end, strand: primer.strand, ampliconIDs: primer.ampliconIDs,
        compatibility: selection.compatibilityReady ? selection.compatibilitySummaries[primer.id] : nil)
    }
  }

  /// Primer3 pairs are independent candidates. Each ordered pair becomes its own order group,
  /// and its oligos are named after the template and candidate number because Primer3 names none.
  private static func preparePrimer3(
    results: Primer3NormalizedResults, snapshot: PrimerAnalysisViewerSnapshot, selection: PrimerOrderSelection
  ) throws -> [PrimerOrderOligo] {
    guard let pairIDs = selection.selectedAssayIDs, !pairIDs.isEmpty,
      Set(pairIDs).count == pairIDs.count else {
      throw PrimerOrderExportError.invalid("Include at least one candidate pair for this order.")
    }
    let reviews = Dictionary(uniqueKeysWithValues: snapshot.designReview
      .filter { $0.presentation == .primer3Template }.map { ($0.id, $0) })
    var oligos: [PrimerOrderOligo] = []
    // Order groups are named like the oligos, after the record's accession and
    // pair number ("LR699574.1_P1"), not "Template_1_Candidate_1". Templates that
    // share a stem keep their template number so group names stay unique.
    let stemCounts = Dictionary(
      results.results.map { (Self.orderNameStem($0.title, recordID: $0.sourceRecordID), 1) }, uniquingKeysWith: +)
    for result in results.results {
      let templateOrdinal = result.sourceIndex + 1
      let stem = Self.orderNameStem(result.title, recordID: result.sourceRecordID)
      let groupStem = (stemCounts[stem] ?? 0) > 1 ? "\(stem)_T\(templateOrdinal)" : stem
      for (index, pair) in result.pairs.enumerated() where pairIDs.contains(pair.id.uuidString) {
        guard let review = reviews[pair.id.uuidString] else {
          throw PrimerOrderExportError.invalid("A captured candidate pair is not part of the saved analysis.")
        }
        let members: [(Primer3Oligo, String, PrimerOligoRole)] = [(pair.left, "LEFT", .forward)]
          + (pair.internalOligo.map { [($0, "PROBE", .probe)] } ?? []) + [(pair.right, "RIGHT", .reverse)]
        for (oligo, tag, role) in members {
          guard let primer = review.primers.first(where: { $0.id == oligo.id.uuidString }),
            !oligo.sequence.isEmpty, oligo.sequence.utf8.allSatisfy({ "ACGTRYSWKMBDHVNacgtryswkmbdhvn".utf8.contains($0) }),
            oligo.start >= 0, oligo.end > oligo.start, oligo.end <= review.referenceLength else {
            throw PrimerOrderExportError.invalid("A candidate oligo has no verified sequence or coordinates.")
          }
          oligos.append(.init(primerID: primer.id, targetID: review.id, sourceResultID: result.resultID.uuidString,
            schemeLabel: result.title, poolName: "\(groupStem)_P\(index + 1)", pool: nil,
            referenceID: result.sourceRecordID, name: "\(stem)_P\(index + 1)_\(tag)",
            sequence: oligo.sequence.uppercased(), start: oligo.start, end: oligo.end, strand: primer.strand,
            ampliconIDs: [pair.id.uuidString],
            compatibility: selection.compatibilityReady ? selection.compatibilitySummaries[primer.id] : nil,
            sourceOligoID: oligo.id.uuidString.lowercased(), oligoRole: role, candidateStatus: .alternative,
            assayIDs: [pair.id.uuidString.lowercased()], nativePool: nil))
        }
      }
    }
    guard oligos.map(\.primerID) == selection.selectedPrimerIDs,
      Set(pairIDs) == Set(oligos.flatMap { $0.ampliconIDs }) else {
      throw PrimerOrderExportError.invalid("The order does not match the captured candidate pairs.")
    }
    return oligos
  }

  /// Vendor sheets need short, file-safe names. Template titles can be long FASTA
  /// headers, so the stem is built from the record's own identifier when there is
  /// one and only falls back to the title.
  ///
  /// A hard character cut used to end names mid-field, turning
  /// `LR699574.1_Mamu-A1_001_01_01_01_Macaca_mulatta_genomic_DNA` into
  /// `LR699574.1_Mamu-A1_001_0`, which reads as a different allele. Names are now
  /// shortened by dropping whole underscore- or hyphen-separated fields from the
  /// end, so a stem never stops inside a field unless one field alone exceeds the
  /// limit.
  public static let orderNameStemLimit = 24

  public static func orderNameStem(_ title: String, recordID: String? = nil) -> String {
    // A record ID is an accession like "LR699574.1"; an MSA row ID is an opaque
    // "row-000001-032f0085da", which identifies nothing a person recognizes.
    let candidate = [recordID, title].compactMap { value -> String? in
      guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty,
        !isOpaqueRowIdentifier(value) else { return nil }
      return value
    }.first ?? title
    let permitted = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
    let cleaned = String(candidate.unicodeScalars.map { permitted.contains($0) ? Character($0) : "_" })
      .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    if cleaned.isEmpty { return "Template" }
    if cleaned.count <= orderNameStemLimit { return cleaned }
    // Keep whole fields, dropping trailing ones until the name fits. Fields are
    // separated by "_" or "-", so a hyphenated accession is not cut either. The
    // separators are retained exactly, so a shortened stem is still a prefix.
    let separators: Set<Character> = ["_", "-"]
    var boundaries = cleaned.indices.filter { separators.contains(cleaned[$0]) }
    while let boundary = boundaries.popLast() {
      let candidateStem = String(cleaned[cleaned.startIndex..<boundary])
      if candidateStem.count <= orderNameStemLimit, !candidateStem.isEmpty {
        return candidateStem
      }
    }
    // One field alone exceeds the limit and a vendor sheet needs a bounded name.
    return String(cleaned.prefix(orderNameStemLimit))
  }

  /// True for generated row identifiers like `row-000001-032f0085da`, which carry
  /// no meaning for someone reading an order sheet.
  private static func isOpaqueRowIdentifier(_ value: String) -> Bool {
    let fields = value.split(separator: "-")
    guard fields.count == 3, fields[0] == "row" else { return false }
    return fields[1].allSatisfy(\.isNumber)
      && fields[2].allSatisfy { $0.isHexDigit && !$0.isUppercase }
  }

  private static func prepareNormalized(
    document: PrimerSchemeResultsDocument, snapshot: PrimerAnalysisViewerSnapshot,
    selection: PrimerOrderSelection
  ) throws -> [PrimerOrderOligo] {
    guard let storedIDs = selection.selectedAssayIDs, !storedIDs.isEmpty else {
      throw PrimerOrderExportError.invalid("Choose at least one explicit saved assay for this order.")
    }
    let assayIDs = try Set(storedIDs.map { value -> UUID in
      guard let id = UUID(uuidString: value) else {
        throw PrimerOrderExportError.invalid("A captured assay identifier is invalid.")
      }
      return id
    })
    guard assayIDs.count == storedIDs.count else {
      throw PrimerOrderExportError.invalid("The captured assay selection contains duplicates.")
    }
    let allAssayIDs = Set(document.results.flatMap { $0.targets.flatMap { $0.assays.map(\.id) } })
    if selection.includesAllReportedAssays == true, assayIDs != allAssayIDs {
      throw PrimerOrderExportError.invalid("The all-reported-assays selection is incomplete.")
    }
    let rows = try PrimerSchemeOrderSheet.rows(from: document, selection: .selectedAssays(assayIDs))
    guard rows.map(\.id) == selection.selectedPrimerIDs,
          Set(selection.selectedPrimerIDs).count == selection.selectedPrimerIDs.count else {
      throw PrimerOrderExportError.invalid("The order does not match the captured saved assays.")
    }
    let reviewsByOligo = Dictionary(uniqueKeysWithValues: snapshot.designReview
      .flatMap { target in target.primers.map { ($0.id.lowercased(), (target, $0)) } })
    let resultOrdinals = Dictionary(uniqueKeysWithValues: document.results.enumerated().map { ($0.element.id, $0.offset + 1) })
    var assayOrdinals: [UUID: Int] = [:]
    for result in document.results {
      var ordinal = 1
      for target in result.targets {
        for assay in target.assays { assayOrdinals[assay.id] = ordinal; ordinal += 1 }
      }
    }
    return try rows.map { row in
      guard let manifestResult = snapshot.bundle.manifest.results.first(where: { $0.id == row.resultID }),
            let resultOrdinal = resultOrdinals[row.resultID],
            let assayOrdinal = assayOrdinals[row.assayID],
            let (target, primer) = reviewsByOligo[row.oligoID.uuidString.lowercased()],
            ["+", "-"].contains(row.strand.rawValue), !row.sequence.isEmpty,
            row.sequence.utf8.allSatisfy({ "ACGTRYSWKMBDHVNacgtryswkmbdhvn".utf8.contains($0) }),
            row.start >= 0, row.end > row.start, row.end <= target.referenceLength else {
        throw PrimerOrderExportError.invalid(
          "A saved assay oligo has no verified result, sequence, coordinates or viewer identity.")
      }
      let nativePool = row.nativePool?.trimmingCharacters(in: .whitespacesAndNewlines)
      let status = row.status == .selected ? "Selected" : "Alternative"
      let rank = row.rank.map { "_Rank_\($0)" } ?? ""
      let poolName = nativePool.map { "Scheme_\(resultOrdinal)_Pool_\($0)" }
        ?? "Scheme_\(resultOrdinal)_Unpooled_\(status)\(rank)_Assay_\(assayOrdinal)"
      return .init(primerID: row.id, targetID: row.targetID.uuidString.lowercased(),
        sourceResultID: row.resultID.uuidString.lowercased(),
        schemeLabel: manifestResult.label ?? "Scheme \(resultOrdinal)",
        poolName: poolName,
        pool: nativePool.flatMap(Int.init), referenceID: target.referenceID,
        name: row.name, sequence: row.sequence, start: row.start, end: row.end,
        strand: row.strand.rawValue, ampliconIDs: [row.assayID.uuidString.lowercased()],
        compatibility: selection.compatibilityReady ? selection.compatibilitySummaries[primer.id] : nil,
        sourceOligoID: row.oligoID.uuidString.lowercased(), oligoRole: row.role,
        candidateStatus: row.status, assayIDs: [row.assayID.uuidString.lowercased()],
        nativePool: nativePool)
    }
  }

  public func export(selection: PrimerOrderSelection, metadata: PrimerOrderMetadata, destinationURL: URL,
    invocationArgv: [String], progress: (@Sendable (Double, String) -> Void)? = nil,
    publish: (@Sendable (URL, URL) async throws -> Void)? = nil) async throws -> URL {
    let worker = Task.detached(priority: .userInitiated) {
      try await Self.perform(selection: selection, metadata: metadata, destination: destinationURL,
        argv: invocationArgv, progress: progress, publish: publish)
    }
    return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
  }

  private static func perform(selection: PrimerOrderSelection, metadata: PrimerOrderMetadata, destination: URL,
    argv: [String], progress: (@Sendable (Double, String) -> Void)?,
    publish: (@Sendable (URL, URL) async throws -> Void)?) async throws -> URL {
    let runClock = ProvenanceRunClock()
    let started = runClock.startedAt, fm = FileManager.default
    guard destination.isFileURL, !argv.isEmpty, argv.allSatisfy({ !$0.contains("\0") }),
      !metadata.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      [metadata.name, metadata.requestedBy, metadata.project, metadata.orderReference, metadata.notes]
        .allSatisfy({ !$0.contains("\0") && $0.utf16.count <= 32767 }) else {
      throw PrimerOrderExportError.invalid("Provide an order name, valid metadata and an exact invocation.")
    }
    let parent = destination.deletingLastPathComponent()
    guard parent.resolvingSymlinksInPath().standardizedFileURL == parent.standardizedFileURL,
      !ProjectSessionPath.contains(destination, in: selection.analysisURL),
      !ProjectSessionPath.contains(selection.analysisURL, in: destination) else {
      throw PrimerOrderExportError.invalid("The order requires a separate output directory without symbolic links.")
    }
    try requireAbsent(destination)
    progress?(0.02, "Verifying the captured primer selection…")
    let snapshot = try PrimerAnalysisViewerSnapshot.load(from: selection.analysisURL)
    let oligos = try prepare(snapshot: snapshot, selection: selection)
    try Task.checkCancellation()
    let staged = parent.appendingPathComponent(".primer-order-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staged, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staged) }
    let source = staged.appendingPathComponent("source-analysis", isDirectory: true)
    try fm.createDirectory(at: source, withIntermediateDirectories: false)
    let manifestData = try Data(contentsOf: snapshot.bundle.url.appendingPathComponent("manifest.json"))
    guard try JSONDecoder().decode(PrimerAnalysisManifest.self, from: manifestData) == selection.manifest else {
      throw PrimerOrderExportError.invalid("The saved analysis changed during export.")
    }
    try manifestData.write(to: source.appendingPathComponent("manifest.json"))
    var copied: Set<String> = []
    for artifact in snapshot.bundle.manifest.artifacts + [snapshot.bundle.manifest.provenance] {
      try Task.checkCancellation()
      guard copied.insert(artifact.relativePath).inserted else { continue }
      let data = try Data(contentsOf: snapshot.bundle.artifactURL(forRelativePath: artifact.relativePath))
      guard data.count == artifact.byteSize, sha256(data) == artifact.sha256.lowercased() else {
        throw PrimerAnalysisBundleError.integrityMismatch(artifact.relativePath)
      }
      let target = source.appendingPathComponent(artifact.relativePath)
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: target)
    }
    progress?(0.35, "Creating the order workbook and detailed CSV…")
    let receipt = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: metadata, selection: selection, to: staged)
    // An Olivar or varVAMP order also holds the generic scheme sheet beside the workbook, one row an oligo.
    if !selection.isPrimer3CandidateSelection, let document = snapshot.primerSchemeResultsDocument,
      let assayIDs = selection.selectedAssayIDs {
      let rows = try PrimerSchemeOrderSheet.rows(from: document,
        selection: .selectedAssays(Set(assayIDs.compactMap(UUID.init(uuidString:)))))
      try PrimerSchemeOrderSheet.csv(rows: rows).write(to: staged.appendingPathComponent(PrimerSchemeOrderSheet.filename))
    }
    let normalizedSelection = selection.selectedAssayIDs != nil
    let sequenceSemantics = selection.isPrimer3CandidateSelection
      ? "Exact saved Primer3 oligos in 5prime-to-3prime orientation from the included candidate pairs; each pair is an independent alternative, not a member of a scheme or pool."
      : normalizedSelection
      ? "Exact saved oligos in 5prime-to-3prime orientation from the explicit saved assay selection; no new design optimization, pooling or assay validation."
      : "Exact saved oligos in 5prime-to-3prime orientation from the captured displayed subset; no new design optimization or assay validation."
    let document = PrimerOrderDocument(schemaVersion: 1, metadata: metadata, selection: selection, oligos: oligos,
      outputDirectoryPath: destination.path, templateSHA256: receipt.templateSHA256,
      sequenceSemantics: sequenceSemantics)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(document).write(to: staged.appendingPathComponent(PrimerOrderDocument.filename))
    try AnalysesFolder.writeAnalysisMetadata(.init(tool: PrimerOrderDocument.toolID, isBatch: false), to: staged)
    let idtOPoolsWorkbook = oligos.allSatisfy { $0.sourceOligoID == nil || $0.nativePool != nil }
    let options = try resolvedOptions(selection: selection, metadata: metadata, templateHash: receipt.templateSHA256,
      manifestHash: sha256(manifestData), final: destination, idtOPoolsWorkbook: idtOPoolsWorkbook)
    let runtime = ProvenanceRuntimeIdentity()
    let files = try regularFiles(staged)
    func descriptor(_ url: URL, role: FileRole) throws -> ProvenanceFileDescriptor {
      let suffix = String(url.path.dropFirst(staged.path.count + 1))
      let isSource = suffix.hasPrefix("source-analysis/")
      return .init(path: destination.appendingPathComponent(suffix).path,
        checksumSHA256: try ProvenanceFileHasher.sha256(of: url), fileSize: try ProvenanceFileHasher.fileSize(of: url),
        format: url.pathExtension == "json" ? .json : nil, role: role,
        originPath: role == .input && isSource
          ? selection.analysisURL.appendingPathComponent(String(suffix.dropFirst("source-analysis/".count))).path : url.path,
        sourceProvenancePath: isSource ? destination.appendingPathComponent("source-analysis/" + selection.manifest.provenance.relativePath).path : nil)
    }
    let inputs = try files.filter { $0.path.hasPrefix(source.path + "/") || $0.lastPathComponent == "template.xlsx" }
      .map { try descriptor($0, role: .input) }
    let outputs = try files.map { try descriptor($0, role: .output) }
    var builder = ProvenanceRunBuilder(workflowName: selection.isPrimer3CandidateSelection
      ? "Export Primer3 candidate pairs" : normalizedSelection
      ? "Export saved primer assays" : "Export displayed primer order", workflowVersion: WorkflowRun.currentAppVersion,
      toolName: "LGE primer ordering", toolVersion: WorkflowRun.currentAppVersion)
      .argv(argv).options(explicit: options, defaults: ["sequenceOrientation": .string("saved-5prime-to-3prime"),
        "deduplicate": .boolean(false), "publication": .string("exclusive-atomic")], resolved: options).runtime(runtime)
    for input in inputs { builder = try builder.consumedInputSnapshot(input) }
    for output in outputs { builder = try builder.relocatedOutput(output) }
    for command in receipt.commands {
      let replay = command.argv.map { relocatedPath($0, staged: staged, final: destination) }
      let workdir = relocatedPath(command.workingDirectory, staged: staged, final: destination)
      let isUnzip = command.argv[0].hasSuffix("/unzip")
      let parts = isUnzip ? "template-parts" : URL(fileURLWithPath: command.workingDirectory).lastPathComponent
      let nativeInputs = isUnzip ? inputs.filter { $0.path == destination.appendingPathComponent("template.xlsx").path }
        : outputs.filter { $0.path.hasPrefix(destination.appendingPathComponent(parts).path + "/") }.map { $0.withRole(.input) }
      let nativeOutputs = isUnzip ? outputs.filter { $0.path.hasPrefix(destination.appendingPathComponent(parts).path + "/") }
        : outputs.filter { $0.path == destination.appendingPathComponent(parts == "upload-parts" ? "IDT-oPools.xlsx" : "primer-order.xlsx").path }
      builder = builder.step(.init(toolName: URL(fileURLWithPath: command.argv[0]).lastPathComponent,
        toolVersion: command.toolVersion, argv: command.argv,
        durableReplayArgv: replay,
        reproducibleCommand: "cd " + shellEscape(workdir) + " && " + replay.map(shellEscape).joined(separator: " "),
        resolvedOptions: ["workingDirectory": .string(workdir)], runtimeIdentity: runtime,
        inputs: nativeInputs, outputs: nativeOutputs, exitStatus: Int(command.exitStatus),
        wallTimeSeconds: command.completedAt.timeIntervalSince(command.startedAt), stderr: command.stderr,
        startedAt: command.startedAt, completedAt: command.completedAt))
    }
    let completed = runClock.now
    builder = builder.step(.init(toolName: "LGE primer ordering", toolVersion: WorkflowRun.currentAppVersion,
      argv: argv, resolvedOptions: options, runtimeIdentity: runtime, inputs: inputs, outputs: outputs,
      exitStatus: 0, wallTimeSeconds: completed.timeIntervalSince(started), startedAt: started, completedAt: completed))
    let envelope = try builder.complete(exitStatus: 0, startedAt: started, endedAt: completed)
    try ProvenanceWriter().write(envelope, to: staged, bundleLayoutRoot: destination)
    progress?(0.95, "Saving the order in this project…")
    try Task.checkCancellation()
    if let publish { try await publish(staged, destination) }
    else { try PrimerAnalysisSelectionExportService.publishExclusively(stagedURL: staged, destinationURL: destination) }
    progress?(1, "Primer order saved.")
    return destination
  }

  public static func load(from url: URL) throws -> PrimerOrderDocument {
    try loadSnapshot(from: url).document
  }

  public static func loadSnapshot(from url: URL) throws -> PrimerOrderViewerSnapshot {
    try Task.checkCancellation()
    let sidecar = url.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
    guard let reading = try ProvenanceEnvelopeReader.read(fromSidecar: sidecar), reading.envelope.exitStatus == 0 else {
      throw PrimerOrderExportError.invalid("The primer order has no completed provenance.")
    }
    let envelope = reading.envelope
    var checked: Set<String> = []
    let originalRoot: String
    let bytes = try checkedData(relativePath: PrimerOrderDocument.filename, root: url)
    let document = try JSONDecoder().decode(PrimerOrderDocument.self, from: bytes)
    guard document.schemaVersion == 1, !document.oligos.isEmpty else {
      throw PrimerOrderExportError.invalid("This primer order format is unsupported or empty.")
    }
    originalRoot = document.outputDirectoryPath
    for output in envelope.outputs {
      try Task.checkCancellation()
      guard output.path.hasPrefix(originalRoot + "/") else {
        throw PrimerOrderExportError.invalid("The saved order contains an unrelated output path.")
      }
      let path = String(output.path.dropFirst(originalRoot.count + 1))
      guard checked.insert(path).inserted else { continue }
      let data = try checkedData(relativePath: path, root: url)
      guard UInt64(data.count) == output.fileSize, sha256(data) == output.checksumSHA256 else {
        throw PrimerOrderExportError.invalid("The saved primer order changed: \(path)")
      }
    }
    var required = [PrimerOrderDocument.filename, "primer-order.xlsx", "ordering.csv", "template.xlsx"]
    if document.oligos.allSatisfy({ $0.sourceOligoID == nil || $0.nativePool != nil }) {
      required.append("IDT-oPools.xlsx")
    }
    guard required
      .allSatisfy(checked.contains) else { throw PrimerOrderExportError.invalid("The primer order is missing verified outputs.") }
    return .init(document: document, provenance: envelope, provenanceStatedItsStatus: reading.statusWasRecorded)
  }

  private static func resolvedOptions(selection: PrimerOrderSelection, metadata: PrimerOrderMetadata,
    templateHash: String, manifestHash: String, final: URL,
    idtOPoolsWorkbook: Bool) throws -> [String: ParameterValue] {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    var options: [String: ParameterValue] = ["sourceAnalysisID": .string(selection.manifest.analysisID.uuidString),
      "sourceRunID": .string(selection.manifest.runID.uuidString), "sourceManifestSHA256": .string(manifestHash),
      "selectionDocument": .string(final.appendingPathComponent(PrimerOrderDocument.filename).path),
      "selectedPrimerIDs": .array(selection.selectedPrimerIDs.map(ParameterValue.string)),
      "displaySettingsJSON": .string(String(decoding: try encoder.encode(selection.settings), as: UTF8.self)),
      "orderMetadataJSON": .string(String(decoding: try encoder.encode(metadata), as: UTF8.self)),
      "compatibilityReady": .boolean(selection.compatibilityReady), "templateSHA256": .string(templateHash),
      "selectedCount": .integer(selection.selectedPrimerIDs.count), "deduplicate": .boolean(false),
      "sequenceOrientation": .string("saved-5prime-to-3prime"), "publication": .string("exclusive-atomic"),
      "scope": .string("displayed-oligos-across-all-schemes-and-references")]
    if selection.isPrimer3CandidateSelection, let pairIDs = selection.selectedAssayIDs {
      options["scope"] = .string("primer3-candidate-pairs")
      options["selectedCandidatePairIDs"] = .array(pairIDs.map(ParameterValue.string))
      options["candidatePairsAreAlternatives"] = .boolean(true)
      options["idtOPoolsWorkbook"] = .boolean(false)
      options["sourceNormalizedResult"] = .string(
        final.appendingPathComponent("source-analysis/results/primer3-normalized-v1.json").path)
    } else if let assayIDs = selection.selectedAssayIDs {
      options["scope"] = .string(selection.includesAllReportedAssays == true
        ? "all-reported-assays" : "selected-assays")
      options["selectedAssayIDs"] = .array(assayIDs.map(ParameterValue.string))
      options["includesAllReportedAssays"] = .boolean(selection.includesAllReportedAssays == true)
      options["unpooledRowsRemainUnpooled"] = .boolean(true)
      options["alternativeCandidatesPreserved"] = .boolean(true)
      options["genericOrderSchemaVersion"] = .integer(PrimerSchemeOrderSheet.schemaVersion)
      options["orderRowCount"] = .integer(selection.selectedPrimerIDs.count)
      options["nativePoolsPreserved"] = .boolean(true)
      options["idtOPoolsWorkbook"] = .boolean(idtOPoolsWorkbook)
      options["sourceNormalizedResult"] = .string(
        final.appendingPathComponent("source-analysis/" + PrimerSchemeResultsDocument.storedRelativePath).path)
    }
    return options
  }

  private static func checkedData(relativePath: String, root: URL) throws -> Data {
    guard !relativePath.hasPrefix("/"), !relativePath.split(separator: "/").contains("..") else {
      throw PrimerOrderExportError.invalid("An order file path is invalid.")
    }
    let url = root.appendingPathComponent(relativePath)
    guard url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
      try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
      try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
      throw PrimerOrderExportError.invalid("An order file is missing or redirected.")
    }
    return try Data(contentsOf: url)
  }
  private static func regularFiles(_ root: URL) throws -> [URL] {
    guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
      throw PrimerOrderExportError.invalid("The order could not be inventoried.")
    }
    var result: [URL] = []
    for case let url as URL in iterator {
      try Task.checkCancellation()
      if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { result.append(url) }
    }
    return result.sorted { $0.path < $1.path }
  }
  private static func requireAbsent(_ url: URL) throws {
    var info = stat()
    guard lstat(url.path, &info) != 0, errno == ENOENT else {
      throw PrimerOrderExportError.invalid("An order already exists at this destination.")
    }
  }
  private static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
  private static func relocatedPath(_ path: String, staged: URL, final: URL) -> String {
    path == staged.path || path.hasPrefix(staged.path + "/") ? final.path + String(path.dropFirst(staged.path.count)) : path
  }
}

private enum ProjectSessionPath {
  static func contains(_ child: URL, in parent: URL) -> Bool {
    let path = child.resolvingSymlinksInPath().path, root = parent.resolvingSymlinksInPath().path
    return path == root || path.hasPrefix(root + "/")
  }
}
