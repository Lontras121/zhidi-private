import asyncio
import hashlib
import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
import protocol as framing
import transport as t


def checksum(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").digest()


async def run(size):
    with tempfile.TemporaryDirectory(prefix="zhidi-qa-") as tmp:
        root = Path(tmp)
        events = []

        def emit(msg):
            events.append(msg)
            if msg["evt"] == "fail":
                print("ERR", msg["detail"], flush=True)

        a = t.Node(root / "a", root / "inA", emit, True, name="电脑甲")
        b = t.Node(root / "b", root / "inB", emit, True, name="平板测试端")
        await a.start()
        await b.start()
        try:
            ticket = a.invite()
            assert framing.qr(ticket)
            await b.pair(ticket)
            assert a.id in b.peers and b.id in a.peers
            try:
                await b.pair(ticket)
            except t.TransferError:
                pass
            else:
                raise AssertionError("invite reused")
            print("pair and single use OK", flush=True)
            assert t.Node(root / "b", root / "inB", emit, True).peers == b.peers
            for name in ("..", "CON", "..\\a", "a/b", "G:.exe", "a.txt:ads", "注入\u202efile"):
                try:
                    framing.safe_name(name)
                except t.TransferError:
                    pass
                else:
                    raise AssertionError(name)
            f = root / "研究资料 (1) 中文 ✓.pdf"
            f.write_bytes(b"%PDF-1.4 test\n" + os.urandom(40000))
            await b.send_file(b.peers[a.id], f)
            await b.send_file(b.peers[a.id], f)
            assert checksum(a.dest / f.name) == checksum(f)
            assert len(list(a.dest.glob("*.pdf"))) == 1 and any(i.get("reused") for i in events)
            prev = f.read_bytes()
            f.write_bytes(prev[:-1] + bytes([prev[-1] ^ 1]))
            await b.send_file(b.peers[a.id], f)
            await b.send_file(b.peers[a.id], f)
            assert (a.dest / f.name).read_bytes() == prev
            assert (a.dest / (f.stem + " (1).pdf")).read_bytes() == f.read_bytes()
            assert len(list(a.dest.glob("*.pdf"))) == 2 and not list(a.dest.glob("*.part"))
            assert not any(b.dest.glob("*.pdf"))
            print("same name and non-ASCII OK", flush=True)
            v = root / "大文件.mp4"
            with v.open("wb") as w:
                block = os.urandom(1024**2)
                for _ in range(size):
                    w.write(block)
                w.write(b"end")
            at = 701123
            hashed = hashlib.sha256((a.id + "|" + v.name + "|" + str(v.stat().st_size)).encode()).hexdigest()
            b.dest.mkdir(exist_ok=True)
            part = b.dest / (".zhidi-" + hashed + ".part")
            part.write_bytes(block[:at])
            stamp = time.monotonic()
            await a.send_file(a.peers[b.id], v)
            elapsed = time.monotonic() - stamp
            assert checksum(v) == checksum(b.dest / v.name) and not part.exists()
            assert any(i.get("offset") == at and i.get("route") == "直连" for i in events)
            print(
                "full sha256 and resume",
                size,
                "MiB",
                round(elapsed, 2),
                "s",
                round(size / elapsed, 2),
                "MiB/s",
                flush=True,
            )
            empty = root / "zero.bin"
            empty.touch()
            await a.send_file(a.peers[b.id], empty)
            assert (b.dest / empty.name).stat().st_size == 0
            a.peers.pop(b.id)
            try:
                await b.send_file(b.peers[a.id], f)
            except Exception:
                pass
            else:
                raise AssertionError("unpaired transfer")
            assert len(list(a.dest.glob("*.pdf"))) == 2
            print("empty and revocation OK", flush=True)
        finally:
            await asyncio.gather(a.shutdown(), b.shutdown())


if __name__ == "__main__":
    asyncio.run(run(int(sys.argv[1]) if len(sys.argv) > 1 else 64))
