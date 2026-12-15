// PrimerSchemePickerListing.swift - What a primer scheme picker lists for one reader, and what it leaves out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

/// STUB for the red commit of L7. It lists every scheme and leaves none out.
struct PrimerSchemePickerListing {
    typealias LeftOut = ViralReconWizardSchemeList.HiddenScheme
    let builtIn: [PrimerSchemeBundle]
    let project: [PrimerSchemeBundle]
    let leftOut: [LeftOut]
    let leftOutProjectCount: Int

    static func caption(for consumer: PrimerSchemeConsumer) -> String? { nil }

    static func load(
        consumer: PrimerSchemeConsumer, builtIn: [PrimerSchemeBundle], project: [PrimerSchemeBundle]
    ) async -> PrimerSchemePickerListing {
        PrimerSchemePickerListing(builtIn: builtIn, project: project, leftOut: [], leftOutProjectCount: 0)
    }

    static func chosenSchemeRefusal(_ scheme: PrimerSchemeBundle, for consumer: PrimerSchemeConsumer) async -> String? { nil }
}
