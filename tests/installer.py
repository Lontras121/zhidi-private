"""Exercise only loopback. Download the IPA over the same handler used by the QR code."""

import asyncio
import hashlib
import ipaddress
import sys
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
import install
from transport import downloads_folder


async def main():
    assert install.valid_network("192.168.4.3/24")
    for bad in ("8.8.8.8/24", "0.0.0.0/0", "192.168.5.10/0", "127.0.0.1/8", "169.254.1.1/16"):
        try:
            install.valid_network(bad)
        except install.TransferError:
            continue
        raise AssertionError(bad)
    install.NETWORKS = [ipaddress.ip_network("127.0.0.0/8")]
    published = []
    encode = install.qr

    def qr(link):
        published.append(urllib.parse.urlsplit(link))
        return encode(link)

    install.qr = qr
    enabled = asyncio.Event()
    share = asyncio.create_task(install.share(downloads_folder(), "127.0.0.1/8", lambda e: enabled.set()))
    try:
        await asyncio.wait_for(enabled.wait(), 5)
        link = published[0]

        async def request(path, method="GET"):
            reader, writer = await asyncio.open_connection(link.hostname, link.port)
            writer.write(f"{method} {path} HTTP/1.1\r\nHost: localhost\r\n\r\n".encode())
            await writer.drain()
            data = await reader.read()
            writer.close()
            return data.split(b"\r\n\r\n", 1)

        for path in ["/", "/Zhidi.ipa", "/../devices.json", link.path + "/another"]:
            assert b"404" in (await request(path))[0]
        assert b"404" in (await request(link.path, "POST"))[0]
        assert not (await request(link.path, "HEAD"))[1]
        head, data = await request(link.path)
        assert b"200 OK" in head and b"attachment" in head
        assert hashlib.sha256(data).hexdigest() == install.SHA256
        print("Verified IPA served with no other paths available", len(data))
    finally:
        share.cancel()
        await asyncio.gather(share, return_exceptions=True)
    try:
        await asyncio.open_connection(link.hostname, link.port)
    except OSError:
        print("Download closed")
    else:
        raise AssertionError("still serving")


asyncio.run(main())
