from pathlib import Path
import hashlib
import os
import sys
import tempfile
from urllib.request import urlopen

base="https://github.com/harshach/Capu-Releases/releases/download/v0.8.71/"
name="Capu-0.8.71-windows-arm64-setup.exe"
sums=urlopen(base+"SHA256SUMS", timeout=60).read().decode("utf-8").splitlines()
expected,= (line.split("  ",1)[0] for line in sums if line.endswith("  "+name))
path=Path(os.environ["RUNNER_TEMP"])/name
h=hashlib.sha256()
with urlopen(base+name, timeout=120) as response, path.open("wb") as out:
    while chunk:=response.read(1024*1024):
        h.update(chunk)
        out.write(chunk)
if expected!=h.hexdigest(): raise RuntimeError("Release checksum mismatch")
print(f"{path.name} SHA256 {h.hexdigest()}")
