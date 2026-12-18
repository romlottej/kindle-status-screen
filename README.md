# kindle-status-screen

Give an old Kindle a second life on your desk. It shows pages you write in Python, for example a to-do list or how your home server is doing, and you can answer with its buttons.

![Three pictures of the Kindle screen: start page, choosing an answer, to-do list](screens.png)

You write the pages like this:

    def pages(battery):
        home = Page("HOME")
        home.item("water-plants", "Water the plants", "The one in the kitchen needs more.",
                  {"done": "Done", "+later": "Not urgent"}, urgent=True)
        home.bar("disk", 0.64)
        return [home]

    def act(id, key):
        ...     # called with ("water-plants", "done") when you choose it on the Kindle

## Why it only updates when you ask

**New data comes when you press the KEYBOARD button, not by itself. Fetching it every few minutes drains the battery very quickly.** We tried.

Only change this if the Kindle always stays plugged in: set `REFRESH=5` (minutes) in `/mnt/us/status-screen/config` on the Kindle.

## What you need

- A **Kindle 4** (the one without touch, with buttons on the sides). It is the only model this was tested on
- It must be jailbroken, with **USBNetwork** (SSH over Wi-Fi with a key) and, to start it from the menu, **KUAL**. All three are on the MobileRead forum. A jailbreak is at your own risk
- A computer that is on when you look at the Kindle, with Python 3.10 or newer. No packages

## Set up

1. Try the pages without a Kindle:

       python3 server.py --show

2. Start the server. The first start makes a secret token:

       python3 server.py

3. In a second terminal, copy the screen to the Kindle. Use the address of this computer in your network, not `localhost`:

       ./install.sh root@192.168.1.20 http://192.168.1.10:8571

4. Start it from KUAL ("Status screen"), or over SSH with the command the installer prints.

Then make `pages.py` your own and restart the server. If there is a mistake in it, the Kindle shows the message.

## Buttons

| | |
|---|---|
| side, bottom / top | next page / page back |
| up, down, OK | select, open, choose |
| BACK | close an opened item |
| HOME | first page |
| KEYBOARD | fetch new data |
| MENU | leave, back to the normal Kindle |

## What you can put on a page

| | |
|---|---|
| `.line(text, inverted=False)` | a line, up to 35 letters |
| `.bar(label, part)` | a progress bar, `part` from 0 to 1 |
| `.item(id, text, detail, options, urgent)` | something to open and answer. It disappears after an answer, unless the key starts with `+` |
| `.jump(number, text)` | opens another page |
| `.footer(lines)` | up to five lines above the clock, first page only |
| `.picture(text)` | a picture made of letters |

The Kindle font has no accents, so "ő" becomes "o".

## Good to know

- While it runs, the Kindle does not go to sleep and Wi-Fi stays on, so you can reach it over SSH. `WIFI_SAVER=1` in the config switches Wi-Fi off in between.
- At night the first page is only a big clock and what is urgent. Change the hours in the config.
- After you leave with MENU, the Kindle may drop off Wi-Fi for a few minutes.
- It does not start by itself after a reboot.
- If the computer is off, your answers are kept and sent with the next refresh.
- The token keeps other devices from reading your pages, but the connection is not encrypted. Use it at home only.

To remove it: `ssh root@KINDLE rm -r /mnt/us/status-screen /mnt/us/extensions/status-screen`

Tests: `pip install pytest`, then `pytest`.

Idea and testing: Bence Gregus. The code was written with Claude Code. MIT licence.
