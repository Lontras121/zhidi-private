"""Exercise the production Kotlin wire code against Windows using two temporary profiles."""

import asyncio
import hashlib
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "windows"))
from transport import Node


async def roundtrip(friend, host):
    with tempfile.TemporaryDirectory(prefix="zd-kotlin-") as tmp:
        folder=Path(tmp)
        requests=[]
        def emit(e):
            if e["evt"]=="request":
                requests.append(e["kind"])
                pc.requests.decide(e["request"], True)
        pc=Node(folder/"pc",folder/"inbox",emit,name="PC QA")
        await pc.start()
        if friend:
            await pc.request(dict(cmd="account",name="桌面测试"))
        src=folder/"安卓样本.bin"
        src.write_bytes(os.urandom(8*1024**2+121))
        args=[os.environ["TEST_JAVA"], "-Dfile.encoding=UTF-8","-cp",os.environ["TEST_CP"],
              "com.lontras.zhidi.test.AndroidPeerKt",str(folder)]
        if friend:args.append("friend")
        if host:args.append("host")
        proc=await asyncio.create_subprocess_exec(*args,stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,
                                                 stderr=asyncio.subprocess.PIPE)
        async def receive(prefix):
            while True:
                line=(await asyncio.wait_for(proc.stdout.readline(),85)).decode("utf8",errors="replace").strip()
                if not line:raise RuntimeError("Kotlin peer exited")
                if line.startswith(prefix):return line[len(prefix):]
        try:
            if host:await pc.pair(await receive("INVITE "),friend)
            else:
                proc.stdin.write((pc.invite(friend)+"\n").encode())
                await proc.stdin.drain()
            await receive("READY")
            await receive("SENT")
            assert (pc.dest/src.name).read_bytes()==src.read_bytes()
            other=next(iter(pc.peers.values()))
            assert bool(other.get("contact"))==friend
            data=os.urandom(5*1024**2+113)
            out=folder/"pc"/"返回样本.bin"
            out.write_bytes(data)
            (folder/out.name).write_bytes(data[:245777])
            await pc.send_file(other,out)
            await receive("RECEIVED")
            assert (folder/out.name).read_bytes()==data
            assert await asyncio.wait_for(proc.wait(),15)==0
            assert ("file" in requests)==friend
            print("PASS", "friend" if friend else "own", "Android host" if host else "PC host",
                  "8MiB out, 5MiB resumed return, byte for byte",flush=True)
        finally:
            if proc.returncode is None:
                proc.terminate()
                await proc.wait()
            err=(await proc.stderr.read()).decode("utf8",errors="ignore")
            for line in err.splitlines():
                if ("Exception" in line or "at com.lontras" in line) and "zhidi:" not in line:
                    print(line[:170])
            await pc.shutdown()


async def main():
    for f,h in [(False,False),(True,True),(True,False),(False,True)]:
        await roundtrip(f,h)


asyncio.run(main())
