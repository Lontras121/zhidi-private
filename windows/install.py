"""Temporary LAN download of the verified IPA. No directory or arbitrary path access."""

import asyncio
import hashlib
import ipaddress
import secrets
from pathlib import Path

from protocol import TransferError, qr

NAME = "直递-iPhone与iPad.ipa"
SHA256 = "2e136421e253e96049c150cca44b0b0e7f538d0f314e8f487a4ccb108cb66686"
NETWORKS = tuple(map(ipaddress.ip_network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))


def valid_network(interface):
    net = ipaddress.ip_interface(interface)
    if not any(net.ip in local and net.network.subnet_of(local) for local in NETWORKS):
        raise TransferError("请连接手机所在的 Wi-Fi 后重试")
    return net


def load_package(folder):
    file = Path(folder) / NAME
    if not file.is_file() or file.is_symlink() or file.stat().st_size > 32 * 1024**2:
        raise TransferError("请把直递的 IPA 放回系统下载文件夹")
    body = file.read_bytes()
    if hashlib.sha256(body).hexdigest() != SHA256:
        raise TransferError("安装包与已验证版本不一致，未开启下载")
    return body


async def respond(reader, writer, net, path, body):
    try:
        peer = ipaddress.ip_address(writer.get_extra_info("peername")[0])
        if peer not in net.network:
            return
        request = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 4)
        line = request.split(b"\r\n", 1)[0].split()
        if len(line) != 3 or line[0] not in (b"GET", b"HEAD") or line[1] != path:
            writer.write(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        else:
            writer.write(
                b"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
                b"Content-Disposition: attachment; filename=Zhidi.ipa\r\nCache-Control: no-store\r\n"
                b"Connection: close\r\nContent-Length: " + str(len(body)).encode() + b"\r\n\r\n"
            )
            if line[0] == b"GET":
                writer.write(body)
        await asyncio.wait_for(writer.drain(), 40)
    except (OSError, ValueError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
        pass
    finally:
        writer.close()


async def share(folder, interface, emit):
    net = valid_network(interface)
    body = await asyncio.to_thread(load_package, folder)
    path = "/" + secrets.token_urlsafe(24) + "/Zhidi.ipa"

    async def serve(reader, writer):
        await respond(reader, writer, net, path.encode(), body)

    server = await asyncio.start_server(serve, str(net.ip), 0, limit=8192)
    async with server:
        port = server.sockets[0].getsockname()[1]
        link = f"http://{net.ip}:{port}{path}"
        emit(dict(evt="installer", qr=qr(link)))
        await asyncio.sleep(600)
        emit(dict(evt="installer", expired=True))
