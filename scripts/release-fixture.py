"""Prepare an ordinary disposable Linux Host for the Windows release check."""
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import time


def prepare(cli, output):
    user = Path(tempfile.mkdtemp(prefix="capu-fixture-"))
    private = user / ".capu"
    bins = user / ".local/bin"
    project = user / "repo"
    private.mkdir(mode=0o700)
    bins.mkdir(parents=True)
    project.mkdir()
    env = {"HOME":str(user), "XDG_CONFIG_HOME":str(user/".config"), "SHELL":"/bin/bash",
           "PATH": f"{bins}:{cli.parent}:/usr/bin:/bin", "LANG":"C.UTF-8",
           "CAPU_BROWSER_ENGINE_INSTALL":"0"}
    def git(*args):
        subprocess.run(["git","-C",project,*args],env=env,check=True)
    git("init","-q","-b","main")
    git("-c","user.name=Release check","-c","user.email=test@example.invalid",
        "commit","--allow-empty","-qm","Release fixture")
    (private/"app-state.json").write_text(json.dumps({
        "projects":[{"name":"Pairing fixture","path":str(project),"id":"p"}],"presets":[],
        "active_tabs":{},"pinned_sessions":{}}))
    agent = bins/"codex"
    agent.write_text('#!/bin/sh\ncase "$1" in --version) echo "codex-cli 1.0.0"; exit;; esac\necho release-fixture-ready\nexec /bin/cat\n')
    agent.chmod(0o755)
    (user/".bash_profile").write_text('export PATH="$HOME/.local/bin:$PATH"\n')
    with (user/"fixture.log").open("w") as log:
        proc = subprocess.Popen([cli,"serve"], cwd=project, env=env, stdin=subprocess.DEVNULL,
                                stdout=log, stderr=log, start_new_session=True)
    for _ in range(220):
        if proc.poll() is not None:
            raise RuntimeError("The fixture Host stopped before startup")
        try:
            service=json.loads((private/"host-service.json").read_text())
            if any(w["state"]=="running" for w in service["workspaces"]):
                break
        except (FileNotFoundError, ValueError):
            pass
        time.sleep(.2)
    else:
        raise TimeoutError("The fixture Host did not start")
    invitation = json.loads(subprocess.check_output([cli,"pair","--machine","--spaces","default","--json"],env=env))
    if not invitation.get("ticket"): raise RuntimeError("Invitation missing")
    output.write_text(invitation["ticket"])
    output.chmod(0o600)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]).resolve(),Path(sys.argv[2]))
