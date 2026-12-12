# Reference web components

The web half of selfdrive as the second app built it, in React. These files are not compiled
or tested in this repository, and `install.sh` does not copy them. Copy what you need into
your app and adapt it. App names are written as `MyApp`.

| File | What it is | What it leans on in the app |
| --- | --- | --- |
| `FeedbackModals.tsx` | Send Feedback, Record Feedback (screen and microphone, with drawing) and screenshot mark-up | An `AppRepository` with `submitFeedback` and `uploadFeedbackVideo`, a `build.json`, `lucide-react` icons, the app's CSS classes |
| `ChangelogModal.tsx` | The Changelog: Needs your answer, Upcoming, Done by build | The app's `FeedbackItem` type (camelCase fields), a bundled `changelog.json` |

For new work, start from `web/core/selfdrive.js` instead: it has the sorting rules, the answer
flow and a small client with no dependencies, and it is tested. `example/index.html` is a
complete screen built on it in about 150 lines.

`ChangelogModal.tsx` groups Done items with its own, simpler rule (a note that ends in
"Build N"). `changelogSections` in `web/core` is the rule both platforms should use.
