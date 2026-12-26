"""Two ephemeral clients. Sends only generated test bytes through the public relay."""

import asyncio
import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
import transport as t
from bridge import Pipe


class OnlyHTTPS(t.Node):
    def start_listener(self, pid, key, pairing=False):
        self.listeners[pid] = self.track(self.wait_pipe(pid, key, pairing))

    async def connect(self, p):
        return Pipe(t.un64(p["key"]), p["id"])


async def main():
    with tempfile.TemporaryDirectory(prefix="zd-net-") as d:

        def show(v):
            if v["evt"] in ["paired", "fail", "done"]:
                print(v["evt"], v.get("route"), v.get("detail"), flush=True)

        a = OnlyHTTPS(d + "/a", d + "/a/inbox", show, True, name="A")
        b = OnlyHTTPS(d + "/b", d + "/b/inbox", show, True, name="B")
        await a.start()
        await b.start()
        try:
            token = a.invite()
            import invite
            code = invite.create_code()
            publish = asyncio.create_task(invite.offer(code, token, time.monotonic() + 55))
            received = await invite.fetch(code.lower().replace("-", " "), local=False)
            assert received == token
            await publish
            print("one-time desktop pairing code verified", flush=True)
            await b.pair(received)
            assert a.peers[b.id]["key"] == b.peers[a.id]["key"]
            for src, dst, n in [(a, b, 2600000), (b, a, 12000)]:
                p = Path(d) / "fixture.bin"
                p.write_bytes(os.urandom(n))
                now = time.monotonic()
                await src.send_file(src.peers[dst.id], p)
                assert (dst.dest / p.name).read_bytes() == p.read_bytes()
                print("https content verified", n, round(time.monotonic() - now, 2), flush=True)
        finally:
            await asyncio.gather(a.shutdown(), b.shutdown())


asyncio.run(main())
