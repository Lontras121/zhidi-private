"""直递 — Windows and protocol reference. Iroh QUIC, one stream per file."""

import asyncio
import contextlib
import hashlib
import hmac
import json
import os
import secrets
import shutil
import socket
import sys
import time
import winreg
from pathlib import Path

import bridge
import iroh
import invite
import install
import people
from bridge import Pipe
from webpeer import Channel
from protocol import (
    ALPN,
    BLOCK,
    PREFIX,
    TransferError,
    b64,
    hints,
    label,
    myaddr,
    peerinfo,
    protect,
    public_error,
    qr,
    read_msg,
    reserve,
    route,
    safe_name,
    txt,
    un64,
    write_msg,
)


class Node:
    def __init__(self, root, dest, emit, local=False, port=0, name=None):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True)
        self.dest = Path(dest)
        self.settings = self.root / "devices.json"
        self.local = local
        self.port = port
        self.emit = emit
        self.jobs = set()
        self.live = set()
        self.listeners = {}
        self.outgoing = None
        self.installer = None
        self.has_package = (downloads_folder() / install.NAME).is_file()
        self.ticket = ""
        self.friend_invite = False
        self.reviewing = False
        self.account = None
        self.requests = people.Requests(emit)
        self.valid = 0
        self.name = name or socket.gethostname()
        self.peers = {}
        if self.settings.exists():
            d = json.loads(self.settings.read_text(encoding="utf-8-sig"))
            self.account = people.Account.load(d.get("account"))
            self.secret = protect(un64(d["key"]), True)
            self.name = label(d["name"])
            self.dest = Path(d["dest"])
            self.port = port or d.get("port", 0)
            self.peers = {
                p["id"]: dict(peerinfo(p), contact=p.get("contact"), key=protect(un64(p["protected"]), True).decode())
                for p in d["peers"]
            }
        else:
            self.secret = iroh.SecretKey.generate().to_bytes()

    def persist(self):
        tmp = self.settings.with_suffix(".tmp")
        tmp.write_bytes(
            txt(
                {
                    "name": self.name,
                    "dest": str(self.dest),
                    "key": b64(protect(self.secret)),
                    "account": self.account.stored() if self.account else None,
                    "port": self.port,
                    "peers": [
                        dict(peerinfo(p), contact=p.get("contact"), protected=b64(protect(p["key"].encode())))
                        for p in self.peers.values()
                    ],
                }
            )
        )
        tmp.replace(self.settings)

    def state(self):
        self.emit(
            {
                "evt": "state",
                "name": self.name,
                "folder": str(self.dest),
                "hasPackage": self.has_package,
                "online": bool(self.ep.addr().relay_url()),
                "account": self.account.name if self.account else "",
                "accountId": self.account.id if self.account else "",
                "peers": [
                    {"id": k, "name": (v.get("contact") or v)["name"], "device": v["name"],
                     "platform": v.get("platform", ""), "pc": v.get("rtc", False),
                     "contact": (v.get("contact") or {}).get("id", "")}
                    for k, v in self.peers.items()
                ],
            }
        )

    def track(self, coro):
        task = asyncio.create_task(coro)
        self.jobs.add(task)
        task.add_done_callback(self.jobs.discard)
        return task

    async def start(self):
        async def bind(port):
            op = iroh.EndpointOptions(
                preset=iroh.preset_minimal() if self.local else iroh.preset_n0(),
                bind_addr="0.0.0.0:" + str(port),
                secret_key=self.secret,
                alpns=[ALPN],
                relay_mode=iroh.RelayMode.disabled() if self.local else None,
            )
            return await iroh.Endpoint.bind(op)

        try:
            self.ep = await bind(self.port)
        except Exception:
            if self.port == 0:
                raise
            self.ep = await bind(0)
        self.id = str(self.ep.id())
        for s in self.ep.bound_sockets():
            if not s.startswith("["):
                self.port = int(s.rsplit(":", 1)[-1])
                break
        self.persist()
        self.state()
        self.track(self.listen())
        if not self.local:
            self.track(self.watcher())
            for pid, p in self.peers.items():
                self.start_listener(pid, un64(p["key"]))

    async def watcher(self):
        last = None
        while True:
            addr = self.ep.addr().relay_url()
            if addr != last:
                last = addr
                self.state()
            await asyncio.sleep(4)

    async def shutdown(self):
        for t in list(self.jobs):
            t.cancel()
        if self.jobs:
            await asyncio.gather(*list(self.jobs), return_exceptions=True)
        await self.ep.close()

    def identity(self):
        info = dict(hints(self.ep), name=self.name, rtc=True, platform="windows")
        if bridge.RELAY != bridge.DEFAULT_RELAY:
            info["bridge"] = bridge.RELAY
        return info

    def stop_code(self):
        old = self.listeners.pop("_code", None)
        if old:
            old.cancel()

    def invite(self, friend=False):
        if friend and not self.account:
            raise TransferError("请先创建或恢复账号")
        self.friend_invite = friend
        self.stop_code()
        self.ticket = secrets.token_urlsafe(32)
        self.valid = time.monotonic() + 300
        self.start_listener("_invite", un64(self.ticket), True)
        return self.invitation()

    def invitation(self):
        data = dict(self.identity(), token=self.ticket)
        if self.friend_invite:
            data["profile"] = self.account.card("invite", self.ticket, self.id, self.id)
            return people.FRIEND + b64(txt(data))
        return PREFIX + b64(txt(data))

    def start_listener(self, pid, key, pairing=False):
        if self.local:
            return
        for suffix in ("", "::default"):
            old = self.listeners.pop(pid + suffix, None)
            if old and not old.done():
                old.cancel()
        self.listeners[pid] = self.track(self.wait_pipe(pid, key, pairing, bridge.RELAY))
        if bridge.RELAY != bridge.DEFAULT_RELAY:
            self.listeners[pid + "::default"] = self.track(self.wait_pipe(pid, key, pairing, bridge.DEFAULT_RELAY))

    async def wait_pipe(self, pid, key, pairing, base):
        seen = []
        errors = 0
        while True:
            if pairing and (not self.ticket or time.monotonic() > self.valid):
                return
            if not pairing and pid not in self.peers:
                return
            try:
                p = await Pipe.listen(key, self.id, base=base)
                if p.sid in seen:
                    continue
                seen = (seen + [p.sid])[-128:]
                if not pairing and pid not in self.peers:
                    return
                self.track(self.accept_pipe(p, pid, pairing))
                errors = 0
            except asyncio.CancelledError:
                raise
            except Exception:
                errors += 1
                await asyncio.sleep(min(25, 2 + errors * 2))

    async def authorize(self, msg, send, expected=None):
        token = msg.get("token")
        if not (
            self.ticket
            and time.monotonic() <= self.valid
            and isinstance(token, str)
            and hmac.compare_digest(self.ticket, token)
        ):
            raise TransferError("配对码无效或已过期")
        other = peerinfo(msg["peer"])
        if other["id"] == self.id or (expected and other["id"] != expected):
            raise TransferError("设备身份不符")
        response = {"peer": self.identity()}
        if self.friend_invite != ("profile" in msg) or self.reviewing:
            raise TransferError("请使用对应的设备码或亲友邀请码")
        if self.friend_invite:
            card = people.verify(msg["profile"], "join", token, self.id, other["id"])
            self.check_contact(other["id"], card)
            self.reviewing = True
            try:
                await self.requests.approve(card)
            finally:
                self.reviewing = False
            if self.ticket != token or time.monotonic() > self.valid:
                raise TransferError("邀请已关闭")
            other["contact"] = card
            response["profile"] = self.account.card("invite", token, self.id, self.id)
        self.remember(other, token, True)
        await write_msg(send, response)
        self.emit({"evt": "paired", "name": (other.get("contact") or other)["name"]})

    def check_contact(self, device, card):
        if not self.account or card["id"] == self.account.id:
            raise TransferError("自己的账号请通过「添加设备」连接")
        old = self.peers.get(device)
        if old and (old.get("contact") or {}).get("id") != card["id"]:
            raise TransferError("此设备已有其他配对，请先移除原配对")

    async def accept_pipe(self, pipe, peer_id, pairing):
        try:
            msg = await read_msg(pipe, 10)
            if pairing and msg.get("op") == "pair":
                await self.authorize(msg, pipe)
            elif not pairing and msg.get("op") == "rtc" and self.peers.get(peer_id, {}).get("rtc"):
                await self.accept_rtc(pipe, peer_id, msg["offer"])
            elif not pairing and msg.get("op") == "send" and peer_id in self.peers:
                await self.receive(pipe, peer_id, msg, pipe, pipe)
            else:
                raise TransferError("请重新配对")
        except Exception as e:
            if not pairing:
                self.emit({"evt": "fail", "inbound": True, "detail": public_error(e)})
            with contextlib.suppress(Exception):
                await write_msg(pipe, {"error": public_error(e)})
        finally:
            with contextlib.suppress(Exception):
                await pipe.finish()

    async def accept_rtc(self, pipe, peer_id, offer):
        try:
            link = await asyncio.wait_for(Channel.call(pipe, offer), 16)
        except Exception:
            return
        try:
            while peer_id in self.peers:
                try:
                    msg = await read_msg(link, 18)
                except (OSError, TimeoutError):
                    return
                if msg.get("op") != "send" or peer_id not in self.peers:
                    return
                try:
                    await self.receive(link, peer_id, msg, link, link)
                except Exception as e:
                    with contextlib.suppress(Exception):
                        await write_msg(link, {"error": public_error(e)})
                        await link.finish()
                    self.emit(dict(evt="fail", inbound=True, detail=public_error(e)))
                    return
        finally:
            link.close()

    def remember(self, other, token, host):
        old = self.peers.get(other["id"])
        if old and bool(old.get("contact")) != bool(other.get("contact")):
            raise TransferError("请先移除原配对，再更改关系")
        other.setdefault("contact", None)
        key = un64(token)
        if len(key) != 32:
            raise TransferError("配对码不完整")
        sender = other["id"] if host else self.id
        hostid = self.id if host else other["id"]
        shared = hmac.digest(key, ("bind/" + sender + "/" + hostid).encode(), "sha256")
        if host:
            self.ticket = ""
            self.stop_code()
            for suffix in ("", "::default"):
                listen = self.listeners.pop("_invite" + suffix, None)
                if listen:
                    listen.cancel()
        other["key"] = b64(shared)
        self.peers[other["id"]] = other
        self.persist()
        self.state()
        self.start_listener(other["id"], shared)

    async def connect(self, p):
        try:
            timeout = 10 if self.local else 3.5
            conn = await asyncio.wait_for(self.ep.connect(myaddr(p), ALPN), timeout)
        except Exception:
            if self.local or not p.get("key"):
                raise
            return await self.alternate(p)
        if str(conn.remote_id()) != p["id"]:
            raise TransferError("设备标识不符")
        return conn

    async def alternate(self, p):
        key = un64(p["key"])
        if p.get("rtc") and p["id"] in self.peers:
            self.emit(dict(evt="route", detail="正在尝试 WebRTC 直连"))
            started = time.monotonic()
            for _ in range(2):
                try:
                    remaining = max(1, 24 - (time.monotonic() - started))
                    return await asyncio.wait_for(Channel.call(Pipe(key, p["id"])), remaining)
                except Exception:
                    if time.monotonic() - started > 10:
                        break
                    await asyncio.sleep(0.3)
        self.emit(dict(evt="route", detail="正在连接加密转发服务"))
        return Pipe(key, p["id"])

    async def pair(self, code, friend=False):
        prefix = people.FRIEND if friend else PREFIX
        if not code.startswith(prefix) or len(code) > 4096:
            raise TransferError("请使用亲友邀请码" if friend else "请使用自己设备的配对码")
        d = json.loads(un64(code[len(prefix) :]))
        peer = peerinfo(d)
        if peer["id"] == self.id:
            raise TransferError("这是本机的配对码")
        peer["key"] = d["token"]
        if len(un64(peer["key"])) != 32:
            raise TransferError("请更新配对二维码")
        request = {"op": "pair", "token": d["token"], "peer": self.identity()}
        if friend:
            card = people.verify(d["profile"], "invite", d["token"], peer["id"], peer["id"])
            self.check_contact(peer["id"], card)
            request["profile"] = self.account.card("join", d["token"], peer["id"], self.id)
        if not friend and self.peers.get(peer["id"], {}).get("contact"):
            raise TransferError("请先移除亲友配对")
        c = await self.connect(peer)
        try:
            b = await c.open_bi()
            await write_msg(b.send(), request)
            await b.send().finish()
            response = await read_msg(b.recv())
            other = peerinfo(response["peer"])
            if friend:
                confirmed = people.verify(response["profile"], "invite", d["token"], peer["id"], peer["id"])
                if card != confirmed:
                    raise TransferError("亲友身份不匹配")
                other["contact"] = card
            if other["id"] != peer["id"]:
                raise TransferError("设备身份不匹配")
            self.remember(other, d["token"], False)
            self.emit({"evt": "paired", "name": (other.get("contact") or other)["name"]})
        finally:
            c.close(0, b"bye")

    async def listen(self):
        while True:
            try:
                inc = await self.ep.accept_next()
                if not inc:
                    return
                if len(self.jobs) > 28:
                    await inc.refuse()
                    continue
                self.track(self.handle(inc))
            except asyncio.CancelledError:
                raise
            except Exception:
                await asyncio.sleep(0.25)

    async def handle(self, inc):
        send = None
        c = None
        known = False
        try:
            c = await asyncio.wait_for((await inc.accept()).connect(), 18)
            rid = str(c.remote_id())
            bi = await asyncio.wait_for(c.accept_bi(), 20)
            send = bi.send()
            recv = bi.recv()
            msg = await read_msg(recv, 20)
            if msg.get("op") == "pair":
                await self.authorize(msg, send, rid)
            elif rid not in self.peers:
                raise TransferError("请重新配对这台设备")
            elif msg.get("op") == "send":
                known = True
                await self.receive(c, rid, msg, send, recv)
            else:
                raise TransferError("协议版本不支持")
        except asyncio.CancelledError:
            raise
        except Exception as e:
            if known:
                self.emit({"evt": "fail", "detail": public_error(e), "inbound": True})
            if send:
                with contextlib.suppress(Exception):
                    await write_msg(send, {"error": public_error(e)})
        finally:
            if send:
                with contextlib.suppress(Exception):
                    await send.finish()
                    await asyncio.wait_for(send.stopped(), 5)
            if c:
                with contextlib.suppress(Exception):
                    c.close(0, b"done")

    def meter(self, c, send, name, other, total):
        reset = time.monotonic()
        last = reset

        def show(n, base, force=False):
            nonlocal last
            now = time.monotonic()
            if not force and now - last < 0.25:
                return
            last = now
            self.emit(
                dict(
                    evt="progress",
                    out=send,
                    name=name,
                    other=other,
                    size=total,
                    done=n,
                    route=route(c),
                    speed=int((n - base) / max(0.005, now - reset)),
                )
            )

        return show

    async def receive(self, c, rid, msg, s, r):
        name = safe_name(msg["name"])
        size = msg["size"]
        if type(size) != int or not 0 <= size < 2**52:
            raise TransferError("文件大小不正确")
        peer = self.peers[rid]
        if peer.get("contact"):
            await self.requests.approve(peer["contact"], name, size)
            if self.peers.get(rid) is not peer:
                raise TransferError("已移除此联系人")
        folder = self.dest
        folder.mkdir(exist_ok=True, parents=True)
        ident = hashlib.sha256((rid + "|" + name + "|" + str(size)).encode()).hexdigest()
        part = folder / (".zhidi-" + ident + ".part")
        # A staging file is never moved over an existing file.
        if part in self.live:
            raise TransferError("相同文件正在接收")
        self.live.add(part)
        try:
            exists = part.exists()
            if (
                part.is_symlink()
                or part.is_junction()
                or (exists and (part.stat().st_nlink != 1 or not part.is_file()))
            ):
                raise TransferError("临时文件路径不可用")
            show = self.meter(c, False, name, self.peers[rid]["name"], size)
            with part.open("r+b" if exists else "x+b") as dst:
                at = dst.seek(0, 2)
                if at > size:
                    raise TransferError("存在不匹配的未完成文件")
                if shutil.disk_usage(folder).free < size - at + 8 * 1024**2:
                    raise TransferError("接收盘空间不足")
                challenge = secrets.token_hex(16)
                await write_msg(s, {"offset": at, "challenge": challenge})
                sha = hashlib.sha256()
                if at:
                    dst.seek(0)
                    left = at
                    while left:
                        data = dst.read(min(BLOCK, left))
                        if not data:
                            raise TransferError("未完成文件已变化")
                        sha.update(data)
                        left -= len(data)
                        await asyncio.sleep(0)
                done = at
                show(done, at, True)
                while done < size:
                    chunk = await asyncio.wait_for(r.read(min(BLOCK, size - done)), 70)
                    if not chunk:
                        raise TransferError("对方中止发送，可重新发送续传")
                    if dst.write(chunk) != len(chunk):
                        raise TransferError("写入失败")
                    sha.update(chunk)
                    done += len(chunk)
                    show(done, at)
                receipt = await read_msg(r)
                if receipt.get("challenge") != challenge or receipt.get("sha256") != sha.hexdigest():
                    dst.seek(0)
                    dst.truncate()
                    raise TransferError("内容校验不一致，需重新发送")
                dst.flush()
                os.fsync(dst.fileno())
            saved, reused = await asyncio.to_thread(reserve, folder, name, part)
            show(done, at, True)
            self.emit(
                {
                    "evt": "done",
                    "out": False,
                    "name": saved.name,
                    "reused": reused,
                    "path": str(saved),
                    "size": size,
                    "other": self.peers[rid]["name"],
                    "route": route(c),
                    "offset": at,
                }
            )
            await write_msg(s, {"ok": True, "sha256": sha.hexdigest(), "name": saved.name, "reused": reused})
        finally:
            self.live.discard(part)

    async def send_file(self, peer, path, reuse=None, keep=False):
        path = Path(path)
        if not path.is_file():
            raise TransferError("请直接选择文件")
        name = safe_name(path.name)
        c = reuse or await self.connect(peer)
        keep_open = False
        try:
            bi = await asyncio.wait_for(c.open_bi(), 25)
            s, r = bi.send(), bi.recv()
            with path.open("rb") as src:
                st = os.fstat(src.fileno())
                size = st.st_size
                await write_msg(s, {"op": "send", "name": name, "size": size})
                reply = await read_msg(r)
                offset = reply.get("offset")
                if type(offset) != int or not 0 <= offset <= size:
                    raise TransferError("续传位置异常")
                sha = hashlib.sha256()
                done = 0
                show = self.meter(c, True, name, peer["name"], size)
                show(offset, offset, True)
                while done < size:
                    buf = src.read(min(BLOCK, size - done))
                    if not buf:
                        raise TransferError("原文件已变化")
                    sha.update(buf)
                    start = max(0, offset - done)
                    if start < len(buf):
                        await asyncio.wait_for(s.write_all(buf[start:]), 65)
                    else:
                        await asyncio.sleep(0)
                    done += len(buf)
                    show(max(done, offset), offset)
                if os.fstat(src.fileno()).st_mtime_ns != st.st_mtime_ns or src.read(1):
                    raise TransferError("发送期间原文件已变化，请重新发送")
            await write_msg(s, {"sha256": sha.hexdigest(), "challenge": reply.get("challenge", "")})
            await s.finish()
            ack = await read_msg(r, 90)
            if not ack.get("ok") or ack.get("sha256") != sha.hexdigest():
                raise TransferError("对方未完成内容校验")
            show(size, offset, True)
            self.emit(
                {
                    "evt": "done",
                    "out": True,
                    "reused": bool(ack.get("reused")),
                    "name": name,
                    "size": size,
                    "other": peer["name"],
                    "route": route(c),
                    "offset": offset,
                }
            )
            if keep and isinstance(c, Channel):
                keep_open = True
                return c
        finally:
            if not keep_open:
                with contextlib.suppress(Exception):
                    c.close(0, b"done")

    async def request(self, msg):
        op = msg.get("cmd")
        try:
            if op in ("installer", "unshare"):
                if self.installer:
                    self.installer.cancel()
                if op == "installer":
                    self.installer = asyncio.current_task()
                    try:
                        await install.share(downloads_folder(), msg["network"], self.emit)
                    except asyncio.CancelledError:
                        return
                    except Exception as e:
                        self.emit(dict(evt="installer", detail=public_error(e)))
            elif op == "account":
                if self.account:
                    raise TransferError("当前设备已经有账号")
                self.account = people.Account.create(msg["name"], msg.get("recovery", "").strip())
                self.persist()
                self.state()
            elif op == "recovery" and self.account:
                self.emit(dict(evt="recovery", value=self.account.recovery()))
            elif op == "decide":
                self.requests.decide(msg["request"], msg["accept"])
            elif op == "invite":
                code = self.invite(msg.get("friend") is True)
                self.emit(dict(evt="invite", code=code, qr=qr(code)))
            elif op == "code":
                if not self.ticket or time.monotonic() >= self.valid:
                    raise TransferError("请刷新配对码")
                self.stop_code()
                ticket = self.invitation()
                code = invite.create_code()
                self.listeners["_code"] = self.track(invite.offer(code, ticket, self.valid, self.identity()["ips"]))
                self.emit(dict(evt="code", code=code))
            elif op == "dismiss":
                self.stop_code()
                self.ticket = ""
                for suffix in ("", "::default"):
                    wait = self.listeners.pop("_invite" + suffix, None)
                    if wait:
                        wait.cancel()
            elif op == "pair":
                code = msg["code"].strip()
                if not code.startswith((PREFIX, people.FRIEND)):
                    code = await invite.fetch(code)
                await self.pair(code, msg.get("friend") is True)
            elif op == "forget":
                self.peers.pop(msg["id"], None)
                for suffix in ("", "::default"):
                    old = self.listeners.pop(msg["id"] + suffix, None)
                    if old:
                        old.cancel()
                self.persist()
                self.state()
            elif op == "rename":
                self.name = label(msg["name"])
                self.persist()
                self.state()
            elif op == "relay":
                bridge.set_relay(msg.get("url", ""))
                if not self.local:
                    for pid, p in list(self.peers.items()):
                        self.start_listener(pid, un64(p["key"]))
            elif op == "folder":
                d = Path(msg["path"])
                if not d.is_absolute() or not d.is_dir():
                    raise TransferError("请选择本地目录")
                self.dest = d
                self.persist()
                self.state()
            elif op == "cancel":
                if self.outgoing:
                    self.outgoing.cancel()
            elif op == "send":
                if self.outgoing:
                    raise TransferError("已有任务正在发送")
                peer = self.peers[msg["id"]]
                self.outgoing = asyncio.current_task()
                link = None
                try:
                    for i, f in enumerate(msg["paths"]):
                        link = await self.send_file(peer, f, link, i + 1 < len(msg["paths"]))
                        self.emit({"evt": "sent", "path": f})
                    self.emit({"evt": "finished"})
                finally:
                    if link:
                        link.close()
                    self.outgoing = None
        except (Exception, asyncio.CancelledError) as e:
            self.emit({"evt": "fail", "detail": public_error(e), "out": op == "send"})


def downloads_folder():
    key = r"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key) as folders:
            path, _ = winreg.QueryValueEx(folders, "{374DE290-123F-4565-9164-39C4925E467B}")
            return Path(os.path.expandvars(path))
    except OSError:
        return Path.home() / "Downloads"


async def main():
    def emit(data):
        print(json.dumps(data, ensure_ascii=True, separators=(",", ":")), flush=True)

    root = Path(os.environ["LOCALAPPDATA"]) / "Zhidi"
    dest = downloads_folder()
    iroh.set_log_level(iroh.LogLevel.ERROR)
    try:
        node = Node(root, dest, emit)
        await node.start()
    except Exception as e:
        emit({"evt": "fail", "detail": "启动失败，请确认网络和本地配置可用。" + public_error(e)})
        return
    try:
        while True:
            data = await asyncio.to_thread(sys.stdin.buffer.readline)
            if not data:
                break
            try:
                msg = json.loads(data.decode("utf-8-sig"))
            except Exception:
                continue
            if msg.get("cmd") == "quit":
                break
            node.track(node.request(msg))
    finally:
        await node.shutdown()


if __name__ == "__main__":
    asyncio.run(main())
