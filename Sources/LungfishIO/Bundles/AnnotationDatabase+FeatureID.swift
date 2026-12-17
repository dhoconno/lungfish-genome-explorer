// SPDX-License-Identifier: MIT

import Foundation
import SQLite3

extension AnnotationDatabase {
    /// Shortlist literal candidates before parsing attributes. A percent-encoded
    /// ID might not contain the search string at all. In the common GFF3 layout
    /// with one leading ID, escapes in later fields alone cannot change its value.
    /// Fall back to parsing if the key is elsewhere or might occur twice.
    static let featureIDPredicate = """
        CASE WHEN instr(attributes, ?) > 0
               OR (instr(attributes, '%') > 0 AND (
                    substr(attributes, 1, 3) <> 'ID='
                    OR instr(attributes, ';') = 0
                    OR instr(attributes, '%') < instr(attributes, ';')
                    OR instr(substr(attributes, 4), 'ID') > 0
               ))
             THEN lungfish_feature_id(attributes)
        END = ? COLLATE BINARY
        """

    /// Match the ID the drawer displays, including quoted and escaped values.
    /// The function lives only on the reader connection, with no schema changes.
    static func registerFeatureID(_ db: OpaquePointer) throws {
        let result = sqlite3_create_function_v2(
            db, "lungfish_feature_id", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_DIRECTONLY, nil,
            { context, count, arguments in
                guard let context else { return }
                guard count == 1, let arguments, sqlite3_value_type(arguments[0]) == SQLITE_TEXT,
                      let text = sqlite3_value_text(arguments[0]) else {
                    sqlite3_result_null(context)
                    return
                }
                let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_value_bytes(arguments[0])))
                guard !bytes.contains(0), let raw = String(validating: bytes, as: UTF8.self),
                      let id = AnnotationDatabase.parseAttributes(raw)["ID"],
                      !id.isEmpty, id != ".", !id.utf8.contains(0) else {
                    sqlite3_result_null(context)
                    return
                }
                id.withCString { sqlite3_result_text(context, $0, -1, annotationDatabaseSQLiteTransient) }
            },
            nil, nil, nil
        )
        guard result == SQLITE_OK else {
            throw AnnotationDatabaseError.openFailed(String(cString: sqlite3_errmsg(db)))
        }
    }
}
