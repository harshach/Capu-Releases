"""Install Claude through the shipped onboarding API on the disposable Windows runner's WSL Host."""
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import time
import uuid
import winreg

spec = importlib.util.spec_from_file_location("controller", Path(__file__).with_name("check-host-session.py"))
controller = importlib.util.module_from_spec(spec)
spec.loader.exec_module(controller)
with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Capu\Windows") as key:
    binding = json.loads(winreg.QueryValueEx(key, "LastPreparedWorkspace")[0])
assert binding["op"] == "connectWsl" and binding["managed"] and binding["user"] != "root"
with controller.Controller(Path(sys.argv[1]).parent/"capu_windows_controller.dll") as app:
    app.call(**binding)
    read = lambda: app.call("onboardingRead")
    def action(state, verb, **fields):
        return app.call("onboardingAction", body={"action":verb, "expectedRevision":state["revision"],
                        "operationID":str(uuid.uuid4()), **fields})
    def scan():
        state = action(read(), "scan")
        deadline = time.monotonic() + 100
        while state.get("scanning"):
            if time.monotonic() > deadline: raise TimeoutError("Workspace tool scan did not finish")
            time.sleep(.5)
            state = read()
        return state
    def claude(state):
        return next(a for a in state["agents"] if a["id"]=="claude-code")
    state=scan()
    assert claude(state)["status"]=="missing", claude(state)
    state=action(state, "installAgent", agentID="claude-code")
    ident=claude(state).get("jobID") or state["jobs"][-1]["id"]
    deadline=time.monotonic()+540
    while True:
        job=next(j for j in state["jobs"] if j["id"]==ident)
        if job["status"]!="running": break
        if time.monotonic()>deadline: raise TimeoutError("The selected WSL Claude Code install timed out")
        time.sleep(2)
        state=read()
    assert job["status"]=="succeeded", (job["status"], (job.get("output") or "")[-1400:])
    state=scan()
    agent=claude(state)
    assert agent["status"]=="needsLogin" and agent["version"] and agent["path"].startswith("/home/"+binding["user"]+"/"), agent
    assert not any(j.get("kind") in {"signInGitHub","signInAgent"} for j in state["jobs"])
    result=subprocess.run(["wsl.exe","-d",binding["distro"],"-u",binding["user"],"--exec",agent["path"],"--version"],
                          check=True,capture_output=True,timeout=30)
    version=result.stdout.decode("utf-8").strip()
    assert version==agent["version"],(version,agent["version"])
    print("Windows WSL 2 installed and ran",version,"as",binding["user"],"at",agent["path"],"with state",agent["status"])
