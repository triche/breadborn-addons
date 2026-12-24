#!/bin/bash
# Copies every addon in this repo into the game. Asks before overwriting one that's already installed.
#
#   ./install.sh                     the default macOS install location
#   ./install.sh <AddOns folder>     anywhere else
set -euo pipefail

repo=$(cd "$(dirname "$0")" && pwd)
addons=${1:-/Applications/World of Warcraft/_forever_/Interface/AddOns}

if [ $# -eq 0 ] && [ ! -d "${addons%/Interface/AddOns}" ]; then
    echo "Can't find WoW: Forever at ${addons%/Interface/AddOns}" >&2
    echo "Give the AddOns folder yourself: ./install.sh <AddOns folder>" >&2
    exit 1
fi
mkdir -p "$addons"

staging=$(mktemp -d "$addons/.install.XXXXXX")
trap 'rm -rf "$staging"' EXIT

for source in "$repo"/*/; do
    source=${source%/}
    name=$(basename "$source")
    [ -f "$source/$name.toc" ] || continue

    target=$addons/$name
    if [ -e "$target" ] || [ -L "$target" ]; then
        read -r -p "$name is already installed. Overwrite it? [y/N] " answer || { answer=; echo; }
        case $answer in
            [Yy] | [Yy][Ee][Ss]) ;;
            *) echo "Skipped $name"; continue ;;
        esac
    fi

    # Copy first, so a failed copy leaves the installed version alone.
    cp -R "$source" "$staging/$name"
    rm -rf "$target"
    mv "$staging/$name" "$target"
    echo "Installed $name"
done

echo "Done. If the game is running, restart it for new addons and .toc changes; otherwise /reload is enough."
