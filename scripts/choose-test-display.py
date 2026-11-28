"""Select a supported wide desktop for screenshots on the disposable Windows runner."""
import ctypes
from ctypes import wintypes
import struct

user = ctypes.WinDLL("user32", use_last_error=True)
user.SetProcessDPIAware()
enum = user.EnumDisplaySettingsW
enum.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, ctypes.c_void_p]
enum.restype = wintypes.BOOL
change = user.ChangeDisplaySettingsW
change.argtypes = [ctypes.c_void_p, wintypes.DWORD]
change.restype = wintypes.LONG

def mode(i):
    record = ctypes.create_string_buffer(220)
    struct.pack_into("<H", record, 68, len(record))
    if enum(None, i, record):
        return record

def size(record):
    return struct.unpack_from("<II", record, 172)

current = mode(0xffffffff)
if current is None:
    raise RuntimeError("Windows did not expose its desktop display mode")
print("Original physical desktop:", size(current))
choices = {}
i = 0
while (record := mode(i)) is not None:
    width, height = size(record)
    if width >= 1500 and height >= 960:
        choices[(width, height)] = record
    i += 1
if choices:
    dimensions = min(choices, key=lambda item: abs(item[0]-1920)+abs(item[1]-1080))
    candidate = choices[dimensions]
    struct.pack_into("<I", candidate, 72, 0x180000)
    print("Display resize result:", change(candidate, 0))
print("Effective physical desktop:", size(mode(0xffffffff)))
