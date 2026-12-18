"""What the Kindle shows. This is an example, change it as you like and restart server.py."""
import copy
import json
import os
import shutil
import time
from pathlib import Path

from server import Page

TODO = Path(__file__).resolve().parent / "todo.json"
FIRST = {
    "water-plants": {"text": "Water the plants", "detail": "The one in the kitchen needs more.", "urgent": True},
    "call-dentist": {"text": "Call the dentist", "detail": "Ask for a morning."},
    "back-up-photos": {"text": "Back up the photos", "detail": ""},
}
CUP = r"""
           ( (
            ) )
          ........
          |      |]
          \      /
           `----'
"""


def todo():
    return json.loads(TODO.read_text()) if TODO.exists() else copy.deepcopy(FIRST)


def pages(battery):
    """Called for every refresh. Returns the pages, the first one is the start page."""
    tasks = todo()
    options = {"done": "Done", "+later": "Not urgent"}

    home = Page("HOME")
    for id, t in tasks.items():
        if t.get("urgent"):
            home.item(id, t["text"], t["detail"], options, urgent=True)
    home.jump(1, f"To do: {len(tasks)} open")
    home.jump(2, "This computer")
    home.footer(time.strftime("%A, %d %B"))

    tasks_page = Page("TO DO").picture(CUP)
    for id, t in tasks.items():
        tasks_page.item(id, t["text"], t["detail"], options, urgent=t.get("urgent", False))
    if not tasks:
        tasks_page.line("Nothing to do.")

    disk = shutil.disk_usage("/")
    computer = Page("COMPUTER").line()
    computer.bar("disk", disk.used / disk.total)
    computer.bar("load", os.getloadavg()[0] / (os.cpu_count() or 1))
    if battery is not None:
        computer.bar("kindle", battery / 100)
    return [home, tasks_page, computer]


def act(id, key):
    """Called when somebody picks an option."""
    tasks = todo()
    if id in tasks and key == "done":
        del tasks[id]
    elif id in tasks and key == "+later":
        tasks[id]["urgent"] = False
    tmp = TODO.with_suffix(".tmp")
    tmp.write_text(json.dumps(tasks, indent=1))
    tmp.replace(TODO)
