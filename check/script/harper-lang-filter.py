"""Check which documents harper-ls reports on when run behind harper-lang-filter."""

import json
import subprocess

BAD = "This is an test with a mispeled word.\n"
ENGLISH = {
    "file:///t/plain.md": BAD,
    "file:///t/file.en.md": BAD,
    "file:///t/file.en-GB.md": BAD,
    "file:///t/notes.old.md": BAD,
    "file:///t/site.fr/README.md": BAD,
    "file:///t/en.md": f"---\ntitle: é\nlang: en-GB\n---\n\n{BAD}",
    "file:///t/override.fr.md": f"---\nlang: en\n---\n\n{BAD}",
    "file:///t/nested.md": f"---\nparams:\n  lang: fr\n---\n\n{BAD}",
    "file:///t/comment-en.md": f"<!-- LTeX: language=en-GB -->\n\n{BAD}",
    "file:///t/comment-other.md": f"<!-- languages: fr, no language -->\n\n{BAD}",
    "file:///t/prose.md": f"Set language=fr here.\n\n{BAD}",
    "file:///t/fence.md": f"```html\n<!-- language=fr -->\n```\n\n{BAD}",
    "file:///t/code.md": f"Write `<!-- language=fr -->` here.\n\n{BAD}",
    "file:///t/body.md": f"{BAD}\n---\n\nlang: fr\n\n---\n",
}
FOREIGN = {
    "file:///t/file.fr.md": BAD,
    "file:///t/file.pt-BR.md": BAD,
    "file:///t/file.zh_Hans.markdown": BAD,
    "file:///t/a%20file.FR.md": BAD,
    "file:///t/lang.md": f"---\ntitle: é\nlang: fr\n---\n\n{BAD}",
    "file:///t/language.md": f'---\nlanguage: "fr-FR" # French\n---\n\n{BAD}',
    "file:///t/crlf.md": f"---\r\nlang: fr\r\n---\r\n\r\n{BAD}",
    "file:///t/list.md": f"---\nlang: [fr, en]\n---\n\n{BAD}",
    "file:///t/toml.md": f"+++\nlanguage = 'de'\n+++\n\n{BAD}",
    "file:///t/comment.md": f"<!-- LTeX: language=fr-FR -->\n\n{BAD}",
    "file:///t/comment-spaces.md": f"{BAD}\n<!--\n  Language \t:\t fr\n-->\n",
    "file:///t/comment-second.md": f"<!-- language=en -->\n\n{BAD}\n<!-- language=de -->\n",
    "file:///t/comment-link.md": f"[comment]: <> (LTeX: language=fr)\n\n{BAD}",
    "file:///t/comment-slashes.md": f"[//]: # (language: fr)\n\n{BAD}",
    "file:///t/comment-after-code.md": f"```\ncode\n```\n\n<!-- language=fr -->\n\n{BAD}",
    "file:///t/comment-override.en.md": f"---\nlang: en\n---\n\n<!-- language: fr -->\n\n{BAD}",
    "file:///t/override.en.md": f"---\nlang: fr\n---\n\n{BAD}",
}

server = subprocess.Popen(
    ["harper-lang-filter", "harper-ls", "--stdio"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
)


def send(method, params, **extra):
    message = {"jsonrpc": "2.0", "method": method, "params": params, **extra}
    body = json.dumps(message, ensure_ascii=False).encode()
    server.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    server.stdin.flush()


def receive(wanted):
    """Return the first message satisfying `wanted`, answering server requests."""
    while True:
        length = 0
        while line := server.stdout.readline().strip():
            name, _, value = line.partition(b":")
            if name.lower() == b"content-length":
                length = int(value)
        assert length, "harper-ls closed its output"
        message = json.loads(server.stdout.read(length))
        if "method" in message and "id" in message:
            config = message["method"] == "workspace/configuration"
            reply = {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": [{"harper-ls": {}}] if config else None,
            }
            body = json.dumps(reply).encode()
            server.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
            server.stdin.flush()
        elif wanted(message):
            return message


def diagnostics(uri):
    message = receive(
        lambda m: (
            m.get("method") == "textDocument/publishDiagnostics"
            and m["params"]["uri"] == uri
        )
    )
    return message["params"]["diagnostics"]


def open_document(uri, text, language="markdown"):
    document = {"uri": uri, "languageId": language, "version": 1, "text": text}
    send("textDocument/didOpen", {"textDocument": document})
    return diagnostics(uri)


def change_document(uri, text):
    send(
        "textDocument/didChange",
        {
            "textDocument": {"uri": uri, "version": 2},
            "contentChanges": [{"text": text}],
        },
    )
    return diagnostics(uri)


send("initialize", {"processId": None, "rootUri": None, "capabilities": {}}, id=1)
receive(lambda m: m.get("id") == 1)
send("initialized", {})

for uri, text in ENGLISH.items():
    assert open_document(uri, text), f"{uri} must be checked"
for uri, text in FOREIGN.items():
    assert not open_document(uri, text), f"{uri} must be ignored"
assert open_document("file:///t/file.fr.txt", BAD, "plaintext"), (
    "Only Markdown is filtered"
)

# Marking and unmarking an open document applies immediately
live = "file:///t/plain.md"
assert not change_document(live, f"---\nlang: fr\n---\n\n{BAD}"), "Marked while open"
# Positions past the end of the blanked text must not crash the server
position = {"line": 4, "character": 3}
send(
    "textDocument/codeAction",
    {
        "textDocument": {"uri": live},
        "range": {"start": position, "end": position},
        "context": {"diagnostics": []},
    },
    id=2,
)
assert not receive(lambda m: m.get("id") == 2).get("result"), "No action if ignored"
assert change_document(live, BAD), "Unmarked while open"

send("shutdown", None, id=3)
receive(lambda m: m.get("id") == 3)
send("exit", None)
server.stdin.close()
assert server.wait(timeout=10) == 0, "Clean exit"
print(f"{len(ENGLISH)} checked and {len(FOREIGN)} ignored documents, as expected")
