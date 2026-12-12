// The changelog bundled with the app (Changelog.json in the main bundle, newest first) and
// which build's notes the person has already seen. The Changelog screen shows it under Done,
// beside the finished feedback.
import Foundation

public enum Changelog {
    /// Where the last seen build is remembered. Pass your own key to keep an existing app's value.
    public static let defaultSeenKey = "selfdrive.changelogSeenBuild"

    public static func decode(_ data: Data) throws -> [ChangelogEntry] {
        try JSONDecoder().decode([ChangelogEntry].self, from: data)
    }

    /// The bundled entries, newest first; empty if the file is missing or unreadable.
    public static let bundled: [ChangelogEntry] = {
        guard let url = Bundle.main.url(forResource: "Changelog", withExtension: "json"),
              let data = try? Data(contentsOf: url), let entries = try? decode(data) else { return [] }
        return entries.sorted { $0.build > $1.build }
    }()

    /// The running build (CFBundleVersion).
    public static var runningBuild: Int {
        #if DEBUG
        // UI tests show the next build's notes before the build number is raised.
        if let fake = ProcessInfo.processInfo.environment["SELFDRIVE_TEST_BUILD"].flatMap({ Int($0) }) { return fake }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap { Int($0) } ?? 0
    }

    /// The builds the Changelog screen lists: the running build's entry first, then earlier
    /// builds. Entries for builds newer than the running one are not shown.
    public static func shown(_ entries: [ChangelogEntry], running: Int) -> [ChangelogEntry] {
        entries.filter { $0.build <= running }.sorted { $0.build > $1.build }
    }

    /// Whether to show the dot: there are notes for the running build and the person has not
    /// seen the notes of this build or a later one. (A first install has seen none.)
    public static func hasUnseen(_ entries: [ChangelogEntry], running: Int, seen: Int?) -> Bool {
        entries.contains { $0.build == running } && (seen ?? 0) < running
    }

    public static func seenBuild(_ defaults: UserDefaults = .standard, key: String = defaultSeenKey) -> Int? {
        defaults.object(forKey: key) as? Int
    }

    public static func markSeen(_ build: Int, _ defaults: UserDefaults = .standard, key: String = defaultSeenKey) {
        if (seenBuild(defaults, key: key) ?? 0) < build { defaults.set(build, forKey: key) }
    }
}
