"""Second Wayland socket whose clients get no privileged protocol (screen capture, virtual keyboard & pointer, clipboard
managers, layer shell, session lock…), through security-context-v1. For sandboxes, see home/module/sandbox.nix.
Usage: restricted-socket SOCKET_NAME (created in $XDG_RUNTIME_DIR), runs until the compositor exits"""

import array
import os
import socket
import struct
import sys

MANAGER = "wp_security_context_manager_v1"
DISPLAY, REGISTRY, CALLBACK, CONTEXT_MANAGER, CONTEXT, LAST_CALLBACK = range(1, 7)


def string(text):
    data = text.encode() + b"\0"
    return struct.pack("=I", len(data)) + data.ljust((len(data) + 3) & ~3, b"\0")


def request(wayland, target, opcode, payload=b"", fds=()):
    message = struct.pack("=IHH", target, opcode, 8 + len(payload)) + payload
    ancillary = (
        [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))] if fds else []
    )
    wayland.sendmsg([message], ancillary)


def events(stream):
    """Yield (object, opcode, payload) until the compositor closes the connection."""
    while header := stream.read(8):
        target, opcode, size = struct.unpack("=IHH", header)
        payload = stream.read(size - 8)
        if target == DISPLAY and opcode == 0:
            sys.exit(f"Wayland error: {payload!r}")
        yield target, opcode, payload


def main():
    runtime_dir = os.environ["XDG_RUNTIME_DIR"]
    path = os.path.join(runtime_dir, sys.argv[1])
    wayland = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    wayland.connect(os.path.join(runtime_dir, os.environ["WAYLAND_DISPLAY"]))
    messages = events(wayland.makefile("rb"))

    request(wayland, DISPLAY, 1, struct.pack("=I", REGISTRY))  # get_registry
    request(wayland, DISPLAY, 0, struct.pack("=I", CALLBACK))  # sync
    manager = None
    for target, opcode, payload in messages:
        if target == REGISTRY and opcode == 0:
            name, _length = struct.unpack_from("=II", payload)
            if payload[4:].startswith(string(MANAGER)):
                manager = name
        elif target == CALLBACK:
            break
    if manager is None:
        sys.exit(f"The compositor lacks {MANAGER}")
    request(
        wayland,
        REGISTRY,
        0,
        struct.pack("=I", manager)
        + string(MANAGER)
        + struct.pack("=II", 1, CONTEXT_MANAGER),
    )

    if os.path.lexists(path):
        os.unlink(path)  # Left by a previous session
    listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    listener.bind(path)
    os.chmod(path, 0o600)
    listener.listen()
    closed, keep_open = (
        os.pipe()
    )  # The compositor stops listening once keep_open is closed (when this process ends)
    os.set_inheritable(keep_open, False)
    # create_listener, set_sandbox_engine, set_app_id, commit
    request(
        wayland,
        CONTEXT_MANAGER,
        1,
        struct.pack("=I", CONTEXT),
        (listener.fileno(), closed),
    )
    request(wayland, CONTEXT, 1, string("nixpak"))
    request(wayland, CONTEXT, 2, string("sandbox"))
    request(wayland, CONTEXT, 4)
    request(wayland, DISPLAY, 0, struct.pack("=I", LAST_CALLBACK))
    for target, _, _ in messages:
        if target == LAST_CALLBACK:
            break
    else:
        sys.exit("The compositor closed the connection")

    if notify := os.environ.get("NOTIFY_SOCKET"):
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as systemd:
            systemd.sendto(
                b"READY=1", notify.replace("@", "\0", 1) if notify[0] == "@" else notify
            )
    for _ in messages:
        pass
    os.unlink(path)


main()
