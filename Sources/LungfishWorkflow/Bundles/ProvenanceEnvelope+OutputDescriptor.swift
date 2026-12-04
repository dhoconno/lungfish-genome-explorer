// ProvenanceEnvelope+OutputDescriptor.swift - Find or replace a record's output descriptor by its path
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension ProvenanceEnvelope {
    func outputDescriptor(matchingPath path: String) -> ProvenanceFileDescriptor? {
        let descriptors = steps.flatMap(\.outputs)
            + (output.map { [$0] } ?? [])
            + outputs
            + files
        return descriptors.first { $0.path == path && $0.role == .output }
    }

    func replacingOutputDescriptor(
        _ replacement: ProvenanceFileDescriptor?,
        matchingPath path: String
    ) -> ProvenanceEnvelope {
        guard let replacement else { return self }

        func replaced(_ descriptor: ProvenanceFileDescriptor) -> ProvenanceFileDescriptor {
            guard descriptor.path == path, descriptor.role == .output else { return descriptor }
            return replacement
        }

        return with { copy in
            copy.files = files.map(replaced)
            copy.output = output.map(replaced)
            copy.outputs = outputs.map(replaced)
            copy.steps = steps.map { step in
                step.with { stepCopy in
                    stepCopy.outputs = step.outputs.map(replaced)
                }
            }
        }
    }
}
