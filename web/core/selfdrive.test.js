// node --test web/core
// The same cases as apple/SelfDriveCore's tests, so the two implementations stay in step.
import assert from "node:assert/strict";
import { test } from "node:test";
import {
  buildsMentioned, changelogProblems, changelogSections, dayOf, entryDay, feedbackClient, hasUnseen,
  sendAnswer, shownEntries, statusLabel, tasksOf,
} from "./selfdrive.js";

const item = (id, status, created_at, resolution = null, text = `Item ${id}`) => ({ id, status, created_at, resolution, text });
const entry = (build, date) => ({ build, date, changes: [`Change in ${build}`] });
const names = (rows) => rows.map((r) => (r.kind === "build" ? `build ${r.entry.build}: ${r.items.map((i) => i.id).join(" ")}` : r.item.id));

test("a note mentions builds", () => {
  assert.deepEqual(buildsMentioned("Shipped in Build 14."), [14]);
  assert.deepEqual(buildsMentioned("build 13, then again in BUILD  15"), [13, 15]);
  assert.deepEqual(buildsMentioned("Build\n16"), [16]);
  assert.deepEqual(buildsMentioned("Build 3 build 4"), [3, 4]);
});

test("other words and missing numbers are not mentions", () => {
  for (const note of [null, undefined, "", "Shipped to web and TestFlight.", "rebuild 14", "builds 13 and 14", "build14", "the build is green"]) {
    assert.deepEqual(buildsMentioned(note), [], String(note));
  }
});

test("the day an item was sent comes from its timestamp", () => {
  assert.equal(dayOf("2026-11-21T09:30:00.123456+00:00"), "2026-11-21");
});

test("questions first, then upcoming work by status, newest first within each", () => {
  const s = changelogSections([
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
  ], []);
  assert.deepEqual(s.needsAnswer.map((i) => i.id), ["g", "d"]);
  assert.deepEqual(s.upcoming.map((i) => i.id), ["c", "f", "b", "e", "a", "j"]);
  assert.deepEqual(names(s.done), ["i", "h"]);
});

test("builds and finished feedback merge by day, a build before feedback of the same day", () => {
  const s = changelogSections([
    item("old", "done", "2026-11-11T08:00:00+00:00", "Fixed in abc123"),
    item("same-day", "wont_do", "2026-11-12T23:00:00+00:00", "Not now."),
    item("between", "done", "2026-11-15T08:00:00+00:00"),
    item("newest", "done", "2026-11-22T08:00:00+00:00", "Shipped to web."),
    item("early", "done", "2026-11-22T07:00:00+00:00"),
  ], [entry(13, "2026-11-12"), entry(14, "2026-11-21"), entry(15, "2026-11-22")]);
  assert.deepEqual(names(s.done), ["build 15: ", "newest", "early", "build 14: ", "between", "build 13: ", "same-day", "old"]);
  const sameDay = changelogSections([], [entry(9, "2026-11-11"), entry(11, "2026-11-11"), entry(10, "2026-11-11")]);
  assert.deepEqual(names(sameDay.done), ["build 11: ", "build 10: ", "build 9: "]);
});

test("a done item is listed under the build its note mentions", () => {
  const s = changelogSections([
    item("tied", "done", "2026-11-20T08:00:00+00:00", "Shipped in Build 14."),
    item("tied-later", "done", "2026-11-21T09:00:00+00:00", "In build 14 (and tidied in build 15)."),
    item("unknown-build", "done", "2026-11-20T09:00:00+00:00", "Shipped in build 99."),
    item("second-known", "done", "2026-11-20T07:00:00+00:00", "Planned for build 99, shipped in build 15."),
    item("refused", "wont_do", "2026-11-20T06:00:00+00:00", "Build 14 already does this."),
    item("asked", "needs_input", "2026-11-20T05:00:00+00:00", "Should build 14 change this?"),
  ], [entry(15, "2026-11-22"), entry(14, "2026-11-21")]);
  assert.deepEqual(names(s.done), ["build 15: second-known", "build 14: tied-later tied", "unknown-build", "refused"]);
  assert.deepEqual(s.needsAnswer.map((i) => i.id), ["asked"]);
});

test("with nothing sent, done is the shipped builds", () => {
  const s = changelogSections([], [entry(15, "2026-11-22"), entry(14, "2026-11-21")]);
  assert.equal(s.needsAnswer.length + s.upcoming.length, 0);
  assert.deepEqual(s.done.map((r) => r.id), ["build-15", "build-14"]);
});

test("the screen lists the running build first, and the dot shows until its notes are seen", () => {
  const entries = [13, 12, 11, 9, 8].map((b) => entry(b, "2026-11-12"));
  assert.deepEqual(shownEntries(entries, 13).map((e) => e.build), [13, 12, 11, 9, 8]);
  assert.deepEqual(shownEntries(entries, 12).map((e) => e.build), [12, 11, 9, 8]);
  assert.deepEqual(shownEntries(entries, 10).map((e) => e.build), [9, 8]);
  assert.equal(hasUnseen(entries, 13, null), true);
  assert.equal(hasUnseen(entries, 14, null), false);
  assert.equal(hasUnseen([], 13, null), false);
  assert.equal(hasUnseen(entries, 13, 12), true);
  assert.equal(hasUnseen(entries, 13, 13), false);
});

test("a date reads as a real day", () => {
  assert.equal(entryDay("2026-11-12").toISOString().slice(0, 10), "2026-11-12");
  for (const bad of ["2026-13-01", "2026-02-31", "12/11/2026", "2026-1-2", ""]) assert.equal(entryDay(bad), null, bad);
});

test("the changelog gate names what is wrong", () => {
  const good = [entry(15, "2026-11-22"), entry(14, "2026-11-21")];
  assert.deepEqual(changelogProblems(good, { nextBuild: 15 }), []);
  assert.match(changelogProblems(good, { nextBuild: 16 })[0], /build 16/);
  assert.match(changelogProblems([entry(14, "2026-11-21"), entry(15, "2026-11-22")])[0], /newest first/);
  assert.match(changelogProblems([{ build: 3, date: "2026-02-31", changes: ["x"] }])[0], /real day/);
  assert.match(changelogProblems([{ build: 3, date: "2026-02-01", changes: [] }])[0], /what changed/);
  assert.match(changelogProblems([{ build: 3, date: "2026-02-01", changes: ["x".repeat(221)] }])[0], /short line/);
  assert.deepEqual(changelogProblems([]), ["the changelog has no entries"]);
});

test("labels and task order", () => {
  assert.equal(statusLabel("needs_input"), "Needs your input");
  assert.equal(statusLabel("later"), "later");
  assert.deepEqual(tasksOf({ feedback_tasks: [{ id: "b", created_at: "2" }, { id: "a", created_at: "1" }] }).map((t) => t.id), ["a", "b"]);
  assert.deepEqual(tasksOf({}), []);
});

const question = item("q1", "needs_input", "2026-11-21T10:00:00+00:00", "Where does it live?");
const recorder = () => {
  const calls = [];
  return { calls, send: async (t, r) => calls.push(`send ${t} to ${r}`), setStatus: async (id, s) => calls.push(`status ${id} ${s}`) };
};

test("an owner's answer is sent as a new item, then the original goes back to planned", async () => {
  const r = recorder();
  assert.equal(await sendAnswer(question, " In the menu. ", { owner: true, ...r }), "sent");
  assert.deepEqual(r.calls, ["send In the menu. to q1", "status q1 planned"]);
});

test("someone who is not an owner sends only the answer; an empty answer sends nothing", async () => {
  const r = recorder();
  assert.equal(await sendAnswer(question, "Yes", { owner: false, ...r }), "sent");
  assert.deepEqual(r.calls, ["send Yes to q1"]);
  const e = recorder();
  assert.equal(await sendAnswer(question, "  ", { owner: true, ...e }), "empty");
  assert.deepEqual(e.calls, []);
});

test("the answer is kept when the status cannot be changed; a failed send throws", async () => {
  const r = recorder();
  const outcome = await sendAnswer(question, "Yes", { owner: true, send: r.send, setStatus: async () => { throw new Error("offline"); } });
  assert.equal(outcome, "sentNotPlanned");
  assert.equal(r.calls.length, 1);
  const f = recorder();
  await assert.rejects(sendAnswer(question, "Yes", { owner: true, send: async () => { throw new Error("offline"); }, setStatus: f.setStatus }));
  assert.deepEqual(f.calls, []);
});

test("the client sends, loads and sets status with the user's session", async () => {
  const seen = [];
  const fetch = async (url, init) => {
    seen.push({ url, method: init.method, auth: init.headers.Authorization, key: init.headers.apikey, body: init.body && JSON.parse(init.body) });
    if (url.endsWith("/rpc/is_app_owner")) return new Response("true", { status: 200 });
    if (init.method === "GET") return new Response(JSON.stringify([{ id: "a", text: "x", status: "new" }]), { status: 200 });
    if (init.body?.includes("refuse")) return new Response("nope", { status: 403 });
    return new Response(null, { status: 201 });
  };
  const client = feedbackClient({ url: "https://x.test", key: "pk", accessToken: async () => "jwt", fetch, appVersion: "1.0 (3)" });
  await client.send("  Bigger buttons ", "q1");
  assert.deepEqual(seen[0], { url: "https://x.test/rest/v1/feedback", method: "POST", auth: "Bearer jwt", key: "pk",
    body: { text: "Bigger buttons", platform: "web", app_version: "1.0 (3)", reply_to: "q1" } });
  const loaded = await client.load();
  assert.equal(loaded.owner, true);
  assert.equal(loaded.items[0].id, "a");
  await client.setStatus("a b", "planned");
  assert.equal(seen.at(-1).url, "https://x.test/rest/v1/feedback?id=eq.a%20b");
  assert.equal(seen.at(-1).method, "PATCH");
  await assert.rejects(client.send("refuse"), /403/);
});
