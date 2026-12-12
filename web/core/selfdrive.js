// selfdrive for the web: the Changelog screen's logic and a small client for the feedback
// tables. Plain ES modules, no dependencies, no build step. The same rules as the Swift
// package (apple/SelfDriveCore), so a web app and a native app sort the same items the same way.
//
// Rows keep the database's names: id, text, status, resolution, created_at, reply_to,
// feedback_tasks. A changelog entry is { build, date: "YYYY-MM-DD", changes: [string] }.

export const STATUSES = [
  { id: "new", label: "New" },
  { id: "planned", label: "Planned" },
  { id: "in_progress", label: "In progress" },
  { id: "needs_input", label: "Needs your input" },
  { id: "done", label: "Done" },
  { id: "wont_do", label: "Won’t do" },
];

export function statusLabel(status) {
  return STATUSES.find((s) => s.id === status)?.label ?? status;
}

/** An item's tasks, oldest first. */
export function tasksOf(item) {
  return [...(item.feedback_tasks ?? [])].sort((a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0));
}

/** The day an item was sent, as YYYY-MM-DD (the first ten characters of its timestamp). */
export function dayOf(createdAt) {
  return String(createdAt).slice(0, 10);
}

/**
 * Build numbers a note mentions as "Build 14" or "build 14", in the order they appear.
 * ("rebuild 14", "builds 14" and "build14" are not mentions.)
 */
export function buildsMentioned(note) {
  if (!note) return [];
  const found = [];
  const pattern = /(^|[^A-Za-z0-9])build\s+(\d{1,9})/gi;
  let match;
  while ((match = pattern.exec(note)) !== null) {
    found.push(Number(match[2]));
    // The character before "build" may also end the previous mention.
    pattern.lastIndex = match.index + match[0].length;
  }
  return found;
}

const text = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const newestFirst = (a, b) => text(b.created_at, a.created_at) || text(b.id, a.id);
const upcomingOrder = (status) => ({ in_progress: 0, planned: 1, new: 2 })[status] ?? 3;

/**
 * Feedback and shipped builds, sorted into the Changelog's three sections.
 * - needsAnswer: `needs_input`, newest first.
 * - upcoming: `in_progress`, then `planned`, then `new` (then any status this version does
 *   not know), newest first within each.
 * - done: every build in `entries` and every `done` or `wont_do` item, by day, newest first;
 *   on the same day a build comes before feedback. A `done` item whose note mentions
 *   "Build N" for a build in `entries` is listed under that build instead.
 *   Rows are { kind: "build", id, entry, items } or { kind: "feedback", id, item }.
 */
export function changelogSections(items, entries) {
  const needsAnswer = items.filter((i) => i.status === "needs_input").sort(newestFirst);
  const upcoming = items
    .filter((i) => !["needs_input", "done", "wont_do"].includes(i.status))
    .sort((a, b) => upcomingOrder(a.status) - upcomingOrder(b.status) || newestFirst(a, b));

  const known = new Set(entries.map((e) => e.build));
  const tied = new Map();
  const loose = [];
  for (const item of items.filter((i) => i.status === "done" || i.status === "wont_do").sort(newestFirst)) {
    const build = item.status === "done" ? buildsMentioned(item.resolution).find((n) => known.has(n)) : undefined;
    if (build === undefined) loose.push(item);
    else tied.set(build, [...(tied.get(build) ?? []), item]);
  }

  // Day, then builds (0) before feedback (1), then the later build or the newer item.
  const rows = [
    ...entries.map((entry) => ({
      day: entry.date, order: 0, key: String(entry.build).padStart(9, "0"),
      row: { kind: "build", id: `build-${entry.build}`, entry, items: tied.get(entry.build) ?? [] },
    })),
    ...loose.map((item) => ({
      day: dayOf(item.created_at), order: 1, key: item.created_at + item.id,
      row: { kind: "feedback", id: `feedback-${item.id}`, item },
    })),
  ];
  rows.sort((a, b) => text(b.day, a.day) || a.order - b.order || text(b.key, a.key));
  return { needsAnswer, upcoming, done: rows.map((r) => r.row) };
}

/** The builds the Changelog lists: the running build's entry first, then earlier builds. */
export function shownEntries(entries, running) {
  return entries.filter((e) => e.build <= running).sort((a, b) => b.build - a.build);
}

/** Whether to show the dot: the running build has notes the person has not seen. */
export function hasUnseen(entries, running, seen) {
  return entries.some((e) => e.build === running) && (seen ?? 0) < running;
}

/** A changelog date as a real day, or null if it is not YYYY-MM-DD. */
export function entryDay(date) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(String(date))) return null;
  const day = new Date(`${date}T00:00:00Z`);
  return Number.isNaN(day.getTime()) || day.toISOString().slice(0, 10) !== date ? null : day;
}

/**
 * Problems with a changelog file, as a list of sentences (empty when it is fine). Use it in a
 * test so a ship without an entry fails: pass `nextBuild`, the committed build number plus one.
 */
export function changelogProblems(entries, { nextBuild, maxLine = 220 } = {}) {
  const problems = [];
  if (!Array.isArray(entries) || entries.length === 0) return ["the changelog has no entries"];
  const builds = entries.map((e) => e.build);
  if (builds.some((b, i) => i > 0 && b >= builds[i - 1])) problems.push("entries are not newest first with one per build");
  for (const entry of entries) {
    if (!Number.isInteger(entry.build) || entry.build <= 0) problems.push(`build ${entry.build} is not a build number`);
    if (!entryDay(entry.date)) problems.push(`build ${entry.build}: ${entry.date} is not a real day as YYYY-MM-DD`);
    if (!Array.isArray(entry.changes) || entry.changes.length === 0) problems.push(`build ${entry.build} does not say what changed`);
    for (const line of entry.changes ?? []) {
      if (!String(line).trim() || String(line).length > maxLine) problems.push(`build ${entry.build}: not a short line: ${line}`);
    }
  }
  if (nextBuild !== undefined && builds[0] !== nextBuild) problems.push(`the newest entry must be for build ${nextBuild}, the next one to ship`);
  return problems;
}

/**
 * Answer the runner's question: the answer goes in as a new row pointing at the question
 * (`reply_to`), then (owners only, who alone may change a status) the question's item goes
 * back to Planned so the runner picks it up again. Returns "empty", "sent" or
 * "sentNotPlanned". A failed send throws.
 */
export async function sendAnswer(item, answer, { owner, send, setStatus }) {
  const reply = String(answer ?? "").trim();
  if (!reply) return "empty";
  await send(reply, item.id);
  if (!owner) return "sent";
  try {
    await setStatus(item.id, "planned");
  } catch {
    return "sentNotPlanned";
  }
  return "sent";
}

/**
 * The feedback tables over Supabase's REST API, for a signed-in user. Row-level security
 * decides who sees what: a person sees their own items; an owner sees every item and alone
 * may change a status.
 *
 *   const client = feedbackClient({ url, key, accessToken: () => session.access_token });
 */
export function feedbackClient({ url, key, accessToken, fetch: fetcher = globalThis.fetch, platform = "web", appVersion = "" }) {
  async function call(method, path, body, prefer) {
    const token = typeof accessToken === "function" ? await accessToken() : accessToken;
    const response = await fetcher(`${url}${path}`, {
      method,
      headers: {
        apikey: key,
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
        ...(prefer ? { Prefer: prefer } : {}),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    if (!response.ok) throw new Error(`selfdrive: ${method} ${path} failed (${response.status}): ${await response.text()}`);
    return response.status === 204 ? null : response.json().catch(() => null);
  }
  return {
    /** A new item; `replyTo` when it answers the runner's question. */
    send(text, replyTo = null) {
      const row = { text: String(text).trim(), platform, app_version: appVersion, ...(replyTo ? { reply_to: replyTo } : {}) };
      return call("POST", "/rest/v1/feedback", row, "return=minimal");
    },
    /** The items this account may see, newest first, with their tasks; and whether it is an owner. */
    async load() {
      const select = "id,email,text,platform,status,resolution,created_at,reply_to,feedback_tasks(id,title,status,detail,commit_ref,created_at)";
      const [owner, items] = await Promise.all([
        call("POST", "/rest/v1/rpc/is_app_owner", {}).catch(() => false),
        call("GET", `/rest/v1/feedback?select=${encodeURIComponent(select)}&order=created_at.desc&limit=200`),
      ]);
      return { items: items ?? [], owner: owner === true };
    },
    /** Owners only (the database refuses anyone else). */
    setStatus(id, status) {
      return call("PATCH", `/rest/v1/feedback?id=eq.${encodeURIComponent(id)}`, { status }, "return=minimal");
    },
  };
}
