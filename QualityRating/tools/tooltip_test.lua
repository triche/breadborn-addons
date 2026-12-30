-- Tests which item a tooltip's rating is for, using a fake game.
--
-- Usage: lua QualityRating/tools/tooltip_test.lua

local FOLDER = arg[0]:match("^(.*)tools/[^/]*$") or "./"

-- The random ending is only in the link's bonus ID (12717). Without it, the item has nothing but armor.
local WORN_LINK = "|cff1eff00|Hitem:14113::::::::12:1482:::1:12717::::::|h[Aboriginal Sash of the Owl]|h|r"
local WORN_GUID = "Item-1-0-WORN"
local WHITE = { GetRGB = function() return 1, 1, 1 end }

local onTooltip

function strtrim(text) return text:match("^%s*(.-)%s*$") end
function UnitClass() return "Mage", "MAGE" end
function UnitLevel() return 12 end
function GetCombatRatingBonus() return 0 end
function GetSpellHitModifier() return 0 end
function GetInventoryItemLink(_, slot) return slot == 6 and WORN_LINK or nil end
function CreateFrame() return { RegisterEvent = function() end, SetScript = function() end } end
ItemLocation = { CreateFromEquipmentSlot = function(_, slot) return slot end }
Enum = { TooltipDataType = { Item = 0 } }
TooltipDataProcessor = { AddTooltipPostCall = function(_, callback) onTooltip = callback end }
C_Item = {
    GetItemInfoInstant = function() return 14113, "", "", "INVTYPE_WAIST" end,
    IsItemDataCachedByID = function() return true end,
    GetItemGUID = function(slot) return slot == 6 and WORN_GUID or nil end,
    GetItemLinkByGUID = function(guid) return guid == WORN_GUID and WORN_LINK or nil end,
}
C_TooltipInfo = {
    GetHyperlink = function(link)
        local lines = { { leftText = "16 Armor", leftColor = WHITE } }
        if link:find(":12717:", 1, true) then
            lines[2] = { leftText = "+2 Intellect", leftColor = WHITE }
            lines[3] = { leftText = "+2 Spirit", leftColor = WHITE }
        end
        return { lines = lines }
    end,
}

local ns = {}
for _, file in ipairs({ "Weights.lua", "Stats.lua", "QualityRating.lua" }) do
    assert(loadfile(FOLDER .. file))("QualityRating", ns)
end
QualityRatingCharDB = { spec = "arcane" }

local function GetRatingText(data, getItem)
    local text
    onTooltip({
        GetItem = getItem,
        AddDoubleLine = function(_, _, right) text = right end,
        AddLine = function() end,
        Show = function() end,
    }, data)
    return text
end

local EXPECTED = "3.4 |cff9d9d9d(equipped)|r"

local function Check(name, actual)
    assert(actual == EXPECTED, ("%s: expected %s, got %s"):format(name, EXPECTED, tostring(actual)))
    print("ok   " .. name)
end

Check("hovering the worn item", GetRatingText({ guid = WORN_GUID, id = 14113 }, function() return "", WORN_LINK end))
Check("the Equipped window, which has no GetItem", GetRatingText({ guid = WORN_GUID, id = 14113 }))
