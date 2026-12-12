#!/usr/bin/env python3
"""A stand-in for the queue's HTTP endpoints, for tests/run.sh. Accepts one token and one
publishable key, answers the five database functions and the recording function, and appends
each request it accepted to a log file as a JSON line.

    fake_queue.py <port-file> <log-file>
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

TOKEN = "ab" * 32
KEY = "sb_publishable_test"
ITEMS = [
    {"id": "11111111-1111-4111-8111-111111111111", "text": "Show pace per mile", "status": "new", "has_media": True, "tasks": []},
    {"id": "22222222-2222-4222-8222-222222222222", "text": "Bigger buttons", "status": "planned", "has_media": False, "tasks": []},
]
LOG = sys.argv[2]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/video.mp4":
            return self.send(200, b"not really a video", "video/mp4")
        self.send(404, {"message": "not found"})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        if self.headers.get("apikey") != KEY:
            return self.send(401, {"message": "bad key"})
        fn = self.path.rsplit("/", 1)[-1]
        token = body.get("token") if fn == "feedback-media" else body.get("p_token")
        if token != TOKEN:
            return self.send(403, {"code": "42501", "message": "not allowed"})
        with open(LOG, "a") as f:
            f.write(json.dumps({"fn": fn, "body": body}) + "\n")
        if fn == "runner_queue":
            return self.send(200, ITEMS)
        if fn == "runner_update_feedback":
            if body.get("p_status") == "finished":
                return self.send(400, {"code": "22023", "message": 'unknown feedback status "finished"'})
            return self.send(204, b"")
        if fn == "runner_add_task":
            return self.send(200, "33333333-3333-4333-8333-333333333333")
        if fn == "runner_update_task":
            return self.send(204, b"")
        if fn == "feedback-media":
            if body.get("id") == ITEMS[0]["id"]:
                return self.send(200, {"url": f"http://127.0.0.1:{self.server.server_port}/video.mp4", "expires_in": 600})
            return self.send(404, {"error": "no_media", "message": "That item has no recording, or is not actionable."})
        self.send(404, {"message": "no such function"})


server = HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[1], "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
