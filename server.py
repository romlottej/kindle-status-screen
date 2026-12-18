#!/usr/bin/env python3
"""Sends the pages in pages.py to the Kindle, and tells pages.py what was chosen there.

    python3 server.py            on port 8571
    python3 server.py --show     print the pages here, to try them without a Kindle

One record per line:  H|clock offset   T|page|title   L|page|line   I|page|id|text   D|id|line   O|id|key|label
                      F|urgent ids     W|line above the clock       A|page|line of a picture
"""
import argparse
import hmac
import importlib
import re
import secrets
import sys
import textwrap
import threading
import time
import traceback
import unicodedata
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

HERE = Path(__file__).resolve().parent
WIDTH = 35
EXTRA = {"–": "-", "—": "-", "„": '"', "”": '"', "“": '"', "’": "'", "‘": "'", "…": "...", "•": "*", "ß": "ss", "ł": "l", "ø": "o", "€": "EUR"}
LOCK = threading.Lock()         # pages.py does not have to think about two requests at once


def plain(text) -> str:
    """The Kindle font has no accents. "|" separates the fields, so it travels as another character."""
    text = "".join(EXTRA.get(c, c) for c in str(text))
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[\x00-\x1f]", " ", text).replace("|", "\x7f")


class Page:
    def __init__(self, title):
        self.title, self.lines, self.items, self.foot, self.art = title, [], [], [], []

    def line(self, text="", inverted=False):
        """A line of text. Too long ones are cut."""
        text = plain(text)[:WIDTH]
        self.lines.append("!" + text if inverted else " " + text if text.startswith("!") else text)     # ! = inverted
        return self

    def bar(self, label, part, width=18):
        """bar("disk", 0.4) draws  disk     [#######-----------]  40%"""
        part = min(max(part, 0), 1)
        full = round(part * width)
        return self.line(f"{label:<9.9}[{'#' * full}{'-' * (width - full)}]{part:>5.0%}")

    def item(self, id, text, detail="", options=None, urgent=False):
        """Something you can open. options = {"done": "Mark as done"}. After a choice the item disappears,
        unless the key starts with "+". urgent shows it inverted."""
        if not re.fullmatch(r"[a-z0-9-]{1,40}", id) or id.startswith("go-"):
            raise ValueError(f"item id {id!r}: use a-z, 0-9 and -, and do not start with go-")
        for key in options or {}:
            if not re.fullmatch(r"\+?[a-z0-9-]{1,20}", key):
                raise ValueError(f"option key {key!r}: use a-z, 0-9 and -")
        self.items.append((id, text, detail, options or {}, urgent))
        return self

    def jump(self, page_number, text):
        """A line on the first page that opens another page."""
        self.items.append((f"go-{int(page_number)}", text, "", {}, False))
        return self

    def footer(self, *lines):
        """First page only: up to five lines above the clock."""
        self.foot = [plain(x)[:WIDTH] for x in lines[:5]]
        return self

    def picture(self, text):
        """A picture made of letters, at the bottom if there is room."""
        self.art = [plain(x)[:WIDTH] for x in text.strip("\n").splitlines()]
        return self


def records(pages) -> str:
    out = [f"H|{int(datetime.now().astimezone().utcoffset().total_seconds())}"]
    described = set()
    for n, p in enumerate(pages):
        out.append(f"T|{n}|{plain(p.title)[:18]}")
        out += [f"L|{n}|{x}" for x in p.lines]
        for id, text, detail, options, urgent in p.items:
            out.append(f"I|{n}|{id}|{'!' if urgent else ''}{plain(text).lstrip('!')[:WIDTH - 2]}")
            if id.startswith("go-") or id in described:     # the same item can be on two pages
                continue
            described.add(id)
            for part in [str(text), "", *str(detail).splitlines()]:
                out += [f"D|{id}|{x}" for x in textwrap.wrap(plain(part), WIDTH) or [""]]
            out += [f"O|{id}|{key}|{plain(label)[:WIDTH - 4]}" for key, label in options.items()]
        out += [f"A|{n}|{x}" for x in p.art]
    out += [f"W|{x}" for x in (pages[0].foot if pages else [])]
    out.append("F|" + ",".join(dict.fromkeys(i[0] for p in pages for i in p.items if i[4])))
    return "\n".join(out) + "\n"


def get(battery=None) -> str:
    """The pages. A mistake in pages.py is shown on the Kindle, so the screen never just stays old."""
    try:
        with LOCK:
            pages = importlib.import_module("pages")
            return records(pages.pages(battery))
    except Exception as e:
        traceback.print_exc()
        return records([Page("PROBLEM").line("pages.py stopped:", True).item("problem", type(e).__name__, str(e)[:600])])


class Handler(BaseHTTPRequestHandler):
    token = ""
    timeout = 15

    def answer(self, status, text=""):
        body = text.encode("ascii", "replace")
        self.send_response(status)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def allowed(self):
        if hmac.compare_digest((self.headers.get("X-Token") or "").encode(), self.token.encode()):
            return True
        self.close_connection = True
        self.answer(403)
        return False

    def do_GET(self):
        url = urlsplit(self.path)
        if not self.allowed():
            return
        if url.path != "/data":
            return self.answer(404)
        battery = parse_qs(url.query).get("battery", [""])[0]
        self.answer(200, get(int(battery) if re.fullmatch(r"\d{1,3}", battery) else None))

    def do_POST(self):
        if not self.allowed():
            return
        size = self.headers.get("Content-Length", "")
        if self.path != "/act" or not size.isdigit() or int(size) > 200:
            self.close_connection = True
            return self.answer(400)
        m = re.fullmatch(r"([a-z0-9-]{1,40})\|(\+?[a-z0-9-]{1,20})", self.rfile.read(int(size)).decode("ascii", "replace"))
        if not m:
            return self.answer(400)
        try:
            with LOCK:
                importlib.import_module("pages").act(*m.groups())
        except Exception:
            traceback.print_exc()
            return self.answer(500)
        with (HERE / "actions.log").open("a") as f:
            f.write(f"{time.strftime('%F %T')} {m[1]} {m[2]}\n")
        self.answer(200, "ok\n")

    def log_message(self, *args):
        pass


def make_token() -> str:
    path = HERE / "token"
    if not path.exists():
        path.touch(0o600)
        path.write_text(secrets.token_hex(24))
    return path.read_text().strip()


def show() -> None:
    for line in get(80).splitlines():
        kind, *rest = line.split("|")
        if kind == "T":
            print(f"\n== {rest[1]} " + "=" * (WIDTH - 4 - len(rest[1])))
        elif kind in "LAIDW":
            print(("> " if kind == "I" else "    " if kind == "D" else "") + rest[-1].replace("\x7f", "|"))
        elif kind == "O":
            print(f"    [{rest[2]}]")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=8571)
    ap.add_argument("--show", action="store_true")
    a = ap.parse_args()
    sys.path.insert(0, str(HERE))
    if a.show:
        return show()
    Handler.token = make_token()
    print(f"Waiting for the Kindle on port {a.port}")
    ThreadingHTTPServer(("", a.port), Handler).serve_forever()


if __name__ == "__main__":
    sys.modules.setdefault("server", sys.modules[__name__])
    main()
