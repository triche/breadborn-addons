local _, ns = ...

-- What ingredients cost at vendors. The game doesn't say what vendors sell, so this starts from a short list and learns the
-- rest from each vendor the player opens.

-- Always in stock:  db.vendorPrices[item] = { price, for how many }
-- Limited stock:    db.limitedStock[item] = { price, for how many, stock = the most seen, vendor, zone }
-- Both are shared by all the player's characters. The latest price seen wins, since a reputation discount can change it.
local function GetDB()
    CraftingProfitDB = CraftingProfitDB or {}
    CraftingProfitDB.vendorPrices = CraftingProfitDB.vendorPrices or {}
    CraftingProfitDB.limitedStock = CraftingProfitDB.limitedStock or {}
    return CraftingProfitDB
end

-- The price of one at a vendor that always has it, or nil. It can be a fraction of a copper, because some are only priced
-- by the stack.
function ns.GetVendorPrice(itemID)
    local price = GetDB().vendorPrices[itemID] or ns.VENDOR_PRICES[itemID]
    return price and price[1] / price[2]
end

-- Returns { price, stock, vendor, zone } for an item vendors only have a few of, or nil.
function ns.GetLimitedStock(itemID)
    local seen = GetDB().limitedStock[itemID]
    if seen and not ns.GetVendorPrice(itemID) then
        return {
            price = seen[1] / seen[2],
            stock = math.max(1, seen.stock), -- It may only ever have been seen sold out.
            vendor = seen.vendor,
            zone = seen.zone,
        }
    end
end

local function ReadVendor()
    local db = GetDB()
    local vendor, zone = UnitName("npc"), GetRealZoneText()
    for i = 1, GetMerchantNumItems() do
        local itemID, info = GetMerchantItemID(i), C_MerchantFrame.GetItemInfo(i)
        if itemID and info and info.price > 0 and not info.hasExtendedCost and ns.IsIngredient(itemID) then
            if info.numAvailable < 0 then
                db.vendorPrices[itemID] = { info.price, info.stackCount }
            else
                local before = db.limitedStock[itemID]
                local sameVendor = before and before.vendor == vendor and before.zone == zone
                db.limitedStock[itemID] = {
                    info.price, info.stackCount,
                    stock = math.max(info.numAvailable, sameVendor and before.stock or 0),
                    vendor = vendor,
                    zone = zone,
                }
            end
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_UPDATE")
events:SetScript("OnEvent", ReadVendor)
