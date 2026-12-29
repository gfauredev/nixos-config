"""Hide non-English Markdown documents from Harper, an English-only checker.

Usage: harper-lang-filter harper-ls --stdio

Sits on the language server's stdin only (its stdout is inherited untouched)
and blanks the text of Markdown documents whose language is not English, so
that no diagnostics are published for them. The language comes from, in order:
- a comment anywhere setting a non-English `language`, such as LTeX's magic
  comments: <!-- LTeX: language=fr-FR -->, [comment]: <> (language: fr)
- a `lang` or `language` key in the YAML (---) or TOML (+++) front matter
- an ISO 639-1 code before the extension: file.fr.md, file.pt-BR.md
Unmarked documents are considered English.
"""

import json
import os
import re
import subprocess
import sys
from urllib.parse import unquote

# Known codes only, so that notes.old.md or config.js.md are still checked
ISO_639_1 = {
    "aa",
    "ab",
    "ae",
    "af",
    "ak",
    "am",
    "an",
    "ar",
    "as",
    "av",
    "ay",
    "az",
    "ba",
    "be",
    "bg",
    "bh",
    "bi",
    "bm",
    "bn",
    "bo",
    "br",
    "bs",
    "ca",
    "ce",
    "ch",
    "co",
    "cr",
    "cs",
    "cu",
    "cv",
    "cy",
    "da",
    "de",
    "dv",
    "dz",
    "ee",
    "el",
    "en",
    "eo",
    "es",
    "et",
    "eu",
    "fa",
    "ff",
    "fi",
    "fj",
    "fo",
    "fr",
    "fy",
    "ga",
    "gd",
    "gl",
    "gn",
    "gu",
    "gv",
    "ha",
    "he",
    "hi",
    "ho",
    "hr",
    "ht",
    "hu",
    "hy",
    "hz",
    "ia",
    "id",
    "ie",
    "ig",
    "ii",
    "ik",
    "io",
    "is",
    "it",
    "iu",
    "ja",
    "jv",
    "ka",
    "kg",
    "ki",
    "kj",
    "kk",
    "kl",
    "km",
    "kn",
    "ko",
    "kr",
    "ks",
    "ku",
    "kv",
    "kw",
    "ky",
    "la",
    "lb",
    "lg",
    "li",
    "ln",
    "lo",
    "lt",
    "lu",
    "lv",
    "mg",
    "mh",
    "mi",
    "mk",
    "ml",
    "mn",
    "mr",
    "ms",
    "mt",
    "my",
    "na",
    "nb",
    "nd",
    "ne",
    "ng",
    "nl",
    "nn",
    "no",
    "nr",
    "nv",
    "ny",
    "oc",
    "oj",
    "om",
    "or",
    "os",
    "pa",
    "pi",
    "pl",
    "ps",
    "pt",
    "qu",
    "rm",
    "rn",
    "ro",
    "ru",
    "rw",
    "sa",
    "sc",
    "sd",
    "se",
    "sg",
    "si",
    "sk",
    "sl",
    "sm",
    "sn",
    "so",
    "sq",
    "sr",
    "ss",
    "st",
    "su",
    "sv",
    "sw",
    "ta",
    "te",
    "tg",
    "th",
    "ti",
    "tk",
    "tl",
    "tn",
    "to",
    "tr",
    "ts",
    "tt",
    "tw",
    "ty",
    "ug",
    "uk",
    "ur",
    "uz",
    "ve",
    "vi",
    "vo",
    "wa",
    "wo",
    "xh",
    "yi",
    "yo",
    "za",
    "zh",
    "zu",
}
FILE_LANG = re.compile(r"\.([a-z]{2})(?:[-_][a-z0-9]+)*\.[a-z]+$", re.IGNORECASE)
FRONT_MATTER = re.compile(
    r"\ufeff?(---|\+\+\+)[ \t]*\r?\n(.*?)^(?:\1|\.\.\.)[ \t]*\r?$",
    re.DOTALL | re.MULTILINE,
)
# First value only when it is an inline list: the main language
LANG_KEY = re.compile(
    r"""^(["']?)lang(?:uage)?\1[ \t]*[:=][ \t]*\[?[ \t]*["']?([a-z][\w-]*)""",
    re.IGNORECASE | re.MULTILINE,
)
# Code is matched first, to skip the comments it shows as examples
COMMENT = re.compile(
    r"""^[ ]{0,3}(?P<fence>`{3,}|~{3,}).*?(?:^[ ]{0,3}(?P=fence)|\Z)
    |(?P<ticks>`+)[^`\n]+(?P=ticks)
    |<!--(?P<html>.*?)(?:-->|\Z)
    |^[ ]{0,3}\[(?://|comment)\]:[ \t]*(?:\#|<>)(?P<link>[^\n]*)""",
    re.IGNORECASE | re.MULTILINE | re.DOTALL | re.VERBOSE,
)
COMMENT_LANG = re.compile(
    r"""\blanguage[ \t]*[:=][ \t]*["']?([a-z][\w-]*)""", re.IGNORECASE
)


def comment_languages(text):
    """Yield the lowercase languages set in the comments of a document."""
    for comment in COMMENT.finditer(text):
        content = comment["html"] or comment["link"] or ""
        for lang in COMMENT_LANG.finditer(content):
            yield lang[1].lower()


def language(uri, text):
    """Return the lowercase language a document is marked with, or None."""
    for lang in comment_languages(text):
        if not lang.startswith("en"):
            return lang
    front_matter = FRONT_MATTER.match(text)
    key = front_matter and LANG_KEY.search(front_matter[2])
    if key:
        return key[2].lower()
    name = FILE_LANG.search(unquote(uri).rsplit("/", 1)[-1])
    if name and name[1].lower() in ISO_639_1:
        return name[1].lower()
    return None


def is_foreign(uri, text):
    return not (language(uri, text) or "en").startswith("en")


def blank_foreign(message, markdown):
    """Blank foreign texts in place, return whether the message changed.

    `markdown` is the set of open Markdown URIs, as only didOpen tells the type
    """
    method = message.get("method")
    if method not in ("textDocument/didOpen", "textDocument/didChange"):
        return False
    params = message["params"]
    document = params["textDocument"]
    uri = document["uri"]
    if method == "textDocument/didOpen":
        markdown.discard(uri)
        if document["languageId"] == "markdown":
            markdown.add(uri)
        contents = [document]
    else:  # Harper only supports full synchronization: whole text every time
        contents = params["contentChanges"]
    changed = False
    for content in contents:
        if uri in markdown and is_foreign(uri, content["text"]):
            content["text"] = ""
            changed = True
    return changed


def read_message(stream):
    """Read the raw body of a JSON-RPC message, or None at end of stream."""
    length = None
    while line := stream.readline():
        if not line.strip():
            return stream.read(length)
        name, _, value = line.partition(b":")
        if name.strip().lower() == b"content-length":
            length = int(value)
    return None


def main():
    server = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE)
    os.close(1)  # Let the editor see the server's stdout close if it dies
    markdown = set()
    try:
        while (body := read_message(sys.stdin.buffer)) is not None:
            message = json.loads(body)
            if blank_foreign(message, markdown):
                body = json.dumps(message).encode()
            server.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body))
            server.stdin.write(body)
            server.stdin.flush()
        server.stdin.close()
    except BrokenPipeError:
        pass  # Server exited
    os._exit(server.wait())  # Skip flushing the closed stdout


if __name__ == "__main__":
    main()
