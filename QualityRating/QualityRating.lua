local ADDON_NAME, ns = ...

local OFF = "off"
local LABEL_R, LABEL_G, LABEL_B = 1, 0.82, 0
local VALUE_R, VALUE_G, VALUE_B = 1, 1, 1
local NOTE_R, NOTE_G, NOTE_B = 0.5, 0.5, 0.5
local UPGRADE_COLOR, DOWNGRADE_COLOR, SAME_COLOR = "ff40ff40", "ffff4040", "ff9d9d9d"

local MAIN_HAND, OFF_HAND, RANGED = 16, 17, 18
local SLOTS = {
    INVTYPE_HEAD = { 1 },
    INVTYPE_NECK = { 2 },
    INVTYPE_SHOULDER = { 3 },
    INVTYPE_CHEST = { 5 },
    INVTYPE_ROBE = { 5 },
    INVTYPE_WAIST = { 6 },
    INVTYPE_LEGS = { 7 },
    INVTYPE_FEET = { 8 },
    INVTYPE_WRIST = { 9 },
    INVTYPE_HAND = { 10 },
    INVTYPE_FINGER = { 11, 12 },
    INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { MAIN_HAND, OFF_HAND },
    INVTYPE_WEAPONMAINHAND = { MAIN_HAND },
    INVTYPE_2HWEAPON = { MAIN_HAND },
    INVTYPE_WEAPONOFFHAND = { OFF_HAND },
    INVTYPE_SHIELD = { OFF_HAND },
    INVTYPE_HOLDABLE = { OFF_HAND },
    INVTYPE_RANGED = { RANGED },
    INVTYPE_RANGEDRIGHT = { RANGED },
    INVTYPE_THROWN = { RANGED },
    INVTYPE_RELIC = { RANGED },
}

local PERCENT_STATS = {
    Hit = true, Crit = true, MeleeCrit = true, SpellCrit = true, Haste = true,
    Expertise = true, Dodge = true, Parry = true, Block = true,
}

local function IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

-- Spec choice ------------------------------------------------------------------

local function GetClassSpecs()
    local _, class = UnitClass("player")
    return ns.Weights[class] or {}
end

local function GetSelectedSpec()
    local key = QualityRatingCharDB and QualityRatingCharDB.spec
    for _, spec in ipairs(GetClassSpecs()) do
        if spec.key == key then
            return spec
        end
    end
end

-- Character totals -------------------------------------------------------------

local TOTALS = {
    MeleeHit = function() return GetCombatRatingBonus(CR_HIT_MELEE or 6), GetHitModifier() end,
    SpellHit = function() return GetCombatRatingBonus(CR_HIT_SPELL or 8), GetSpellHitModifier() end,
    Expertise = function() return (GetExpertise()) end,
    SpellPiercing = function() return GetSpellPenetration() end,
}
local lastTotals = {}

-- The game can hide these numbers from addons (in boss fights, for example), so keep the last ones we could read.
local function GetTotal(name)
    local a, b = TOTALS[name]()
    if not IsSecret(a) and not IsSecret(b) then
        lastTotals[name] = (a or 0) + (b or 0)
    end
    return lastTotals[name] or 0
end

-- Items ------------------------------------------------------------------------

-- Leaves out the enchant and gems, so a new item is compared fairly with an enchanted one.
local function GetBaseLink(link)
    local item = type(link) == "number" and ("item:" .. link) or link:match("item:[^|]+")
    return item and (item:gsub("^(item:%d+):[^:]*:[^:]*:[^:]*:[^:]*:[^:]*", "%1:::::"))
end

local function IsRed(color)
    if not color then
        return false
    end
    local r, g, b = color:GetRGB()
    return r > 0.9 and g < 0.2 and b < 0.2
end

local NOT_GEAR, LOADING = "not gear", "loading"

-- Returns { stats, equipLoc, unusable, unmetRequirement, unrated }, or nil and why: NOT_GEAR, or LOADING if the game
-- hasn't loaded it yet.
local function ReadItem(link)
    local baseLink = GetBaseLink(link)
    if not baseLink then
        return nil, NOT_GEAR
    end
    local _, _, _, equipLoc = C_Item.GetItemInfoInstant(baseLink)
    if not SLOTS[equipLoc] then
        return nil, NOT_GEAR
    end
    if not C_Item.IsItemDataCachedByID(baseLink) then
        return nil, LOADING
    end
    local data = C_TooltipInfo.GetHyperlink(baseLink)
    if not data or not data.lines then
        return nil, LOADING
    end

    local item = { stats = {}, equipLoc = equipLoc }
    for _, line in ipairs(data.lines) do
        local left, right = line.leftText, line.rightText
        if left and not IsSecret(left) then
            for text in left:gmatch("[^\n]+") do
                if ns.ReadLine(text, item.stats) then
                    item.unrated = true
                end
            end
            if IsRed(line.leftColor) then
                if left:find("^Classes:") then
                    item.unusable = true
                elseif left:find("^Requires ") and not left:find("^Requires Level") then
                    item.unmetRequirement = true
                end
            end
        end
        -- The armor or weapon type is red when the character can't use it.
        if right and not IsSecret(right) and right ~= "" and IsRed(line.rightColor) then
            item.unusable = true
        end
    end

    local stats = item.stats
    if stats.Dps then
        stats[SLOTS[equipLoc][1] == RANGED and "RangedDps" or "WeaponDps"] = stats.Dps
        stats.Dps = nil
    end
    return item
end

-- Rating -----------------------------------------------------------------------

-- How much a set of stats counts toward a cap, including the stats that help reach it.
local function GetCapProgress(stats, stat, cap)
    local amount = stats[stat] or 0
    for helper, share in pairs(cap.helpedBy or {}) do
        amount = amount + (stats[helper] or 0) * share
    end
    return amount
end

-- `others` is how far the character is toward each cap without this item.
local function Rate(stats, profile, level, others)
    local caps = profile.caps or {}
    local rating = 0
    local function Count(stat, value)
        if profile.scalePercentWithLevel and PERCENT_STATS[stat] then
            value = value * level / ns.MAX_LEVEL
        end
        rating = rating + value
    end

    for stat, amount in pairs(stats) do
        if not caps[stat] then
            Count(stat, (profile.weights[stat] or 0) * amount)
        end
    end
    for stat, cap in pairs(caps) do
        local amount = GetCapProgress(stats, stat, cap)
        local belowCap = math.min(amount, math.max(0, cap.cap - others[stat]))
        Count(stat, (profile.weights[stat] or 0) * belowCap + (cap.pastCap or 0) * (amount - belowCap))
    end
    return rating
end

local function GetOthers(profile, wornStats)
    local others = {}
    for stat, cap in pairs(profile.caps or {}) do
        local total = GetTotal(cap.from)
        for helper, share in pairs(cap.helpedBy or {}) do
            total = total + GetTotal(helper) * share
        end
        others[stat] = math.max(0, total - GetCapProgress(wornStats, stat, cap))
    end
    return others
end

-- Rates items against what the character is wearing. Worn items are read when first needed and then kept, so rating many
-- items with one rater is cheap. Make a new one when the gear, level or spec may have changed.
local Rater = {}
Rater.__index = Rater

local function NewRater(spec)
    local level = UnitLevel("player")
    return setmetatable({
        level = level,
        profile = level < ns.MAX_LEVEL and spec.leveling or spec.max,
        links = {},
        worn = {},
    }, Rater)
end

function Rater:GetWornLink(slot)
    if self.links[slot] == nil then
        self.links[slot] = GetInventoryItemLink("player", slot) or false
    end
    return self.links[slot] or nil
end

function Rater:GetWornEquipLoc(slot)
    local link = self:GetWornLink(slot)
    if link then
        return (select(4, C_Item.GetItemInfoInstant(link)))
    end
end

-- The sets of slots this item could go in. Each lists every slot the item would empty.
function Rater:GetSlotChoices(equipLoc)
    if equipLoc == "INVTYPE_2HWEAPON" then
        return { { MAIN_HAND, OFF_HAND } }
    end
    local choices = {}
    for _, slot in ipairs(SLOTS[equipLoc]) do
        local allowed = true
        if slot == OFF_HAND then
            if equipLoc == "INVTYPE_WEAPON" then
                -- Only offer the off hand to someone who is already dual wielding.
                local worn = self:GetWornEquipLoc(OFF_HAND)
                allowed = worn == "INVTYPE_WEAPON" or worn == "INVTYPE_WEAPONOFFHAND"
            else
                allowed = self:GetWornEquipLoc(MAIN_HAND) ~= "INVTYPE_2HWEAPON"
            end
        end
        if allowed then
            choices[#choices + 1] = { slot }
        end
    end
    return choices
end

-- What's worn in the slots: { rating, others, empty }, or nil if one of the items isn't loaded yet.
function Rater:GetWorn(slots)
    local key = table.concat(slots, "+")
    if self.worn[key] then
        return self.worn[key]
    end
    local total, empty = {}, true
    for _, slot in ipairs(slots) do
        local link = self:GetWornLink(slot)
        if link then
            empty = false
            local item = ReadItem(link)
            if not item then
                return nil
            end
            for stat, amount in pairs(item.stats) do
                total[stat] = (total[stat] or 0) + amount
            end
        end
    end
    local others = GetOthers(self.profile, total)
    self.worn[key] = { rating = Rate(total, self.profile, self.level, others), others = others, empty = empty }
    return self.worn[key]
end

function Rater:IsEquipped(link, guid, equipLoc)
    for _, slot in ipairs(SLOTS[equipLoc]) do
        local worn = self:GetWornLink(slot)
        if worn then
            if guid then
                if C_Item.GetItemGUID(ItemLocation:CreateFromEquipmentSlot(slot)) == guid then
                    return true
                end
            elseif GetBaseLink(worn) == GetBaseLink(link) then
                return true
            end
        end
    end
    return false
end

-- Compares with the worn item it would best replace. Returns:
--   rating      the item's own rating
--   equipped    true if it's worn itself; the fields below are then left out
--   worn        the rating of what it would replace, or nil if there's nothing to compare it with: it can't be worn
--               alongside the current gear (an off-hand with a two-hander), or see `wornLoading`
--   percent     how much better it is, or nil if `worn` is nil or about 0
--   emptySlot   true if it would replace nothing
--   wornLoading true if the game hasn't loaded a worn item it should be compared with
function Rater:Compare(link, guid, item)
    local profile, level = self.profile, self.level
    if self:IsEquipped(link, guid, item.equipLoc) then
        return { rating = Rate(item.stats, profile, level, GetOthers(profile, item.stats)), equipped = true }
    end

    local result, wornLoading
    for _, slots in ipairs(self:GetSlotChoices(item.equipLoc)) do
        local worn = self:GetWorn(slots)
        if worn then
            local rating = Rate(item.stats, profile, level, worn.others)
            if not result or rating - worn.rating > result.rating - result.worn then
                result = { rating = rating, worn = worn.rating, emptySlot = worn.empty }
            end
        else
            wornLoading = true
        end
    end
    result = result or { rating = Rate(item.stats, profile, level, GetOthers(profile, {})) }
    result.wornLoading = wornLoading
    if result.worn and result.worn >= 0.05 then
        result.percent = (result.rating - result.worn) / result.worn * 100
    end
    return result
end

local function FormatChange(result)
    if result.equipped then
        return ("|c%s(equipped)|r"):format(SAME_COLOR)
    end
    local change = result.rating - result.worn
    local color = (change > 0.05 and UPGRADE_COLOR) or (change < -0.05 and DOWNGRADE_COLOR) or SAME_COLOR
    if result.percent then
        return ("|c%s(%+.1f%%)|r"):format(color, result.percent)
    end
    return ("|c%s(%+.1f)|r"):format(color, change)
end

-- For other addons -------------------------------------------------------------

-- Everything else in this addon is private and may change. Add to this, but don't change what's here.
QualityRatingAPI = { version = 1 }

-- The key and name of the spec the player chose, or nil if ratings are off or their class has none.
function QualityRatingAPI.GetSpec()
    local spec = GetSelectedSpec()
    if spec then
        return spec.key, spec.name
    end
end

-- Returns an object to rate items with, or nil if there's no spec. It remembers the worn gear, so make a new one for each
-- batch of items.
--
-- rater:Rate(link) returns nil and "not gear" or "loading" (try again shortly), or a table with the fields described at
-- Rater:Compare, plus:
--   equipLoc          such as "INVTYPE_HEAD"
--   unusable          the character can't use this armor or weapon type, or is the wrong class
--   unmetRequirement  it needs something else they lack, such as a profession. Doesn't include the required level.
--   unrated           it has effects the rating doesn't count
function QualityRatingAPI.NewRater()
    local spec = GetSelectedSpec()
    if not spec then
        return nil
    end
    local rater = NewRater(spec)
    return {
        Rate = function(_, link)
            local item, problem = ReadItem(link)
            if not item then
                return nil, problem
            end
            local result = rater:Compare(link, nil, item)
            if result.wornLoading then
                return nil, LOADING
            end
            result.equipLoc = item.equipLoc
            result.unusable = item.unusable
            result.unmetRequirement = item.unmetRequirement
            result.unrated = item.unrated
            return result
        end,
    }
end

-- Tooltip ----------------------------------------------------------------------

local function GetTooltipItem(tooltip, data)
    if tooltip.GetItem then
        local _, link = tooltip:GetItem()
        if link and not IsSecret(link) then
            return link
        end
    end
    if not data then
        return nil
    end
    -- The "Equipped" comparison tooltips have no GetItem, only the worn item's GUID. An item ID alone won't do for those:
    -- random endings like "of the Owl" are only in the link, so the item would seem to have no stats.
    local guid = data.guid
    local link = guid and not IsSecret(guid) and C_Item.GetItemLinkByGUID(guid) or data.hyperlink or data.id
    if link and not IsSecret(link) then
        return link
    end
end

local function OnTooltipItem(tooltip, data)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then
        return
    end
    local spec = GetSelectedSpec()
    local link = spec and GetTooltipItem(tooltip, data)
    local item = link and ReadItem(link)
    if not item or item.unusable then
        return
    end

    local guid = data and data.guid
    if IsSecret(guid) then
        guid = nil
    end
    local result = NewRater(spec):Compare(link, guid, item)
    local text = ("%.1f"):format(result.rating)
    if result.equipped or result.worn then
        text = text .. " " .. FormatChange(result)
    end
    tooltip:AddDoubleLine(("Quality (%s)"):format(spec.name), text, LABEL_R, LABEL_G, LABEL_B, VALUE_R, VALUE_G, VALUE_B)
    if item.unrated then
        tooltip:AddLine("Has effects the rating doesn't count", NOTE_R, NOTE_G, NOTE_B)
    end
    tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnTooltipItem)

-- Settings ---------------------------------------------------------------------

local function GetSpecOptions()
    local container = Settings.CreateControlTextContainer()
    for _, spec in ipairs(GetClassSpecs()) do
        container:Add(spec.key, spec.name)
    end
    container:Add(OFF, "Off")
    return container:GetData()
end

local function SetUpSettings()
    QualityRatingCharDB = QualityRatingCharDB or {}
    local specs = GetClassSpecs()
    local default = specs[1] and specs[1].key or OFF
    if QualityRatingCharDB.spec ~= OFF and not GetSelectedSpec() then
        QualityRatingCharDB.spec = default
    end

    local category = Settings.RegisterVerticalLayoutCategory("Quality Rating")
    local setting = Settings.RegisterAddOnSetting(category, "QUALITYRATING_SPEC", "spec", QualityRatingCharDB,
        Settings.VarType.String, "Specialization", default)
    Settings.CreateDropdown(category, setting, GetSpecOptions,
        "Which specialization to rate items for on this character. The stat weights are in the addon's Weights.lua.")
    Settings.RegisterAddOnCategory(category)

    SLASH_QUALITYRATING1 = "/qr"
    SLASH_QUALITYRATING2 = "/qualityrating"
    SlashCmdList.QUALITYRATING = function()
        Settings.OpenToCategory(category:GetID())
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name == ADDON_NAME then
            self:UnregisterEvent("ADDON_LOADED")
            SetUpSettings()
        end
    else
        for total in pairs(TOTALS) do
            GetTotal(total)
        end
    end
end)
