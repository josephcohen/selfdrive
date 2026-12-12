// In-app feedback, the tasks the runner makes from it, and the Changelog screen's logic, with
// no network and no views. An answer to a question is a new row linked by `reply_to`.
import Foundation

public struct FeedbackTask: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// todo | doing | done | skipped
    public let status: String
    public let detail: String?
    public let commit_ref: String?
    public let created_at: String

    public init(id: String, title: String, status: String, detail: String? = nil, commit_ref: String? = nil, created_at: String) {
        self.id = id
        self.title = title
        self.status = status
        self.detail = detail
        self.commit_ref = commit_ref
        self.created_at = created_at
    }
}

public struct FeedbackItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let email: String?
    public let text: String
    public let platform: String?
    public var status: String
    public let resolution: String?
    public let created_at: String
    /// Set on an answer: the item whose question it answers.
    public let reply_to: String?
    public var feedback_tasks: [FeedbackTask]?

    public init(id: String, email: String? = nil, text: String, platform: String? = nil, status: String,
                resolution: String? = nil, created_at: String, reply_to: String? = nil, feedback_tasks: [FeedbackTask]? = nil) {
        self.id = id
        self.email = email
        self.text = text
        self.platform = platform
        self.status = status
        self.resolution = resolution
        self.created_at = created_at
        self.reply_to = reply_to
        self.feedback_tasks = feedback_tasks
    }

    public var tasks: [FeedbackTask] { (feedback_tasks ?? []).sorted { $0.created_at < $1.created_at } }
    public var isAnswer: Bool { reply_to != nil }

    public static let statuses: [(id: String, label: String)] = [
        ("new", "New"), ("planned", "Planned"), ("in_progress", "In progress"), ("needs_input", "Needs your input"),
        ("done", "Done"), ("wont_do", "Won’t do"),
    ]
    public var statusLabel: String { Self.statuses.first { $0.id == status }?.label ?? status }
}

/// Feedback and shipped builds, sorted into the Changelog's three sections.
/// - Needs your answer: `needs_input`, newest first.
/// - Upcoming: `in_progress`, then `planned`, then `new` (then any status this version does
///   not know), newest first within each.
/// - Done: every build in `entries` and every `done` or `wont_do` item, by day, newest
///   first; on the same day a build comes before feedback. A `done` item whose note mentions
///   "Build N" for a build in `entries` is listed under that build instead.
public struct ChangelogSections: Equatable, Sendable {
    public enum DoneRow: Equatable, Identifiable, Sendable {
        /// A shipped build, with the finished feedback tied to it.
        case build(ChangelogEntry, items: [FeedbackItem])
        case feedback(FeedbackItem)

        public var id: String {
            switch self {
            case .build(let entry, _): return "build-\(entry.build)"
            case .feedback(let item): return "feedback-\(item.id)"
            }
        }
    }

    public var needsAnswer: [FeedbackItem]
    public var upcoming: [FeedbackItem]
    public var done: [DoneRow]

    public init(items: [FeedbackItem], entries: [ChangelogEntry]) {
        needsAnswer = items.filter { $0.status == "needs_input" }.sorted(by: Self.newestFirst)
        upcoming = items
            .filter { $0.status != "needs_input" && $0.status != "done" && $0.status != "wont_do" }
            .sorted { a, b in
                let ra = Self.upcomingOrder(a.status), rb = Self.upcomingOrder(b.status)
                if ra != rb { return ra < rb }
                return Self.newestFirst(a, b)
            }

        let known = Set(entries.map(\.build))
        var tied: [Int: [FeedbackItem]] = [:]
        var loose: [FeedbackItem] = []
        for item in items.filter({ $0.status == "done" || $0.status == "wont_do" }).sorted(by: Self.newestFirst) {
            let build: Int? = item.status == "done" ? Self.buildsMentioned(in: item.resolution).first(where: { known.contains($0) }) : nil
            if let build { tied[build, default: []].append(item) } else { loose.append(item) }
        }

        // Day, then builds (0) before feedback (1), then the later build or the newer item.
        var rows: [(day: String, order: Int, key: String, row: DoneRow)] = []
        for entry in entries {
            rows.append((day: entry.date, order: 0, key: Self.padded(entry.build), row: DoneRow.build(entry, items: tied[entry.build] ?? [])))
        }
        for item in loose {
            rows.append((day: Self.day(of: item.created_at), order: 1, key: item.created_at + item.id, row: DoneRow.feedback(item)))
        }
        rows.sort { a, b in
            if a.day != b.day { return a.day > b.day }
            if a.order != b.order { return a.order < b.order }
            return a.key > b.key
        }
        done = rows.map { $0.row }
    }

    private static func newestFirst(_ a: FeedbackItem, _ b: FeedbackItem) -> Bool {
        if a.created_at != b.created_at { return a.created_at > b.created_at }
        return a.id > b.id
    }

    private static func upcomingOrder(_ status: String) -> Int {
        switch status {
        case "in_progress": return 0
        case "planned": return 1
        case "new": return 2
        default: return 3
        }
    }

    /// The build number as nine digits, so that numbers sort as text.
    private static func padded(_ build: Int) -> String {
        let digits = String(build)
        return String(repeating: "0", count: max(0, 9 - digits.count)) + digits
    }

    /// The day an item was sent, as YYYY-MM-DD (the first ten characters of its timestamp).
    public static func day(of createdAt: String) -> String {
        String(createdAt.prefix(10))
    }

    /// Build numbers a note mentions as "Build 14" or "build 14", in the order they appear.
    /// ("rebuild 14", "builds 14" and "build14" are not mentions.)
    public static func buildsMentioned(in note: String?) -> [Int] {
        guard let note else { return [] }
        let chars = Array(note)
        let word = 5 // "build"
        var found: [Int] = []
        var i = 0
        while i + word < chars.count {
            let before: Character = i > 0 ? chars[i - 1] : " "
            let startsWord = !(before.isASCII && (before.isLetter || before.isNumber))
            if startsWord, String(chars[i..<(i + word)]).lowercased() == "build" {
                var j = i + word
                let gap = j
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                var digits = ""
                if j > gap {
                    while j < chars.count, digits.count < 9, chars[j].isASCII, chars[j].isNumber {
                        digits.append(chars[j])
                        j += 1
                    }
                }
                if let number = Int(digits) {
                    found.append(number)
                    i = j
                    continue
                }
            }
            i += 1
        }
        return found
    }
}

/// How answering a question went.
public enum AnswerOutcome: Equatable, Sendable {
    /// Nothing was typed; nothing was sent.
    case empty
    case sent
    /// The answer was sent, but the item it answers could not be set back to Planned.
    case sentNotPlanned
}

public enum FeedbackAnswer {
    /// Answer the runner's question: the answer goes in as a new row pointing at the question
    /// (`reply_to`), then (owners only, who alone may change a status) the question's item goes
    /// back to Planned so the runner picks it up again. If that second step fails the answer is
    /// kept and the outcome says so. A failed send throws.
    @MainActor
    public static func send(to item: FeedbackItem, answer: String, owner: Bool,
                            send: @MainActor (_ text: String, _ replyTo: String) async throws -> Void,
                            setStatus: @MainActor (_ id: String, _ status: String) async throws -> Void) async throws -> AnswerOutcome {
        let reply = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return .empty }
        try await send(reply, item.id)
        guard owner else { return .sent }
        do { try await setStatus(item.id, "planned") } catch { return .sentNotPlanned }
        return .sent
    }
}
