// GenBankLocusDateLocaleTests.swift - The GenBank exporter writes the LOCUS date with an English month
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENBANK-LOCUS-DATE-LOCALE (backlog-zero 2026-11-29, lane W3B-5). The exporter built its dd-MMM-yyyy formatter
// with no locale, so on a Mac set to French the LOCUS date read 03-DÉC.-2026 and ran past column 79. The formatter has
// the en_US_POSIX locale and a Gregorian calendar, and it is a static so that this test can reach it.

import Foundation
import XCTest
@testable import LungfishIO

final class GenBankLocusDateLocaleTests: XCTestCase {
    /// 3 December 2026 prints as 03-DEC-2026 whatever language the Mac is set to.
    func testTheLocusDateFormatterPrintsAnEnglishMonth() throws {
        let formatter = GenBankFormatExporter.locusDateFormatter
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12)))
        XCTAssertEqual(formatter.string(from: date).uppercased(), "03-DEC-2026")
        XCTAssertEqual(formatter.locale.identifier, "en_US_POSIX")
        XCTAssertEqual(formatter.calendar.identifier, .gregorian)
    }
}
