#!/usr/bin/env python3
"""The example's backend: the feedback queue held in memory, behind the same HTTP endpoints
the real one has on Supabase. The demo page talks to it through web/core/selfdrive.js and the
agent through queue.sh, both unchanged, so what you watch here is the real client code.

It enforces the rules the database enforces in a real app:
  - a signed-in user inserts only their own row, as New
  - a user reads their own items; an owner reads all of them
  - only an owner changes a status
  - the runner sees an owner's items at once, and anyone else's only once an owner marks them Planned
  - the runner token is checked by its SHA-256

Two fixed sessions stand in for sign-in: "owner-session" and "guest-session".

    server.py <state-dir> [port]      (run.sh starts it)
"""
import hashlib
import json
import os
import sys
import threading
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

STATE = sys.argv[1]
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8787
HERE = os.path.dirname(os.path.abspath(__file__))
KEY = "sb_publishable_example"
SESSIONS = {"owner-session": ("owner", "owner@example.test"), "guest-session": ("guest", "guest@example.test")}
OWNERS = {"owner"}
STATUSES = {"new", "planned", "in_progress", "needs_input", "done", "wont_do"}
TASK_STATUSES = {"todo", "doing", "done", "skipped"}
with open(os.path.join(STATE, "token.sha256")) as f:
    TOKEN_HASH = f.read().strip()

LOCK = threading.Lock()
FEEDBACK = []  # rows, oldest first
TASKS = []


def now():
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def runner_ok(token):
    return isinstance(token, str) and len(token) >= 32 and hashlib.sha256(token.encode()).hexdigest() == TOKEN_HASH


def actionable(row):
    return row["status"] in ("planned", "in_progress") or (row["status"] == "new" and row["user_id"] in OWNERS)


def tasks_of(feedback_id):
    return [t for t in TASKS if t["feedback_id"] == feedback_id]


class Refused(Exception):
    def __init__(self, status, code, message):
        self.status, self.body = status, {"code": code, "message": message}


def rpc(fn, body, user):
    if fn == "is_app_owner":
        return user is not None and user[0] in OWNERS
    if not runner_ok(body.get("p_token")):
        raise Refused(403, "42501", "not allowed")
    if fn == "runner_queue":
        out = []
        for f in FEEDBACK:
            if not actionable(f):
                continue
            q = next((x for x in FEEDBACK if x["id"] == f["reply_to"]), None)
            out.append({
                "id": f["id"], "text": f["text"], "email": f["email"], "platform": f["platform"],
                "app_version": f["app_version"], "status": f["status"], "resolution": f["resolution"],
                "created_at": f["created_at"], "has_media": False,
                "reply_to": q and {"id": q["id"], "text": q["text"], "status": q["status"], "resolution": q["resolution"]},
                "tasks": [{k: t[k] for k in ("id", "title", "status", "detail", "commit_ref")} for t in tasks_of(f["id"])],
            })
        return out
    if fn == "runner_update_feedback":
        if body.get("p_status") not in STATUSES:
            raise Refused(400, "22023", f'unknown feedback status "{body.get("p_status")}": use new, planned, in_progress, needs_input, done or wont_do')
        row = next((f for f in FEEDBACK if f["id"] == body.get("p_id")), None)
        if row is None:
            raise Refused(400, "P0001", "no such feedback")
        row["status"] = body["p_status"]
        if body.get("p_resolution") is not None:
            row["resolution"] = str(body["p_resolution"])[:2000]
        return None
    if fn == "runner_add_task":
        status = body.get("p_status") or "todo"
        if status not in TASK_STATUSES:
            raise Refused(400, "22023", f'unknown task status "{status}": use todo, doing, done or skipped')
        if not any(f["id"] == body.get("p_feedback") for f in FEEDBACK):
            raise Refused(400, "23503", "no such feedback")
        task = {"id": str(uuid.uuid4()), "feedback_id": body["p_feedback"], "title": str(body.get("p_title") or "")[:300],
                "status": status, "detail": body.get("p_detail"), "commit_ref": body.get("p_commit"), "created_at": now()}
        TASKS.append(task)
        return task["id"]
    if fn == "runner_update_task":
        if body.get("p_status") not in TASK_STATUSES:
            raise Refused(400, "22023", f'unknown task status "{body.get("p_status")}": use todo, doing, done or skipped')
        task = next((t for t in TASKS if t["id"] == body.get("p_id")), None)
        if task is None:
            raise Refused(400, "P0001", "no such task")
        task["status"] = body["p_status"]
        for field, key in (("detail", "p_detail"), ("commit_ref", "p_commit")):
            if body.get(key) is not None:
                task[field] = body[key]
        return None
    raise Refused(404, "PGRST202", "no such function")


def insert(body, user):
    if user is None:
        raise Refused(401, "42501", "sign in first")
    text = str(body.get("text") or "").strip()
    if not 1 <= len(text) <= 5000:
        raise Refused(400, "23514", "feedback is 1 to 5000 characters")
    if set(body) - {"text", "platform", "app_version", "reply_to"}:
        raise Refused(403, "42501", "a client sets only text, platform, app_version and reply_to")
    reply_to = body.get("reply_to")
    if reply_to is not None:
        q = next((f for f in FEEDBACK if f["id"] == reply_to), None)
        if q is None or not (q["user_id"] == user[0] or user[0] in OWNERS):
            raise Refused(403, "42501", "reply_to must be an item you can see")
    FEEDBACK.append({"id": str(uuid.uuid4()), "user_id": user[0], "email": user[1], "text": text,
                     "platform": body.get("platform"), "app_version": body.get("app_version"), "status": "new",
                     "resolution": None, "reply_to": reply_to, "created_at": now()})


def select(user):
    if user is None:
        raise Refused(401, "42501", "sign in first")
    rows = [f for f in FEEDBACK if f["user_id"] == user[0] or user[0] in OWNERS]
    keys = ("id", "email", "text", "platform", "status", "resolution", "created_at", "reply_to")
    task_keys = ("id", "title", "status", "detail", "commit_ref", "created_at")
    return [{**{k: f[k] for k in keys}, "feedback_tasks": [{k: t[k] for k in task_keys} for t in tasks_of(f["id"])]}
            for f in reversed(rows)]


def update(query, body, user):
    if user is None or user[0] not in OWNERS:
        return  # row-level security: no rows match for anyone else
    if set(body) - {"status", "resolution"} or body.get("status") not in STATUSES:
        raise Refused(403, "42501", "an owner sets only status and resolution")
    wanted = (parse_qs(query).get("id") or [""])[0].removeprefix("eq.")
    for f in FEEDBACK:
        if f["id"] == wanted:
            f["status"] = body["status"]


STATIC = {
    "/": (os.path.join(HERE, "index.html"), "text/html; charset=utf-8"),
    "/selfdrive.js": (os.path.join(HERE, "..", "web", "core", "selfdrive.js"), "text/javascript; charset=utf-8"),
    "/app.json": (os.path.join(STATE, "app.json"), "application/json"),
    "/build.json": (os.path.join(STATE, "build.json"), "application/json"),
    "/changelog.json": (os.path.join(STATE, "changelog.json"), "application/json"),
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=None, kind="application/json"):
        data = b"" if body is None and status == 204 else (body if isinstance(body, bytes) else json.dumps(body).encode())
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def user(self):
        return SESSIONS.get(self.headers.get("Authorization", "").removeprefix("Bearer "))

    def api(self, method):
        url = urlparse(self.path)
        if self.headers.get("apikey") != KEY:
            return self.reply(401, {"message": "bad key"})
        try:
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length) or b"{}") if length else {}
            if not isinstance(body, dict):
                raise ValueError
        except ValueError:
            return self.reply(400, {"message": "send a JSON object"})
        try:
            with LOCK:
                if method == "POST" and url.path.startswith("/rest/v1/rpc/"):
                    result = rpc(url.path.rsplit("/", 1)[-1], body, self.user())
                    return self.reply(204) if result is None else self.reply(200, result)
                if url.path == "/rest/v1/feedback":
                    if method == "POST":
                        insert(body, self.user())
                        return self.reply(201, b"")
                    if method == "GET":
                        return self.reply(200, select(self.user()))
                    if method == "PATCH":
                        update(url.query, body, self.user())
                        return self.reply(204)
        except Refused as e:
            return self.reply(e.status, e.body)
        self.reply(404, {"message": "not found"})

    def do_GET(self):
        path = urlparse(self.path).path
        if path in STATIC:
            file, kind = STATIC[path]
            with open(file, "rb") as f:
                return self.reply(200, f.read(), kind)
        self.api("GET")

    def do_POST(self):
        self.api("POST")

    def do_PATCH(self):
        self.api("PATCH")


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"selfdrive example: http://127.0.0.1:{PORT}", flush=True)
    server.serve_forever()
