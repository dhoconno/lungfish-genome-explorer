// GenotypeResultDisplaySectionViewModel+ResetView.swift - Reset View returns the genotype count filters to their defaults
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension GenotypeResultDisplaySectionViewModel {
    /// View > Reset View (VS U3): the filters, which the viewer does not keep, return to their defaults through the
    /// setters a person's change takes: the low-support switch and its percent, the minimum reads, the matrix minimums
    /// and prevalence (VS-GENO BIO ruling 6), the row and sample filter texts, the diagnostic-alleles switch, the
    /// ancillary loci and the included loci, which nil returns to the result's own selection
    /// (VS-RESET-LEAVES-FILTERS).
    public func resetCountFilters() {
        let start = GenotypeResultDisplayState()
        setHideLowSupport(start.hideLowSupport)
        setMinimumSupportPercent(start.minimumSupportPercent)
        setMinimumReads(start.minimumReads)
        setMatrixMinimumReads(start.matrixMinimumReads)
        setMatrixMinimumPercent(start.matrixMinimumPercent)
        setMatrixMinimumPrevalencePercent(start.matrixMinimumPrevalencePercent)
        setMatrixRowFilterText(start.matrixRowFilterText)
        setMatrixSampleFilterText(start.matrixSampleFilterText)
        setDiagnosticAllelesOnly(start.diagnosticAllelesOnly)
        setShowsAncillaryLoci(start.showsAncillaryLoci)
        setIncludedLoci(start.includedLoci)
    }

    /// Whether a filter ``resetCountFilters()`` returns differs from its default, which enables View > Reset View
    /// while only one of them is set (VS-INSP BIO SF-2, SWIFT SF-2, VS-RESET-LEAVES-FILTERS).
    public var countFiltersDifferFromDefaults: Bool {
        let start = GenotypeResultDisplayState(), now = displayState
        return now.hideLowSupport != start.hideLowSupport || now.minimumSupportPercent != start.minimumSupportPercent
            || now.minimumReads != start.minimumReads || now.matrixMinimumReads != start.matrixMinimumReads
            || now.matrixMinimumPercent != start.matrixMinimumPercent
            || now.matrixMinimumPrevalencePercent != start.matrixMinimumPrevalencePercent
            || now.matrixRowFilterText != start.matrixRowFilterText
            || now.matrixSampleFilterText != start.matrixSampleFilterText
            || now.diagnosticAllelesOnly != start.diagnosticAllelesOnly
            || now.showsAncillaryLoci != start.showsAncillaryLoci || now.includedLoci != start.includedLoci
    }
}
