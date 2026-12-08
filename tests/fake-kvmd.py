#!/usr/bin/env python3
"""A tiny stand-in for kvmd, enough to exercise the scripts: /api/atx, /api/msd, /api/hid.
Usage: fake-kvmd.py <port> <logfile>. Also serves /iso/<name> so mountcd.sh has a URL to probe."""
import json
import os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

state = {"power": False, "connected": False, "image": None, "cdrom": True, "images": {}}
log = open(sys.argv[2], "a", buffering=1)


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, result=None, code=200):
        body = json.dumps({"ok": code == 200, "result": result or {}}).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_HEAD(self):
        self.send_response(200)
        self.send_header("Content-Length", "4096")
        self.end_headers()

    def handle_any(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if u.path.startswith("/api/") and (self.headers.get("X-KVMD-User"), self.headers.get("X-KVMD-Passwd")) != ("admin", "s3cret\"x"):
            return self.reply(code=403)
        log.write("%s %s %s\n" % (self.command, u.path, json.dumps(q, sort_keys=True)))
        if u.path == "/api/auth/check":
            return self.reply({})
        if u.path == "/api/atx":
            return self.reply({"enabled": True, "busy": False, "leds": {"power": state["power"], "hdd": False}})
        if u.path == "/api/atx/power":
            state["power"] = q["action"] in ("on", "reset_hard")
            return self.reply()
        if u.path == "/api/msd":
            img = state["images"].get(state["image"])
            return self.reply({"enabled": True, "online": True, "busy": False,
                               "drive": {"connected": state["connected"], "cdrom": state["cdrom"],
                                         "image": dict(img, name=state["image"]) if img else None},
                               "storage": {"images": state["images"]}})
        if u.path == "/api/msd/write_remote":
            state["images"][q["image"]] = {"complete": True, "size": 4096}
            return self.reply()
        if u.path == "/api/msd/remove":
            state["images"].pop(q["image"], None)
            return self.reply()
        if u.path == "/api/msd/set_params":
            if state["connected"] or q["image"] not in state["images"]:
                return self.reply(code=400)
            state["image"], state["cdrom"] = q["image"], q.get("cdrom") == "1"
            return self.reply()
        if u.path == "/api/msd/set_connected":
            state["connected"] = q["connected"] == "1"
            return self.reply()
        if u.path == "/api/streamer/snapshot":
            try:
                body = open(os.path.join(os.path.dirname(sys.argv[2]), "screen.txt"), "rb").read()
            except OSError:
                return self.reply(code=503)
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if u.path.startswith("/api/hid/events/"):
            return self.reply()
        self.reply(code=404)

    do_GET = do_POST = handle_any


HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
