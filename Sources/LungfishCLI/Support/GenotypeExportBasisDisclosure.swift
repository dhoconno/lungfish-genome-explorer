import Foundation
import LungfishIO

/// Decision D3 of the Phase 2.3 follow-up. When a bundle declares candidate
/// artifacts that the loader rejected, its locus percents and haplotype calls
/// count known alleles only. Every genotype export (export, export-xlsx,
/// export-pivot-xlsx and export-labkey) says so once on standard error, in the
/// words `GenotypeLocusDenominator` owns, and says nothing for any other
/// bundle.
enum GenotypeExportBasisDisclosure {
    /// The line to print for a loaded result, nil when there is nothing to
    /// say.
    static func line(for result: ONTGenotypeResultBundleData?) -> String? {
        guard let result,
              GenotypeLocusDenominator.basis(for: result) == .knownAllelesOnlyAfterRejectedCandidateArtifacts else {
            return nil
        }
        return GenotypeLocusDenominator.rejectedCandidateArtifactsDisclosure
    }

    /// Prints the line on standard error when the result calls for it.
    static func disclose(_ result: ONTGenotypeResultBundleData?) {
        guard let line = line(for: result) else { return }
        printStatusLine(line)
    }

    /// Why the CSV and TSV table leaves manual haplotypes out.
    static let delimitedRoute = "The CSV/TSV table holds the pipeline's allele calls and leaves them out."
    /// Why the LabKey files leave manual haplotypes out.
    static let labKeyRoute =
        "haplotype_calls.csv has no rows without a haplotype analysis, so they are not in this export."

    /// The line to print for a genotype-only result that holds manual
    /// haplotype assignments, nil when there is nothing to say. Only the Excel
    /// export carries them, so the CSV, TSV and LabKey exports tell the user
    /// so in the words of `route`. The count is the current assignments with a
    /// valid label, which is what the Excel export reads. A result with a
    /// haplotype analysis, a nil result and an empty sidecar give nil.
    static func manualHaplotypeLine(
        for result: ONTGenotypeResultBundleData?,
        sidecar: GenotypeAnnotationSidecar,
        route: String
    ) -> String? {
        guard let result,
              case .eligible = GenotypeManualHaplotypeAuthority.evaluate(result.manifest),
              GenotypeActiveHaplotypeAnalysisResolver.activeAnalysis(
                  for: result, bundleURL: result.bundleURL, sidecar: sidecar) == nil else {
            return nil
        }
        let count = GenotypeManualHaplotypeAssignmentIndex(assignments: sidecar.manualHaplotypeAssignments)
            .currentAssignments
            .filter { (try? GenotypeManualHaplotypeAssignmentInputValidator.validatedLabel($0.label)) != nil }
            .count
        guard count > 0 else { return nil }
        return "This genotype-only result has \(count) manual haplotype assignment\(count == 1 ? "" : "s"). "
            + "\(route) Use export-xlsx to keep them."
    }

    /// Prints the manual haplotype line on standard error when the result
    /// calls for it.
    static func discloseManualHaplotypes(
        in result: ONTGenotypeResultBundleData?,
        sidecar: GenotypeAnnotationSidecar,
        route: String
    ) {
        guard let line = manualHaplotypeLine(for: result, sidecar: sidecar, route: route) else { return }
        printStatusLine(line)
    }
}
