"""The part of DOMjudge's API that loom uses, kept in memory, on 127.0.0.1:8081."""

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CONTEST = {
    "id": "test",
    "name": "Test contest",
    "start_time": "2020-01-01T00:00:00Z",
    "end_time": "2099-01-01T00:00:00Z",
}
TEAMS = [{"id": "1", "name": "Alpha"}, {"id": "2", "name": "Beta"}]
USERS = [{"id": "u" + team["id"], "team_id": team["id"], "ip": None} for team in TEAMS]


class Handler(BaseHTTPRequestHandler):
    def reply(self, body):
        data = json.dumps(body).encode()
        self.send_response(200 if body is not None else 404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply({
            "/api/v4/contests": [CONTEST],
            "/api/v4/contests/test/teams": TEAMS,
            "/api/v4/users": USERS,
        }.get(self.path))

    def do_PATCH(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        user = next((u for u in USERS if self.path == "/api/v4/users/" + u["id"]), None)
        if user:
            user["ip"] = body["ip"]
        self.reply(user)


ThreadingHTTPServer(("127.0.0.1", 8081), Handler).serve_forever()
