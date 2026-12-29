"""Allowlisting proxy between sandboxed browsers' vicinae-browser-link and the Vicinae server socket.

Vicinae's IPC socket has no per-client authorization: any client can call Ipc/launchApp (with
arguments), Ipc/launchCommand (script/shell commands), Ipc/fsQuery, Ipc/deeplink… Exposing it inside
a browser sandbox would let a compromised browser escape. This proxy only forwards the methods the
browser link uses, plus responses to the server's own requests (focus/close tab, bookmarks, history).

Frames are a native-endian uint32 length followed by a JSON-RPC object. Client frames are parsed
and re-serialized, so the server only ever sees exactly what was checked (no parser differentials).
Started by systemd socket activation (listening socket on fd 3).
"""

import asyncio
import json
import os
import socket
import struct
import sys

ALLOWED_METHODS = frozenset(
    {
        "Ipc/browserInit",
        "Ipc/browserTabsChanged",
        "Ipc/browserPermissionsChanged",
    }
)
MAX_FRAME = 16 * 1024 * 1024  # Tab lists are small; bound memory use per frame
HEADER = struct.Struct("=I")
UPSTREAM = os.path.join(os.environ["XDG_RUNTIME_DIR"], "vicinae", "vicinae.sock")
SD_LISTEN_FDS_START = 3


class Rejected(Exception):
    pass


def _no_duplicates(pairs):
    keys = [k for k, _ in pairs]
    if len(keys) != len(set(keys)):
        raise Rejected("duplicate JSON key")
    return dict(pairs)


def _no_constants(name):
    raise Rejected(f"non-standard JSON constant {name}")


def vet(payload: bytes) -> bytes:
    """Return the canonical re-encoding of an allowed client frame, raise Rejected otherwise."""
    try:
        msg = json.loads(
            payload.decode("utf-8"),
            object_pairs_hook=_no_duplicates,
            parse_constant=_no_constants,
        )
    except (UnicodeDecodeError, ValueError) as e:
        raise Rejected(f"invalid JSON: {e}") from None
    if not isinstance(msg, dict):
        raise Rejected("frame is not a JSON object")
    method = msg.get("method")
    if method is None:
        # Response to a server-initiated request: must carry an id and no method
        if "method" in msg or "id" not in msg:
            raise Rejected("malformed response")
    elif method not in ALLOWED_METHODS:
        raise Rejected(f"method {method!r} not allowed")
    return json.dumps(msg, ensure_ascii=True, separators=(",", ":")).encode("ascii")


async def read_frame(reader: asyncio.StreamReader) -> bytes:
    (length,) = HEADER.unpack(await reader.readexactly(HEADER.size))
    if length > MAX_FRAME:
        raise Rejected(f"frame of {length} bytes is too large")
    return await reader.readexactly(length)


async def client_to_server(reader, writer):
    while True:
        frame = vet(await read_frame(reader))
        writer.write(HEADER.pack(len(frame)) + frame)
        await writer.drain()


async def server_to_client(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()


async def handle(client_reader, client_writer):
    try:
        server_reader, server_writer = await asyncio.open_unix_connection(UPSTREAM)
    except OSError as e:
        print(f"cannot reach Vicinae at {UPSTREAM}: {e}", file=sys.stderr)
        client_writer.close()
        return
    tasks = [
        asyncio.ensure_future(client_to_server(client_reader, server_writer)),
        asyncio.ensure_future(server_to_client(server_reader, client_writer)),
    ]
    done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    for task in pending:
        task.cancel()
    await asyncio.gather(*pending, return_exceptions=True)
    for task in done:
        exc = task.exception()
        if isinstance(exc, Rejected):
            print(f"dropping browser connection: {exc}", file=sys.stderr)
    for writer in (client_writer, server_writer):
        writer.close()


async def main():
    if (
        os.environ.get("LISTEN_PID") != str(os.getpid())
        or os.environ.get("LISTEN_FDS") != "1"
    ):
        sys.exit("expected exactly one socket from systemd socket activation")
    listener = socket.socket(fileno=SD_LISTEN_FDS_START)
    server = await asyncio.start_unix_server(handle, sock=listener)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
