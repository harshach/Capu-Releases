"""Report which packaged diagnostic stream contains JSON on a disposable Windows runner."""
import base64
import ctypes
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import subprocess
import sys

dll = ctypes.WinDLL("kernel32", use_last_error=True)
def api(name, result, args):
    fn = getattr(dll, name)
    fn.restype, fn.argtypes = result, args
    return fn

p = ctypes.c_void_p
module = api("LoadLibraryExW", p, [w.LPCWSTR, p, w.DWORD])(str(Path(sys.argv[1]).resolve()), None, 2)
entry = api("FindResourceW", p, [p, p, p])(module, 201, 10)
length = api("SizeofResource", w.DWORD, [p, p])(module, entry)
data = api("LoadResource", p, [p, p])(module, entry)
ptr = api("LockResource", p, [p])(data)
if not ptr or not length:
    raise ctypes.WinError(ctypes.get_last_error())
source = ctypes.string_at(ptr,length).decode("utf-8-sig")
encoded = base64.b64encode(source.encode("utf-16-le")).decode("ascii")
system = Path(os.environ['SystemRoot'], 'System32')
shell = system/'WindowsPowerShell'/'v1.0'/'powershell.exe'
args = [shell, '-NoProfile', '-NonInteractive', '-NoLogo', '-EncodedCommand', encoded]
res = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=65, creationflags=subprocess.CREATE_NO_WINDOW)
print("Probe exit:",res.returncode)
print("stdout:",repr(res.stdout[:1800]),"stderr:",repr(res.stderr[:1800]))
try:
    state = json.loads(res.stdout)
    print("JSON state:",state.get("state"))
except (ValueError,UnicodeError) as e:
    print("stdout JSON:",str(e))
def check(cmd):
    try:
        proc = subprocess.run(cmd,stdin=subprocess.DEVNULL,capture_output=True,timeout=15,creationflags=subprocess.CREATE_NO_WINDOW)
        buf = proc.stdout+proc.stderr
        msg = buf.decode('utf-16-le' if b'\x00' in buf[:80] else 'utf-8','replace').lstrip('\ufeff').strip()
        print(cmd[-1],"exit",proc.returncode,"output",repr(msg[:800].encode('ascii','backslashreplace').decode('ascii')))
    except (OSError,subprocess.TimeoutExpired) as e:
        print(type(e).__name__,str(e))
for cmd in [['--version'],['--status'],['--list','--verbose']]:
    check([system/'wsl.exe',*cmd])
