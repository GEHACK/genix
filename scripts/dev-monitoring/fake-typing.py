import random
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1])
VM = sys.argv[2]
MACHINES = ["aaaa0001", "bbbb0002", "cccc0003"]
STEP = 15
BACKFILL_MINUTES = 60

random.seed(1)
lock = threading.Lock()
state = {m: {"keys": 0.0, "back": 0.0, "speed": random.uniform(2, 5)} for m in MACHINES}


def advance(s, seconds):
    s["speed"] = min(7.0, max(0.5, s["speed"] + random.uniform(-0.6, 0.6)))
    active = 1.0 if random.random() > 0.15 else 0.0
    keys = s["speed"] * seconds * active
    s["keys"] += keys
    s["back"] += keys * random.uniform(0.04, 0.14)


def backfill():
    now = int(time.time())
    lines = []
    for i in range(BACKFILL_MINUTES * 60 // STEP, 0, -1):
        ts = (now - i * STEP) * 1000
        for m, s in state.items():
            advance(s, STEP)
            labels = f'host="team",machine="{m}"'
            lines.append(f"typing_keystrokes_total{{{labels}}} {int(s['keys'])} {ts}")
            lines.append(f"typing_backspaces_total{{{labels}}} {int(s['back'])} {ts}")
    req = urllib.request.Request(
        f"{VM}/api/v1/import/prometheus", data="\n".join(lines).encode(), method="POST"
    )
    urllib.request.urlopen(req).read()


def tick():
    while True:
        time.sleep(STEP)
        with lock:
            for s in state.values():
                advance(s, STEP)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        machine = self.path.strip("/")
        if machine not in state:
            self.send_error(404)
            return
        with lock:
            s = state[machine]
            body = (
                "# TYPE typing_keystrokes_total counter\n"
                f"typing_keystrokes_total {int(s['keys'])}\n"
                "# TYPE typing_backspaces_total counter\n"
                f"typing_backspaces_total {int(s['back'])}\n"
            )
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *args):
        pass


backfill()
threading.Thread(target=tick, daemon=True).start()
HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
