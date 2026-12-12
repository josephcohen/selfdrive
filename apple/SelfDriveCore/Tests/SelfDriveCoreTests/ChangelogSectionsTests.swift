// The Changelog screen's logic (Feedback.swift): no network, no views.
import Foundation
import Testing
@testable import SelfDriveCore

private func item(_ id: String, _ status: String, _ createdAt: String, _ resolution: String? = nil, text: String? = nil) -> FeedbackItem {
    FeedbackItem(id: id, email: nil, text: text ?? "Item \(id)", platform: "ios", status: status, resolution: resolution, created_at: createdAt, feedback_tasks: nil)
}

private func entry(_ build: Int, _ date: String) -> ChangelogEntry {
    ChangelogEntry(build: build, date: date, changes: ["Change in \(build)"])
}

/// A Done list in words: "build 15: a b" for a build with its tied items, or the item's id.
private func names(_ rows: [ChangelogSections.DoneRow]) -> [String] {
    rows.map { row in
        switch row {
        case .build(let entry, let items): return "build \(entry.build): " + items.map(\.id).joined(separator: " ")
        case .feedback(let item): return item.id
        }
    }
}

private struct Offline: Error {}

@MainActor
private final class Calls {
    var list: [String] = []
}

@Suite @MainActor struct ChangelogSectionsTests {
    // MARK: Builds named in a note

    @Test func aNoteMentionsBuilds() {
        #expect(ChangelogSections.buildsMentioned(in: "Shipped in Build 14.") == [14])
        #expect(ChangelogSections.buildsMentioned(in: "build 13, then again in BUILD  15") == [13, 15])
        #expect(ChangelogSections.buildsMentioned(in: "Build\n16") == [16])
    }

    @Test func otherWordsAndMissingNumbersAreNotMentions() {
        #expect(ChangelogSections.buildsMentioned(in: nil) == [])
        #expect(ChangelogSections.buildsMentioned(in: "") == [])
        #expect(ChangelogSections.buildsMentioned(in: "Shipped to web and TestFlight.") == [])
        #expect(ChangelogSections.buildsMentioned(in: "rebuild 14") == [])
        #expect(ChangelogSections.buildsMentioned(in: "builds 13 and 14") == [])
        #expect(ChangelogSections.buildsMentioned(in: "build14") == [])
        #expect(ChangelogSections.buildsMentioned(in: "the build is green") == [])
    }

    // MARK: Sections

    @Test func theDayAnItemWasSentComesFromItsTimestamp() {
        #expect(ChangelogSections.day(of: "2026-11-21T09:30:00.123456+00:00") == "2026-11-21")
    }

    @Test func questionsFirstThenUpcomingWorkByStatusNewestFirstWithinEach() {
        let items = [
            item("a", "new", "2026-11-20T10:00:00+00:00"),
            item("b", "planned", "2026-11-19T10:00:00+00:00"),
            item("c", "in_progress", "2026-11-18T10:00:00+00:00"),
            item("d", "needs_input", "2026-11-17T10:00:00+00:00", "Which colour?"),
            item("e", "new", "2026-11-21T10:00:00+00:00"),
            item("f", "planned", "2026-11-21T11:00:00+00:00"),
            item("g", "needs_input", "2026-11-18T10:00:00+00:00", "Where does it go?"),
            item("h", "done", "2026-11-10T10:00:00+00:00"),
            item("i", "wont_do", "2026-11-11T10:00:00+00:00"),
            item("j", "later", "2026-11-22T10:00:00+00:00"),
        ]
        let s = ChangelogSections(items: items, entries: [])
        #expect(s.needsAnswer.map(\.id) == ["g", "d"])
        #expect(s.upcoming.map(\.id) == ["c", "f", "b", "e", "a", "j"])
        #expect(names(s.done) == ["i", "h"])
    }

    @Test func buildsAndFinishedFeedbackMergeByDayWithABuildBeforeFeedbackOfTheSameDay() {
        let items = [
            item("old", "done", "2026-11-11T08:00:00+00:00", "Fixed in abc123"),
            item("same-day", "wont_do", "2026-11-12T23:00:00+00:00", "Not now."),
            item("between", "done", "2026-11-15T08:00:00+00:00"),
            item("newest", "done", "2026-11-22T08:00:00+00:00", "Shipped to web."),
            item("early", "done", "2026-11-22T07:00:00+00:00"),
        ]
        let s = ChangelogSections(items: items, entries: [entry(13, "2026-11-12"), entry(14, "2026-11-21"), entry(15, "2026-11-22")])
        #expect(names(s.done) == ["build 15: ", "newest", "early", "build 14: ", "between", "build 13: ", "same-day", "old"])
        // Two builds pushed on one day: the later build first.
        let sameDay = ChangelogSections(items: [], entries: [entry(9, "2026-11-11"), entry(11, "2026-11-11"), entry(10, "2026-11-11")])
        #expect(names(sameDay.done) == ["build 11: ", "build 10: ", "build 9: "])
    }

    @Test func aDoneItemIsListedUnderTheBuildItsNoteMentions() {
        let items = [
            item("tied", "done", "2026-11-20T08:00:00+00:00", "Shipped in Build 14."),
            item("tied-later", "done", "2026-11-21T09:00:00+00:00", "In build 14 (and tidied in build 15)."),
            item("unknown-build", "done", "2026-11-20T09:00:00+00:00", "Shipped in build 99."),
            item("second-known", "done", "2026-11-20T07:00:00+00:00", "Planned for build 99, shipped in build 15."),
            item("refused", "wont_do", "2026-11-20T06:00:00+00:00", "Build 14 already does this."),
            item("asked", "needs_input", "2026-11-20T05:00:00+00:00", "Should build 14 change this?"),
        ]
        let s = ChangelogSections(items: items, entries: [entry(15, "2026-11-22"), entry(14, "2026-11-21")])
        #expect(names(s.done) == ["build 15: second-known", "build 14: tied-later tied", "unknown-build", "refused"])
        #expect(s.needsAnswer.map(\.id) == ["asked"])
    }

    @Test func withNothingSentDoneIsTheShippedBuilds() {
        let s = ChangelogSections(items: [], entries: [entry(15, "2026-11-22"), entry(14, "2026-11-21")])
        #expect(s.needsAnswer.isEmpty && s.upcoming.isEmpty)
        #expect(s.done == [.build(entry(15, "2026-11-22"), items: []), .build(entry(14, "2026-11-21"), items: [])])
        #expect(s.done.map(\.id) == ["build-15", "build-14"])
    }

    // MARK: Sending an answer

    private let question = item("q1", "needs_input", "2026-11-21T10:00:00+00:00", "Where does it live?", text: "Add the ability to ask AI a question")

    @Test func anOwnersAnswerIsSentAsANewItemThenTheOriginalGoesBackToPlanned() async throws {
        let calls = Calls()
        let outcome = try await FeedbackAnswer.send(
            to: question, answer: " In the note’s menu. ", owner: true,
            send: { text, replyTo in calls.list.append("send \(text) to \(replyTo)") },
            setStatus: { id, status in calls.list.append("status \(id) \(status)") })
        #expect(outcome == .sent)
        #expect(calls.list == ["send In the note’s menu. to q1", "status q1 planned"], "trimmed, linked to its question")
    }

    @Test func someoneWhoIsNotAnOwnerSendsOnlyTheAnswer() async throws {
        let calls = Calls()
        let outcome = try await FeedbackAnswer.send(
            to: question, answer: "Yes", owner: false,
            send: { text, replyTo in calls.list.append("send \(text) to \(replyTo)") },
            setStatus: { id, status in calls.list.append("status \(id) \(status)") })
        #expect(outcome == .sent)
        #expect(calls.list == ["send Yes to q1"])
    }

    @Test func anEmptyAnswerSendsNothing() async throws {
        let calls = Calls()
        let outcome = try await FeedbackAnswer.send(
            to: question, answer: "  ", owner: true,
            send: { text, replyTo in calls.list.append("send \(text) to \(replyTo)") },
            setStatus: { id, status in calls.list.append("status \(id) \(status)") })
        #expect(outcome == .empty)
        #expect(calls.list.isEmpty)
    }

    @Test func theAnswerIsKeptWhenTheStatusCannotBeChanged() async throws {
        let calls = Calls()
        let outcome = try await FeedbackAnswer.send(
            to: question, answer: "Yes", owner: true,
            send: { text, replyTo in calls.list.append("send \(text) to \(replyTo)") },
            setStatus: { _, _ in throw Offline() })
        #expect(outcome == .sentNotPlanned)
        #expect(calls.list.count == 1)
    }

    @Test func aFailedSendThrowsAndLeavesTheStatusAlone() async {
        let calls = Calls()
        var threw = false
        do {
            _ = try await FeedbackAnswer.send(
                to: question, answer: "Yes", owner: true,
                send: { _, _ in throw Offline() },
                setStatus: { id, status in calls.list.append("status \(id) \(status)") })
        } catch {
            threw = error is Offline
        }
        #expect(threw, "the failure reaches the screen, which says the answer was not sent")
        #expect(calls.list.isEmpty)
    }
}
