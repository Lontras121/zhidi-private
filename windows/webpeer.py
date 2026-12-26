"""Alternate WebRTC transport between paired PCs. Signalling uses their encrypted pipe."""

import asyncio
import time
from functools import lru_cache

from protocol import b64, un64, read_msg, write_msg


@lru_cache(maxsize=1)
def library():
    import datachannel

    datachannel.init()
    return datachannel


class Channel:
    via_webrtc = True

    def __init__(self, offer=None):
        self.peer = library().peer(offer) if offer else library().peer()
        self.buffer = bytearray()

    async def description(self):
        while not (sdp := self.peer.sdp()):
            if self.peer.state() == "closed":
                raise ConnectionError("ICE")
            await asyncio.sleep(0.025)
        return b64(sdp)

    async def ready(self):
        while self.peer.state() == "connecting":
            await asyncio.sleep(0.025)
        if self.peer.state() != "open":
            raise ConnectionError("WebRTC")

    @classmethod
    async def call(cls, pipe, offer=None):
        conn = cls(un64(offer) if offer else None)
        try:
            sdp = await asyncio.wait_for(conn.description(), 6)
            if offer:
                await write_msg(pipe, {"answer": sdp})
                await pipe.finish()
            else:
                await write_msg(pipe, {"op": "rtc", "offer": sdp})
                reply = await read_msg(pipe, 18)
                conn.peer.connect(un64(reply["answer"]))
            await asyncio.wait_for(conn.ready(), 5)
            return conn
        except BaseException:
            conn.close()
            raise

    async def write_all(self, data):
        for off in range(0, len(data), 65536):
            while self.peer.buffered(2) > 1024 * 1024:
                if self.peer.state() != "open":
                    raise ConnectionError("closed")
                await asyncio.sleep(0.003)
            self.peer.send(data[off : off + 65536], channel=2)

    async def read(self, n):
        while not self.buffer:
            data = self.peer.recv(channel=2)
            if data:
                self.buffer.extend(data)
            elif self.peer.state() == "closed":
                raise ConnectionError("closed")
            else:
                await asyncio.sleep(0.002)
        chunk = bytes(self.buffer[:n])
        del self.buffer[:n]
        return chunk

    async def read_exact(self, n):
        result = bytearray()
        while len(result) < n:
            result.extend(await self.read(n - len(result)))
        return bytes(result)

    async def finish(self):
        end = time.monotonic() + 50
        while self.peer.buffered(2):
            if self.peer.state() == "closed" or time.monotonic() > end:
                raise ConnectionError("closed")
            await asyncio.sleep(0.003)

    def send(self):
        return self

    def recv(self):
        return self

    async def open_bi(self):
        return self

    def close(self, *args):
        if self.peer is not None:
            self.peer.close()
            self.peer = None
