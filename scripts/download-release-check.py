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
tag = os.environ.get("CAPU_VERIFY_TAG","windows-0.8.72-workspace-validation")
subprocess.run(["gh","release","download",tag,"-R",repo,"-p",name,"-p",name+".sha256","-D",str(target),"--clobber"],check=True)
asset=target/name
with asset.open("rb") as f:
    digest=hashlib.file_digest(f,"sha256").hexdigest()
if (target/(name+".sha256")).read_text().strip()!=digest+"  "+name: raise RuntimeError("Installer checksum mismatch")
expected = {
    'arm64': 'b449b72261778bf84e432b6843cf31c55bd34b4c8d083433ad9ffe1b4e0524e5',
    'x64': 'd575f3e00dbaa0a15e31cb0d096364fec2b4a772b989c6fcc8de34b8245b27dd',
}
if digest != expected[arch]:
    raise RuntimeError('This installer was not built from the merged release revision')
print(name,digest)
