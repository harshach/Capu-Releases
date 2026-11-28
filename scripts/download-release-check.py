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
    'arm64': '02cda4d45e7676b82763c76912aa47b1bc2d276059d817dcfe033b5176a6733c',
    'x64': 'c8feeae41172ebea412c2fc601d73f8e522537b961164e16079bbbff9f4a86c2',
}
if digest != expected[arch]:
    raise RuntimeError('This installer was not built from the merged release revision')
print(name,digest)
