// The bundled changelog's rules that do not depend on an app: which builds are listed, when the
// dot shows, what is remembered, and how a date reads. The checks on an app's own Changelog.json
// (one entry per build, an entry for the next build to ship) live in the app's tests; see
// apple/reference/ChangelogTests.swift.
import Foundation
import Testing
@testable import SelfDriveCore

@Suite struct ChangelogTests {
    @Test func theScreenListsTheRunningBuildFirstThenEarlierOnes() {
        let entries = [13, 12, 11, 9, 8].map { ChangelogEntry(build: $0, date: "2026-11-1\($0 % 3)", changes: ["x"]) }
        #expect(Changelog.shown(entries, running: 13).map(\.build) == [13, 12, 11, 9, 8])
        #expect(Changelog.shown(entries, running: 12).map(\.build) == [12, 11, 9, 8], "a build's notes are not shown before that build runs")
        #expect(Changelog.shown(entries, running: 10).map(\.build) == [9, 8])
        #expect(Changelog.shown(entries.reversed(), running: 13).first?.build == 13)
    }

    @Test func theDotShowsUntilTheRunningBuildsNotesHaveBeenSeen() {
        let entries = [13, 12].map { ChangelogEntry(build: $0, date: "2026-11-12", changes: ["x"]) }
        #expect(Changelog.hasUnseen(entries, running: 13, seen: nil))
        #expect(!Changelog.hasUnseen(entries, running: 14, seen: nil))
        #expect(!Changelog.hasUnseen([], running: 13, seen: nil))
        #expect(Changelog.hasUnseen(entries, running: 13, seen: 12))
        #expect(!Changelog.hasUnseen(entries, running: 13, seen: 13))
        #expect(!Changelog.hasUnseen(entries, running: 12, seen: 13), "an older build than the one last seen")
    }

    @Test func seeingIsRememberedOnTheDevice() throws {
        let name = "changelog-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Changelog.seenBuild(defaults) == nil)
        Changelog.markSeen(12, defaults)
        #expect(Changelog.seenBuild(defaults) == 12)
        Changelog.markSeen(13, defaults)
        Changelog.markSeen(11, defaults)
        #expect(Changelog.seenBuild(defaults) == 13, "never goes back")
        Changelog.markSeen(20, defaults, key: "another.key")
        #expect(Changelog.seenBuild(defaults) == 13, "each key keeps its own number")
        #expect(Changelog.seenBuild(defaults, key: "another.key") == 20)
    }

    @Test func aDateReadsAsADay() {
        let entry = ChangelogEntry(build: 13, date: "2026-11-12", changes: ["x"])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        #expect(entry.day.map { calendar.dateComponents([.year, .month, .day], from: $0) } == DateComponents(year: 2026, month: 11, day: 12))
        #expect(entry.dateText.contains("2026") && entry.dateText.contains("12"))
        for bad in ["2026-13-01", "2026-02-31", "12/11/2026", "2026-1-2", ""] {
            #expect(ChangelogEntry(build: 1, date: bad, changes: ["x"]).day == nil, "\(bad)")
        }
    }
}
