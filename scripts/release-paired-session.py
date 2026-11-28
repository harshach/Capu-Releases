"""Exercise the installed Windows Controller against the Linux machine paired in Home."""
import ctypes
import json
import os
from pathlib import Path
import sys
import time
import uuid
import winreg

def registry(name):
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows") as key:
        return winreg.QueryValueEx(key,name)[0]

directory=Path(registry("InstallLocation"))/registry("BuildFolder")
with os.add_dll_directory(str(directory)) as search:
    library=ctypes.CDLL(str(directory/"capu_windows_controller.dll"))
    library.capu_windows_open.restype=ctypes.c_void_p
    library.capu_windows_call.argtypes=[ctypes.c_void_p,ctypes.c_char_p,ctypes.c_size_t]
    library.capu_windows_call.restype=ctypes.c_void_p
    library.capu_windows_close.argtypes=[ctypes.c_void_p]
    library.capu_windows_free.argtypes=[ctypes.c_void_p]
    def request(handle,op,**fields):
        body=json.dumps({"op":op,**fields}).encode()
        ptr=library.capu_windows_call(handle,body,len(body))
        if not ptr: raise RuntimeError("No Controller response")
        try: result=json.loads(ctypes.string_at(ptr))
        finally: library.capu_windows_free(ptr)
        if not result.get("ok"): raise RuntimeError(op+" failed: "+result.get("message",""))
        return result["data"]
    handle=library.capu_windows_open()
    try:
        deadline=time.monotonic()+135
        while True:
            machines=request(handle,"machines")
            if machines: break
            if time.monotonic()>=deadline: raise TimeoutError("Home did not save the paired Linux machine")
            time.sleep(1)
        machine,=machines
        space=next(s for s in machine["workspaces"] if s["id"]=="default")
        name=machine["machine"]["name"]+" · "+space["name"]
        cfg={"machine":machine["machine"]["id"],"workspace":space["id"]}
        boot=request(handle,"connectMachine",**cfg)
        assert boot["projects"][0]["name"]=="Pairing fixture"
        agent=next(a for a in boot["workspaceSettings"]["availableAgents"] if a["command"]=="codex" and a["installed"])
        sid=request(handle,"create",project="p",runtime=agent["id"],branch="agent/release-"+uuid.uuid4().hex[:8],skipSetup=True)["sessionID"]
        assert request(handle,"board",session=sid)["sessionID"]==sid
    finally: library.capu_windows_close(handle)
    handle=library.capu_windows_open()
    try:
        boot=request(handle,"connectMachine",**cfg)
        assert any(s["id"]==sid for s in boot["sessions"])
    finally: library.capu_windows_close(handle)
    Path(sys.argv[1]).write_text(name, encoding="utf-8")
    print("The installed Windows Controller created a session on the Linux Host, read its board, and found it again after reconnecting.")
