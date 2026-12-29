# Working in this repo

- Keep the game client version current and the same in every addon. When changing or adding an addon, run `python3 tools/update_interface.py` and commit any `.toc` changes it makes. Don't edit `## Interface:` lines by hand.
- Give every addon an icon, or the game's addon menu shows a question mark next to it. Add `## IconTexture: Interface\Icons\<name>` to its `.toc`, using an icon that exists in the WoW: Forever client and that no other addon here uses.
- After a game patch, follow the `update-addons` skill in `.github/skills`. If a change to an addon adds something that a patch could affect, such as generated data or a new game function, keep that skill up to date.
