// AnnotationTableDrawerView+StrictMode.swift - Filters on variant tracks that total 25 GB or more, and their words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Variant databases of 25 GB or more filter only through the token tables built at import that every track holds, and
// take no typed rules or INFO value filters. A filter that cannot run is never dropped with no words (lanes VARS1 and
// VARS2): the profile refuses in words, and a filter already on is turned off in words, since that widens the list.

import AppKit
import LungfishIO

extension AnnotationTableDrawerView {

    func isMaterializedOnlyModeEnabled() -> Bool {
        totalVariantDatabaseSizeBytes() >= Self.materializedOnlyThreshold
    }

    func isMaterializedTokenAllowedInStrictMode(_ token: SmartToken) -> Bool {
        guard isMaterializedOnlyModeEnabled() else { return true }
        return materializedTokenNamesAcrossTracks.contains(token.rawValue)
    }

    /// The size from which the drawer filters only through tables built at import, in words.
    private var materializedOnlySizeWords: String { "\(Self.materializedOnlyThreshold / 1_000_000_000) GB" }

    /// The names of the tracks whose table for `token` an earlier release built with a rule this release corrected, and
    /// whether a track holds no table for it at all.
    private func strictModeTables(for token: SmartToken) -> (earlierRelease: [String], missing: Bool) {
        guard let index = searchIndex else { return ([], true) }
        var earlierRelease: [String] = []
        var missing = false
        for handle in index.variantDatabaseHandles where handle.db.tokenCacheState[token.rawValue]?.ready != true {
            if handle.db.tokenTablesFromAnEarlierRelease.contains(token.rawValue) {
                earlierRelease.append(index.variantTrackName(for: handle.trackId) ?? handle.trackId)
            } else {
                missing = true
            }
        }
        return (earlierRelease, missing || earlierRelease.isEmpty)
    }

    /// The sentences that say why each of `tokens` cannot run on variant tracks that total 25 GB or more, and what to
    /// do. A table an earlier release built is named with its tracks, the cause and the remedy, since importing the file
    /// again builds it with the current rule (finding F1 of lane VARS1).
    func strictModeTokenSentences(_ tokens: [SmartToken]) -> [String] {
        guard !tokens.isEmpty else { return [] }
        let sorted = tokens.sorted { $0.label < $1.label }
        var sentences = [
            "\(sorted.map(\.label).joined(separator: ", ")) cannot run here. Variant tracks that total "
                + "\(materializedOnlySizeWords) or more filter only through tables built at import."]
        var missing: [SmartToken] = []
        for token in sorted {
            let tables = strictModeTables(for: token)
            if !tables.earlierRelease.isEmpty {
                let files = tables.earlierRelease.count == 1 ? "that track's variant file" : "those tracks' variant files"
                sentences.append(
                    "In \(tables.earlierRelease.joined(separator: ", ")), an earlier release built the table for "
                        + "\(token.label) with a rule this release corrected, so that table is not used. Import \(files) "
                        + "again to build the table with the current rule.")
            }
            if tables.missing { missing.append(token) }
        }
        if !missing.isEmpty {
            let filters = missing.count == sorted.count
                ? (sorted.count == 1 ? "this filter" : "these filters")
                : missing.map(\.label).joined(separator: ", ")
            sentences.append(
                "One or more tracks here have no table for \(filters). Importing a variant file again builds a missing "
                    + "table when the file holds the field the filter reads.")
        }
        return sentences
    }

    /// The words that say why `profile` is not applied, or nil when every filter of it can run. Variant databases of
    /// 25 GB or more filter only through the tables built at import that every track holds, and take no typed rules.
    func filterProfileRefusal(_ profile: FilterProfile) -> String? {
        guard isMaterializedOnlyModeEnabled() else { return nil }
        let off = profile.smartTokens.filter { !isMaterializedTokenAllowedInStrictMode($0) }
        let typedRules = !profile.filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !off.isEmpty || typedRules else { return nil }
        var sentences = ["The \(profile.name) profile was not applied, so the list is unchanged."]
        sentences += strictModeTokenSentences(Array(off))
        if typedRules {
            sentences.append(
                "Its typed rules cannot run either, since tracks that total \(materializedOnlySizeWords) or more take "
                    + "no typed rules.")
        }
        sentences.append("Turn on the filters you need from the chips.")
        return sentences.joined(separator: " ")
    }

    /// Shows `words` in a sheet on the drawer's window. A drawer with no window, as in a test, shows nothing.
    func presentFilterProfileRefusal(_ words: String, profileName: String) {
        presentStrictModeNotice(words, title: "\(profileName) Profile Not Applied")
    }

    /// Shows `words` under `title` in a sheet on the drawer's window. A drawer with no window shows nothing.
    func presentStrictModeNotice(_ words: String, title: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = words
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }

    /// Turns off the filters that variant tracks of 25 GB or more cannot run, and returns the words that name each and
    /// say why, or nil when none was on. A view saved before the set grew, or a track whose table an earlier release
    /// built, brings such a filter. Turning it off widens the list, so the words show in a sheet (finding F2 of VARS1).
    @discardableResult
    func enforceMaterializedOnlyRestrictionsIfNeeded() -> String? {
        guard isMaterializedOnlyModeEnabled() else { return nil }
        let size = materializedOnlySizeWords
        var sentences: [String] = []
        let unsupportedTokens = activeSmartTokens.filter { !isMaterializedTokenAllowedInStrictMode($0) }
        if !unsupportedTokens.isEmpty {
            activeSmartTokens.subtract(unsupportedTokens)
            sentences += strictModeTokenSentences(Array(unsupportedTokens))
        }
        let typedRules = variantFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typedRules.isEmpty {
            variantFilterText = ""
            sentences.append(
                "The typed rules \"\(typedRules)\" were cleared, since tracks that total \(size) or more take no typed rules.")
        }
        if !selectedVariantPresetByKey.isEmpty {
            let values = selectedVariantPresetByKey.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            selectedVariantPresetByKey.removeAll()
            sentences.append(
                "The INFO value filters \(values.joined(separator: ", ")) were cleared, since tracks that total \(size) "
                    + "or more take no INFO value filters.")
        }
        guard !sentences.isEmpty else { return nil }
        markVariantFilterStateMutated()
        updateChipStates()
        let words = (["The filters these tracks cannot run were turned off, so the list may now show rows they hid."]
            + sentences + ["Turn on the filters you need from the chips."]).joined(separator: " ")
        presentStrictModeNotice(words, title: "Filters Turned Off")
        return words
    }
}
