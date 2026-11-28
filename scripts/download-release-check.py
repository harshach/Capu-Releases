from pathlib import Path
import hashlib
import os
import subprocess

root=Path(os.environ["RUNNER_TEMP"])
receipt="8618b32ebf6c-arm64.sha256"
name="Capu-0.8.70-windows-arm64-setup.exe"
subprocess.run(["gh","release","download","windows-0.8.70-workspace-validation","-R",os.environ["GITHUB_REPOSITORY"],"--pattern",name,"--pattern",receipt,"--dir",str(root)],check=True)
with (root/name).open("rb") as stream:
    digest=hashlib.file_digest(stream,"sha256").hexdigest()
assert (root/receipt).read_text().strip()==digest+"  "+name
print(f"{name} SHA256 {digest}")
