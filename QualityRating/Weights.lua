local _, ns = ...

--[[
Stat weights. This is the file to edit when the game changes; type /reload in game afterwards.

    rating = sum of (amount of the stat on the item x its weight)

Weights only matter relative to each other within one spec, so ratings from different specs can't be compared.
Stats left out are worth 0.

After a patch, tools/simulate.sh reruns the simulations behind these numbers. tools/results has its output.

Per point:  Strength Agility Stamina Intellect Spirit Armor AttackPower SpellDamage ArcaneDamage FireDamage
            FrostDamage NatureDamage ShadowDamage HolyDamage Healing SpellPiercing ArmorPenetration Mp5 Hp5
            Defense BlockValue WeaponDamage ("+1 Weapon Damage" on armor)
            WeaponDps (melee weapons) RangedDps (wands, bows, guns)
Per 1%:     Hit Crit MeleeCrit SpellCrit Haste Expertise Dodge Parry Block
            (Crit covers both kinds. MeleeCrit and SpellCrit are for the few items that give only one.)

caps:       the stat counts in full until your character reaches `cap` percent, and `pastCap` per 1% after that.
            `from` is the character sheet value to check: "MeleeHit", "SpellHit" or "Expertise".
            `helpedBy` lists other stats that help reach the cap, and how much each point counts (SpellPiercing only).
scalePercentWithLevel:
            multiplies the per-1% weights by level / 60. 1% crit adds 1% of your damage, which is little at low
            level, while a point of Strength or Spell Damage adds about the same at any level.

To add a spec, add an entry to its class, or a new class using its file name ("WARRIOR", "PRIEST", ...).
It appears in the settings menu by itself. Don't change a `key` later; it's what characters save.
]]

ns.MAX_LEVEL = 60

ns.Weights = {
    MAGE = {
        {
            key = "arcane",
            name = "Arcane",

            -- 1 Spell Damage = 1.
            -- Measured with the WoWSims Forever simulator (github.com/wowsims/forever, commit 415a757, 2026-12-24)
            -- by tools/mage_ep_test.go: 3 minute boss fight, average of its pre-raid and raid gear sets.
            -- WoWSims publishes no Arcane weights of its own. Guides put Intellect nearer 0.5; the simulator
            -- values it higher because Arcane Blast and Arcane Wrath both scale with it.
            -- In longer fights where mana runs out, Spirit and Mp5 rise a lot and Haste falls.
            max = {
                weights = {
                    SpellDamage = 1,
                    ArcaneDamage = 0.89,
                    FireDamage = 0.11,
                    Intellect = 1.05,
                    Spirit = 0.4,
                    Mp5 = 0.4,
                    SpellPiercing = 3,
                    Hit = 14.1,
                    Crit = 10.8,
                    SpellCrit = 10.8,
                    Haste = 6.8,
                    Stamina = 0.1, -- Not simulated; a tie-breaker.
                },
                caps = {
                    Hit = { from = "SpellHit", cap = 17, pastCap = 0 }, -- Raid boss.
                },
            },

            -- ESTIMATE. Damage stats are from the same simulator without raid buffs or consumables in a 1 minute
            -- fight. Spirit, Mp5, Stamina, Frost and wand DPS are judgement calls for questing.
            leveling = {
                scalePercentWithLevel = true,
                weights = {
                    SpellDamage = 1,
                    ArcaneDamage = 0.89,
                    FireDamage = 0.11,
                    FrostDamage = 0.35,
                    Intellect = 1.2,
                    Spirit = 0.5,
                    Mp5 = 0.6,
                    Stamina = 0.3,
                    RangedDps = 2,
                    SpellPiercing = 2.5,
                    Hit = 7.7,
                    Crit = 8.2,
                    SpellCrit = 8.2,
                    Haste = 5.3,
                },
                caps = {
                    Hit = { from = "SpellHit", cap = 6, pastCap = 0 }, -- Enemies 2 levels above you.
                },
            },
        },
        {
            key = "frost",
            name = "Frost",

            -- 1 Spell Damage = 1.
            -- Measured like Arcane (commit 415a757, 2026-12-24): average of the simulator's two Frost builds and its
            -- pre-raid and raid gear sets. Single target, where Arcane damage does nothing for Frost.
            max = {
                weights = {
                    SpellDamage = 1,
                    FrostDamage = 1,
                    Intellect = 0.44,
                    Spirit = 0.29,
                    Mp5 = 0.55,
                    SpellPiercing = 2.2, -- For damage. It also counts as hit, below.
                    Hit = 16.3,
                    Crit = 9.7,
                    SpellCrit = 9.7,
                    Haste = 9.9,
                    Stamina = 0.1, -- Not simulated; a tie-breaker.
                },
                caps = {
                    -- Raid boss. Spells that slow, like Frostbolt, also miss 1/6% less for each point of Spell
                    -- Piercing. WoWSims counted it in 5 million casts from raid logs (its docs/evidence/EV-0301).
                    -- With usual gear and Arcane Subtlety, that puts the cap near 11-12% hit, not guides' 17%.
                    Hit = { from = "SpellHit", cap = 17, pastCap = 0, helpedBy = { SpellPiercing = 1 / 6 } },
                },
            },

            -- ESTIMATE, made like Arcane's.
            leveling = {
                scalePercentWithLevel = true,
                weights = {
                    SpellDamage = 1,
                    FrostDamage = 1,
                    Intellect = 0.7,
                    Spirit = 0.4,
                    Mp5 = 0.5,
                    Stamina = 0.3,
                    RangedDps = 2,
                    SpellPiercing = 1.8,
                    Hit = 11.1,
                    Crit = 8.2,
                    SpellCrit = 8.2,
                    Haste = 8.3,
                },
                caps = {
                    -- Enemies 2 levels above you.
                    Hit = { from = "SpellHit", cap = 6, pastCap = 0, helpedBy = { SpellPiercing = 1 / 6 } },
                },
            },
        },
    },

    PALADIN = {
        {
            key = "retribution",
            name = "Retribution",

            -- 1 Attack Power = 1.
            -- WoWSims Forever's published weights for the Unsealed Wrath build (ui/specs/paladin/retribution/presets.ts,
            -- commit 415a757), converted to per 1% like Enhancement's. Wowhead's guide gives similar values.
            -- The Holy Shock build differs mainly in Spell Damage (1.76) and Hit (59.6).
            -- Assumes a two-handed weapon. Weapon speed isn't rated: Seal of Command wants slow, Seal of
            -- Righteousness wants fast.
            max = {
                weights = {
                    WeaponDps = 14.25,
                    WeaponDamage = 4.1, -- 1 damage per swing of a 3.5 speed weapon, as WeaponDps.
                    AttackPower = 1,
                    Strength = 2.4,
                    Agility = 1.79,
                    Intellect = 1.11,
                    Mp5 = 0.03,
                    SpellDamage = 1.46,
                    HolyDamage = 1.46,
                    SpellPiercing = 0.17,
                    ArmorPenetration = 0.25,
                    Hit = 67.3,
                    Expertise = 53.4,
                    Crit = 34.4,
                    MeleeCrit = 31, -- This split and hit's pastCap are from tools/melee_ep_test.go.
                    SpellCrit = 2.3,
                    Haste = 20.7,
                    Stamina = 0.2, -- Not simulated; a tie-breaker.
                },
                caps = {
                    Hit = { from = "MeleeHit", cap = 8, pastCap = 5.2 }, -- Past 8% it still helps spells.
                    Expertise = { from = "Expertise", cap = 6.5, pastCap = 0 },
                },
            },

            -- ESTIMATE. Damage stats are from tools/melee_ep_test.go: no buffs or consumables, 1 minute fight.
            -- Intellect, Spirit, Mp5 and Stamina are judgement calls for questing.
            leveling = {
                scalePercentWithLevel = true,
                weights = {
                    WeaponDps = 14.3,
                    WeaponDamage = 4.1,
                    AttackPower = 1,
                    Strength = 2.2,
                    Agility = 1.7,
                    Intellect = 1.5,
                    Spirit = 0.5,
                    Mp5 = 1,
                    Stamina = 0.9,
                    SpellDamage = 1.85,
                    HolyDamage = 1.85,
                    ArmorPenetration = 0.1,
                    Hit = 52,
                    Expertise = 41,
                    Crit = 37.8,
                    MeleeCrit = 34.4,
                    SpellCrit = 2.6,
                    Haste = 21.3,
                },
                caps = {
                    Hit = { from = "MeleeHit", cap = 5.4, pastCap = 0 }, -- Enemies 2 levels above you.
                    Expertise = { from = "Expertise", cap = 5.4, pastCap = 0 },
                },
            },
        },
    },

    SHAMAN = {
        {
            key = "enhancement",
            name = "Enhancement",

            -- 1 Attack Power = 1.
            -- WoWSims Forever's published pre-raid weights (ui/specs/shaman/enhancement/presets.ts, commit 55cd938).
            -- It lists them per rating point; here they are per 1% (10 hit, 14 crit, 10 haste, 10 expertise rating).
            -- Assumes a two-handed weapon. Weapon speed isn't rated: guides want 3.3 or slower.
            max = {
                weights = {
                    WeaponDps = 14.44,
                    WeaponDamage = 4.4, -- 1 damage per swing of a 3.3 speed weapon, as WeaponDps.
                    AttackPower = 1,
                    Strength = 2.2,
                    Agility = 1.54,
                    Intellect = 2.21,
                    Spirit = 0.28,
                    SpellDamage = 1.38,
                    FireDamage = 0.69,
                    NatureDamage = 0.69,
                    SpellPiercing = 3.09,
                    ArmorPenetration = 0.39,
                    Hit = 77,
                    Expertise = 50.2,
                    Crit = 40.7,
                    MeleeCrit = 26.6, -- Crit split in the proportion measured by tools/melee_ep_test.go.
                    SpellCrit = 14.1,
                    Haste = 25.2,
                    Stamina = 0.2, -- Not simulated; a tie-breaker.
                },
                caps = {
                    -- Maelstrom Weapon's 9% spell hit means spells are capped at 8% too.
                    Hit = { from = "MeleeHit", cap = 8, pastCap = 0 },
                    Expertise = { from = "Expertise", cap = 6.5, pastCap = 0 },
                },
            },

            -- ESTIMATE. The level 60 weights with more Stamina, Spirit and Mp5 for questing.
            leveling = {
                scalePercentWithLevel = true,
                weights = {
                    WeaponDps = 14.44,
                    WeaponDamage = 4.4,
                    AttackPower = 1,
                    Strength = 2.2,
                    Agility = 1.54,
                    Intellect = 2.2,
                    Spirit = 0.5,
                    Mp5 = 1,
                    Stamina = 0.9,
                    SpellDamage = 1.38,
                    FireDamage = 0.69,
                    NatureDamage = 0.69,
                    ArmorPenetration = 0.39,
                    Hit = 77,
                    Expertise = 50.2,
                    Crit = 40.7,
                    MeleeCrit = 26.6,
                    SpellCrit = 14.1,
                    Haste = 25.2,
                },
                caps = {
                    Hit = { from = "MeleeHit", cap = 5.4, pastCap = 0 }, -- Enemies 2 levels above you.
                    Expertise = { from = "Expertise", cap = 5.4, pastCap = 0 },
                },
            },
        },
        {
            key = "restoration",
            name = "Restoration",

            -- 1 Healing = 1. Gear with "damage and healing" counts as Healing.
            -- WoWSims publishes no Restoration weights. Measured with its simulator (commit 415a757, 2026-12-24) by
            -- tools/restoration_shaman_ep_test.go in Icy Veins' pre-raid gear, casting Chain Heal nonstop.
            -- Healing weights depend on whether you run out of mana, so these are the average of a 3 minute fight,
            -- where mana lasts, and a 5 minute one, where it doesn't:
            --                Intellect  Spirit  Mp5   1% Crit  1% Haste
            --     3 minutes       0.07    0.01  0.01      2.8      12.7
            --     5 minutes       1.24    1.07  2.24     14.1       1.1
            -- If you often run out of mana, move toward the second row; if you never do, toward the first.
            max = {
                weights = {
                    Healing = 1,
                    Intellect = 0.66,
                    Spirit = 0.54,
                    Mp5 = 1.13,
                    Crit = 8.5,
                    SpellCrit = 8.5,
                    Haste = 6.9,
                    Stamina = 0.1, -- Not simulated; a tie-breaker.
                },
            },

            -- ESTIMATE, not simulated: heals dungeons, and kills things with damage spells in between.
            leveling = {
                scalePercentWithLevel = true,
                weights = {
                    Healing = 1,
                    SpellDamage = 0.5,
                    NatureDamage = 0.4,
                    Intellect = 0.9,
                    Spirit = 0.6,
                    Mp5 = 1.5,
                    Stamina = 0.4,
                    Crit = 8.5,
                    SpellCrit = 8.5,
                    Haste = 5,
                },
            },
        },
    },
}
