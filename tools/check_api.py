#!/usr/bin/env python3
"""Check that everything the addons use from the game still exists in WoW: Forever.

Usage: python3 tools/check_api.py

Compares the addons' code with the lists of functions, events, constants and UI templates that Ketho publishes for each
client build. Prints anything missing, and exits with 1 if there is any. It can't tell whether something still works the same
way, only that it's there.
"""

import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "Ketho/BlizzardInterfaceResources"
BRANCH = "forever"

# Words in capitals that aren't events, and names the addons define or check for themselves.
NOT_EVENTS = ("ANCHOR_", "INVTYPE_", "QUALITYRATING_")
OWN_NAMES = {"LibStub"}


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "breadborn-addons"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode("utf-8")


def fetch_list(name):
    return fetch(f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/Resources/{name}.lua")


def read_enums(text):
    """Returns names such as "ItemClass" and "ItemClass.Weapon"."""
    names, enum = set(), None
    for line in text.splitlines():
        start = re.match(r"\t(\w+) = \{", line)
        member = re.match(r"\t\t(\w+) = ", line)
        if start:
            enum = start[1]
            names.add(enum)
        elif member and enum:
            names.add(f"{enum}.{member[1]}")
    return names


def strip_comments(code):
    code = re.sub(r"--\[\[.*?\]\]", "", code, flags=re.S)
    return re.sub(r"--[^\n]*", "", code)


def find_missing(code, known):
    missing = {f"{name}()" for name in re.findall(r"\b(C_\w+\.\w+)", code) if name not in known["functions"]}

    for name in re.findall(r'"([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+)"', code):
        if not name.startswith(NOT_EVENTS) and name not in known["events"]:
            missing.add(f"event {name}")

    missing |= {f"Enum.{name}" for name in re.findall(r"\bEnum\.(\w+(?:\.\w+)?)", code) if name not in known["enums"]}
    missing |= {f"template {name}" for name in re.findall(r'"(\w+Template)"', code) if name not in known["templates"]}

    without_strings = re.sub(r'"[^"\n]*"', '""', code)
    own = set(re.findall(r"\bfunction (\w+)", without_strings)) | OWN_NAMES
    for names in re.findall(r"\blocal ([\w, ]+)", without_strings):
        own.update(names.replace(",", " ").split())
    for name in re.findall(r"(?<![\w.:])([A-Z]\w+)\(", without_strings):
        if name not in own and name not in known["functions"] and name not in known["interface"]:
            missing.add(f"{name}()")
    return missing


def main():
    commit = json.loads(fetch(f"https://api.github.com/repos/{REPO}/commits/{BRANCH}"))["commit"]
    print(f"Checking against {commit['message'].splitlines()[0]}, published {commit['committer']['date'][:10]}")
    known = {
        "functions": set(re.findall(r'"([\w.]+)"', fetch_list("GlobalAPI"))),
        "events": set(re.findall(r'"(\w+)"', fetch_list("Events"))),
        "enums": read_enums(fetch_list("LuaEnum")),
        "interface": set(re.findall(r'"([\w.:]+)"', fetch_list("FrameXML"))),
        "templates": set(re.findall(r"\b(\w+Template)\b", fetch_list("Templates"))),
    }
    for name, names in known.items():
        if len(names) < 50:
            sys.exit(f"The list of {name} looks wrong. Its format may have changed.")

    addons = sorted(toc.parent for toc in ROOT.glob("*/*.toc"))
    found = False
    for addon in addons:
        for path in sorted([*addon.glob("*.lua"), *addon.glob("Libs/**/*.lua")]):
            for name in sorted(find_missing(strip_comments(path.read_text(encoding="utf-8")), known)):
                found = True
                print(f"{path.relative_to(ROOT)}: {name} is missing")
    if found:
        sys.exit(1)
    print(f"Nothing is missing in {len(addons)} addons.")


if __name__ == "__main__":
    main()
