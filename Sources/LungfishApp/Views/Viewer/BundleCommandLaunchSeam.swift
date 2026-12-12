// BundleCommandLaunchSeam.swift - Hands a begun bundle command to a test instead of running lungfish-cli
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// A test binds `launch` to read the `lungfish-cli` argv that a bundle route of the viewer begins, with the id of
/// its row, in place of running the command (EXTRACTBUNDLE). The row stays begun, so the test ends it. The app never
/// binds it, so there the route runs the command as before.
enum BundleCommandLaunchSeam {
    @TaskLocal static var launch: (@MainActor @Sendable (_ arguments: [String], _ operationID: UUID) -> Void)?

    /// Gives `arguments` to the bound test closure and returns true, or returns false when none is bound.
    @MainActor
    static func handOff(_ arguments: [String], operationID: UUID) -> Bool {
        guard let launch else { return false }
        launch(arguments, operationID)
        return true
    }
}
