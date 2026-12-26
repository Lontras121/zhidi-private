"""Package the installed application, never a Windows user's device configuration."""

import hashlib
import sys
import zipfile
from pathlib import Path


def pack(root, output):
    files = [root / s for s in ("直递.exe", "安装与使用.html", "开源组件许可.txt")]
    for file in sorted((root / "runtime").rglob("*")):
        if file.is_file() and file.suffix != ".pyc":
            if file.is_symlink() or not file.resolve().is_relative_to(root):
                raise ValueError(file)
            if file.name in ("devices.json", "devices.tmp") or file.suffix in (".part", ".pfx", ".ipa"):
                raise ValueError("Private material in runtime")
            files.append(file)
    names = {"直递/" + f.relative_to(root).as_posix(): f for f in files}
    with zipfile.ZipFile(output, "x", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for name, file in names.items():
            archive.write(file, name)
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() or set(archive.namelist()) != set(names):
            raise ValueError("Archive validation failed")
        for name, file in names.items():
            if archive.read(name) != file.read_bytes():
                raise ValueError(name)
    print(output.stat().st_size, len(names), hashlib.sha256(output.read_bytes()).hexdigest())


if __name__ == "__main__":
    pack(Path(sys.argv[1]).resolve(), Path(sys.argv[2]))
