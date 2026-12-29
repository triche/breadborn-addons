local _, ns = ...

-- What the character can make, and what each recipe needs. All of it works without opening a profession window.

-- Returns { id, name, item, made, reagents = { { item, count }, ... }, cooldown }, or nil if it doesn't make an item.
-- `made` is the fewest it can make, and `cooldown` is in seconds or nil.
local function ReadRecipe(recipeID)
    local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
    if not schematic or not schematic.outputItemID then
        return nil
    end
    local reagents = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        if slot.required then
            reagents[#reagents + 1] = { item = slot.reagents[1].itemID, count = slot.quantityRequired }
        end
    end
    return {
        id = recipeID,
        name = schematic.name,
        item = schematic.outputItemID,
        made = math.max(1, schematic.quantityMin),
        reagents = reagents,
        cooldown = ns.COOLDOWNS[recipeID],
    }
end

function ns.GetKnownRecipes()
    local recipes = {}
    for _, recipeID in ipairs(ns.RECIPES) do
        -- C_TradeSkillUI also has a "learned" flag, but it's only right while that profession's window is open.
        if C_SpellBook.IsSpellKnown(recipeID) then
            recipes[#recipes + 1] = ReadRecipe(recipeID)
        end
    end
    return recipes
end

-- Whether any recipe uses the item, known or not.
local ingredients
function ns.IsIngredient(itemID)
    if not ingredients then
        ingredients = {}
        for _, recipeID in ipairs(ns.RECIPES) do
            local recipe = ReadRecipe(recipeID)
            for _, reagent in ipairs(recipe and recipe.reagents or {}) do
                ingredients[reagent.item] = true
            end
        end
    end
    return ingredients[itemID] or false
end

-- Returns { name, link, quality, icon, sellPrice, canAuction }, or nil if the game hasn't loaded the item yet. It's asked to
-- load it then, so try again shortly.
local details = {}
function ns.GetItemDetails(itemID)
    if details[itemID] then
        return details[itemID]
    end
    local name, link, quality, _, _, _, _, _, _, icon, sellPrice, _, _, bindType = C_Item.GetItemInfo(itemID)
    if not name then
        C_Item.RequestLoadItemDataByID(itemID)
        return nil
    end
    details[itemID] = {
        name = name,
        link = link,
        quality = quality,
        icon = icon,
        sellPrice = sellPrice or 0, -- What a vendor pays for one.
        canAuction = bindType ~= Enum.ItemBind.OnAcquire and bindType ~= Enum.ItemBind.Quest and not ns.RANDOM_ITEMS[itemID],
    }
    return details[itemID]
end
