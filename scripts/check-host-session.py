#!/usr/bin/env python3
"""Exercise the installed Controller bridge and its saved Host connection."""

import argparse
import ctypes
import json
import os
from pathlib import Path
import uuid


class Controller:
    def __init__(self, path):
        self.directory = (
            os.add_dll_directory(str(path.parent)) if os.name == "nt" else None
        )
        self.lib = ctypes.CDLL(str(path))
        self.lib.capu_windows_open.restype = ctypes.c_void_p
        self.lib.capu_windows_call.argtypes = [
            ctypes.c_void_p,
            ctypes.c_char_p,
            ctypes.c_size_t,
        ]
        self.lib.capu_windows_call.restype = ctypes.c_void_p
        self.lib.capu_windows_free.argtypes = [ctypes.c_void_p]
        self.lib.capu_windows_close.argtypes = [ctypes.c_void_p]

    def __enter__(self):
        self.handle = self.lib.capu_windows_open()
        return self

    def __exit__(self, *_):
        self.lib.capu_windows_close(self.handle)
        if self.directory:
            self.directory.close()

    def call(self, op, **fields):
        request = json.dumps({"op": op, **fields}).encode()
        reply = self.lib.capu_windows_call(self.handle, request, len(request))
        try:
            result = json.loads(ctypes.string_at(reply))
        finally:
            self.lib.capu_windows_free(reply)
        if not result["ok"]:
            raise RuntimeError(result["message"])
        return result["data"]


def saved_connection(options):
    if options.connection:
        return json.loads(options.connection.read_text(encoding="utf-8"))
    if os.name != "nt":
        raise ValueError(
            "Supply a saved connection JSON file on a transport test fixture"
        )
    import winreg

    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Capu\Windows") as key:
        return json.loads(winreg.QueryValueEx(key, "Connection")[0])


def smoke(options):
    binding = saved_connection(options)
    if binding.get("op") not in ("connectWsl", "connectSsh", "connectMachine"):
        raise ValueError("Open a workspace from Home first")
    dll = options.library.resolve()
    sid = options.session
    with Controller(dll) as app:
        snap = app.call(**binding)
        identity = snap["macID"]
        inventory = snap["workspaceSettings"]["availableAgents"]
        print(
            f"Connected to {snap['macName']}. The Host reports {len(inventory)} agents."
        )
        if options.create_in:
            project = next(
                (
                    p
                    for p in snap["projects"]
                    if p["id"] == options.create_in and not p.get("isGroup")
                ),
                None,
            )
            if not project:
                raise ValueError("The selected project is missing from this Host")
            agent = next(
                a for a in inventory if a["id"] == options.agent and a["installed"]
            )
            preview = app.call("projectSetup", project=project["id"])
            setup = (
                {"setupSha256": "none"} if preview.get("none") else {"skipSetup": True}
            )
            new = app.call(
                "create",
                project=project["id"],
                runtime=agent["id"],
                branch="agent/windows-smoke-" + uuid.uuid4().hex[:8],
                **setup,
            )
            sid = new["sessionID"]
            print(f"Created Session {sid} in {project['name']}.")
        if sid:
            board = app.call("board", session=sid)
            if board["sessionID"] != sid:
                raise RuntimeError("The Host returned another Session's board")
            if options.expect_chat_text:
                page = app.call("conversation", session=sid)
                if page["binding"]["sessionID"] != sid or not any(
                    options.expect_chat_text in item["text"] for item in page["items"]
                ):
                    raise RuntimeError("Expected conversation text is missing")
        app.call("disconnect")
    with Controller(dll) as app:
        again = app.call(**binding)
        if again["macID"] != identity or (
            sid and not any(s["id"] == sid for s in again["sessions"])
        ):
            raise RuntimeError(
                "Reconnect returned a different Host or lost the Session"
            )
        print("Reconnect verified.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "library", type=Path, help="Installed capu_windows_controller.dll"
    )
    parser.add_argument(
        "--connection", type=Path, help="Override the Windows device's saved connection"
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--session", help="Read one existing Session and check it after reconnect"
    )
    mode.add_argument(
        "--create-in",
        metavar="PROJECT_ID",
        help="Create a new Session in this disposable project",
    )
    parser.add_argument(
        "--agent",
        default="com.openai.codex",
        help="Installed runtime ID for --create-in",
    )
    parser.add_argument(
        "--expect-chat-text", help="Check the selected Session's recorded conversation"
    )
    options = parser.parse_args()
    if options.expect_chat_text and not (options.session or options.create_in):
        parser.error("--expect-chat-text requires a Session")
    smoke(options)
