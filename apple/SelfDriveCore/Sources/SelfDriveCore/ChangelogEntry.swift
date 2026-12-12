// One build's entry in the changelog bundled with the app (Changelog.json). The app loads the
// file (Changelog.swift); ChangelogSections sorts it into the screen.
import Foundation

public struct ChangelogEntry: Codable, Equatable, Identifiable, Sendable {
    /// The build number (CFBundleVersion) the changes shipped in.
    public let build: Int
    /// The day the build was pushed, as YYYY-MM-DD.
    public let date: String
    /// Short lines in plain words.
    public let changes: [String]

    public init(build: Int, date: String, changes: [String]) {
        self.build = build
        self.date = date
        self.changes = changes
    }

    public var id: Int { build }

    /// The date as a day in the calendar, or nil if it is not YYYY-MM-DD.
    public var day: Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, date.count == 10 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let made = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        // Reject 2026-02-31 and the like, which DateComponents would roll over.
        guard let made, calendar.dateComponents([.year, .month, .day], from: made) == DateComponents(year: parts[0], month: parts[1], day: parts[2]) else { return nil }
        return made
    }

    /// "12 November 2026", in the person's language.
    public var dateText: String {
        guard let day else { return date }
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = .gmt
        return day.formatted(style)
    }
}
