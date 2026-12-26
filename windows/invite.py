"""Temporary, encrypted exchange of a single pairing invitation between two PCs."""

import asyncio
import hashlib
import secrets
import time

import nearby
from bridge import task, topic, seal, unseal
from protocol import TransferError

LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
LABEL = "zhidi/desktop-invite/1"


def create_code():
    return "-".join("".join(secrets.choice(LETTERS) for _ in range(4)) for _ in range(3))


def channel(code):
    compact = "".join(code.upper().split()).replace("-", "")
    if len(compact) != 12 or any(c not in LETTERS for c in compact):
        raise TransferError("请输入 12 位电脑短码，或粘贴完整配对码")
    key = hashlib.sha256((LABEL + "/" + compact).encode("ascii")).digest()
    return key, topic(key, LABEL)


async def offer(code, ticket, deadline, addresses=()):
    key, url = channel(code)
    local = asyncio.create_task(nearby.publish(key, ticket, addresses))
    try:
        await publish_web(key, url, ticket, deadline)
    finally:
        local.cancel()
        await asyncio.gather(local, return_exceptions=True)


async def publish_web(key, url, ticket, deadline):
    while time.monotonic() < deadline:
        wait = min(55, deadline - time.monotonic())
        try:
            await task(url, seal(key, LABEL, ticket.encode()), wait)
            return
        except Exception:
            await asyncio.sleep(1.5)


async def fetch_web(key, url):
    deadline = time.monotonic() + 23
    while time.monotonic() < deadline:
        try:
            data = await task(url, timeout=max(1, deadline - time.monotonic()))
            return unseal(key, LABEL, data).decode()
        except Exception:
            await asyncio.sleep(0.8)
    return None


async def fetch(code, local=True):
    key, url = channel(code)
    requests = [asyncio.create_task(fetch_web(key, url))]
    if local:
        requests.append(asyncio.create_task(nearby.lookup(key)))
    try:
        for request in asyncio.as_completed(requests):
            try:
                ticket = await request
                if ticket:
                    return ticket
            except Exception:
                continue
        raise TransferError("未连上，请核对短码或粘贴完整配对码")
    finally:
        for request in requests:
            request.cancel()
        await asyncio.gather(*requests, return_exceptions=True)
