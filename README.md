# Breadborn Addons

Four small, independent addons for World of Warcraft: Forever. Install any or all of them.

| Addon | What it does |
| --- | --- |
| [CraftingThresholds](#craftingthresholds) | Shows the skill levels where a recipe turns yellow, green and gray |
| [ItemLevelTooltip](#itemleveltooltip) | Shows an item's item level in its tooltip |
| [QualityRating](#qualityrating) | Rates gear for your spec and compares it with what you're wearing |
| [ShinyThings](#shinythings) | Makes quest objects in the world sparkle |

## Installing

The install script copies every addon in this repo into the game. It asks before overwriting any you already have; overwriting replaces the addon's whole folder. Run it from the repo's folder:

- **macOS:** `./install.sh`
- **Windows:** `powershell -ExecutionPolicy Bypass -File install.ps1`

If the game isn't in the default location, add your AddOns folder in quotes to the end of the command, such as `"D:\Games\World of Warcraft\_forever_\Interface\AddOns"`.

To install by hand, or only some of them, copy the addon folders into `_forever_/Interface/AddOns`, keeping the folder names as they are.

Restart the game after installing a new addon, or one whose `.toc` file changed. For other updates, `/reload` is enough.

## CraftingThresholds

Hover a recipe in the Professions window, or the crafted item's icon on the recipe's page, to see the skill levels where it goes from orange to yellow, yellow to green, and green to gray. It marks the levels you've already reached and shows how many points you need for the next one.

There is nothing to configure. The skill levels are in `Data.lua`, which is generated from the game's data on [wago.tools](https://wago.tools). To update it after a patch, run `python3 CraftingThresholds/tools/gen_data.py`.

## ItemLevelTooltip

Adds a line such as `ILvl 58` to the bottom of the tooltip of anything you can equip.

To show it on every item, including reagents and consumables, set `SHOW_FOR_ALL_ITEMS` to `true` at the top of `ItemLevelTooltip.lua`.

## QualityRating

Adds a rating to gear tooltips, based on how much each stat is worth to your spec. Next to it is the percentage gain or loss compared with the item you're wearing. For rings, trinkets and one-handed weapons that could go in either of two slots, it compares with the one you'd gain most by replacing.

Supported specs:

- **Mage:** Arcane, Frost
- **Paladin:** Retribution
- **Shaman:** Enhancement, Restoration

Other classes and specs don't get a rating yet.

Type `/qr` or `/qualityrating` to choose a spec or turn ratings off. The choice is saved per character.

Good to know:

- Hit and expertise count for little or nothing once your character reaches the cap.
- Below level 60 it uses separate leveling weights, which are partly estimates.
- Enchants and gems are left out, so new items are compared fairly with enchanted ones.
- Effects it can't put a number on, such as most procs and "Use" effects, aren't counted. The tooltip says so when an item has one.
- Ratings from different specs can't be compared with each other.
- It reads stats from tooltip text, so it only works with the English client.

The weights are in `Weights.lua`, with notes on where each came from and how to add a spec. Most of the level 60 ones come from the [WoWSims Forever](https://github.com/wowsims/forever) simulator. `QualityRating/tools/simulate.sh` reruns those simulations and saves the output in `tools/results`; it needs git, Go and Python 3.

## ShinyThings

Makes quest objects and items lying in the world sparkle, like on retail. Quest givers sparkle too, because the game uses one setting for both.

The game only draws sparkles while outlines are off. If you see outlines around quest objects instead, type `/shiny outlines` to turn them off. This may also remove the Self Highlight outline around your character.

| Command | What it does |
| --- | --- |
| `/shiny` | Lists what's on and off |
| `/shiny quest` | Turns the sparkles on or off (on by default) |
| `/shiny outlines` | Turns the "outlines off" option on or off (off by default) |

Both options are also in the game's addon settings. After turning sparkles off, restart the game for them to disappear; `/reload` isn't enough.

ShinyThings works by changing game settings. It puts your original ones back when you log out.

## Game client versions

Every addon's `.toc` file lists the current WoW: Forever live client, plus the beta client while it's ahead. After a patch, run `python3 tools/update_interface.py` to update them all from Blizzard's version service.

This only stops the game from marking the addons as out of date. It doesn't test them against the new client.

## License

[MIT](LICENSE)
