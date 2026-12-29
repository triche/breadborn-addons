local ADDON_NAME, ns = ...

-- Settings, the current scan, and what to list from it.

-- Both are in copper. A margin of 0 means any profit, and a maxCost of 0 means no limit.
local DEFAULTS = { margin = 0, maxCost = 0 }

ns.settings = CopyTable(DEFAULTS)

local isOpen = false
local opened = {} -- [recipe] = true for crafts whose ingredients are shown.
local scan -- The latest one, or nil. It's forgotten when the auction house closes, since prices go out of date.

local function Notify()
    if ns.OnChange then
        ns.OnChange()
    end
end

-- What to list -----------------------------------------------------------------

-- Returns what an offer comes to for a certain income, or nil: { offer, cost, profit, count, estimated }. `count` is how
-- many crafts in a row earn at least minProfit.
local function Summarize(offer, income, minProfit)
    if offer and income then
        return {
            offer = offer,
            cost = offer.costs[1],
            profit = income - offer.costs[1],
            count = ns.CountCrafts(offer, income, minProfit),
            estimated = offer.estimated,
        }
    end
end

local function IsGoodEnough(summary, minProfit)
    local maxCost = ns.settings.maxCost
    return summary ~= nil and summary.profit >= minProfit and (maxCost == 0 or summary.cost <= maxCost)
end

-- Returns how to list a craft, or nil if it isn't worth it:
--   result, income
--   toVendor       true if it should be sold to a vendor. The margin doesn't apply to those, only that there's a profit.
--   usual, limited as in Summarize, without and with vendors' limited stock. Either can be nil.
--   needsStock     true if it's only worth it with the limited stock
--   vendorIncome   for auctions, what a vendor would pay instead, if that's a profit too
local function Describe(result)
    local function Try(income, minProfit, toVendor)
        local entry = {
            result = result, income = income, toVendor = toVendor,
            usual = Summarize(result.usual, income, minProfit),
            limited = Summarize(result.limited, income, minProfit),
        }
        if IsGoodEnough(entry.usual, minProfit) then
            return entry
        elseif IsGoodEnough(entry.limited, minProfit) then
            entry.needsStock = true
            return entry
        end
    end
    local toVendor = Try(result.vendorIncome, 1, true)
    local toAuction = Try(result.auctionIncome, math.max(1, ns.settings.margin), false)
    if toAuction then
        toAuction.vendorIncome = toVendor and result.vendorIncome
    end
    return toAuction or toVendor
end

local function GetProfit(entry)
    return entry.needsStock and entry.limited.profit or entry.usual.profit
end

local function BetterEntry(a, b)
    if (a.needsStock or false) ~= (b.needsStock or false) then
        return not a.needsStock
    elseif GetProfit(a) ~= GetProfit(b) then
        return GetProfit(a) > GetProfit(b)
    end
    return a.result.recipe.id < b.result.recipe.id
end

-- Returns two lists of crafts, as in Describe and best first: ones to auction and ones to sell to a vendor.
function ns.GetLists()
    local auctions, vendors = {}, {}
    for _, result in ipairs(scan and scan.results or {}) do
        local entry = Describe(result)
        if entry then
            table.insert(entry.toVendor and vendors or auctions, entry)
        end
    end
    table.sort(auctions, BetterEntry)
    table.sort(vendors, BetterEntry)
    return auctions, vendors
end

-- Rows ---------------------------------------------------------------------------

-- Adds a row for each ingredient, with the ones needed to craft it below it.
local function AddIngredients(rows, nodes, depth)
    for _, node in ipairs(nodes) do
        local fromAuction = false
        for _, part in ipairs(node.parts or {}) do
            fromAuction = fromAuction or part.source == "auction"
        end
        rows[#rows + 1] = {
            kind = "ingredient", depth = depth,
            item = node.item, count = node.count, cost = math.ceil(node.cost - 0.0001),
            have = scan.market.owned[node.item] or 0,
            parts = node.parts, crafts = node.crafts, fromSpare = node.fromSpare,
            canOpen = fromAuction and scan.keys[node.item] ~= nil,
        }
        if node.ingredients then
            AddIngredients(rows, node.ingredients, depth + 1)
        end
    end
end

local function AddDetails(rows, summary)
    AddIngredients(rows, summary.offer.ingredients, 1)
    if summary.offer.savings > 0 then
        rows[#rows + 1] = { kind = "savings", amount = summary.offer.savings }
    end
end

local function AddCrafts(rows, title, entries)
    if #entries == 0 then
        return
    end
    rows[#rows + 1] = { kind = "heading", text = ("%s (%d)"):format(title, #entries) }
    for _, entry in ipairs(entries) do
        local recipe = entry.result.recipe
        local isOpened = opened[recipe.id] or false
        rows[#rows + 1] = {
            kind = "craft", recipe = recipe, item = recipe.item, count = recipe.made, isOpened = isOpened,
            forSale = not entry.toVendor and (scan.forSale[recipe.item] or 0) or nil,
            income = entry.income, summary = entry.usual or entry.limited, onlyWithStock = not entry.usual,
        }
        if entry.usual and entry.limited then
            rows[#rows + 1] = { kind = "stock", recipe = recipe, summary = entry.limited }
        end
        if isOpened then
            if entry.usual then
                AddDetails(rows, entry.usual)
            end
            if entry.limited then
                if entry.usual then
                    rows[#rows + 1] = { kind = "stockTitle" }
                end
                AddDetails(rows, entry.limited)
            end
            if entry.vendorIncome then
                rows[#rows + 1] = { kind = "fallback", amount = entry.vendorIncome }
            end
        end
    end
end

-- Everything the list shows, from top to bottom.
function ns.GetRows()
    local rows = {}
    local auctions, vendors = ns.GetLists()
    AddCrafts(rows, "Sell on the auction house", auctions)
    AddCrafts(rows, "Sell to a vendor", vendors)
    return rows
end

function ns.ToggleCraft(recipeID)
    opened[recipeID] = not opened[recipeID] or nil
    if opened[recipeID] and scan then
        scan:CheckCraft(recipeID)
    end
    Notify()
end

-- For the scan: whether to check a craft's ingredients, and how soon. Auctions come first, since vendors pay little.
local function IsWanted(result)
    local entry = Describe(result)
    if not entry then
        return false
    end
    return true, GetProfit(entry) - (entry.toVendor and 1e9 or 0)
end

-- Scanning ---------------------------------------------------------------------

function ns.GetScan()
    return scan
end

function ns.IsScanning()
    return scan ~= nil and scan.phase ~= "done"
end

function ns.Scan()
    if isOpen and not ns.IsScanning() then
        opened = {}
        scan = ns.StartScan(IsWanted, Notify)
        Notify()
    end
end

-- Keeps what's been found so far.
function ns.StopScanning()
    if scan then
        scan:Stop("you stopped it")
    end
end

-- What Blizzard's buy page needs to open an item, or nil if it wasn't for sale.
function ns.GetSearchResult(itemID)
    local listings = scan and scan.market.listings[itemID]
    if listings and listings[1] and scan.keys[itemID] then
        return { itemKey = scan.keys[itemID], minPrice = listings[1].price }
    end
end

function ns.PauseScan()
    if scan then
        scan:Pause()
    end
end

function ns.ContinueScan()
    if scan then
        scan:Continue()
    end
end

function ns.SetSetting(name, value)
    if ns.settings[name] ~= value then
        ns.settings[name] = value
        ns.ContinueScan() -- A lower margin can make more crafts worth checking.
        Notify()
    end
end

local function Count(number, noun)
    return ("%d %s%s"):format(number, noun, number == 1 and "" or "s")
end

-- Returns the status line, and a message for the empty list or nil if it isn't empty.
function ns.GetStatus()
    if not scan then
        return "", "Press Scan to look for profitable crafts."
    end
    local recipes = Count(#scan.recipes, "recipe")
    if scan.phase == "loading" or scan.phase == "prices" then
        return ("Getting prices for %s..."):format(recipes), "Scanning..."
    elseif scan.phase == "working out" then
        return ("Working out costs for %s..."):format(recipes), "Scanning..."
    elseif #scan.recipes == 0 then
        return "", "This character doesn't know any recipes that make something."
    end
    local auctions, vendors = ns.GetLists()
    local message = #auctions + #vendors == 0 and "No profitable crafts found." or nil
    local parts = { ("%s from %s."):format(Count(#auctions + #vendors, "profitable craft"), recipes) }
    if scan.phase == "checking" then
        parts[#parts + 1] = ("Checking ingredient prices, %d to go..."):format(scan.numToCheck)
    elseif scan.numToCheck > 0 and not scan.problem then
        parts[#parts + 1] = ("%s not checked yet, marked ~."):format(Count(scan.numToCheck, "ingredient price"))
    end
    if scan.numMissing > 0 then
        parts[#parts + 1] = ("%d left out: an ingredient has no price."):format(scan.numMissing)
    end
    if scan.numUnloaded > 0 then
        parts[#parts + 1] = ("Skipped %d the game didn't load."):format(scan.numUnloaded)
    end
    if scan.problem then
        parts[#parts + 1] = ("|cffff8040Incomplete: %s.|r"):format(scan.problem)
    end
    return table.concat(parts, " "), message
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name == ADDON_NAME then
            self:UnregisterEvent("ADDON_LOADED")
            CraftingProfitCharDB = CraftingProfitCharDB or {}
            for setting, value in pairs(DEFAULTS) do
                if CraftingProfitCharDB[setting] == nil then
                    CraftingProfitCharDB[setting] = value
                end
            end
            ns.settings = CraftingProfitCharDB
        end
    elseif event == "AUCTION_HOUSE_SHOW" then
        isOpen = true
        Notify()
    else
        isOpen = false
        if scan then
            scan:Stop("the auction house closed")
            scan = nil
        end
        Notify()
    end
end)
