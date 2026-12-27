local _, ns = ...

-- Rates the scanned items a few at a time, so the game doesn't stutter, and keeps the upgrades.

local FRAME_BUDGET_MS = 5
local RETRY_SECONDS = 0.1
local LOAD_TIMEOUT = 5
local MIN_CHANGE = 0.05 -- Quality Rating's tooltips show anything smaller as no change.

local Results = {}
Results.__index = Results

-- slot, or nil for all of them. maxPrice can be nil. onDone(results) is called once, when everything has been rated.
function ns.NewResults(rater, slot, maxPrice, onDone)
    local self = setmetatable({
        rater = rater, slot = slot, maxPrice = maxPrice, onDone = onDone,
        queue = {}, nextRow = 1, loading = {},
        upgrades = {}, numItems = 0, numSkipped = 0,
        frame = CreateFrame("Frame"),
    }, Results)
    self.frame:SetScript("OnUpdate", function()
        self:Work()
    end)
    return self
end

function Results:Add(rows)
    for _, row in ipairs(rows) do
        self.queue[#self.queue + 1] = row
    end
end

-- No more rows are coming. `problem` says why the scan ended early, if it did.
function Results:Close(problem)
    self.closed, self.problem = true, problem
end

function Results:Finish()
    self.frame:SetScript("OnUpdate", nil)
    self.onDone(self)
end

-- Finishes now, with what's been rated so far.
function Results:Stop()
    self.problem = self.problem or "you stopped it"
    self:Finish()
end

-- Returns false if the game hasn't loaded the item yet.
function Results:Rate(row, slot)
    local key = row.itemKey
    local info = C_AuctionHouse.GetItemKeyInfo(key)
    -- The item's ID alone wouldn't include the stats of a random ending ("of the Eagle").
    local link = C_AuctionHouse.GetItemKeySampleLink(key)
    -- Just before an item's name loads, its link reads "[]".
    if not info or not link or link:find("|h[]|h", 1, true) then
        return false
    end
    local rated, problem = self.rater:Rate(link)
    if not rated then
        return problem ~= "loading"
    end

    self.numItems = self.numItems + 1
    if rated.unusable or rated.unmetRequirement or rated.equipped or not rated.worn
        or rated.rating - rated.worn <= MIN_CHANGE then
        return true
    end
    self.upgrades[#self.upgrades + 1] = {
        row = row,
        slot = slot,
        link = link,
        name = link:match("|h%[(.-)%]|h"),
        quality = info.quality,
        icon = info.iconFileID,
        level = C_AuctionHouse.GetItemKeyRequiredLevel(key) or 0,
        price = row.minPrice,
        rating = rated.rating,
        change = rated.rating - rated.worn,
        percent = rated.percent, -- nil if there's nothing to compare with.
        emptySlot = rated.emptySlot,
        unrated = rated.unrated,
    }
    return true
end

function Results:Work()
    local start = debugprofilestop()
    local function OutOfTime()
        return debugprofilestop() - start > FRAME_BUDGET_MS
    end

    while self.queue[self.nextRow] and not OutOfTime() do
        local row = self.queue[self.nextRow]
        self.queue[self.nextRow] = false
        self.nextRow = self.nextRow + 1
        -- Everything that doesn't need the tooltip comes first.
        if row.totalQuantity > 0 and row.minPrice > 0 and (not self.maxPrice or row.minPrice <= self.maxPrice) then
            local _, _, _, equipLoc = C_Item.GetItemInfoInstant(row.itemKey.itemID)
            local slot = ns.GetSlot(equipLoc)
            if slot and (not self.slot or slot == self.slot) and not self:Rate(row, slot) then
                C_Item.RequestLoadItemDataByID(row.itemKey.itemID)
                self.loading[#self.loading + 1] = { row = row, slot = slot }
            end
        end
    end

    local now = GetTime()
    if self.queue[self.nextRow] or not self.lastProgress then
        self.lastProgress = now -- Waiting for items only counts once there's nothing else to do.
    elseif #self.loading > 0 and now >= (self.nextRetry or 0) then
        self.nextRetry = now + RETRY_SECONDS
        local still = {}
        for _, entry in ipairs(self.loading) do
            if OutOfTime() or not self:Rate(entry.row, entry.slot) then
                still[#still + 1] = entry
            else
                self.lastProgress = now
            end
        end
        self.loading = still
        if now - self.lastProgress > LOAD_TIMEOUT then
            self.numSkipped = self.numSkipped + #still
            self.loading = {}
        end
    end

    if self.closed and not self.queue[self.nextRow] and #self.loading == 0 then
        self:Finish()
    end
end

local function BetterUpgrade(a, b)
    if (a.percent == nil) ~= (b.percent == nil) then
        return a.percent == nil
    elseif a.percent and a.percent ~= b.percent then
        return a.percent > b.percent
    elseif a.change ~= b.change then
        return a.change > b.change
    elseif a.price ~= b.price then
        return a.price < b.price
    end
    return a.name < b.name
end

local function Matches(upgrade, filter)
    return (not upgrade.percent or upgrade.percent >= filter.minPercent)
        and (not filter.maxPrice or upgrade.price <= filter.maxPrice)
        and upgrade.level <= filter.maxLevel
        and (not filter.slot or upgrade.slot == filter.slot)
end

-- The upgrades that match `filter`, as a list of { slot, upgrades }, best first in each. minPercent doesn't apply to those
-- with no percentage. `filter` has minPercent, maxLevel and, optionally, maxPrice and slot.
function Results:GetGroups(filter)
    local bySlot = {}
    for _, upgrade in ipairs(self.upgrades) do
        if Matches(upgrade, filter) then
            local key = upgrade.slot.key
            bySlot[key] = bySlot[key] or {}
            table.insert(bySlot[key], upgrade)
        end
    end
    local groups = {}
    for _, slot in ipairs(ns.SLOTS) do
        local upgrades = bySlot[slot.key]
        if upgrades then
            table.sort(upgrades, BetterUpgrade)
            groups[#groups + 1] = { slot = slot, upgrades = upgrades }
        end
    end
    return groups
end
