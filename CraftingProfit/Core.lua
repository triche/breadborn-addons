local _, ns = ...

-- Temporary, to check the recipe and vendor data in the game. /cprofit, or /cprofit and part of a recipe's name.

local function Print(message)
    print("|cffffd100CraftingProfit:|r " .. message)
end

local function Money(copper)
    return ("%dg %ds %.1fc"):format(math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100)
end

local function DescribeItem(itemID, count)
    local item = ns.GetItemDetails(itemID)
    local text = ("%d x %s"):format(count, item and item.link or "item " .. itemID .. " (loading, try again)")
    local price, limited = ns.GetVendorPrice(itemID), ns.GetLimitedStock(itemID)
    if price then
        text = text .. ("  vendor %s each"):format(Money(price))
    elseif limited then
        text = text .. ("  limited: %s each, %d at %s in %s"):format(Money(limited.price), limited.stock, limited.vendor,
            limited.zone)
    end
    return text, item
end

SLASH_CRAFTINGPROFIT1 = "/cprofit"
SlashCmdList.CRAFTINGPROFIT = function(message)
    local recipes = ns.GetKnownRecipes()
    local wanted = strtrim(message):lower()
    if wanted == "" then
        local vendorOnly, cooldowns, waiting = 0, 0, 0
        for _, recipe in ipairs(recipes) do
            local item = ns.GetItemDetails(recipe.item)
            waiting = waiting + (item and 0 or 1)
            vendorOnly = vendorOnly + (item and not item.canAuction and 1 or 0)
            cooldowns = cooldowns + (recipe.cooldown and 1 or 0)
        end
        Print(("%d recipes known that make an item. %d can only be sold to a vendor, %d have a cooldown."):format(#recipes,
            vendorOnly, cooldowns))
        if waiting > 0 then
            Print(("%d items are still loading, so try again in a moment."):format(waiting))
        end
        return
    end
    local shown = 0
    for _, recipe in ipairs(recipes) do
        if shown < 5 and recipe.name:lower():find(wanted, 1, true) then
            shown = shown + 1
            local text, item = DescribeItem(recipe.item, recipe.made)
            local sale = item and (item.canAuction and "auction or vendor" or "vendor only") .. ", vendor pays "
                .. Money(item.sellPrice * recipe.made) or ""
            Print(("%s makes %s  (%s)%s"):format(recipe.name, text, sale,
                recipe.cooldown and ("  cooldown %.1f hours"):format(recipe.cooldown / 3600) or ""))
            for _, reagent in ipairs(recipe.reagents) do
                print("    " .. DescribeItem(reagent.item, reagent.count))
            end
        end
    end
    if shown == 0 then
        Print("You don't know a recipe with that in its name.")
    end
end
