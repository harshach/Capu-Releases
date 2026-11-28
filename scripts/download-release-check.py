"""Download and checksum a staged release installer for this validation run."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys

arch = sys.argv[1] if len(sys.argv)>1 else "arm64"
name = f"Capu-0.8.72-windows-{arch}-setup.exe"
target = Path(os.environ["RUNNER_TEMP"])
repo = os.environ["GITHUB_REPOSITORY"]
tag = os.environ.get("CAPU_VERIFY_TAG","desktop-0.8.72-preview.2")
subprocess.run(["gh","release","download",tag,"-R",repo,"-p",name,"-p",name+".sha256","-D",str(target),"--clobber"],check=True)
asset=target/name
with asset.open("rb") as f:
    digest=hashlib.file_digest(f,"sha256").hexdigest()
if (target/(name+".sha256")).read_text().strip()!=digest+"  "+name: raise RuntimeError("Installer checksum mismatch")
expected = {
    'arm64': '8a035e929a46b74bbce7117dae68aa24c342ffa70da438085154325907e435db',
    'x64': '4bbc5d1ebe8dfce4ca3e22e5b98f38e71d942ed7a2387d96abc42996befd5216',
}
if digest != expected[arch]:
    raise RuntimeError('This installer was not built from the merged release revision')
print(name,digest)
