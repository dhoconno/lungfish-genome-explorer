import Foundation

/// Vendor-neutral, version-one ordering worksheet derived from ARTIC BED v3.
/// Every selected native variant remains a separate oligo. The native
/// sequence is already the oligo's 5′–3′ sequence, even on the reverse strand.
public enum PrimalSchemeOrderSheet {
  /// Schema 2 is `ordering-v2.csv`, with a plain `+` or `-` in the strand cell. Schema 1 is `ordering-v1.csv`, stored by
  /// 2026.11.22 and earlier, with an apostrophe before the sign. A stored sheet is compared with its own form and never rewritten.
  public static let filename = "ordering-v2.csv"
  public static let schemaVersion = 2
  public static let schemaOneFilename = "ordering-v1.csv"

  public static func csv(fromBED bed: Data, schema: Int = PrimalSchemeOrderSheet.schemaVersion) throws -> Data {
    func invalid() -> NSError {
      NSError(domain: "PrimalSchemeOrderSheet", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Cannot prepare an order sheet from invalid primer BED records."])
    }
    guard let text = String(data: bed, encoding: .utf8) else { throw invalid() }
    var rows: [(pool: Int, index: Int, fields: [String])] = []
    for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
      if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count >= 7, !fields[0].isEmpty, !fields[3].isEmpty,
        let start = Int(fields[1]), let end = Int(fields[2]), start >= 0, end > start,
        let pool = Int(fields[4]), pool > 0, ["+", "-"].contains(fields[5]),
        !fields[6].isEmpty,
        fields[6].utf8.allSatisfy({ "ACGTRYSWKMBDHVNacgtryswkmbdhvn".utf8.contains($0) }) else { throw invalid() }
      let sequence = fields[6].uppercased()
      let ambiguous = sequence.filter { !"ACGT".contains($0) }.count
      rows.append((pool, rows.count, [String(pool), fields[3], sequence, String(sequence.count),
        fields[0], String(start + 1), String(end), fields[5], String(ambiguous), "", "", "", ""]))
    }
    let header = ["Pool", "Oligo name", "Sequence (5′–3′)", "Length (nt)", "Native reference",
      "Start (1-based inclusive)", "End (1-based inclusive)", "Strand", "Ambiguous bases",
      "Synthesis scale", "Purification", "Modifications", "Order notes"]
    let ordered = rows.sorted { $0.pool == $1.pool ? $0.index < $1.index : $0.pool < $1.pool }
    let lines = [header] + ordered.map(\.fields)
    return Data((lines.map { $0.map { escapedCell($0, plainSign: schema >= 2) }.joined(separator: ",") }
      .joined(separator: "\r\n") + "\r\n").utf8)
  }

  /// Quoting alone does not stop spreadsheet formula evaluation. Prefix cells
  /// whose first non-whitespace character is a formula trigger with an apostrophe.
  /// A cell that is exactly `+` or `-` starts no formula, so schema 2 writes it plain, as `ordering.csv` and the scheme
  /// sheet do. Schema 1 kept the apostrophe, and `PrimerAnalysisViewerSnapshot` compares a stored `ordering-v1.csv` with that form.
  private static func escapedCell(_ value: String, plainSign: Bool) -> String {
    let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
    let isPlainSign = plainSign && (value == "+" || value == "-")
    let safe = !isPlainSign && first.map { "=+-@".contains($0) } == true ? "'" + value : value
    return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}
