import React, { useState } from "react";
import { CheckCircle2, Circle, Clock, MinusCircle, X } from "lucide-react";
import changelogEntries from "@shared-json/changelog.json";
import type { ChangelogEntry, FeedbackItem, FeedbackStatus } from "@myapp/shared";
import type { AppRepository } from "../data/repository.ts";
import { APP_VERSION_STRING } from "./FeedbackModals.tsx";

interface Props {
  feedback: FeedbackItem[];
  isOwner: boolean;
  repo: AppRepository;
  onReply: (question: FeedbackItem, answerText: string) => Promise<void>;
  onChangeStatus: (id: string, status: FeedbackStatus) => Promise<void>;
  onClose: () => void;
}

function extractBuildNumber(resolution?: string | null): number | null {
  if (!resolution) return null;
  const m = resolution.match(/Build\s+(\d+)\s*$/i);
  return m ? Number(m[1]) : null;
}

export function ChangelogModal({
  feedback,
  isOwner,
  onReply,
  onChangeStatus,
  onClose,
}: Props) {
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [submittingId, setSubmittingId] = useState<string | null>(null);

  const needsInput = feedback.filter((f) => f.status === "needs_input");
  const upcoming = feedback.filter((f) =>
    ["new", "planned", "in_progress"].includes(f.status),
  );
  const doneItems = feedback.filter((f) => f.status === "done");

  const doneByBuild = new Map<number, FeedbackItem[]>();
  for (const item of doneItems) {
    const build = extractBuildNumber(item.resolution) ?? 0;
    const list = doneByBuild.get(build) ?? [];
    list.push(item);
    doneByBuild.set(build, list);
  }

  const bundled = changelogEntries as ChangelogEntry[];
  const allBuilds = Array.from(
    new Set([...bundled.map((b) => b.build), ...doneByBuild.keys()]),
  )
    .filter((n) => n > 0)
    .sort((a, b) => b - a);

  const handleSendAnswer = async (item: FeedbackItem) => {
    const text = (answers[item.id] ?? "").trim();
    if (!text) return;
    setSubmittingId(item.id);
    try {
      await onReply(item, text);
      setAnswers((prev) => ({ ...prev, [item.id]: "" }));
    } finally {
      setSubmittingId(null);
    }
  };

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div className="sheet wide" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="Changelog">
        <div className="sheet-header">
          <div>
            <h2 className="sheet-title">Changelog</h2>
            <div className="helper-text">MyApp {APP_VERSION_STRING}</div>
          </div>
          <button className="btn btn-ghost" onClick={onClose} aria-label="Close">
            <X size={18} />
          </button>
        </div>

        {/* 1. Needs your answer */}
        {needsInput.length > 0 && (
          <section className="changelog-section">
            <span className="field-label">Needs your answer</span>
            {needsInput.map((item) => (
              <div key={item.id} className="changelog-card">
                <div style={{ fontSize: 12, color: "var(--label-secondary)" }}>
                  Original request: “{item.text}”
                </div>
                <div style={{ fontWeight: 500 }}>{item.resolution || "The agent asked for clarification."}</div>
                <div style={{ display: "flex", gap: 8 }}>
                  <input
                    className="text-input"
                    placeholder="Type your answer…"
                    value={answers[item.id] ?? ""}
                    onChange={(e) => setAnswers((prev) => ({ ...prev, [item.id]: e.target.value }))}
                  />
                  <button
                    type="button"
                    className="btn btn-primary"
                    disabled={submittingId === item.id || !(answers[item.id] ?? "").trim()}
                    onClick={() => handleSendAnswer(item)}
                  >
                    Reply
                  </button>
                </div>
              </div>
            ))}
          </section>
        )}

        {/* 2. Upcoming */}
        <section className="changelog-section">
          <span className="field-label">Upcoming</span>
          {upcoming.length === 0 ? (
            <div className="helper-text">No pending items. Use Send Feedback in the … menu anytime.</div>
          ) : (
            upcoming.map((item) => (
              <div key={item.id} className="changelog-card">
                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10 }}>
                  <strong style={{ fontSize: 14 }}>{item.text}</strong>
                  <span className={`status-badge ${item.status}`}>{item.status.replace("_", " ")}</span>
                </div>
                <div className="helper-text">
                  {item.platform} · {item.appVersion}
                  {item.mediaPath ? " · Includes recording" : ""}
                </div>

                {item.tasks.length > 0 && (
                  <div style={{ display: "flex", flexDirection: "column", gap: 6, marginTop: 4 }}>
                    {item.tasks.map((task) => (
                      <div key={task.id} className="task-line">
                        {task.status === "done" && <CheckCircle2 size={14} color="var(--green)" />}
                        {task.status === "doing" && <Clock size={14} color="var(--accent)" />}
                        {task.status === "todo" && <Circle size={14} color="var(--label-tertiary)" />}
                        {task.status === "skipped" && <MinusCircle size={14} color="var(--label-tertiary)" />}
                        <span>{task.title}</span>
                      </div>
                    ))}
                  </div>
                )}

                {isOwner && (
                  <div style={{ display: "flex", gap: 8, marginTop: 4 }}>
                    {item.status !== "planned" && (
                      <button
                        type="button"
                        className="btn"
                        onClick={() => onChangeStatus(item.id, "planned")}
                      >
                        Mark Planned
                      </button>
                    )}
                    <button
                      type="button"
                      className="btn btn-danger"
                      onClick={() => onChangeStatus(item.id, "wont_do")}
                    >
                      Won’t Do
                    </button>
                  </div>
                )}
              </div>
            ))
          )}
        </section>

        {/* 3. Done (grouped by Build N + bundled changelog.json) */}
        <section className="changelog-section">
          <span className="field-label">Done</span>
          {allBuilds.map((buildNum) => {
            const bundleEntry = bundled.find((b) => b.build === buildNum);
            const shippedFeedback = doneByBuild.get(buildNum) ?? [];
            return (
              <div key={buildNum} className="changelog-card">
                <div style={{ display: "flex", alignItems: "baseline", justifyContent: "space-between" }}>
                  <strong>Build {buildNum}</strong>
                  {bundleEntry && <span className="helper-text">{bundleEntry.date}</span>}
                </div>
                {bundleEntry && (
                  <ul style={{ margin: "2px 0 0", paddingLeft: 18, display: "flex", flexDirection: "column", gap: 5 }}>
                    {bundleEntry.changes.map((line, i) => (
                      <li key={i} style={{ fontSize: 13 }}>{line}</li>
                    ))}
                  </ul>
                )}
                {shippedFeedback.map((fb) => (
                  <div key={fb.id} style={{ fontSize: 12, color: "var(--label-secondary)", borderTop: "1px solid var(--border-hairline)", paddingTop: 8 }}>
                    <strong>Request:</strong> {fb.text}
                    {fb.resolution && <div>{fb.resolution}</div>}
                  </div>
                ))}
              </div>
            );
          })}
        </section>
      </div>
    </div>
  );
}
