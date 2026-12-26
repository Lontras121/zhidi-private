"""DNS-SD for a single typed invitation, without browsing other services."""

import asyncio
import hmac
import ipaddress

from zeroconf import IPVersion
from zeroconf.asyncio import AsyncServiceInfo, AsyncZeroconf

from bridge import seal, unseal

SERVICE = "_zhidi._udp.local."
LABEL = "zhidi/nearby/1"


def tag(key):
    return hmac.digest(key, LABEL.encode(), "sha256").hex()[:32]


async def publish(key, ticket, addresses):
    ips = []
    for value in addresses:
        host, port = value.rsplit(":", 1)
        addr = ipaddress.IPv4Address(host)
        if addr.is_private:
            ips.append(addr.packed)
    if not ips:
        return
    data = seal(key, LABEL, ticket.encode())
    fields = {str(i // 220): data[i : i + 220] for i in range(0, len(data), 220)}
    info = AsyncServiceInfo(SERVICE, tag(key) + "." + SERVICE, addresses=ips, port=int(port),
                            properties=fields, server=tag(key) + ".local.")
    zc = AsyncZeroconf(ip_version=IPVersion.V4Only)
    try:
        await zc.async_register_service(info, ttl=30)
        await asyncio.Event().wait()
    finally:
        await zc.async_close()


async def lookup(key):
    info = AsyncServiceInfo(SERVICE, tag(key) + "." + SERVICE)
    zc = AsyncZeroconf(ip_version=IPVersion.V4Only)
    try:
        if not await info.async_request(zc.zeroconf, 3700):
            return None
        fields = info.properties
        data = b"".join(fields[str(i).encode()] for i in range(len(fields)))
        return unseal(key, LABEL, data).decode()
    finally:
        await zc.async_close()
