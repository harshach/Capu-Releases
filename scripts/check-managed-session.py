"""Create and reopen a local Session on the disposable WSL machine prepared by the graphical wizard."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import uuid
import winreg

tools = Path(__file__).parent
mod = importlib.util.spec_from_file_location("installed",tools/"check-host-session.py")
installed = importlib.util.module_from_spec(mod)
mod.loader.exec_module(installed)
dll = Path(sys.argv[1]).parent/"capu_windows_controller.dll"
with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Capu\Windows") as key:
    binding = json.loads(winreg.QueryValueEx(key,"LastPreparedWorkspace")[0])
assert binding["op"]=="connectWsl" and binding["managed"] and binding["distro"]=="Capu" and binding["user"]!="root"
script = """set -eu
test "$(id -u)" != 0
gh --version | head -1
test "$HOME" = "/home/capu"
mkdir -p "$HOME/.local/bin" "$HOME/capu-release-check"
cd "$HOME/capu-release-check"
git init -qb main
git -c user.name='Capu check' -c user.email='capu@example.invalid' commit -qm 'Test repository' --allow-empty
cat > "$HOME/.local/bin/codex" <<'AGENT'
#!/bin/sh
case "$1" in --version) echo "codex-cli 1.0.0"; exit;; esac
echo local-release-ready
exec /bin/cat
AGENT
chmod 755 "$HOME/.local/bin/codex"
"""
subprocess.run(["wsl.exe","--distribution",binding["distro"],"--user",binding["user"],"--cd","/","--exec","/bin/sh","-s"],input=script.encode(),check=True)
with installed.Controller(dll) as app:
    snap=app.call(**binding)
    identity=snap["macID"]
    path="/home/capu/capu-release-check"
    app.call("addProject",path=path)
    end=time.monotonic()+85
    while time.monotonic()<end:
        snap=app.call("bootstrap")
        project=next((p for p in snap["projects"] if p.get("path")==path),None)
        agent=next((a for a in snap["workspaceSettings"]["availableAgents"] if a.get("command")=="codex" and a.get("installed")),None)
        if project and agent:break
        time.sleep(1)
    else:raise RuntimeError("The Linux Host did not report the registered test repository and installed agent")
    sid=app.call("create",project=project["id"],runtime=agent["id"],branch="agent/wsl-check-"+uuid.uuid4().hex[:8],skipSetup=True)["sessionID"]
    assert app.call("board",session=sid)["sessionID"]==sid
with installed.Controller(dll) as app:
    snap=app.call(**binding)
    assert snap["macID"]==identity
    for _ in range(60):
        session=next((s for s in snap["sessions"] if s["id"]==sid),None)
        if session and session.get("title"):
            break
        time.sleep(1)
        snap=app.call("bootstrap")
    else: raise RuntimeError("The created session was absent after reconnect")
    if os.environ.get("GITHUB_ENV"):
        with open(os.environ["GITHUB_ENV"],"a",encoding="utf-8") as env:
            env.write("CAPU_TEST_SESSION_TITLE="+" ".join(session["title"].splitlines())+"\n")
print("The installed Windows Controller created a local WSL 2 Session and reopened it after reconnecting.")
