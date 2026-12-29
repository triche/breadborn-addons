# Breadborn Addons

Six small addons for World of Warcraft: Forever. Install any or all of them. Each works on its own, except UpgradeFinder, which needs QualityRating.

| Addon | What it does |
| --- | --- |
| [CraftingProfit](#craftingprofit) | Finds things you can craft that sell for more than their ingredients cost |
| [CraftingThresholds](#craftingthresholds) | Shows the skill levels where a recipe turns yellow, green and gray |
| [ItemLevelTooltip](#itemleveltooltip) | Shows an item's item level in its tooltip |
| [QualityRating](#qualityrating) | Rates gear for your spec and compares it with what you're wearing |
| [ShinyThings](#shinythings) | Makes quest objects in the world sparkle |
| [UpgradeFinder](#upgradefinder) | Searches the auction house for gear better than what you're wearing |

## Installing

The install script copies every addon in this repo into the game. It asks before overwriting any you already have; overwriting replaces the addon's whole folder. Run it from the repo's folder:

- **macOS:** `./install.sh`
- **Windows:** `powershell -ExecutionPolicy Bypass -File install.ps1`

If the game isn't in the default location, add your AddOns folder in quotes to the end of the command, such as `"D:\Games\World of Warcraft\_forever_\Interface\AddOns"`.

To install by hand, or only some of them, copy the addon folders into `_forever_/Interface/AddOns`, keeping the folder names as they are.

Restart the game after installing a new addon, or one whose `.toc` file changed. For other updates, `/reload` is enough.

## CraftingProfit

Adds a **Crafting** tab to the auction house that finds things your character can craft for less than they sell for. It counts ingredients from the auction house, from vendors, and ones you can craft yourself, whichever is cheapest.

Fill in what you want and press **Scan** or Enter:

- **Margin:** the least profit you want from one craft, after the auction house's 5% cut. Leave it blank for any profit.
- **Max cost per craft:** the most you'd spend on ingredients. Leave it blank for no limit.

Click a craft to see its ingredients, how many you have, and where to get each one. Click an auction house ingredient to open it on Blizzard's own buy page. Your settings are saved per character.

What the list tells you:

- **For sale** is how many are listed right now. It's gray for one or two, since a single overpriced listing can look like a big profit.
- **Can make** is how many you could craft before the ingredients get too expensive for your margin.
- **With vendor stock** is a second margin, for ingredients that a vendor only has a few of. The ingredient list says which vendor and where.
- **Sell to a vendor** lists crafts that a vendor pays more for than they cost, including items that bind to you. The margin doesn't apply to these.
- `~` means a price hasn't been checked yet, so the craft may cost more. Opening the craft checks it.

Good to know:

- **A listed price isn't a sale.** It has no price history, so it can't tell whether an item actually sells. Try one before making ten.
- The deposit isn't counted. You get it back when an item sells, but lose it each time an auction expires.
- It assumes the 5% cut of a faction auction house. Neutral ones are reported to keep 15%.
- Ingredients you already have still count at full price, because you could sell them. It shows how much they'd save you.
- It knows the common vendor ingredients, and learns prices and limited stock from every vendor you open. Those are shared by all your characters.
- Crafts with a cooldown show how long it is, and are never counted on for making other ingredients.
- Items that get random stats when crafted are only listed for selling to a vendor.

It only scans when you ask. A scan first gets the lowest price of everything you might need, up to 100 items per request, then reads the real listings for the crafts that could be worth it.

`RecipeData.lua` and `VendorData.lua` are generated from the game's data on [wago.tools](https://wago.tools). To update them after a patch, run `python3 CraftingProfit/tools/gen_data.py`. To test the math and the scan outside the game, run `lua CraftingProfit/tools/profit_test.lua` and `lua CraftingProfit/tools/scan_test.lua`. The tab uses the same two included libraries as UpgradeFinder.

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

## UpgradeFinder

Adds an **Upgrades** tab to the auction house that finds gear QualityRating rates higher than what you're wearing. It needs QualityRating, and works for the same specs.

Fill in what you want and press **Scan** or Enter:

- **Max price:** the most you'd pay as a buyout. Leave it blank for any price.
- **Min upgrade %:** how much better an item has to be.
- **Levels ahead:** 0 shows only what you can equip now. 3 also shows items up to 3 levels above you.
- **Slot:** one slot, or all of them.

Results are grouped by slot, best upgrade first. Hover over one for its tooltip, or click it to open it on Blizzard's own buy page. Your settings are saved per character.

Good to know:

- Slots where you have nothing equipped are marked "Empty slot" and shown whatever the minimum upgrade is.
- It leaves out what you can't use: armor and weapon types you haven't learned, and items that need a profession you don't have. It also leaves out off-hands and shields while you're wearing a two-hander.
- Asking for less, such as a lower price or a higher minimum, filters the results right away. Asking for more needs a new scan, and the status line says so.
- Prices are from the moment you scanned, and results are cleared when the auction house closes.
- A `*` means the item has effects the rating doesn't count, so it may be better than it looks.
- If an item opens with no auctions listed, check the level range in the Filter menu on Blizzard's Buy tab. It applies there too.

It only scans when you ask. A scan reads the item list, up to 500 items per request with the cheapest first, and stops at your max price. It never uses the full auction house scan that's limited to about once every 15 minutes.

To test the scanning code outside the game, run `lua UpgradeFinder/tools/scan_test.lua`. The tab uses [LibAHTab](https://github.com/TheMouseNest/LibAHTab) by plusmouse (MIT) and LibStub (public domain), both included.

## Game client versions

Every addon's `.toc` file lists the current WoW: Forever live client, plus the beta client while it's ahead. After a patch, run `python3 tools/update_interface.py` to update them all from Blizzard's version service, and `python3 tools/check_api.py` to see whether the game dropped anything the addons use.

The first only stops the game from marking the addons as out of date. Neither tests them against the new client.

For everything else a patch can affect, such as recipe data and stat weights, follow the [update-addons skill](.github/skills/update-addons/SKILL.md). Coding agents that support skills, such as GitHub Copilot, can do most of it if you ask them to update the addons.

## License

[MIT](LICENSE). The libraries in each addon's `Libs` folder have their own licenses.
