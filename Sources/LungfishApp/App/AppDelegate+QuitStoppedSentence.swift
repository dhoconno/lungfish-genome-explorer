// AppDelegate+QuitStoppedSentence.swift - The sentence a Quit sheet adds when its Quit stopped a log out, a restart or a shutdown
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension AppDelegate {
    /// The sentence a Quit sheet adds when its Quit is a log out, a restart or a shutdown, since the Quit answers the
    /// system with a cancel and asks after (QUIT-LOGOUT-SENTENCE-ON-FOUR-SHEETS). The quit event holds the reason as
    /// `kAEQuitReason`, a parameter by AERegistry.h and an attribute with some senders, so both are read.
    static func quitStoppedSentence(for event: NSAppleEventDescriptor?) -> String? {
        let key = AEKeyword(kAEQuitReason)
        guard let event, let reason = (event.paramDescriptor(forKeyword: key) ?? event.attributeDescriptor(forKeyword: key))?.enumCodeValue
        else { return nil }
        let words: (noun: String, verb: String)
        switch reason {
        case kAEReallyLogOut: words = ("log out", "log out")
        case kAERestart: words = ("restart", "restart")
        case kAEShutDown: words = ("shutdown", "shut down")
        default: return nil
        }
        return "Lungfish stopped the \(words.noun) to ask this, so \(words.verb) again after you answer."
    }
}
