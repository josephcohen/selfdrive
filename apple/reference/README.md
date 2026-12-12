# Reference app sources

The app-side half of self-drive as the first app built it, in SwiftUI on supabase-swift. These
files are not compiled or tested in this repository, and `install.sh` does not copy them.
Copy what you need into your app and adapt it. App names are written as `MyApp`.

| File | What it is | What it leans on in the app |
| --- | --- | --- |
| `FeedbackService.swift` | Send, list and set status over supabase-swift | A `SupabaseClient` |
| `ChangelogModel.swift` | The Changelog screen's state: load, send, answer, refresh | `FeedbackService` |
| `FeedbackViews.swift` | Send Feedback sheet and the Changelog screen | `AppModel`, an `inPane` environment value |
| `FeedbackRecorder.swift`, `RecorderViews.swift` | Screen recording with voice, drawing and taps (ReplayKit) | `Format.duration` |
| `FeedbackVideo.swift` | Paints strokes and taps into the exported video | Nothing app-specific |
| `ScreenshotFeedback.swift` | Marked-up screenshot with a voice note, sent as a short video | Microphone permission text |
| `FeedbackIntent.swift` | "Give Feedback" App Shortcut, reachable from Back Tap | Your shortcuts provider |
| `ChangelogTests.swift` | The gate: fails unless the changelog has an entry for the next build | `project.yml` build number, the bundled `Changelog.json` |

The models, the sorting into sections and the bundled changelog's rules are in the
`SelfDriveCore` package next door; these files import it.

If your app keeps a seen-build number from before it used `SelfDriveCore`, pass its old
UserDefaults key to `Changelog.seenBuild` and `Changelog.markSeen` so the dot does not reappear.
