import Foundation
import SwiftData

/// One score in the local library (SwiftData persists it in an on-device SQLite store).
///
/// The MusicXML itself lives as a file in Application Support; SwiftData keeps the metadata the
/// library needs to list, search and filter instantly (title, composer, tags) and the performer's
/// per-score preferences, so a score reopens exactly as it was set up (repeats, early roll, page).
@Model
final class ScoreItem {
    var title: String
    var composer: String
    var tags: [String]
    /// File name inside `ScoreStore.directory`.
    var fileName: String
    var dateAdded: Date
    var lastOpened: Date?
    var measureCount: Int
    var isDemo: Bool

    // Per-score performance settings ("preset contract": chosen before playing).
    var takeRepeats: Bool = true
    var earlyRollMeasures: Int = 1
    /// Used only when the MusicXML has no engraved page breaks.
    var measuresPerPage: Int = 8
    var lastPage: Int = 0

    init(title: String, composer: String, tags: [String] = [], fileName: String, measureCount: Int, isDemo: Bool = false) {
        self.title = title
        self.composer = composer
        self.tags = tags
        self.fileName = fileName
        self.dateAdded = .now
        self.measureCount = measureCount
        self.isDemo = isDemo
    }
}
