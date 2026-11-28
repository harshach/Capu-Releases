"""Observe the install started by the WSL wizard and execute the vendor binary as its ordinary user."""
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import time
import winreg

spec=importlib.util.spec_from_file_location("controller",Path(__file__).with_name("check-host-session.py"))
controller=importlib.util.module_from_spec(spec)
spec.loader.exec_module(controller)
with winreg.OpenKey(winreg.HKEY_CURRENT_USER,r"Software\Capu\Windows") as key:
    binding=json.loads(winreg.QueryValueEx(key,"LastPreparedWorkspace")[0])
assert binding["op"]=="connectWsl" and binding["managed"] and binding["user"]!="root"
with controller.Controller(Path(sys.argv[1]).parent/"capu_windows_controller.dll") as app:
    app.call(**binding)
    deadline=time.monotonic()+520
    last=None
    while time.monotonic()<deadline:
        state=app.call("onboardingRead")
        agent=next(a for a in state["agents"] if a["id"]=="claude-code")
        if agent.get("error"): raise RuntimeError(agent["error"])
        job=next((j for j in state["jobs"] if j["id"]==agent.get("jobID")),None)
        if job and job["status"]=="failed": raise RuntimeError((job.get("error"),(job.get("output") or "")[-1300:]))
        progress=(agent["status"],agent["canInstall"],job["status"] if job else None)
        if progress!=last:
            print("Claude Code",progress,flush=True)
            last=progress
        if agent.get("version") and agent["status"]=="needsLogin": break
        time.sleep(2)
    else: raise TimeoutError(f"Workspace tools did not verify the selected Claude Code install: {last}")
    assert agent["path"].startswith("/home/"+binding["user"]+"/"),agent
    result=subprocess.run(["wsl.exe","-d",binding["distro"],"-u",binding["user"],"--exec",agent["path"],"--version"],
                          check=True,capture_output=True,timeout=35)
    version=result.stdout.decode("utf-8").strip()
    assert version==agent["version"],(version,agent["version"])
    print("Windows WSL 2 installed and ran",version,"as",binding["user"],"at",agent["path"],"with state",agent["status"])
