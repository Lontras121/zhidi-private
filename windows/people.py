"""User-owned identities. Device links and invitations never contain an account seed."""

import asyncio
import hashlib
import secrets
import unicodedata

import iroh

from protocol import TransferError, b64, protect, un64

FRIEND = "zhidi:f1:"
RECOVERY = "ZD1-"


def nickname(value):
    name = str(value).strip()
    if not 1 <= len(name) <= 24 or any(unicodedata.category(c).startswith("C") for c in name):
        raise TransferError("昵称需为 1 至 24 个可见字符")
    return name


def proof(role, token, host, device, name):
    return "\n".join(("zhidi/contact/1", role, token, host, device, name)).encode()


def verify(card, role, token, host, device):
    try:
        name = nickname(card["name"])
        public = iroh.EndpointId.from_string(card["id"])
        public.verify(proof(role, token, host, device, name), iroh.Signature.from_bytes(un64(card["sig"])))
        return {"id": str(public), "name": name}
    except Exception as exc:
        raise TransferError("无法验证对方账号，请重新邀请") from exc


class Account:
    def __init__(self, name, seed):
        self.name = nickname(name)
        self.key = iroh.SecretKey.from_bytes(seed)
        self.id = str(self.key.public())

    @staticmethod
    def create(name, recovery=""):
        if not recovery:
            return Account(name, iroh.SecretKey.generate().to_bytes())
        try:
            raw = un64(recovery[len(RECOVERY):])
            if not recovery.startswith(RECOVERY) or len(raw) != 36 or hashlib.sha256(raw[:32]).digest()[:4] != raw[32:]:
                raise ValueError()
        except Exception as exc:
            raise TransferError("恢复码格式有误，请核对原设备上的恢复码") from exc
        return Account(name, raw[:32])

    @staticmethod
    def load(record):
        if record:
            return Account(record["name"], protect(un64(record["sealed"]), True))

    def stored(self):
        return {"name": self.name, "sealed": b64(protect(self.key.to_bytes()))}

    def recovery(self):
        seed = self.key.to_bytes()
        return RECOVERY + b64(seed + hashlib.sha256(seed).digest()[:4])

    def card(self, role, token, host, device):
        sig = self.key.sign(proof(role, token, host, device, self.name))
        return {"id": self.id, "name": self.name, "sig": b64(sig.to_bytes())}


class Requests:
    def __init__(self, emit):
        self.emit = emit
        self.waiters = {}

    async def approve(self, card, name=None, size=0):
        if len(self.waiters) >= 3:
            raise TransferError("接收端忙，请稍后再试")
        number = secrets.token_hex(12)
        decision = asyncio.get_running_loop().create_future()
        self.waiters[number] = decision
        self.emit(dict(evt="request", request=number, account=card["name"], accountId=card["id"],
                       kind="file" if name else "friend", name=name or "", size=size))
        try:
            if not await asyncio.wait_for(decision, 35):
                raise TransferError("对方已拒绝请求")
        except asyncio.TimeoutError as exc:
            raise TransferError("等待对方确认超时") from exc
        finally:
            self.waiters.pop(number, None)
            self.emit(dict(evt="dismissRequest", request=number))

    def decide(self, number, accepted):
        future = self.waiters.get(number)
        if future and not future.done():
            future.set_result(accepted is True)
