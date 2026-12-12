// The bundled changelog (apple/App/Resources/Changelog.json), shown under Done in the
// Changelog screen.
//
// HOW TO ADD AN ENTRY. Every build that ships needs one, or `theNextBuildToShipHasAnEntry`
// fails and nothing ships. The build that ships next is CURRENT_PROJECT_VERSION in
// apple/project.yml plus one (selfdrive/ship.sh and the cloud pipeline raise the number just
// before they build; Xcode Cloud may give a later number, and selfdrive/ci/renumber.sh moves
// the newest entry to it). Before shipping, put a new object at the TOP of Changelog.json:
//
//     { "build": <that number>, "date": "YYYY-MM-DD" (the day it is pushed),
//       "changes": ["One short line per change, in plain words, for the person using the app."] }
//
// Newest first, one entry per build, at least one line. Builds that never shipped need none.
// Until the first build ships, the entry for build 1 grows with each milestone.
import Foundation
import Testing
@testable import MyApp
import SelfDriveCore

private let appleFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

/// CURRENT_PROJECT_VERSION in apple/project.yml: the last build that shipped.
private func projectBuildNumber() throws -> Int {
    let yml = try String(contentsOf: appleFolder.appendingPathComponent("project.yml"), encoding: .utf8)
    let match = try #require(yml.firstMatch(of: /CURRENT_PROJECT_VERSION: "([0-9]+)"/), "project.yml has a build number")
    return try #require(Int(match.1))
}

@Suite @MainActor struct ChangelogTests {
    /// The file in the source tree, which is what the next build bundles.
    private func source() throws -> [ChangelogEntry] {
        try Changelog.decode(Data(contentsOf: appleFolder.appendingPathComponent("App/Resources/Changelog.json")))
    }

    @Test func theFileDecodesAndIsWellFormed() throws {
        let entries = try source()
        #expect(!entries.isEmpty)
        for entry in entries {
            #expect(entry.build > 0)
            #expect(entry.day != nil, "build \(entry.build): the date is a real day as YYYY-MM-DD, not \(entry.date)")
            #expect(!entry.changes.isEmpty, "build \(entry.build) says what changed")
            for line in entry.changes {
                #expect(!line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && line.count <= 220, "a short line: \(line)")
            }
        }
    }

    @Test func theEntriesAreSortedNewestFirstWithOnePerBuild() throws {
        let entries = try source()
        #expect(entries.map(\.build) == entries.map(\.build).sorted(by: >), "newest first")
        #expect(Set(entries.map(\.build)).count == entries.count, "one entry per build")
        let days = entries.compactMap(\.day)
        #expect(days == days.sorted(by: >), "a later build was not pushed before an earlier one")
    }

    /// A ship without a changelog entry fails here (see the top of this file).
    @Test func theNextBuildToShipHasAnEntry() throws {
        let next = try projectBuildNumber() + 1
        let entries = try source()
        #expect(entries.contains { $0.build == next }, "Changelog.json needs an entry for build \(next), the next one to ship")
        #expect(entries.first?.build == next, "and it is the newest entry")
    }

    @Test func theAppBundlesTheSameFile() throws {
        #expect(Changelog.bundled == (try source()))
        #expect(Changelog.runningBuild == Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""),
                "the running build comes from the bundle")
        #expect(try Changelog.runningBuild == projectBuildNumber())
    }

    @Test func theScreenListsTheRunningBuildFirstThenEarlierOnes() {
        let entries = [13, 12, 11, 9, 8].map { ChangelogEntry(build: $0, date: "2026-11-1\($0 % 3)", changes: ["x"]) }
        #expect(Changelog.shown(entries, running: 13).map(\.build) == [13, 12, 11, 9, 8])
        #expect(Changelog.shown(entries, running: 12).map(\.build) == [12, 11, 9, 8], "a build's notes are not shown before that build runs")
        #expect(Changelog.shown(entries, running: 10).map(\.build) == [9, 8])
        #expect(Changelog.shown(entries.reversed(), running: 13).first?.build == 13)
    }

    @Test func theDotShowsUntilTheRunningBuildsNotesHaveBeenSeen() {
        let entries = [13, 12].map { ChangelogEntry(build: $0, date: "2026-11-12", changes: ["x"]) }
        // A first install: unseen, because this build has notes.
        #expect(Changelog.hasUnseen(entries, running: 13, seen: nil))
        // A first install of a build without notes: nothing to point at.
        #expect(!Changelog.hasUnseen(entries, running: 14, seen: nil))
        #expect(!Changelog.hasUnseen([], running: 13, seen: nil))
        // Seen an older build's notes: the new build shows the dot; once seen, it is gone.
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
