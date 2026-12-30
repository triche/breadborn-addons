---
name: update-addons
description: Update every addon in this repo after a World of Warcraft Forever game patch. Covers client versions, removed game functions, recipe and vendor data, QualityRating's stat weight simulations, tests and in-game checks. Use when there's a new patch or client build, an addon shows as out of date or breaks after a patch, or someone asks to update the addons, refresh their data or rerun the simulations.
---

# Update the addons after a game patch

Work through the steps in order. Step 1 decides which of the later ones matter. Run every command from the repo's root.

Needs `git`, `gh`, `python3`, `lua` and `curl`, plus `go` for step 5.

## 1. Find out what changed

```
git status -sb && git pull --ff-only
curl -s https://wago.tools/api/builds | python3 -c "
import json, sys
builds = json.load(sys.stdin)
for name, product in (('live', 'wowf'), ('beta', 'wow_classic_beta')):
    newest = max((b for b in builds[product] if b['version'].startswith('1.')), key=lambda b: b['created_at'])
    print(name, newest['version'], newest['created_at'])"
grep -m1 "Source:" CraftingProfit/RecipeData.lua CraftingThresholds/Data.lua
grep "^PINNED" QualityRating/tools/simulate.sh
```

If there are uncommitted changes that aren't yours, ask before going on.

Compare the live build with the ones in the data files. Then read the patch notes, and use this table:

| The patch changed | Do |
| --- | --- |
| Anything at all | Steps 2, 3, 4, 6, 7 and 8 |
| Classes, talents, stats, gear, or hit and crit rules | Step 5 too |
| The auction house | Read "What the auction house addons rely on" below |
| The level cap | `ns.MAX_LEVEL` in `QualityRating/Weights.lua`, and every cap in that file |
| Professions, or a new one was added | `PROFESSIONS` in `CraftingProfit/tools/gen_data.py` |
| Which armor or weapons classes can learn | The proficiency spells at the top of `UpgradeFinder/Query.lua` |

## 2. Client version

```
python3 tools/update_interface.py
```

Never edit `## Interface:` lines by hand. This only stops the game from calling the addons out of date. It doesn't mean they work.

## 3. Removed game functions

```
python3 tools/check_api.py
```

It prints which build its lists are from. They can be a few weeks behind the live client, so if they're older than the patch, say so and run it again later.

Fix anything missing before going on. To find a replacement, look in Blizzard's code for this client: [Gethe/wow-ui-source, branch `forever`](https://github.com/Gethe/wow-ui-source/tree/forever), mainly `Interface/AddOns/Blizzard_APIDocumentationGenerated`.

ShinyThings depends on three settings that the script doesn't check. This should print all three:

```
gh api 'repos/Ketho/BlizzardInterfaceResources/contents/Resources/CVars.lua?ref=forever' -H 'Accept: application/vnd.github.raw' | grep -oE '"(outlineModeShowLootEffectWhenDisabled|graphicsOutlineMode|raidGraphicsOutlineMode)"'
```

See whether Blizzard changed code the addons build on. Each line is the last build that touched it, so look closer at any from the new patch:

```
for path in Blizzard_AuctionHouseUI Blizzard_Professions Blizzard_ProfessionsTemplates Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua Blizzard_APIDocumentationGenerated/TradeSkillUIDocumentation.lua Blizzard_APIDocumentationGenerated/TooltipInfoDocumentation.lua Blizzard_APIDocumentationGenerated/MerchantFrameDocumentation.lua; do
    echo "$path: $(gh api "repos/Gethe/wow-ui-source/commits?sha=forever&path=Interface/AddOns/$path&per_page=1" --jq '.[] | .sha[:7] + " " + .commit.committer.date[:10] + " " + .commit.message')"
done
```

Also check for a newer [LibAHTab](https://github.com/TheMouseNest/LibAHTab). If there is one, update `Libs/LibAHTab` in both UpgradeFinder and CraftingProfit so they stay identical.

## 4. Recipe and vendor data

Give both the live build from step 1. Without one, CraftingThresholds uses the beta client's data.

```
python3 CraftingProfit/tools/gen_data.py <live build>
python3 CraftingThresholds/tools/gen_data.py <live build>
git diff --stat
git diff CraftingProfit CraftingThresholds
```

Check that the changes make sense for the patch. Recipes should mostly be added or adjusted. If hundreds disappear, the format of the game's data has probably changed, so fix the script instead of committing that.

- If `gen_data.py` stops with a `KeyError` for an item, a vendor ingredient was removed from the game. Take it out of `VENDOR_INGREDIENTS`.
- Only add to `VENDOR_INGREDIENTS` what someone has seen a vendor sell in unlimited supply. The game's data doesn't say what vendors sell. The addon learns the rest by itself.
- Check the cooldowns and random items at the end of `RecipeData.lua`.

## 5. QualityRating's stat weights

The weights come from the [WoWSims Forever](https://github.com/wowsims/forever) simulator, so they can only be updated once *it* has been updated for the patch. Check its recent commits first. If it hasn't been, skip this step, tell the user, and come back later.

```
QualityRating/tools/simulate.sh latest
diff QualityRating/tools/results/<old commit>.txt QualityRating/tools/results/<new commit>.txt
```

This runs every simulation and takes about 6 minutes on a recent Mac, so run it in the background. It works in a temporary folder and only adds the new results file. The random seed is fixed, so any difference comes from the simulator, not chance. It changes often, so expect small differences even without a patch. If they don't change any weight noticeably, leave the weights alone and don't commit the new results file.

If it doesn't build or a test fails, the simulator's own code has probably changed. Fix the tests in `QualityRating/tools/*_test.go`, then run `simulate.sh` without `latest` as well. That must still give exactly the numbers in the old results file.

Otherwise edit `QualityRating/Weights.lua` by hand. Hit, crit, haste and expertise are per 1% there. The simulations already print them that way, but the weights WoWSims publishes are per rating point: multiply those by the `RATING_PER_..._PERCENT` numbers at the top of the results file.

| Spec | `max` weights | `leveling` weights |
| --- | --- | --- |
| Arcane | Average of its two level 60 runs | Its leveling run |
| Frost | Average of its four level 60 runs: two builds, each with two gear sets | Average of both builds' leveling runs |
| Retribution | `UnsealedWrathEpWeights`, as published. MeleeCrit, SpellCrit and Hit's `pastCap` are from the simulation. | Its leveling run |
| Enhancement | `PreRaidEpWeights`, as published. Split Crit into MeleeCrit and SpellCrit in the proportion the simulation gives. | The same as `max` |
| Restoration | Average of the 180 and 300 second fights | Estimated, not simulated |

- `WeaponDamage` is WeaponDps divided by the weapon speed named in its comment.
- For Retribution and Enhancement, compare the simulation's "below caps" column with the published weights. If they're far apart, find out why before using either.
- Leave the judgement calls alone unless the patch gives a reason to change them: Stamina everywhere, and Intellect, Spirit, Mp5 and wand damage while leveling. Each spec's comments say which are its own.
- Hit and expertise caps come from the game's rules, not the simulations. Only change them if the patch does.
- Update every comment that names a commit, date or number, including the table above Restoration's weights.
- Set `PINNED` in `simulate.sh` to the full new commit ID. Keep the old results file for comparing later.

Tell the user which weights moved by more than about 10%, since those change which gear looks best.

New item effects may also need `QualityRating/Stats.lua`, which reads stats from the English tooltip text. If Blizzard rewords a stat, its pattern there has to follow, or that stat stops counting.

## 6. Tests

```
lua CraftingProfit/tools/profit_test.lua
lua CraftingProfit/tools/scan_test.lua
lua UpgradeFinder/tools/scan_test.lua
lua QualityRating/tools/tooltip_test.lua
```

These use a fake game, so they catch mistakes in our code but can't see what Blizzard changed. Only step 7 can.

## 7. Check in the game

Commit the changes, but don't push yet. Then ask the user to:

1. Run `./install.sh`, or `powershell -ExecutionPolicy Bypass -File install.ps1` on Windows.
2. Fully restart the game. `/reload` doesn't pick up `.toc` changes.
3. Type `/console scriptErrors 1` so errors show.
4. Go through this list and report anything wrong, with a screenshot or the error text:

| Addon | Check |
| --- | --- |
| All | None are marked out of date in the addon menu, and each has an icon |
| ItemLevelTooltip | Gear tooltips end with the item level |
| CraftingThresholds | Hovering a recipe shows where it turns yellow, green and gray, matching its current color |
| QualityRating | Gear tooltips show a rating, `/qr` opens the settings, and plain stats don't cause "Has effects the rating doesn't count". With an "of the ..." item worn, the Equipped window next to another item shows the same rating as hovering the worn item itself. |
| ShinyThings | Quest objects sparkle. If they show an outline instead, `/shiny outlines` fixes it. |
| UpgradeFinder | A scan of all slots finishes without "Incomplete". Two results match their tooltips. Clicking one opens it on the buy page. |
| CraftingProfit | A scan with a 10s margin finishes without "Incomplete". For one craft, the ingredient costs match the Buy tab. |
| UpgradeFinder and CraftingProfit | After using both tabs, bags and combat work with no "action blocked" message |

Push once that's done, or if the user says to push without it.

## 8. Report

Tell the user, briefly:

- the old and new client builds
- what changed in each addon, and which needed nothing
- weights that moved noticeably
- anything skipped or still waiting, such as the simulator not being updated yet
- what they still need to check in the game

## What the auction house addons rely on

These were found by testing in the game on build 1.60.1, not from documentation. After a patch that touches the auction house, or if a scan acts strangely, check them again.

- **Never ask `SearchForItemKeys` for more than 100 items.** 200 disconnects the player. The limit is `MOST_ITEMS` in `CraftingProfit/Requests.lua`. Don't test higher numbers on someone's account.
- Browse results come cheapest first, 500 per page. UpgradeFinder stops at the budget because of this. If they're ever out of order, it notices and reads everything.
- The listings of a stackable item do *not* come cheapest first. CraftingProfit sorts them.
- A new item search erases the listings the game was holding, so they're copied as soon as they arrive.
- A row's lowest price was a real buyout in every case checked.
- `GetItemKeySampleLink` includes the stats of random endings. The name in it can be blank for a moment, which counts as not loaded.
- `C_SpellBook.IsSpellKnown` knows a character's recipes and weapon and armor types. `C_TradeSkillUI.GetRecipeInfo().learned` is only right while that profession's window is open.
- The auction house keeps 5%, rounded down. That's `CUT_PERCENT` in `CraftingProfit/Costs.lua`.
- The request limit can get stuck until the game is restarted, for Blizzard's own window too.

If the code alone can't settle a question, write a small throwaway addon that records the answers in its saved variables. Have the user run it once, then read the file from the game's `WTF` folder. Keep it out of git, and test it against a fake game first.
