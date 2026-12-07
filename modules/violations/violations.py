import argparse
import json
import os
import pwd
import re
import select
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

EGRESS_DEDUP_SECONDS = 60
EGRESS_DEDUP_MAX = 4096
AUDIT_DEDUP_SECONDS = 5
LOOKUP_TTL_SECONDS = 60
PENDING_SECONDS = 3
CURSOR_SECONDS = 5

PRIVESC_EXES = {"sudo", "sudoedit", "su", "pkexec"}
USB_BLOCKED = {"block", "reject"}
AUDIT_KINDS = {"gehack-privesc": "privesc", "gehack-nix": "nix"}
SSHD = {"sshd", "sshd-session"}
HEX = re.compile(r"^([0-9A-F]{2})+$")
HEX_FIELDS = {"exe", "comm", "key"}

STATION_MATCHES = [
    "_TRANSPORT=kernel",
    "_TRANSPORT=audit",
    "+",
    "_SYSTEMD_UNIT=usbguard.service",
    "+",
    "SYSLOG_IDENTIFIER=sshd",
    "SYSLOG_IDENTIFIER=sshd-session",
    "SYSLOG_IDENTIFIER=login",
    "SYSLOG_IDENTIFIER=gehack-nix-block",
]
ROUTER_MATCHES = ["_TRANSPORT=kernel"]


def text(entry, name):
    """A journal field as str; journalctl renders binary or repeated fields as lists."""
    value = entry.get(name)
    if isinstance(value, list):
        if value and all(isinstance(v, int) for v in value):
            return bytes(value).decode("utf-8", "replace")
        value = value[0] if value else None
    return value if isinstance(value, str) else ""


def parse_audit(msg, execve):
    fields = {}
    for key, value in re.findall(r'(\w+)=("[^"]*"|\S+)', msg):
        if len(value) >= 2 and value.startswith('"') and value.endswith('"'):
            value = value[1:-1]
        elif HEX.match(value) and (key in HEX_FIELDS or (execve and re.fullmatch(r"a\d+", key))):
            value = bytes.fromhex(value).decode("utf-8", "replace")
        fields[key] = value
    return fields


def local_ip():
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("1.1.1.1", 53))
            return sock.getsockname()[0]
    except OSError:
        return None


def iso_time(usec):
    return datetime.fromtimestamp(int(usec) / 1_000_000, timezone.utc).isoformat(timespec="microseconds")


class Reporter:
    def __init__(self, role, team_user, team_uid, loom_url):
        self.role = role
        self.team_user = team_user
        self.team_uid = team_uid
        self.loom_url = loom_url.rstrip("/")
        self.lookups = {}
        self.egress_seen = {}
        self.audit_seen = {}
        self.pending = {}

    def lookup(self, ip):
        if ip is None:
            return "none", None, None
        now = time.monotonic()
        hit = self.lookups.get(ip)
        if hit is not None and hit[0] > now:
            return hit[1]
        url = f"{self.loom_url}/api/team-info/{urllib.parse.quote(ip, safe='')}"
        try:
            with urllib.request.urlopen(url, timeout=2) as response:
                if response.status != 200:
                    return "error", None, None
                body = json.load(response)
            result = ("ok", body.get("id"), body.get("name"))
        except urllib.error.HTTPError as err:
            if err.code != 404:
                return "error", None, None
            result = ("none", None, None)
        except Exception:
            return "error", None, None
        self.lookups[ip] = (now + LOOKUP_TTL_SECONDS, result)
        return result

    def emit(self, kind, usec, ip, summary, detail):
        status, team_id, team_name = self.lookup(ip)
        event = {
            "kind": kind,
            "role": self.role,
            "time": iso_time(usec),
            "ip": ip,
            "team_id": team_id,
            "team_name": team_name,
            "team_lookup": status,
            "summary": summary,
            "detail": detail,
        }
        print("<4>" + json.dumps(event, separators=(",", ":"), ensure_ascii=False), flush=True)

    def handle(self, entry):
        msg = text(entry, "MESSAGE")
        transport = text(entry, "_TRANSPORT")
        usec = text(entry, "__REALTIME_TIMESTAMP")
        if transport == "kernel":
            if "gehack-egress: " in msg:
                self.egress(usec, msg)
            return
        if self.role != "station":
            return
        if transport == "audit":
            self.audit(entry, usec, msg)
            return
        ident = text(entry, "SYSLOG_IDENTIFIER")
        uid = text(entry, "_UID")
        if text(entry, "_SYSTEMD_UNIT") == "usbguard.service":
            self.usb(usec, msg)
        elif ident == "gehack-nix-block" and uid == self.team_uid:
            self.emit("nix", usec, local_ip(), f"blocked: {msg}", {"via": "wrapper", "command": msg})
        elif uid == "0" and ident in SSHD:
            self.ssh(usec, msg)
        elif uid == "0" and ident == "login":
            self.tty(usec, msg)

    def egress(self, usec, msg):
        fields = dict(re.findall(r"(\w+)=(\S*)", msg))
        src = fields.get("SRC", "")
        dst = fields.get("DST", "")
        proto = fields.get("PROTO", "")
        dport = fields.get("DPT") or None

        now = time.monotonic()
        key = (src, dst, proto, dport)
        if self.egress_seen.get(key, 0) > now:
            return
        if len(self.egress_seen) > EGRESS_DEDUP_MAX:
            self.egress_seen = {k: t for k, t in self.egress_seen.items() if t > now}
        self.egress_seen[key] = now + EGRESS_DEDUP_SECONDS

        detail = {
            "in": fields.get("IN"),
            "out": fields.get("OUT"),
            "src": src,
            "dst": dst,
            "proto": proto,
            "dport": dport,
        }
        summary = f"{proto} {src} -> {dst}" + (f":{dport}" if dport else "")
        self.emit("egress", usec, src or None, summary, detail)

    def usb(self, usec, msg):
        if "type='Policy.Device.Update'" not in msg:
            return
        fields = dict(re.findall(r"(\S+?)='([^']*)'", msg))
        target = fields.get("target.new", "")
        if target not in USB_BLOCKED:
            return
        rule = fields.get("device.rule", "")
        detail = {"target": target, "rule": rule, "system_name": fields.get("device.system_name")}
        self.emit("usb", usec, local_ip(), f"USB device {target}ed: {rule}", detail)

    def audit(self, entry, usec, msg):
        kind = text(entry, "_AUDIT_TYPE")
        audit_id = text(entry, "_AUDIT_ID")
        if kind == "1300":
            fields = parse_audit(msg, False)
            event_kind = AUDIT_KINDS.get(fields.get("key", ""))
            exe = fields.get("exe", "")
            if event_kind is None:
                return
            if event_kind == "privesc" and os.path.basename(exe) not in PRIVESC_EXES:
                return
            self.pending[audit_id] = {
                "kind": event_kind,
                "usec": usec,
                "pid": fields.get("pid", ""),
                "exe": exe,
                "comm": fields.get("comm", ""),
                "arrived": time.monotonic(),
            }
        elif kind == "1309" and audit_id in self.pending:
            pending = self.pending.pop(audit_id)
            fields = parse_audit(msg, True)
            argc = int(fields["argc"]) if fields.get("argc", "").isdigit() else 0
            argv = [fields[f"a{i}"] for i in range(argc) if f"a{i}" in fields]
            self.emit_audit(pending, argv)

    def emit_audit(self, pending, argv):
        # setuid wrappers exec twice in one process (wrapper, then the real binary)
        now = time.monotonic()
        key = (pending["kind"], pending["pid"], tuple(argv or ()))
        if self.audit_seen.get(key, 0) > now:
            return
        self.audit_seen[key] = now + AUDIT_DEDUP_SECONDS
        detail = {"exe": pending["exe"], "comm": pending["comm"], "argv": argv}
        summary = f"{pending['comm']}: {' '.join(argv)}" if argv is not None else pending["comm"]
        self.emit(pending["kind"], pending["usec"], local_ip(), summary, detail)

    def ssh(self, usec, msg):
        match = re.match(r"Accepted (\S+) for (\S+) from (\S+) port (\d+)", msg)
        if match is None or match.group(2) != self.team_user:
            return
        method, user, origin = match.group(1), match.group(2), match.group(3)
        detail = {"service": "ssh", "method": method, "from": origin}
        self.emit("login", usec, local_ip(), f"SSH login as {user} from {origin} ({method})", detail)

    def tty(self, usec, msg):
        match = re.search(r"pam_unix\(login:session\): session opened for user (\S+?)\(", msg)
        if match is None or match.group(1) != self.team_user:
            return
        detail = {"service": "tty", "from": None}
        self.emit("login", usec, local_ip(), f"TTY login as {match.group(1)}", detail)

    def tick(self):
        now = time.monotonic()
        for audit_id in [i for i, p in self.pending.items() if now - p["arrived"] > PENDING_SECONDS]:
            self.emit_audit(self.pending.pop(audit_id), None)
        if len(self.audit_seen) > EGRESS_DEDUP_MAX:
            self.audit_seen = {k: t for k, t in self.audit_seen.items() if t > now}


def save_cursor(path, cursor):
    if not cursor:
        return
    tmp = path + ".tmp"
    with open(tmp, "w") as handle:
        handle.write(cursor)
    os.replace(tmp, path)


def stop(signum, frame):
    raise SystemExit(0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--role", choices=["station", "router"], required=True)
    parser.add_argument("--team-user", required=True)
    parser.add_argument("--loom-url", required=True)
    parser.add_argument("--state-dir", required=True)
    args = parser.parse_args()

    sys.stdout.reconfigure(encoding="utf-8")
    team_uid = str(pwd.getpwnam(args.team_user).pw_uid)
    reporter = Reporter(args.role, args.team_user, team_uid, args.loom_url)

    cursor_path = os.path.join(args.state_dir, "cursor")
    cursor = ""
    if os.path.exists(cursor_path):
        with open(cursor_path) as handle:
            cursor = handle.read().strip()

    start = f"--after-cursor={cursor}" if cursor else "--lines=0"
    matches = STATION_MATCHES if args.role == "station" else ROUTER_MATCHES
    proc = subprocess.Popen(["journalctl", "--follow", "--output=json", start, *matches], stdout=subprocess.PIPE)

    signal.signal(signal.SIGTERM, stop)
    saved = cursor
    next_save = time.monotonic() + CURSOR_SECONDS
    buf = b""
    try:
        while True:
            ready, _, _ = select.select([proc.stdout], [], [], 1.0)
            if ready:
                chunk = os.read(proc.stdout.fileno(), 65536)
                if not chunk:
                    return 1
                buf += chunk
                *lines, buf = buf.split(b"\n")
                for line in lines:
                    entry = json.loads(line)
                    cursor = entry.get("__CURSOR", cursor)
                    reporter.handle(entry)
            reporter.tick()
            if time.monotonic() >= next_save:
                if cursor != saved:
                    save_cursor(cursor_path, cursor)
                    saved = cursor
                next_save = time.monotonic() + CURSOR_SECONDS
    finally:
        save_cursor(cursor_path, cursor)
        proc.terminate()


if __name__ == "__main__":
    sys.exit(main())
