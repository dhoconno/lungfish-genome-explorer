// AlignmentTrackInventoryRow.swift - One alignment track the Inspector's Document tab lists
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

struct AlignmentTrackInventoryRow: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    let isDerived: Bool
    /// Only filtered tracks can be removed by the Inspector's remove control.
    var isRemovable: Bool = false
}
