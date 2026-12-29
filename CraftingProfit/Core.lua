local ADDON_NAME, ns = ...

-- Settings, the current scan, and what to list from it.

-- Both are in copper. A margin of 0 means any profit, and a maxCost of 0 means no limit.
local DEFAULTS = { margin = 0, maxCost = 0 }

ns.settings = CopyTable(DEFAULTS)

local isOpen = false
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

function ns.SetSetting(name, value)
    if ns.settings[name] ~= value then
        ns.settings[name] = value
        if scan then
            scan:Continue() -- A lower margin can make more crafts worth checking.
        end
        Notify()
    end
end

local function Count(number, noun)
    return ("%d %s%s"):format(number, noun, number == 1 and "" or "s")
end

function ns.GetStatus()
    if not scan then
        return "Press Scan to look for profitable crafts."
    end
    local recipes = Count(#scan.recipes, "recipe")
    if scan.phase == "loading" or scan.phase == "prices" then
        return ("Getting prices for %s..."):format(recipes)
    elseif scan.phase == "working out" then
        return ("Working out costs for %s..."):format(recipes)
    end
    local auctions, vendors = ns.GetLists()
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
    return table.concat(parts, " ")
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
