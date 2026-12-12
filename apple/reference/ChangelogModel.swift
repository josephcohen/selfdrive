// The Changelog screen's state: the bundled builds, this account's feedback and the runner's
// tasks, refreshed every 30 seconds while the screen is open. The sorting into sections is
// SelfDriveCore's ChangelogSections; this only loads, sends and remembers.
import Foundation
import Observation
import SelfDriveCore

@MainActor
@Observable
final class ChangelogModel {
    private(set) var items: [FeedbackItem] = []
    private(set) var owner = false
    private(set) var loading = false
    var error: String?
    /// The feedback box at the top of the screen and in the Send Feedback sheet.
    var draft = ""
    private(set) var sending = false
    /// Answers being typed, by the id of the item that asked.
    var answers: [String: String] = [:]

    @ObservationIgnored private let service: FeedbackService?
    @ObservationIgnored private var refresher: Task<Void, Never>?

    init(service: FeedbackService?) {
        self.service = service
    }

    var sections: ChangelogSections {
        ChangelogSections(items: items, entries: Changelog.shown(Changelog.bundled, running: Changelog.runningBuild))
    }

    var canSend: Bool { service != nil && !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func load() async {
        guard let service else { return }
        loading = true
        defer { loading = false }
        do {
            let loaded = try await service.load()
            items = loaded.items
            owner = loaded.owner
            error = nil
        } catch {
            self.error = "Couldn't load your feedback. Check your connection."
        }
    }

    /// While the screen is open: load now and every 30 seconds.
    func startRefreshing() {
        refresher?.cancel()
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                await self?.load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func stopRefreshing() {
        refresher?.cancel()
        refresher = nil
    }

    /// Sends the draft. Returns true when it went.
    @discardableResult
    func send() async -> Bool {
        guard let service, canSend else { return false }
        sending = true
        defer { sending = false }
        do {
            try await service.send(draft)
            draft = ""
            error = nil
            await load()
            return true
        } catch {
            self.error = "Couldn't send. Check your connection and try again."
            return false
        }
    }

    /// Answers the runner's question on `item`.
    func answer(_ item: FeedbackItem) async {
        guard let service else { return }
        do {
            let outcome = try await FeedbackAnswer.send(
                to: item, answer: answers[item.id] ?? "", owner: owner,
                send: { text, replyTo in try await service.send(text, replyTo: replyTo) },
                setStatus: { id, status in try await service.setStatus(id: id, status: status) })
            if outcome != .empty { answers[item.id] = nil }
            if outcome == .sentNotPlanned { error = "Your answer was sent, but the item could not be moved back to Planned." }
            await load()
        } catch {
            self.error = "Couldn't send your answer. Check your connection and try again."
        }
    }

    /// Owners: move an item through the queue (Planned is what lets the runner act on
    /// someone else's feedback).
    func setStatus(_ item: FeedbackItem, _ status: String) async {
        guard let service, owner else { return }
        do {
            try await service.setStatus(id: item.id, status: status)
            await load()
        } catch {
            self.error = "Couldn't change the status."
        }
    }
}
