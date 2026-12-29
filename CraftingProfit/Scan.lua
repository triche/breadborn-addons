local _, ns = ...

-- Prices everything the character can craft, in two passes. The first gets the lowest price of every item in a few requests.
-- That can only make a craft look cheaper than it is, so whatever isn't worth listing then can be dropped. The second reads
-- the real listings for the ingredients of what's left.

local FRAME_BUDGET_MS = 5
local LOAD_STALL_TIMEOUT = 3
local MOST_CHECKS = 40

local Scan = {}
Scan.__index = Scan

-- isWanted(result) says whether a craft, as returned by Costs:Evaluate, would be listed, and how good it is for deciding
-- what to check first. onChange(scan) is called whenever there's something new to show.
--
-- Public fields:
--   phase       "loading", "prices", "working out", "checking" or "done"
--   problem     why it stopped early, or nil
--   recipes     what the character knows
--   results     one for each recipe that could be worked out, once there are any
--   forSale     [item] = how many are listed
--   numMissing  crafts with an ingredient that has no price
--   numUnloaded crafts left out because the game didn't load an item
--   numToCheck  listings that were still unread when it reached its limit
function ns.StartScan(isWanted, onChange)
    local self = setmetatable({
        isWanted = isWanted, onChange = onChange,
        phase = "loading",
        recipes = ns.GetKnownRecipes(), results = {}, forSale = {}, keys = {},
        numMissing = 0, numUnloaded = 0, numToCheck = 0, numChecks = 0,
        frame = CreateFrame("Frame"),
        market = { listings = {}, vendor = {}, limited = {}, sale = {}, vendorPays = {}, owned = {} },
    }, Scan)
    self:CollectItems()
    self:Work(self.LoadItems)
    return self
end

-- Runs a coroutine a little each frame. It ends or moves on by calling another method.
function Scan:Work(method)
    local worker = coroutine.create(method)
    self.frame:SetScript("OnUpdate", function()
        self.sliceStart = debugprofilestop()
        local ok, problem = coroutine.resume(worker, self)
        if coroutine.status(worker) == "dead" and self.worker == worker then
            self.frame:SetScript("OnUpdate", nil)
            self.worker = nil
        end
        if not ok then
            self:Finish("something went wrong")
            error(problem, 0)
        end
    end)
    self.worker = worker
end

function Scan:Breathe()
    if debugprofilestop() - self.sliceStart > FRAME_BUDGET_MS then
        coroutine.yield()
    end
end

function Scan:SetPhase(phase)
    self.phase = phase
    self.onChange(self)
end

function Scan:Finish(problem)
    self.problem = self.problem or problem
    self:SetPhase("done")
end

-- Without a problem, it can be continued.
function Scan:Stop(problem)
    if self.phase ~= "done" then
        ns.CancelRequest()
        self.frame:SetScript("OnUpdate", nil)
        self.worker = nil
        self:Finish(problem)
    end
end

-- Getting ready ----------------------------------------------------------------

function Scan:CollectItems()
    self.items, self.isIngredient = {}, {}
    local seen = {}
    local function Add(itemID)
        if not seen[itemID] then
            seen[itemID] = true
            self.items[#self.items + 1] = itemID
        end
    end
    for _, recipe in ipairs(self.recipes) do
        Add(recipe.item)
        for _, reagent in ipairs(recipe.reagents) do
            Add(reagent.item)
            self.isIngredient[reagent.item] = true
        end
    end
end

function Scan:LoadItems()
    local pending, lastProgress = self.items, GetTime()
    while #pending > 0 and GetTime() - lastProgress < LOAD_STALL_TIMEOUT do
        local still = {}
        for _, itemID in ipairs(pending) do
            if not ns.GetItemDetails(itemID) then
                still[#still + 1] = itemID
            end
            self:Breathe()
        end
        if #still < #pending then
            lastProgress = GetTime()
        end
        pending = still
        if #pending > 0 then
            coroutine.yield()
        end
    end

    local market, wanted = self.market, {}
    for _, itemID in ipairs(self.items) do
        local item = ns.GetItemDetails(itemID)
        market.vendor[itemID] = ns.GetVendorPrice(itemID)
        market.limited[itemID] = ns.GetLimitedStock(itemID)
        market.owned[itemID] = C_Item.GetItemCount(itemID)
        market.vendorPays[itemID] = item and item.sellPrice
        -- Nobody can list something that binds when it's picked up.
        if self.isIngredient[itemID] or item and item.canAuction then
            wanted[#wanted + 1] = itemID
        end
    end
    self.batches = ns.SplitIntoBatches(wanted)
    self:SetPhase("prices")
    self:RequestNextBatch()
end

-- First pass -------------------------------------------------------------------

function Scan:RequestNextBatch()
    local batch = table.remove(self.batches, 1)
    if not batch then
        self:Work(self.EvaluateAll)
        return
    end
    ns.RequestPrices(batch, function(itemID, row)
        self.keys[itemID] = row.itemKey
        self.forSale[itemID] = row.totalQuantity
        if row.totalQuantity > 0 and row.minPrice > 0 then
            self.market.listings[itemID] = { { price = row.minPrice, count = row.totalQuantity }, estimated = true }
            local item = ns.GetItemDetails(itemID)
            self.market.sale[itemID] = item and item.canAuction and row.minPrice or nil
        end
    end, function(problem)
        if problem then
            self.problem = problem
            self:Work(self.EvaluateAll) -- Some crafts may already have all their prices.
        else
            self:RequestNextBatch()
        end
    end)
end

function Scan:EvaluateAll()
    self:SetPhase("working out")
    self.costs = ns.NewCosts(self.recipes, self.market)
    for _, recipe in ipairs(self.recipes) do
        if not ns.GetItemDetails(recipe.item) then
            self.numUnloaded = self.numUnloaded + 1
        else
            local result = self.costs:Evaluate(recipe)
            if result.usual or result.limited then
                self.results[#self.results + 1] = result
            else
                self.numMissing = self.numMissing + 1
            end
        end
        self:Breathe()
    end
    if self.problem then
        self:Finish()
    else
        self:CheckNext()
    end
end

-- Second pass ------------------------------------------------------------------

-- Finds the unread listing that matters most: one the best craft relies on for its first craft, or else for later ones.
-- A craft the player opened goes before everything else. Returns the item, how many are still unread, and whether it's for
-- the opened craft.
function Scan:FindUnread()
    local best, bestScore, bestIsFirst
    local forOpened
    local unread, numUnread = {}, 0
    for _, result in ipairs(self.results) do
        local wanted, score = self.isWanted(result)
        if wanted then
            for _, offer in ipairs({ result.usual or false, result.limited or false }) do
                for itemID in pairs(offer and offer.unchecked or {}) do
                    if result.recipe.id == self.opened and not (forOpened and forOpened < itemID) then
                        forOpened = itemID
                    end
                    if not unread[itemID] then
                        unread[itemID] = true
                        numUnread = numUnread + 1
                    end
                    local isFirst = offer.estimated
                    if not best or (isFirst and not bestIsFirst) or (isFirst == bestIsFirst
                        and (score > bestScore or score == bestScore and itemID < best)) then
                        best, bestScore, bestIsFirst = itemID, score, isFirst
                    end
                end
            end
        end
    end
    return forOpened or best, numUnread, forOpened ~= nil
end

-- Reads one listing after another until everything worth listing is certain. It can be called again after the settings
-- change, and then only reads what's new.
function Scan:CheckNext()
    local itemID, numUnread, isForOpened = self:FindUnread()
    self.numToCheck = numUnread
    if not itemID or self.numChecks >= MOST_CHECKS and not isForOpened then
        self:Finish()
        return
    end
    self.numChecks = self.numChecks + 1
    self:SetPhase("checking")
    ns.RequestListings(self.keys[itemID], function(problem, listings)
        if problem then
            self:Finish(problem)
            return
        end
        self.market.listings[itemID] = listings
        self:Work(function()
            self:Reevaluate(itemID)
            self:CheckNext()
        end)
    end)
end

-- Works out the crafts again that relied on the item's lowest price.
function Scan:Reevaluate(itemID)
    for i = #self.results, 1, -1 do
        local result = self.results[i]
        if result.usual and result.usual.unchecked[itemID] or result.limited and result.limited.unchecked[itemID] then
            local new = self.costs:Evaluate(result.recipe)
            if new.usual or new.limited then
                self.results[i] = new
            else
                table.remove(self.results, i)
                self.numMissing = self.numMissing + 1
            end
            self:Breathe()
        end
    end
end

-- Looks again at what needs checking, after a pause or a change of settings.
function Scan:Continue()
    if self.phase == "done" and not self.problem then
        self.numChecks = 0
        self:CheckNext()
    end
end

-- Leaves the request limit to Blizzard's own buy page. Continue picks up where this left off.
function Scan:Pause()
    if self.phase == "checking" then
        self:Stop()
    end
end

-- Checks a craft before any other, even past the usual limit on checks.
function Scan:CheckCraft(recipeID)
    self.opened = recipeID
    if self.phase == "done" and not self.problem then
        self:CheckNext()
    end
end
