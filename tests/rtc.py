"""Use the public rendezvous for SDP only. Data is random and stays on the two local peers."""

import asyncio
import hashlib
import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
from transport import Node


class Desktop(Node):
    async def connect(self, peer):
        if peer["id"] in self.peers:
            return await self.alternate(peer)
        return await super().connect(peer)


def checksum(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").digest()


async def test():
    with tempfile.TemporaryDirectory(prefix="zhidi-rtc-") as tmp:
        root = Path(tmp)
        result = []

        def event(msg):
            if msg["evt"] in ("fail", "done", "finished"):
                result.append(msg)
                print(msg["evt"], msg.get("route", ""), msg.get("detail", ""), flush=True)

        a = Desktop(root / "a", root / "ain", event, name="A")
        b = Desktop(root / "b", root / "bin", event, name="B")
        await a.start()
        await b.start()
        try:
            await a.pair(b.invite())
            assert a.peers[b.id]["rtc"] and b.peers[a.id]["rtc"]
            print("capabilities ok", flush=True)
            for src, dst in ((a, b), (b, a)):
                paths = []
                for i, n in enumerate([0, 1021, 65537, 64 * 2**20 + 127]):
                    f = root / ("分块测试 " + str(i) + ".bin")
                    f.write_bytes(os.urandom(n))
                    paths.append(str(f))
                result.clear()
                start = time.monotonic()
                await asyncio.wait_for(
                    src.request(dict(cmd="send", id=dst.id, paths=paths)), 58
                )
                assert all(x["evt"] != "fail" for x in result)
                for p in paths:
                    assert checksum(Path(p)) == checksum(dst.dest / Path(p).name)
                assert sum(x.get("route") == "WebRTC 直连" for x in result) == len(paths) * 2
                print("4 files SHA passed, elapsed", round(time.monotonic() - start, 2), flush=True)
        finally:
            await asyncio.gather(a.shutdown(), b.shutdown())


asyncio.run(test())
