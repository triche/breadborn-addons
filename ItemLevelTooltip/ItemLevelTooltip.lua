-- Set to true to also show item level on non-equippable items (reagents, consumables, etc.).
local SHOW_FOR_ALL_ITEMS = false

local ITEM_LEVEL_FORMAT = "ILvl %d"
local LINE_R, LINE_G, LINE_B = 1, 0.82, 0

local GetDetailedItemLevelInfo = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
local IsEquippableItem = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem

local function IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

local function GetItemLevel(item)
    if not item or IsSecret(item) or not GetDetailedItemLevelInfo then
        return nil
    end

    if not SHOW_FOR_ALL_ITEMS and IsEquippableItem and not IsEquippableItem(item) then
        return nil
    end

    local ok, itemLevel = pcall(GetDetailedItemLevelInfo, item)
    if not ok or IsSecret(itemLevel) or type(itemLevel) ~= "number" or itemLevel <= 0 then
        return nil
    end
    return itemLevel
end

local function AddItemLevelLine(tooltip, item)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then
        return
    end

    local itemLevel = GetItemLevel(item)
    if not itemLevel then
        return
    end

    tooltip:AddLine(ITEM_LEVEL_FORMAT:format(itemLevel), LINE_R, LINE_G, LINE_B)
    tooltip:Show()
end

local function GetTooltipItem(tooltip, data)
    if tooltip.GetItem then
        local _, link = tooltip:GetItem()
        if link and not IsSecret(link) then
            return link
        end
    end
    if data then
        return data.hyperlink or data.id
    end
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    -- Post-calls run after the tooltip has added all of its own lines, so ours lands at the bottom.
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        AddItemLevelLine(tooltip, GetTooltipItem(tooltip, data))
    end)
else
    local function OnTooltipSetItem(tooltip)
        AddItemLevelLine(tooltip, GetTooltipItem(tooltip))
    end
    for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip, ShoppingTooltip1, ShoppingTooltip2 }) do
        if tooltip then
            tooltip:HookScript("OnTooltipSetItem", OnTooltipSetItem)
        end
    end
end
