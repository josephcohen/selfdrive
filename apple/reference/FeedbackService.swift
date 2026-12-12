// Feedback over supabase-swift: send, list (with the runner's tasks), and an owner's status
// change. Row-level security decides who sees what: a person sees their own items, an owner
// sees every item and alone may change a status (supabase/migrations/…_feedback.sql).
import Foundation
import SelfDriveCore
import Supabase

struct FeedbackService: Sendable {
    let client: SupabaseClient

    static var platform: String {
        #if os(iOS)
        "ios"
        #else
        "macos"
        #endif
    }

    /// "1.0 (12)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    /// A new item; `replyTo` when it answers the runner's question.
    func send(_ text: String, replyTo: String? = nil) async throws {
        struct New: Encodable {
            let text: String
            let platform: String
            let app_version: String
            let reply_to: String?
        }
        let row = New(text: text.trimmingCharacters(in: .whitespacesAndNewlines), platform: Self.platform,
                      app_version: Self.version, reply_to: replyTo)
        try await client.from("feedback").insert(row, returning: .minimal).execute()
    }

    /// A screen recording with what was said: the video goes to the private feedback bucket in
    /// this account's folder first, then the item that points at it.
    func send(_ text: String, recording: URL) async throws {
        let user = try await client.auth.session.user.id.uuidString.lowercased()
        let path = "\(user)/\(UUID().uuidString.lowercased()).mp4"
        let data = try Data(contentsOf: recording, options: .mappedIfSafe)
        _ = try await client.storage.from("feedback")
            .upload(path, data: data, options: FileOptions(contentType: "video/mp4", upsert: false))
        struct New: Encodable {
            let text: String
            let platform: String
            let app_version: String
            let media_path: String
        }
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let row = New(text: said.isEmpty ? "(screen recording)" : String(said.prefix(5000)), platform: Self.platform,
                      app_version: Self.version, media_path: path)
        try await client.from("feedback").insert(row, returning: .minimal).execute()
    }

    /// The items this account may see, newest first, with their tasks; and whether it is an owner.
    func load() async throws -> (items: [FeedbackItem], owner: Bool) {
        let owner: Bool = (try? await client.rpc("is_app_owner").execute().value) ?? false
        let items: [FeedbackItem] = try await client.from("feedback")
            .select("id, email, text, platform, status, resolution, created_at, reply_to, feedback_tasks(id, title, status, detail, commit_ref, created_at)")
            .order("created_at", ascending: false)
            .limit(200)
            .execute()
            .value
        return (items, owner)
    }

    /// Owners only (the database refuses anyone else).
    func setStatus(id: String, status: String) async throws {
        struct Change: Encodable { let status: String }
        try await client.from("feedback").update(Change(status: status), returning: .minimal).eq("id", value: id).execute()
    }
}
