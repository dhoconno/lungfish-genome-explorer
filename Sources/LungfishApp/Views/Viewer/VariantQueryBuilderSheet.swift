// VariantQueryBuilderSheet.swift - SwiftUI query builder for variant filtering
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import os.log

private let queryLogger = Logger(subsystem: "com.lungfish.app", category: "QueryBuilder")

// MARK: - Info Key Definition

/// Describes an INFO key discovered from the VCF, including its type and VCF header description.
struct InfoKeyDefinition: Sendable {
    let key: String
    let type: String        // "Integer", "Float", "String", "Flag"
    let description: String // From VCF ##INFO header
}

// MARK: - Query Builder View

/// SwiftUI view for the variant query builder sheet.
///
/// Allows users to build complex variant queries by adding rules with
/// category/field/operator/value selection, and choosing presets.
struct VariantQueryBuilderView: View {
    @State private var rules: [QueryRule]
    @State private var logic: QueryLogic = .matchAll
    @State private var selectedPresetId: UUID?
    @State private var showSaveDialog = false
    @State private var savePresetName = ""
    /// Set when a loaded preset asked for `.matchAny` and was silently
    /// normalized to `.matchAll` because OR-group execution isn't
    /// supported yet. Shown as an inline banner rather than only
    /// a log line, since normalizing a saved preset can change which rows
    /// a scientific filter returns.
    @State private var presetLogicWasNormalized = false

    let availableInfoKeys: Set<String>
    let infoKeyDefinitions: [InfoKeyDefinition]
    let availableVariantTypes: [String]
    let sampleNames: [String]
    let savedPresets: [QueryPreset]
    let executionScopeLabel: String
    let onApply: (String) -> Void
    let onSavePreset: (QueryPreset) -> Void
    let onCancel: () -> Void

    init(
        initialFilterText: String = "",
        availableInfoKeys: Set<String> = [],
        infoKeyDefinitions: [InfoKeyDefinition] = [],
        availableVariantTypes: [String] = [],
        sampleNames: [String] = [],
        savedPresets: [QueryPreset] = [],
        executionScopeLabel: String = "Scope: Region (viewport)",
        onApply: @escaping (String) -> Void,
        onSavePreset: @escaping (QueryPreset) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.availableInfoKeys = availableInfoKeys
        self.infoKeyDefinitions = infoKeyDefinitions
        self.availableVariantTypes = availableVariantTypes
        self.sampleNames = sampleNames
        self.savedPresets = savedPresets
        self.executionScopeLabel = executionScopeLabel
        self.onApply = onApply
        self.onSavePreset = onSavePreset
        self.onCancel = onCancel
        // AS6 (task E4): restore the sheet's rules from the existing
        // filter text instead of always starting from a single blank
        // default rule -- mirrors SampleQueryBuilderView.parseInitialRules,
        // which already does this correctly for the sample query builder.
        _rules = State(initialValue: Self.parseInitialRules(from: initialFilterText))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title bar
            //
            // The logic picker was removed. OR-group execution isn't
            // supported yet, so `QueryLogic.allCases` returns only
            // `.matchAll` — a segmented control with one segment read as
            // broken UI rather than as "this is the only mode". Rules
            // continue to combine as Match All until OR groups land.
            HStack {
                Text("Variant Query Builder")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)

            HStack {
                Text(executionScopeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, presetLogicWasNormalized ? 4 : 8)

            if presetLogicWasNormalized {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("This preset's \u{201c}Match Any\u{201d} logic isn\u{2019}t supported yet; applied as \u{201c}Match All\u{201d} instead.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("query-builder-logic-normalized-banner")
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            Divider()

            // Preset bar (scrollable)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(allPresets) { preset in
                        Button(preset.name) {
                            loadPreset(preset)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(selectedPresetId == preset.id ? Color.accentColor : nil)
                        .accessibilityIdentifier("query-builder-preset-\(preset.name)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 6)

            Divider()

            // Rules list
            ScrollView {
                VStack(spacing: 4) {
                    ForEach($rules) { $rule in
                        RuleRowView(
                            rule: $rule,
                            availableInfoKeys: availableInfoKeys,
                            infoKeyDefinitions: infoKeyDefinitions,
                            availableVariantTypes: availableVariantTypes,
                            sampleNames: sampleNames,
                            onRemove: { removeRule(rule.id) }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .frame(minHeight: 120, maxHeight: 400)

            // Add rule button
            HStack {
                Button {
                    rules.append(QueryRule())
                } label: {
                    Label("Add Rule", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                Spacer()

                if !availableInfoKeys.isEmpty {
                    Text("\(availableInfoKeys.count) INFO fields available")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            Divider()

            // Action buttons
            HStack {
                Button("Save Preset...") {
                    savePresetName = ""
                    showSaveDialog = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Clear All") {
                    rules = [QueryRule()]
                    selectedPresetId = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Apply") {
                    applyQuery()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 700, height: min(CGFloat(rules.count) * 52 + 260, 580))
        .sheet(isPresented: $showSaveDialog) {
            SavePresetDialogView(
                name: $savePresetName,
                onSave: {
                    let preset = QueryPreset(
                        name: savePresetName,
                        rules: rules,
                        logic: logic
                    )
                    onSavePreset(preset)
                    showSaveDialog = false
                },
                onCancel: { showSaveDialog = false }
            )
        }
    }

    private var allPresets: [QueryPreset] {
        let relevant = QueryPreset.builtInPresets.filter { preset in
            preset.rules.allSatisfy { rule in
                rule.category == .callQuality || rule.category == .location || rule.category == .identity
                || availableInfoKeys.contains(rule.field)
            }
        }
        return relevant + savedPresets
    }

    private func loadPreset(_ preset: QueryPreset) {
        rules = preset.rules
        // This used to silently rewrite Match Any to Match All
        // (a log line only), which can change which rows a saved preset
        // returns without the user noticing. `normalizedLogic` is a pure,
        // directly-testable function of the preset's stored logic; the
        // banner state mirrors whether it actually normalized anything.
        presetLogicWasNormalized = preset.logic == .matchAny
        logic = Self.normalizedLogic(for: preset.logic)
        selectedPresetId = preset.id
    }

    /// OR-group execution is not implemented yet, so any preset requesting
    /// `.matchAny` is normalized to `.matchAll` on load. Pure and
    /// static so it can be tested without hosting the SwiftUI view.
    static func normalizedLogic(for storedLogic: QueryLogic) -> QueryLogic {
        storedLogic == .matchAny ? .matchAll : storedLogic
    }

    /// The Type pop-up's items after Any: the file's stored types, led by the rule's value when it is not among them, as
    /// the field pop-up keeps its value. The built-in `Indels Only` preset's `Indel` is never a stored type, so the pop-up
    /// showed a blank (INDELPRESET, ruling BIOQ10).
    static func typeChoices(available: [String], keeping value: String) -> [String] {
        value.isEmpty || available.contains(value) ? available : [value] + available
    }

    private func removeRule(_ id: UUID) {
        rules.removeAll { $0.id == id }
        if rules.isEmpty {
            rules.append(QueryRule())
        }
    }

    private func applyQuery() {
        let clauses = rules.compactMap { $0.toFilterClause() }
        guard !clauses.isEmpty else {
            onApply("")
            return
        }
        if logic == .matchAny {
            queryLogger.warning("Match Any requested but not supported; applying as Match All")
        }
        let filterText = clauses.joined(separator: "; ")
        queryLogger.info("Query builder applied: \(filterText)")
        onApply(filterText)
    }

    // MARK: - Filter Text Parsing (AS6)

    /// Parses a semicolon-delimited filter string (as produced by
    /// `applyQuery()`/`QueryRule.toFilterClause()`, or hand-typed directly
    /// into the filter text field) back into `[QueryRule]` so reopening
    /// the query builder restores the current filter instead of always
    /// starting from a single blank default rule.
    ///
    /// This is a best-effort inverse of `toFilterClause()`: known clause
    /// shapes (`qual>=30`, `filter=PASS`, `region=...`, `Sample[x].y=...`,
    /// known population/call-quality/INFO fields, etc.) are recognized and
    /// classified into the matching category. An unrecognized field name
    /// still round-trips via `.infoField` (the field picker renders any
    /// string, known or not). A clause that doesn't match any known
    /// operator/shape at all (e.g. freeform hand-typed text) becomes a
    /// preserved raw-text rule rather than being silently dropped --
    /// mirrors `SampleQueryBuilderView.parseInitialRules`'s fallback.
    static func parseInitialRules(from rawText: String) -> [QueryRule] {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [QueryRule()] }

        // Longest operators first so ">=" isn't matched as ">" etc.
        let operators = ["!=", ">=", "<=", "~", "=", ">", "<"]
        var parsed: [QueryRule] = []

        for rawClause in text.split(separator: ";") {
            let clause = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clause.isEmpty else { continue }
            parsed.append(parseClause(clause, operators: operators))
        }

        return parsed.isEmpty ? [QueryRule()] : parsed
    }

    private static func parseClause(_ clause: String, operators: [String]) -> QueryRule {
        // Sample[name].suffix<op>value
        if clause.hasPrefix("Sample["), let closeBracket = clause.firstIndex(of: "]") {
            let sampleName = clause[clause.index(clause.startIndex, offsetBy: 7)..<closeBracket]
            let rest = clause[clause.index(after: closeBracket)...]
            if rest.hasPrefix("."), let op = operators.first(where: { rest.contains($0) }),
               let opRange = rest.range(of: op) {
                let suffix = rest[rest.index(after: rest.startIndex)..<opRange.lowerBound]
                let value = String(rest[opRange.upperBound...])
                return QueryRule(
                    category: .sampleGenotype,
                    field: "\(sampleName).\(suffix)",
                    op: op,
                    value: value
                )
            }
        }

        guard let op = operators.first(where: { clause.contains($0) }),
              let opRange = clause.range(of: op) else {
            // No recognizable operator at all -- preserve as raw text
            // rather than dropping it.
            return QueryRule(category: .identity, field: "ID/Name", op: "=", value: clause)
        }

        let key = String(clause[..<opRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = String(clause[opRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

        switch key {
        case "region":
            return QueryRule(category: .location, field: "Region", op: "=", value: value)
        case "chr":
            return QueryRule(category: .location, field: "Chromosome", op: "=", value: value)
        case "genes":
            return QueryRule(category: .location, field: "Gene List", op: "=", value: value)
        case "text":
            return QueryRule(category: .identity, field: "ID/Name", op: "=", value: value)
        case "type":
            return QueryRule(category: .identity, field: "Type", op: "=", value: value)
        case "qual":
            return QueryRule(category: .callQuality, field: "Quality", op: op, value: value)
        case "filter":
            return QueryRule(category: .callQuality, field: "Filter", op: "=", value: value)
        case "sc":
            return QueryRule(category: .callQuality, field: "Sample Count", op: op, value: value)
        case "DP", "MQ":
            return QueryRule(category: .callQuality, field: key, op: op, value: value)
        case "AF", "gnomAD_AF", "ExAC_AF", "1000G_AF":
            return QueryRule(category: .population, field: key, op: op, value: value)
        case "IMPACT", "GENE", "CLNSIG":
            return QueryRule(category: .biologicalEffect, field: key, op: op, value: value)
        default:
            // Unrecognized field name: preserve it via .infoField so the
            // round trip doesn't lose the clause -- the field picker
            // renders any string, known or not (see RuleRowView).
            return QueryRule(category: .infoField, field: key, op: op, value: value)
        }
    }
}

// MARK: - Rule Row View

private struct RuleRowView: View {
    @Binding var rule: QueryRule
    let availableInfoKeys: Set<String>
    let infoKeyDefinitions: [InfoKeyDefinition]
    let availableVariantTypes: [String]
    let sampleNames: [String]
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                // Category picker
                Picker("", selection: $rule.category) {
                    ForEach(QueryCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }
                .frame(width: 140)
                .onChange(of: rule.category) { _, newCat in
                    let fields = effectiveFields(for: newCat)
                    if !fields.contains(rule.field), let first = fields.first {
                        rule.field = first
                    }
                    let ops = newCat.operators(for: rule.field)
                    if !ops.contains(rule.op), let first = ops.first {
                        rule.op = first
                    }
                }

                // Field picker — always include current selection to prevent SwiftUI
                // tag warnings during category transitions.
                Picker("", selection: $rule.field) {
                    let fields = effectiveFields(for: rule.category)
                    if !rule.field.isEmpty, !fields.contains(rule.field) {
                        Text(rule.field).tag(rule.field)
                    }
                    ForEach(fields, id: \.self) { field in
                        Text(field).tag(field)
                    }
                }
                .frame(width: 140)
                .onChange(of: rule.field) { _, newField in
                    let ops = rule.category.operators(for: newField)
                    if !ops.contains(rule.op), let first = ops.first {
                        rule.op = first
                    }
                }

                if rule.field != "Gene List" {
                    // Operator picker — always include current selection to prevent
                    // tag warnings during field transitions.
                    Picker("", selection: $rule.op) {
                        let ops = rule.category.operators(for: rule.field)
                        if !ops.contains(rule.op) {
                            Text(rule.op).tag(rule.op)
                        }
                        ForEach(ops, id: \.self) { op in
                            Text(op).tag(op)
                        }
                    }
                    .frame(width: 60)
                }

                // Value field
                valueInput

                // Remove button
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(Color.lungfishOrangeFallback)
                }
                .buttonStyle(.plain)
            }

            // Show INFO field description when using INFO Field or bio/population categories with an INFO key
            if let desc = infoDescription(for: rule.field), !desc.isEmpty {
                Text(desc)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(.leading, 148) // Align under field picker
            }
        }
        .onAppear {
            if rule.field.isEmpty, let first = effectiveFields(for: rule.category).first {
                rule.field = first
            }
        }
    }

    @ViewBuilder
    private var valueInput: some View {
        if rule.field == "Gene List" {
            TextField("BRCA1, TP53, EGFR", text: $rule.value)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 160)
        } else if rule.category == .identity && rule.field == "Type" {
            Picker("", selection: $rule.value) {
                Text("Any").tag("")
                ForEach(VariantQueryBuilderView.typeChoices(available: availableVariantTypes, keeping: rule.value), id: \.self) { type in
                    Text(type).tag(type)
                }
            }
            .frame(minWidth: 80)
        } else if rule.field == "IMPACT" {
            Picker("", selection: $rule.value) {
                Text("Any").tag("")
                Text("HIGH").tag("HIGH")
                Text("MODERATE").tag("MODERATE")
                Text("LOW").tag("LOW")
                Text("MODIFIER").tag("MODIFIER")
            }
            .frame(minWidth: 100)
        } else if rule.field == "Filter" && rule.category == .callQuality {
            Picker("", selection: $rule.value) {
                Text("Any").tag("")
                Text("PASS").tag("PASS")
            }
            .frame(minWidth: 80)
        } else {
            TextField("Value", text: $rule.value)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 80)
        }
    }

    /// Returns the VCF description for an INFO key, if available.
    private func infoDescription(for field: String) -> String? {
        infoKeyDefinitions.first(where: { $0.key == field })?.description
    }

    /// Fields for the category, enriched with available INFO keys.
    private func effectiveFields(for category: QueryCategory) -> [String] {
        var fields = category.fields
        switch category {
        case .biologicalEffect:
            let existing = Set(fields)
            for key in availableInfoKeys.sorted() where !existing.contains(key) {
                let isBio = key.contains("IMPACT") || key.contains("GENE") || key.contains("CLIN")
                    || key.contains("SIG") || key.contains("ANN") || key.contains("CSQ")
                    || key.contains("Consequence") || key.contains("BIOTYPE")
                if isBio { fields.append(key) }
            }
        case .population:
            let existing = Set(fields)
            for key in availableInfoKeys.sorted() where !existing.contains(key) {
                let isPopulation = key.contains("AF") || key.contains("freq") || key.contains("AN")
                    || key.contains("AC") || key.contains("MLEAF") || key.contains("gnomAD")
                    || key.contains("ExAC") || key.contains("1000G")
                if isPopulation { fields.append(key) }
            }
        case .infoField:
            // Show ALL available INFO keys (the power-user category)
            fields = availableInfoKeys.sorted()
        case .sampleGenotype:
            if !sampleNames.isEmpty {
                fields = sampleNames.flatMap { sample in
                    ["\(sample).GT", "\(sample).AF", "\(sample).DP"]
                }
            }
        default:
            break
        }
        return fields
    }
}

// MARK: - Save Preset Dialog

private struct SavePresetDialogView: View {
    @Binding var name: String
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Save Query Preset")
                .font(.headline)
            TextField("Preset Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    onSave()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 300)
    }
}
