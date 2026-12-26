"""Materialize pinned Windows dependencies. The installed app stores no pairing state here."""

from pathlib import Path
from urllib.request import urlopen
from zipfile import ZipFile
from io import BytesIO
import hashlib
import json
import sys

PYTHON = (
    "https://www.python.org/ftp/python/3.13.12/python-3.13.12-embed-amd64.zip",
    "76f238f606250c87c6beac75dccd35ee99070a13490555936abb6cb64ecce3d0",
)
WHEELS = {
    "datachannel": ("0.5.0", "5ccc98725f2c7f2527d76779cd95d35c9535006fea085ad11ea12d257579683c"),
    "ifaddr": ("0.2.0", "085e0305cfe6f16ab12d72e2024030f5d52674afad6911bb1eee207177b8a748"),
    "zeroconf": ("0.154.1", "caa5468c0ba1b3841efe70ef62a0ef37a8dff9400b7a74d210d021afd031e881"),
    "iroh": ("2.0.0", "91c3bd322c344b1b348243749bbee4345cbd1c34d8638936647774b10bc80fe2"),
    "segno": ("1.6.6", "28c7d081ed0cf935e0411293a465efd4d500704072cdb039778a2ab8736190c7"),
    "pycryptodomex": ("3.24.2", "6e912e3a21061bf8f4ce89223cb46f5e98a6b32420d08d770605891a2be266c6"),
}


def extract(url, digest, folder):
    with urlopen(url, timeout=90) as r:
        archive = r.read()
    if hashlib.sha256(archive).hexdigest() != digest:
        raise ValueError("Dependency checksum mismatch")
    with ZipFile(BytesIO(archive)) as package:
        for entry in package.namelist():
            if "/SelfTest/" in entry or entry.endswith(".pyi"):
                continue
            if not (folder / entry).resolve().is_relative_to(folder):
                raise ValueError("Unexpected dependency path")
            if ".data/platlib/" in entry and entry.endswith(".dll"):
                (folder / Path(entry).name).write_bytes(package.read(entry))
            else:
                package.extract(entry, folder)


if __name__ == "__main__":
    dest = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "build" / "app").resolve()
    runtime = dest / "runtime"
    runtime.mkdir(parents=True, exist_ok=True)
    extract(*PYTHON, runtime)
    for name, (version, sha) in WHEELS.items():
        with urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=30) as r:
            url = next(i["url"] for i in json.load(r)["urls"] if i["digests"]["sha256"] == sha)
        extract(url, sha, runtime)
