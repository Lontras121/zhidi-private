"""直递 — Windows and protocol reference. Iroh QUIC, one stream per file."""

import asyncio
import base64
import ctypes as ct
import io
import ipaddress
import json
import os
import re
import struct
import unicodedata
from urllib.parse import urlparse

import iroh
import segno

ALPN = b"zhidi/file/1"
BLOCK = 256 * 1024
FRAME_LIMIT = 16384
PREFIX = "zhidi:1:"


class TransferError(Exception):
    pass


def safe_name(s):
    if (
        not isinstance(s, str)
        or not s
        or s in (".", "..")
        or s.endswith((" ", "."))
        or len(s.encode("utf-16-le")) > 440
    ):
        raise TransferError("文件名无效或过长")
    if any(
        ch in '<>:"/\\|?*' or ord(ch) < 32 or unicodedata.category(ch) == "Cf" for ch in s
    ) or os.path.isreserved(s):
        raise TransferError("请去除文件名中的特殊字符")
    return s


def txt(o):
    return json.dumps(o, ensure_ascii=False, separators=(",", ":")).encode("utf8")


def label(s):
    return (
        "".join(x for x in str(s) if not unicodedata.category(x).startswith("C")).strip()[:36] or "我的设备"
    )


def b64(b):
    return base64.urlsafe_b64encode(b).decode().rstrip("=")


def un64(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def qr(text):
    out = io.BytesIO()
    segno.make(text, error="m", micro=False).save(out, kind="png", scale=7, border=4, dark="#102f39")
    return base64.b64encode(out.getvalue()).decode()


def protect(data, unlock=False):
    class Blob(ct.Structure):
        _fields_ = [("n", ct.c_uint32), ("ptr", ct.c_void_p)]

    ibuf = ct.create_string_buffer(data)
    src = Blob(len(data), ct.addressof(ibuf))
    dst = Blob()
    api = ct.windll.crypt32.CryptUnprotectData if unlock else ct.windll.crypt32.CryptProtectData
    if not api(ct.byref(src), None, None, None, None, 1, ct.byref(dst)):
        raise TransferError("无法访问当前 Windows 账户的设备凭据")
    try:
        return ct.string_at(dst.ptr, dst.n)
    finally:
        ct.windll.kernel32.LocalFree(ct.c_void_p(dst.ptr))


def identical(saved, partial):
    if saved.is_symlink() or not saved.is_file():
        return False
    stamp = saved.stat()
    if stamp.st_size != partial.stat().st_size:
        return False
    with saved.open("rb") as a, partial.open("rb") as b:
        while True:
            block = a.read(1024 * 1024)
            if block != b.read(1024 * 1024):
                return False
            if not block:
                break
    now = saved.stat()
    return os.path.samestat(now, stamp) and now.st_mtime_ns == stamp.st_mtime_ns and now.st_size == stamp.st_size


def reserve(folder, name, partial):
    target = folder / name
    for i in range(10000):
        path = target if not i else target.with_name(target.stem + " (" + str(i) + ")" + target.suffix)
        try:
            # On Windows, rename fails atomically if the destination exists.
            os.rename(partial, path)
            return path, False
        except FileExistsError:
            try:
                if identical(path, partial):
                    partial.unlink()
                    return path, True
            except OSError:
                pass
    raise TransferError("同名文件过多，请换一个文件名")


def route(c):
    if getattr(c, "via_webrtc", False):
        return "WebRTC 直连"
    if getattr(c, "via_https", False):
        return "加密转发"
    try:
        for p in c.paths():
            if p.is_selected:
                return "中继" if p.is_relay else "直连"
    except Exception:
        pass
    return "连接中"


def hints(ep):
    ad = ep.addr()
    valid = []
    for addr in ad.direct_addresses():
        try:
            host, port = addr.rsplit(":", 1)
            ip = ipaddress.ip_address(host.strip("[]"))
            if ip.version == 4 and not (
                ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified
            ):
                valid.append(addr)
        except ValueError:
            pass
    return {"id": str(ep.id()), "ips": valid[:8], "relay": ad.relay_url() or ""}


def peerinfo(o):
    if not isinstance(o, dict) or not re.fullmatch("[a-f0-9]{64}", str(o.get("id", ""))):
        raise TransferError("无法辨认设备码")
    ips = []
    for s in o.get("ips", [])[:8]:
        try:
            host, port = s.rsplit(":", 1)
            ip = ipaddress.IPv4Address(host)
            if (
                0 < int(port) < 65536
                and ip.is_private
                and not any((ip.is_loopback, ip.is_link_local, ip.is_multicast, ip.is_unspecified))
            ):
                ips.append(str(ip) + ":" + str(int(port)))
        except (ValueError, TypeError, AttributeError):
            pass
    relay = o.get("relay") or ""
    u = urlparse(relay)
    if not (
        u.scheme == "https"
        and u.hostname
        and u.hostname.rstrip(".").endswith(
            (".iroh.network", ".iroh.link", ".iroh.computer", ".n0.dev", ".n0.computer")
        )
        and not u.username
        and not u.password
    ):
        relay = ""
    return {
        "id": o["id"], "name": label(o.get("name", "设备")),
        "ips": ips, "relay": relay, "rtc": o.get("rtc") is True,
        "platform": o.get("platform") if o.get("platform") in ("android", "ios", "ipad") else "",
    }


async def write_msg(s, ob):
    b = txt(ob)
    if len(b) > FRAME_LIMIT:
        raise TransferError("消息过长")
    await asyncio.wait_for(s.write_all(struct.pack("!I", len(b)) + b), 35)


async def read_msg(r, timeout=60):
    async def inner():
        n = struct.unpack("!I", await r.read_exact(4))[0]
        if not 1 <= n <= FRAME_LIMIT:
            raise TransferError("消息格式不匹配")
        v = json.loads(await r.read_exact(n))
        if not isinstance(v, dict):
            raise TransferError("消息格式不匹配")
        if v.get("error"):
            raise TransferError(label(v["error"]))
        return v

    return await asyncio.wait_for(inner(), timeout)


def myaddr(p):
    return iroh.EndpointAddr(iroh.EndpointId.from_string(p["id"]), p.get("relay") or None, p.get("ips", []))


def public_error(e):
    if isinstance(e, TransferError):
        return str(e)
    if isinstance(e, asyncio.CancelledError):
        return "已取消，重新发送可尝试续传"
    if isinstance(e, PermissionError):
        return "无权读写文件，或文件正在被占用"
    if isinstance(e, FileNotFoundError):
        return "原文件或接收目录已移动"
    if isinstance(e, OSError) and e.errno == 28:
        return "接收盘空间不足"
    return "连接未完成，请确认对方在线并打开直递后重试"
