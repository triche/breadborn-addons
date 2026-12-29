local _, ns = ...

-- Temporary, until there's a tab. /cprofit 10s max 2g scans and prints the results, and /cprofit show 1 prints the
-- ingredients of the first one.

local MOST_LINES = 12
local COPPER = { g = 10000, s = 100, c = 1 }
local SOURCES = { auction = "auction house", vendor = "vendor", limited = "limited vendor stock" }

local printed = {} -- The entries last printed, by number.
local waiting = false

local function Print(message)
    print("|cffffd100CraftingProfit:|r " .. message)
end

local function Money(copper)
    local sign = copper < 0 and "-" or ""
    copper = math.ceil(math.abs(copper) - 0.0001)
    local parts = {}
    for _, unit in ipairs({ "g", "s", "c" }) do
        local amount = math.floor(copper / COPPER[unit])
        copper = copper % COPPER[unit]
        if amount > 0 then
            parts[#parts + 1] = amount .. unit
        end
    end
    return #parts > 0 and sign .. table.concat(parts, " ") or "0c"
end

local function Link(itemID)
    local item = ns.GetItemDetails(itemID)
    return item and item.link or "item " .. itemID
end

local function PrintSummary(label, summary)
    print(("     %scost %s%s, profit %s%s, can make %d%s"):format(label, summary.estimated and "~" or "", Money(summary.cost),
        summary.estimated and "~" or "", Money(summary.profit), summary.count, summary.count == 99 and "+" or ""))
end

local function PrintEntry(number, entry)
    local recipe = entry.result.recipe
    local forSale = ns.GetScan().forSale[recipe.item] or 0
    print((" %d. %s%s  %s %s%s%s"):format(number, recipe.made > 1 and recipe.made .. " x " or "", Link(recipe.item),
        entry.toVendor and "vendor pays" or "sells for", Money(entry.income),
        entry.toVendor and "" or (", %d for sale"):format(forSale),
        recipe.cooldown and (", %.0f hour cooldown"):format(recipe.cooldown / 3600) or ""))
    if entry.usual then
        PrintSummary("", entry.usual)
    end
    if entry.limited then
        PrintSummary("with vendor stock: ", entry.limited)
    end
end

local function PrintIngredients(nodes, indent)
    for _, node in ipairs(nodes) do
        local how = {}
        for i, part in ipairs(node.parts or {}) do
            how[i] = (#node.parts > 1 and part.count .. " from " or "") .. SOURCES[part.source]
            if part.source == "limited" then
                local stock = ns.GetLimitedStock(node.item)
                how[i] = ("%s (%d at %s, %s)"):format(how[i], stock.stock, stock.vendor, stock.zone)
            end
        end
        if node.recipe then
            how[#how + 1] = ("craft it %d time%s"):format(node.crafts, node.crafts == 1 and "" or "s")
        end
        print(("%s%d x %s  %s  %s, have %d"):format(indent, node.count, Link(node.item), Money(node.cost),
            table.concat(how, ", "), C_Item.GetItemCount(node.item)))
        if node.ingredients then
            PrintIngredients(node.ingredients, indent .. "     ")
        end
    end
end

local function PrintList(title, entries)
    if #entries > 0 then
        Print(("%s (%d)"):format(title, #entries))
        for i = 1, math.min(MOST_LINES, #entries) do
            printed[#printed + 1] = entries[i]
            PrintEntry(#printed, entries[i])
        end
    end
end

function ns.OnChange()
    if not waiting or ns.IsScanning() or not ns.GetScan() then
        return
    end
    waiting = false
    printed = {}
    local auctions, vendors = ns.GetLists()
    PrintList("Sell on the auction house", auctions)
    PrintList("Sell to a vendor", vendors)
    Print(ns.GetStatus())
    Print(("%d requests, %.1f seconds. /cprofit show 1 lists what the first one needs."):format(
        ns.numRequests - ns.startRequests, GetTime() - ns.startTime))
end

local function ParseMoney(text)
    local total, rest = 0, text:gsub("(%d+)%s*([gsc])", "")
    for amount, unit in text:gmatch("(%d+)%s*([gsc])") do
        total = total + tonumber(amount) * COPPER[unit]
    end
    return strtrim(rest) == "" and total or nil
end

SLASH_CRAFTINGPROFIT1 = "/cprofit"
SlashCmdList.CRAFTINGPROFIT = function(message)
    message = strtrim(message):lower()
    local number = message:match("^show (%d+)$")
    if number then
        local entry = ns.GetScan() and printed[tonumber(number)]
        if not entry then
            Print("There's no result with that number. Scan first.")
            return
        end
        PrintEntry(tonumber(number), entry)
        for _, summary in ipairs({ entry.usual or false, entry.limited or false }) do
            if summary then
                Print(summary == entry.limited and "With vendor stock:" or "Ingredients for one craft:")
                PrintIngredients(summary.offer.ingredients, "     ")
                if summary.offer.savings > 0 then
                    print("     Your bags cover " .. Money(summary.offer.savings) .. " of this.")
                end
            end
        end
        if entry.vendorIncome then
            print("     A vendor would pay " .. Money(entry.vendorIncome) .. ".")
        end
        return
    elseif message == "stop" then
        ns.StopScanning()
        return
    end

    local marginText, maxText = message:match("^(.-)%s*max (.+)$")
    local margin, maxCost = ParseMoney(marginText or message), maxText and ParseMoney(maxText) or 0
    if not margin or maxText and maxCost == 0 then
        Print("Try /cprofit 10s max 2g: the least profit you want and the most a craft may cost, both optional.")
    elseif ns.IsScanning() then
        Print("Already scanning. Type /cprofit stop to stop.")
    else
        ns.settings.margin, ns.settings.maxCost = margin, maxCost
        ns.startTime, ns.startRequests = GetTime(), ns.numRequests
        ns.Scan()
        if ns.IsScanning() then
            waiting = true
            Print("Scanning...")
        else
            Print("Open the auction house first.")
        end
    end
end
