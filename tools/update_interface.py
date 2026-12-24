#!/usr/bin/env python3
"""Set the "## Interface:" line of every addon's .toc to the current WoW: Forever clients.

Usage: python3 tools/update_interface.py

Lists the live client, plus the beta client while it is ahead of live. The versions come from Blizzard's version service.
Run it after a game patch, or after adding an addon.
"""

import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSIONS_URL = "https://us.version.battle.net/v2/products/{}/versions"
LIVE = "wowf"
BETA = "wow_classic_beta"  # Shared with other Classic versions, so it isn't always a WoW: Forever client.


def fetch_version(product):
    with urllib.request.urlopen(VERSIONS_URL.format(product), timeout=30) as response:
        rows = response.read().decode("utf-8").splitlines()
    columns = [column.split("!")[0] for column in rows[0].split("|")]
    for row in rows[1:]:
        values = dict(zip(columns, row.split("|")))
        if values.get("Region") == "us":
            major, minor, patch, _build = values["VersionsName"].split(".")
            return int(major), int(minor), int(patch)
    sys.exit(f"No US version listed for {product}")


def pick_versions(live, beta):
    return [live, beta] if beta[0] == live[0] and beta > live else [live]


def interface_number(version):
    major, minor, patch = version
    return major * 10000 + minor * 100 + patch


def set_interface(toc, value):
    old = toc.read_bytes()
    new, count = re.subn(rb"(?m)^(## Interface:)[^\r\n]*", rb"\1 " + value.encode(), old)
    if count != 1:
        sys.exit(f"Expected one '## Interface:' line in {toc}, found {count}")
    if new != old:
        toc.write_bytes(new)
        print(f"Updated {toc.relative_to(ROOT)}")


def main():
    versions = pick_versions(fetch_version(LIVE), fetch_version(BETA))
    value = ", ".join(str(interface_number(version)) for version in versions)
    print(f"Interface: {value}")
    for toc in sorted(ROOT.glob("*/*.toc")):
        set_interface(toc, value)


if __name__ == "__main__":
    main()
