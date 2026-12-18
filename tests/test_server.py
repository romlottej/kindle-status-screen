import sys
import threading
import types
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

import server as s
from server import Page


@pytest.fixture
def fake(monkeypatch, tmp_path):
    m = types.SimpleNamespace(chosen=[], pages=lambda battery: [Page("HOME").line(f"battery {battery}")])
    m.act = lambda id, key: m.chosen.append((id, key))
    monkeypatch.setitem(sys.modules, "pages", m)
    monkeypatch.setattr(s, "HERE", tmp_path)
    return m


@pytest.fixture
def ask(fake):
    s.Handler.token = "secret"
    http = ThreadingHTTPServer(("127.0.0.1", 0), s.Handler)
    threading.Thread(target=http.serve_forever, daemon=True).start()

    def ask(path, body=None, token="secret"):
        r = urllib.request.Request(f"http://127.0.0.1:{http.server_port}{path}", body, {"X-Token": token})
        try:
            with urllib.request.urlopen(r) as f:
                return f.status, f.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, ""
    yield ask
    http.shutdown()


def test_text_for_the_kindle():
    assert s.plain("Őrült „szép” – a|b\n…") == 'Orult "szep" - a\x7fb ...'


def test_records():
    p = Page("A").line("!not inverted").line("yes", True).item("x", "Do | it", "word " * 20, {"done": "Done", "+later": "Later"}, urgent=True)
    lines = s.records([p, Page("B").item("x", "Do it", "again")]).splitlines()
    assert "L|0| !not inverted" in lines and "L|0|!yes" in lines
    assert "I|0|x|!Do \x7f it" in lines and "I|1|x|Do it" in lines
    assert "O|x|+later|Later" in lines and lines[-1] == "F|x"
    details = [x for x in lines if x.startswith("D|")]
    assert all(len(x) <= 4 + s.WIDTH for x in details) and not any("again" in x for x in details)


def test_bar_stays_on_the_screen():
    for part in (-1, 0, 0.5, 1, 7):
        assert len(Page("A").bar("a very long label", part).lines[0]) <= s.WIDTH


@pytest.mark.parametrize("id,options", [("", {}), ("a|b", {}), ("go-1", {}), ("Ab", {}), ("a", {"b c": "x"}), ("a", {"++b": "x"})])
def test_bad_ids(id, options):
    with pytest.raises(ValueError):
        Page("A").item(id, "text", options=options)


def test_data_needs_the_token(ask):
    assert "L|0|battery 80" in ask("/data?battery=80")[1]
    assert "L|0|battery None" in ask("/data?battery=x")[1]
    assert ask("/data", token="wrong")[0] == 403
    assert ask("/act", b"a|done", token="")[0] == 403


def test_choice(ask, fake):
    assert ask("/act", b"water|done")[0] == 200
    assert ask("/act", b"water|+later")[0] == 200
    assert fake.chosen == [("water", "done"), ("water", "+later")]
    for bad in (b"", b"a", b"../x|done", b"a|b|c", b"a|done\n", b"x" * 300):
        assert ask("/act", bad)[0] == 400
    assert len(fake.chosen) == 2


def test_mistake_in_pages_is_shown(ask, fake):
    fake.pages = lambda battery: 1 / 0
    text = ask("/data")[1]
    assert text.startswith("H|") and "T|0|PROBLEM" in text and "division by zero" in text


def test_the_example_works(tmp_path, monkeypatch):
    monkeypatch.delitem(sys.modules, "pages", raising=False)
    import pages
    monkeypatch.setattr(pages, "TODO", tmp_path / "todo.json")
    assert "F|water-plants" in s.records(pages.pages(50))
    pages.act("water-plants", "+later")
    pages.act("call-dentist", "done")
    pages.act("nonsense", "done")
    assert pages.FIRST["water-plants"]["urgent"]
    text = s.records(pages.pages(None))
    assert "F|\n" in text and "dentist" not in text and "Water the plants" in text


def test_token_is_private(tmp_path, monkeypatch):
    monkeypatch.setattr(s, "HERE", tmp_path)
    assert s.make_token() == s.make_token() and len(s.make_token()) == 48
    assert (tmp_path / "token").stat().st_mode & 0o777 == 0o600
