local _, ns = ...

-- Reads an item's stats from its tooltip text. The wordings are the English client's.

local NUMBER = "([+-]?%d+%.?%d*)"

-- "+12 Strength". false: a stat we recognize but don't rate.
local PLAIN_STATS = {
    ["strength"] = "Strength",
    ["agility"] = "Agility",
    ["stamina"] = "Stamina",
    ["intellect"] = "Intellect",
    ["spirit"] = "Spirit",
    ["armor"] = "Armor",
    ["attack power"] = "AttackPower",
    ["armor penetration"] = "ArmorPenetration",
    ["block value"] = "BlockValue",
    ["weapon damage"] = "WeaponDamage",
    ["ranged attack power"] = false,
}

-- { pattern, stat, capture number, stat, capture number }. The capture number defaults to 1.
local PATTERNS = {
    { "^" .. NUMBER .. " armor$", "Armor" },
    { "^%(" .. NUMBER .. " damage per second%)$", "Dps" },
    { "^increases damage and healing done by magical spells and effects by up to " .. NUMBER .. "$", "SpellDamage", 1, "Healing", 1 },
    { "^increases spell damage and healing by up to " .. NUMBER .. "$", "SpellDamage", 1, "Healing", 1 },
    { "^increases damage and healing done by magical spells and effects of all party members within %d+ yards by up to " .. NUMBER .. "$", "SpellDamage", 1, "Healing", 1 },
    { "^increases healing done by up to " .. NUMBER .. " and damage done by up to " .. NUMBER .. " for all magical spells and effects$", "Healing", 1, "SpellDamage", 2 },
    { "^increases damage done by magical spells and effects by up to " .. NUMBER .. "$", "SpellDamage" },
    { "^increases healing done by magical spells and effects by up to " .. NUMBER .. "$", "Healing" },
    { "^increases healing done by magical spells and effects of all party members within %d+ yards by up to " .. NUMBER .. "$", "Healing" },
    { "^increases damage done by arcane spells and effects by up to " .. NUMBER .. "$", "ArcaneDamage" },
    { "^increases damage done by fire spells and effects by up to " .. NUMBER .. "$", "FireDamage" },
    { "^increases damage done by frost spells and effects by up to " .. NUMBER .. "$", "FrostDamage" },
    { "^increases damage done by nature spells and effects by up to " .. NUMBER .. "$", "NatureDamage" },
    { "^increases damage done by shadow spells and effects by up to " .. NUMBER .. "$", "ShadowDamage" },
    { "^increases damage done by holy spells and effects by up to " .. NUMBER .. "$", "HolyDamage" },
    { "^your spells pierce " .. NUMBER .. " magical resistances?$", "SpellPiercing" },
    { "^restores " .. NUMBER .. " mana per 5 sec$", "Mp5" },
    { "^restores " .. NUMBER .. " mana per 5 seconds to all party members within %d+ yards$", "Mp5" },
    { "^restores " .. NUMBER .. " health per 5 sec$", "Hp5" },
    { "^improves your chance to hit by " .. NUMBER .. "%%$", "Hit" },
    { "^improves your chance to hit with ranged weapons by " .. NUMBER .. "%%$", false },
    { "^improves your chance to get a critical strike by " .. NUMBER .. "%%$", "Crit" },
    { "^improves your chance to get a critical strike with melee and ranged attacks by " .. NUMBER .. "%%$", "MeleeCrit" },
    { "^improves your chance to get a critical strike with spells by " .. NUMBER .. "%%$", "SpellCrit" },
    { "^increases the spell critical chance of all party members within %d+ yards by " .. NUMBER .. "%%$", "SpellCrit" },
    { "^increases your attack speed and casting speed by " .. NUMBER .. "%%$", "Haste" },
    { "^reduces chance to be dodged or parried by " .. NUMBER .. "%%$", "Expertise" },
    { "^increased defense " .. NUMBER .. "$", "Defense" },
    { "^increases your chance to dodge an attack by " .. NUMBER .. "%%$", "Dodge" },
    { "^increases your chance to parry an attack by " .. NUMBER .. "%%$", "Parry" },
    { "^increases your chance to block attacks with a shield by " .. NUMBER .. "%%$", "Block" },
    { "^increases the block value of your shield by " .. NUMBER .. "$", "BlockValue" },
    { "^increases all resistances by " .. NUMBER .. "$", false },
}

-- Bonuses that only apply in some zones or against some enemies. The part before them always applies.
local CONDITIONAL_TAILS = {
    "%. this effect is .+$",
    "%. gain an additional .+$",
    "%. grants an additional .+$",
    ", doubled against .+$",
}

local EFFECT_PREFIXES = { "^equip:", "^use:", "^chance on hit:", "^set ?:", "^%(%d+%) set ?:" }

local function Add(stats, stat, amount)
    if stat and amount then
        stats[stat] = (stats[stat] or 0) + amount
    end
end

local function ReadStat(text, stats)
    for _, tail in ipairs(CONDITIONAL_TAILS) do
        text = text:gsub(tail, "")
    end
    text = text:gsub("%.$", "")

    local amount, name = text:match("^([+-]%d+) (.+)$")
    if amount then
        local stat = PLAIN_STATS[name]
        if stat ~= nil then
            Add(stats, stat, tonumber(amount))
            return true
        end
        return name:find("resistances?$") ~= nil
    end

    for _, entry in ipairs(PATTERNS) do
        local captures = { text:match(entry[1]) }
        if captures[1] then
            for i = 2, #entry, 2 do
                Add(stats, entry[i], tonumber(captures[entry[i + 1] or 1]))
            end
            return true
        end
    end
    return false
end

-- Adds the stats in one tooltip line to `stats`. Returns true if the line is an effect we can't put a number on.
function ns.ReadLine(line, stats)
    local text = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("(%d),(%d)", "%1%2"):lower()
    text = strtrim(text)
    for _, prefix in ipairs(EFFECT_PREFIXES) do
        if text:find(prefix) then
            return not (prefix == "^equip:" and ReadStat(strtrim((text:gsub(prefix, ""))), stats))
        end
    end
    ReadStat(text, stats)
    return false
end
