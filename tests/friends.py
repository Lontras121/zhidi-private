"""Two accounts, isolated stores. A declined file must not create a temporary or permanent file."""

import asyncio
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
from transport import Node, TransferError
from people import Account


async def run():
    with tempfile.TemporaryDirectory(prefix="zd-contacts-") as folder:
        root = Path(folder)
        events = []
        accept = True

        def emit(e):
            if e["evt"] == "request":
                events.append(e["kind"])
                a.requests.decide(e["request"], accept)
                b.requests.decide(e["request"], accept)

        a = Node(root / "a", root / "in-a", emit, local=True, name="PC A")
        b = Node(root / "b", root / "in-b", emit, local=True, name="PC B")
        await a.start()
        await b.start()
        try:
            await a.request(dict(cmd="account", name="小明"))
            await b.request(dict(cmd="account", name="小红"))
            copy = Account.create("新手机", a.account.recovery())
            assert copy.id == a.account.id != b.account.id
            assert a.account.recovery().encode() not in a.settings.read_bytes()
            token = a.invite(True)
            try:
                await b.pair(token)
                raise AssertionError("friend link used for an own device")
            except TransferError:
                pass
            await b.pair(token, True)
            assert a.peers[b.id]["contact"]["id"] == b.account.id
            assert b.peers[a.id]["contact"]["id"] == a.account.id
            stored = Node(root / "b", b.dest, emit, local=True)
            assert stored.account.id == b.account.id and stored.peers == b.peers
            f = root / "家人发来的文件.pdf"
            f.write_bytes(os.urandom(1250000))
            accept = False
            try:
                await b.send_file(b.peers[a.id], f)
            except TransferError:
                pass
            else:
                raise AssertionError("refusal ignored")
            assert not a.dest.exists() or not list(a.dest.iterdir())
            accept = True
            await b.send_file(b.peers[a.id], f)
            assert f.read_bytes() == (a.dest / f.name).read_bytes()
            await a.send_file(a.peers[b.id], f)
            assert f.read_bytes() == (b.dest / f.name).read_bytes()
            assert events == ["friend", "file", "file", "file"]
            print("Accounts: account recovery, invitation scope, confirmation, decline, duplex and restart passed")
        finally:
            await asyncio.gather(a.shutdown(), b.shutdown())


asyncio.run(run())
