"""Exercise the exact backend paths used by the installed WPF launcher."""

import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

app = Path(sys.argv[1]) / "runtime"


class Peer:
    def __init__(self, base, tag):
        self.base = base / tag
        self.base.mkdir(exist_ok=True)
        self.tag = tag
        env = dict(os.environ, LOCALAPPDATA=str(self.base))
        self.p = subprocess.Popen(
            [str(app / "python.exe"), "-B", "-X", "utf8", "-u", "transport.py"],
            cwd=app,
            env=env,
            stdout=subprocess.PIPE,
            stdin=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        self.q = queue.Queue()
        self.reader = threading.Thread(target=self.collect, daemon=True)
        self.reader.start()
        self.initial = self.get("state")
        self.post(cmd="folder", path=str(self.base))
        self.get("state")

    def collect(self):
        for line in self.p.stdout:
            if line.startswith(b"{"):
                self.q.put(json.loads(line))

    def post(self, **data):
        self.p.stdin.write(json.dumps(data).encode() + b"\n")
        self.p.stdin.flush()

    def get(self, event, timeout=90):
        deadline = time.time() + timeout
        while time.time() < deadline:
            data = self.q.get(timeout=max(0.1, deadline - time.time()))
            if data["evt"] == "fail":
                raise RuntimeError(str(data["detail"]))
            if data["evt"] == event:
                return data
        raise TimeoutError(event)

    def quit(self):
        try:
            self.post(cmd="quit")
            self.p.wait(7)
        except subprocess.TimeoutExpired:
            self.p.terminate()
            self.p.wait()
            raise


with tempfile.TemporaryDirectory(prefix="zhidi-real-") as tmp:
    root = Path(tmp)
    peers = []
    try:
        a = Peer(root, "client-a")
        peers.append(a)
        b = Peer(root, "client-b")
        peers.append(b)
        a.post(cmd="invite")
        code = a.get("invite")["code"]
        if "--short" in sys.argv:
            a.post(cmd="code")
            code = a.get("code")["code"].replace("-", "").lower()
            assert len(code) == 12
        b.post(cmd="pair", code=code)

        def get_id(peer):
            while True:
                lst = peer.get("state")["peers"]
                if lst:
                    return lst[0]["id"]

        aid = get_id(b)
        bid = get_id(a)
        print("paired", flush=True)
        f = root / "微信打开的测试文档.pdf"
        f.write_bytes(b"%PDF-test" + os.urandom(3500000))
        for u, v, ident in [(b, a, aid), (a, b, bid)]:
            u.post(cmd="send", id=ident, paths=[str(f)])
            state = u.get("done")
            v.get("done")
            assert (v.base / f.name).read_bytes() == f.read_bytes()
            print("verified", state["route"], flush=True)
        for peer in peers:
            peer.quit()
        peers.clear()
        a = Peer(root, "client-a")
        peers.append(a)
        b = Peer(root, "client-b")
        peers.append(b)
        assert a.initial["peers"][0]["id"] == bid
        assert b.initial["peers"][0]["id"] == aid
        b.post(cmd="send", id=aid, paths=[str(f)])
        assert b.get("done")["reused"]
        assert a.get("done")["reused"]
        assert len(list(a.base.glob("*.pdf"))) == 1
        assert (a.base / f.name).read_bytes() == f.read_bytes()
        print("IPC roundtrip, remembered pair and duplicate suppression passed")
    finally:
        for p in peers:
            p.quit()
