"""Optional HTTPS transport. All payloads (including names and sizes) use AES-256-GCM.
Public Piping Server routes opaque bytes between simultaneous GET/POST requests.
No account. No private device secret appears in a URL.
"""

import asyncio
import hmac
import http.client
import os
import secrets
import threading
import time
import urllib.parse

from Cryptodome.Cipher import AES

DEFAULT_RELAY = "https://ppng.io/zd-"
RELAY = DEFAULT_RELAY
PAGE = 2 * 1024 * 1024
MAX_PAGE = PAGE + 524288


def _normalize_relay(value):
    if not value:
        return DEFAULT_RELAY
    s = str(value).strip().rstrip("/")
    parts = urllib.parse.urlsplit(s)
    if parts.scheme != "https" or not parts.hostname:
        return DEFAULT_RELAY
    return s + ("/zd-" if not s.endswith("/zd-") else "")


RELAY = _normalize_relay(os.environ.get("ZHIDI_RELAY", ""))


def set_relay(value):
    global RELAY
    RELAY = _normalize_relay(value)
    return RELAY


def topic(key, label, base=None):
    return (base or RELAY) + hmac.digest(key, label.encode(), "sha256").hex()


def seal(key, label, data):
    nonce = secrets.token_bytes(12)
    g = AES.new(key, AES.MODE_GCM, nonce=nonce)
    g.update(label.encode())
    payload, tag = g.encrypt_and_digest(data)
    return nonce + payload + tag


def unseal(key, label, data):
    if len(data) < 28:
        raise ValueError("packet")
    g = AES.new(key, AES.MODE_GCM, nonce=data[:12])
    g.update(label.encode())
    return g.decrypt_and_verify(data[12:-16], data[-16:])


_pool = threading.local()


def _conn_pool():
    p = getattr(_pool, "conns", None)
    if p is None:
        p = {}
        _pool.conns = p
    return p


def exchange(url, data, timeout, trials=5):
    end = time.monotonic() + timeout
    parts = urllib.parse.urlsplit(url)
    host_key = (parts.hostname, parts.port or 443)
    pool = _conn_pool()
    for trial in range(trials):
        cn = pool.pop(host_key, None)
        reused = cn is not None
        if cn is None:
            cn = http.client.HTTPSConnection(parts.hostname, parts.port or 443, timeout=min(5, max(1, end - time.monotonic())))
        try:
            if not reused:
                cn.connect()
            if cn.sock:
                cn.sock.settimeout(max(1, end - time.monotonic()))
            cn.request(
                "GET" if data is None else "POST",
                parts.path,
                body=data,
                headers={
                    "Content-Type": "application/octet-stream",
                    "Cache-Control": "no-store",
                    "Connection": "keep-alive",
                },
            )
            resp = cn.getresponse()
            if resp.status != 200:
                resp.read()
                raise ConnectionError("relay " + str(resp.status))
            body = resp.read(MAX_PAGE + 1)
            if len(body) > MAX_PAGE:
                raise ValueError("oversize")
            if not resp.will_close:
                pool[host_key] = cn
            else:
                cn.close()
            return body
        except (OSError, http.client.HTTPException, ConnectionError):
            try:
                cn.close()
            except Exception:
                pass
            if trial == trials - 1 or end - time.monotonic() < 1:
                raise
            time.sleep(0.15 if reused else 0.25 + trial * 0.35)


def exchange_auto(key, label, data, timeout):
    primary = topic(key, label, RELAY)
    if RELAY == DEFAULT_RELAY:
        return exchange(primary, data, timeout)
    try:
        return exchange(primary, data, min(timeout, 12 if data is not None else timeout), trials=2)
    except (OSError, http.client.HTTPException, ConnectionError):
        return exchange(topic(key, label, DEFAULT_RELAY), data, timeout)


async def task_label(key, label, body=None, timeout=50):
    loop = asyncio.get_running_loop()
    f = loop.create_future()

    def done(out):
        if f.done():
            return
        if isinstance(out, Exception):
            f.set_exception(out)
        else:
            f.set_result(out)

    def worker():
        try:
            v = exchange_auto(key, label, body, timeout)
        except Exception as e:
            v = e
        try:
            loop.call_soon_threadsafe(done, v)
        except RuntimeError:
            pass

    threading.Thread(target=worker, daemon=True).start()
    return await asyncio.wait_for(f, timeout + 2)


async def task(url, body=None, timeout=50):
    # Idle rendezvous GETs must never delay app exit.
    loop = asyncio.get_running_loop()
    f = loop.create_future()

    def done(out):
        if f.done():
            return
        if isinstance(out, Exception):
            f.set_exception(out)
        else:
            f.set_result(out)

    def worker():
        try:
            v = exchange(url, body, timeout)
        except Exception as e:
            v = e
        try:
            loop.call_soon_threadsafe(done, v)
        except RuntimeError:
            pass

    threading.Thread(target=worker, daemon=True).start()
    return await asyncio.wait_for(f, timeout + 2)


async def task_base(key, label, base, body=None, timeout=50):
    url = topic(key, label, base)
    return await task(url, body, timeout)


WINDOW = 3


class Pipe:
    via_https = True

    def __init__(self, key, dest, sid=None, first=b"", base=None):
        self.key = key
        self.dest = dest
        self.base = base
        self.active_base = base or RELAY
        self.server = sid is not None
        self.sid = sid or os.urandom(16)
        self.out = bytearray()
        self.data = bytearray(first)
        self.tx = 0 if self.server else -1
        self.rx = 0
        self.sending = []
        self.prefetch = {}

    @property
    def using_custom(self):
        return self.active_base != DEFAULT_RELAY

    @staticmethod
    async def listen(key, dest, base=None):
        address = "in/" + dest
        if base:
            raw = await task_base(key, address, base, timeout=105)
        else:
            raw = await task_label(key, address, timeout=105)
        data = unseal(key, address, raw)
        if not 20 <= len(data) <= 17000:
            raise ValueError("bad header")
        return Pipe(key, dest, data[:16], data[16:], base=base)

    async def _post(self, address, sealed, timeout):
        if self.base:
            await task_base(self.key, address, self.base, sealed, timeout)
        else:
            await task_label(self.key, address, sealed, timeout)

    async def _get(self, address, timeout):
        if self.base:
            raw = await task_base(self.key, address, self.base, timeout=timeout)
        else:
            raw = await task_label(self.key, address, timeout=timeout)
        return unseal(self.key, address, raw)

    async def write_all(self, data):
        self.out.extend(data)
        while len(self.out) >= PAGE:
            chunk = bytes(self.out[:PAGE])
            del self.out[:PAGE]
            if self.tx == -1:
                address = "in/" + self.dest
                plain = self.sid + chunk
                self.tx += 1
                await self._post(address, seal(self.key, address, plain), 18)
            else:
                address = self.sid.hex() + ("/b/" if self.server else "/a/") + str(self.tx)
                self.tx += 1
                self.sending.append(asyncio.create_task(self._post(address, seal(self.key, address, chunk), 55)))
                while len(self.sending) >= WINDOW:
                    await self.sending.pop(0)

    async def flush(self):
        if self.out:
            chunk = bytes(self.out)
            self.out.clear()
            if self.tx == -1:
                address = "in/" + self.dest
                plain = self.sid + chunk
                self.tx += 1
                await self._post(address, seal(self.key, address, plain), 18)
            else:
                address = self.sid.hex() + ("/b/" if self.server else "/a/") + str(self.tx)
                self.tx += 1
                self.sending.append(asyncio.create_task(self._post(address, seal(self.key, address, chunk), 55)))
        while self.sending:
            await self.sending.pop(0)

    async def finish(self):
        await self.flush()

    def _prime_prefetch(self):
        if self.rx < 1:
            return
        for idx in range(self.rx, self.rx + WINDOW):
            if idx not in self.prefetch:
                address = self.sid.hex() + ("/a/" if self.server else "/b/") + str(idx)
                self.prefetch[idx] = asyncio.create_task(self._get(address, 58))

    async def fill(self):
        await self.flush()
        if self.data:
            return
        idx = self.rx
        self.rx += 1
        t = self.prefetch.pop(idx, None)
        self._prime_prefetch()
        if t is not None:
            got = await t
        else:
            address = self.sid.hex() + ("/a/" if self.server else "/b/") + str(idx)
            got = await self._get(address, 58)
        self.data.extend(got)
        if not self.data:
            raise ConnectionError("closed")

    async def read(self, n):
        await self.fill()
        chunk = bytes(self.data[:n])
        del self.data[:n]
        return chunk

    async def read_exact(self, n):
        b = bytearray()
        while len(b) < n:
            b.extend(await self.read(n - len(b)))
        return bytes(b)

    def send(self):
        return self

    def recv(self):
        return self

    async def open_bi(self):
        return self

    def close(self, *args):
        for t in self.sending:
            t.cancel()
        self.sending.clear()
        for t in self.prefetch.values():
            t.cancel()
        self.prefetch.clear()
