// Send Feedback (a sheet) and the Changelog (needs your answer, upcoming, done). Feedback is
// typed; the keyboard's own dictation (on the device) speaks it on iPhone and Mac.
import SelfDriveCore
import SwiftUI

struct FeedbackSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = app.changelog
        NavigationStack {
            Form {
                Section {
                    TextField("What should MyApp do better?", text: $model.draft, axis: .vertical)
                        .lineLimit(4...12)
                        .focused($focused)
                } footer: {
                    Text("Goes to the Changelog, where you can follow what happens to it.")
                }
                Section {
                    Button {
                        dismiss()
                        // Start once the sheet is gone, so the recording opens on the app itself.
                        Task {
                            try? await Task.sleep(for: .milliseconds(600))
                            app.recorder.start()
                        }
                    } label: {
                        Label("Record the Screen Instead", systemImage: "record.circle")
                    }
                } footer: {
                    Text("Talk while you use the app. Tap the pencil to draw on the screen.")
                }
                if let error = model.error ?? app.recorder.error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Send Feedback")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        Task { if await model.send() { dismiss() } }
                    }
                    .disabled(!model.canSend)
                }
            }
            .onAppear { focused = true }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 260)
        #endif
    }
}

struct ChangelogView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inPane) private var inPane

    var body: some View {
        let model = app.changelog
        let sections = model.sections
        NavigationStack {
            List {
                Section {
                    ComposeRow()
                }
                if !sections.needsAnswer.isEmpty {
                    Section("Needs your answer") {
                        ForEach(sections.needsAnswer) { item in QuestionRow(item: item) }
                    }
                }
                if !sections.upcoming.isEmpty {
                    Section("Upcoming") {
                        ForEach(sections.upcoming) { item in ItemRow(item: item) }
                    }
                }
                Section("Done") {
                    ForEach(sections.done) { row in
                        switch row {
                        case .build(let entry, let items): BuildRow(entry: entry, items: items)
                        case .feedback(let item): ItemRow(item: item)
                        }
                    }
                }
            }
            .navigationTitle("Changelog")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if inPane { app.closePanels() } else { dismiss() } }
                }
            }
            .refreshable { await model.load() }
            .onAppear {
                app.sawChangelog()
                model.startRefreshing()
            }
            .onDisappear { model.stopRefreshing() }
        }
        #if os(macOS)
        .frame(minWidth: inPane ? nil : 480, minHeight: inPane ? nil : 520)
        #endif
    }
}

private struct ComposeRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var model = app.changelog
        VStack(alignment: .leading, spacing: 8) {
            TextField("Send feedback", text: $model.draft, axis: .vertical)
                .lineLimit(1...6)
            HStack {
                if let error = model.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Spacer()
                Button("Send") { Task { await model.send() } }
                    .disabled(!model.canSend)
            }
        }
    }
}

private struct QuestionRow: View {
    @Environment(AppModel.self) private var app
    let item: FeedbackItem

    var body: some View {
        let model = app.changelog
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text)
            if let question = item.resolution {
                Text(question).font(.callout.weight(.semibold))
            }
            TextField("Your answer", text: Binding(
                get: { model.answers[item.id] ?? "" },
                set: { model.answers[item.id] = $0 }), axis: .vertical)
            .lineLimit(1...6)
            HStack {
                Spacer()
                Button("Send Answer") { Task { await model.answer(item) } }
                    .disabled((model.answers[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct ItemRow: View {
    @Environment(AppModel.self) private var app
    let item: FeedbackItem

    var body: some View {
        let model = app.changelog
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.text)
                    .foregroundStyle(item.isAnswer ? .secondary : .primary)
                Spacer()
                if model.owner {
                    Menu(item.statusLabel) {
                        ForEach(0..<FeedbackItem.statuses.count, id: \.self) { index in
                            let status = FeedbackItem.statuses[index]
                            Button(status.label) { Task { await model.setStatus(item, status.id) } }
                        }
                    }
                    .fixedSize()
                } else {
                    Text(item.statusLabel).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let note = item.resolution, item.status != "needs_input" {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(item.tasks) { task in
                Label(task.title, systemImage: Self.symbol(task.status))
                    .font(.footnote)
                    .foregroundStyle(task.status == "skipped" ? .secondary : .primary)
            }
        }
        .padding(.vertical, 2)
    }

    static func symbol(_ status: String) -> String {
        switch status {
        case "done": "checkmark.circle.fill"
        case "doing": "circle.dotted"
        case "skipped": "minus.circle"
        default: "circle"
        }
    }
}

private struct BuildRow: View {
    let entry: ChangelogEntry
    let items: [FeedbackItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Build \(entry.build)").font(.headline)
            Text(entry.dateText).font(.footnote).foregroundStyle(.secondary)
            ForEach(entry.changes, id: \.self) { change in
                Text("• \(change)").font(.callout)
            }
            ForEach(items) { item in
                Label(item.text, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
