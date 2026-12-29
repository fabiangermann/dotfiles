#!/usr/bin/env python3
"""Restore niri workspace order and focus after the active monitor changes."""
import json
import os
import select
import socket
import time

SOCK = os.environ["NIRI_SOCKET"]
SETTLE = 2.0  # seconds without output changes before restoring (kanshi needs a moment)


def request(req):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(SOCK)
        s.sendall((json.dumps(req) + "\n").encode())
        return json.loads(s.makefile().readline())


def outputs_of(workspaces):
    return frozenset(w["output"] for w in workspaces if w["output"])


def order_of(workspaces):
    return [w["id"] for w in sorted(workspaces, key=lambda w: w["idx"])]


def focused_of(workspaces):
    return next((w["id"] for w in workspaces if w["is_focused"]), None)


def restore(saved, focused):
    current = request("Workspaces")["Ok"]["Workspaces"]
    existing = {w["id"] for w in current}
    target = [wid for wid in saved if wid in existing]
    print(f"restoring order: {target}, focus: {focused}", flush=True)
    for index, wid in enumerate(target, start=1):
        request({"Action": {"MoveWorkspaceToIndex": {
            "index": index,
            "reference": {"Id": wid},
        }}})
    if focused in existing:
        request({"Action": {"FocusWorkspace": {"reference": {"Id": focused}}}})


def main():
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    s.sendall(b'"EventStream"\n')

    buf = b""
    saved = []
    focused = None
    last_outputs = None
    deadline = None  # set while waiting for outputs to settle

    while True:
        timeout = None if deadline is None else max(0.0, deadline - time.monotonic())
        ready, _, _ = select.select([s], [], [], timeout)

        if not ready:  # settle timer expired
            deadline = None
            if saved:
                restore(saved, focused)
            continue

        data = s.recv(65536)
        if not data:
            break
        buf += data

        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            event = json.loads(line)

            if "WorkspacesChanged" in event:
                workspaces = event["WorkspacesChanged"]["workspaces"]
                outputs = outputs_of(workspaces)

                if last_outputs is not None and outputs != last_outputs:
                    print(f"outputs changed: {sorted(outputs)}", flush=True)
                    deadline = time.monotonic() + SETTLE
                elif deadline is None and len(outputs) == 1:
                    saved = order_of(workspaces)
                    focused = focused_of(workspaces) or focused

                last_outputs = outputs

            elif "WorkspaceActivated" in event:
                ev = event["WorkspaceActivated"]
                if deadline is None and ev["focused"]:
                    focused = ev["id"]


if __name__ == "__main__":
    main()
