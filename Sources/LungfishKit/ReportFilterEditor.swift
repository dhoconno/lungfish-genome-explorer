import SwiftUI
import LungfishWorkflow

/// Keep draft row identity out of the portable filter definition.
struct ReportFilterEditor: View {
    private struct Draft: Identifiable {
        let id = UUID()
        var rule: ReportTable.Filters.Rule
    }

    let headers: [String]
    let columns: [ReportPreset.Column]
    let apply: (ReportTable.Filters) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Draft]
    @State private var matchAny: Bool

    init(headers: [String], columns: [ReportPreset.Column], filters: ReportTable.Filters,
         apply: @escaping (ReportTable.Filters) -> Void) {
        self.headers = headers
        self.columns = columns
        self.apply = apply
        _matchAny = State(initialValue: filters.matchAny)
        _rows = State(initialValue: filters.rules.map { Draft(rule: $0) })
    }

    private var selection: ReportTable.Filters {
        var rules = rows.map(\.rule)
        for i in rules.indices where !rules[i].comparison.needsValue { rules[i].value = "" }
        return .init(rules: rules, matchAny: matchAny && !rules.isEmpty)
    }

    private var problem: String? {
        do { try selection.validate(headers: headers); return nil }
        catch { return error.localizedDescription }
    }

    private func title(_ field: String) -> String {
        guard let column = columns.first(where: { $0.field == field }) else { return field + " (hidden)" }
        return column.title == field ? field : "\(column.title) (\(field))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Filter table").font(.headline)
            Picker("Match", selection: $matchAny) {
                Text("All rules").tag(false)
                Text("Any rule").tag(true)
            }.pickerStyle(.segmented).fixedSize()
            Text("Search applies as well. Numeric comparisons skip blank and nonnumeric cells.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack {
                    ForEach($rows) { $row in
                        HStack {
                            Picker("Source field", selection: $row.rule.column) {
                                ForEach(headers, id: \.self) { field in Text(title(field)).tag(field) }
                            }.labelsHidden().frame(width: 185)
                            Picker("Comparison", selection: $row.rule.comparison) {
                                ForEach(ReportTable.Filters.Comparison.allCases, id: \.self) { op in
                                    Text(op.label).tag(op)
                                }
                            }.labelsHidden().frame(width: 170)
                            if row.rule.comparison.needsValue {
                                TextField("Value", text: $row.rule.value)
                            } else { Spacer() }
                            Button {
                                let id = row.id
                                rows.removeAll { $0.id == id }
                            } label: { Image(systemName: "minus.circle") }
                                .accessibilityLabel("Remove rule for \(row.rule.column)")
                        }
                    }
                }
            }.frame(height: 150)
            if let problem { Text(problem).foregroundStyle(Color.lungfishDangerFallback) }
            HStack {
                Button("Add Rule") {
                    if let field = columns.first?.field ?? headers.first {
                        rows.append(Draft(rule: .init(column: field, comparison: .contains)))
                    }
                }
                Button("Clear All") { rows.removeAll() }.disabled(rows.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply(selection); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }.padding(20).frame(width: 630)
    }
}

private extension ReportTable.Filters.Comparison {
    var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }

    var label: String {
        switch self {
        case .contains: "Contains"
        case .equals: "Equals exactly"
        case .atLeast: "At least (≥)"
        case .greaterThan: "Greater than (>)"
        case .atMost: "At most (≤)"
        case .lessThan: "Less than (<)"
        case .isEmpty: "Is empty"
        case .isNotEmpty: "Is not empty"
        }
    }
}
