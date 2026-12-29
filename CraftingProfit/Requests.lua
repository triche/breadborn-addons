local _, ns = ...

-- Asks the auction house for things, one request at a time and only when the game is ready for another.

local MOST_ITEMS = 100 -- Asking for the prices of 200 items at once disconnects the player.
local READY_TIMEOUT = 10 -- The game's request limit can get stuck until it's restarted.
local ANSWER_TIMEOUT = 10
local MAX_ATTEMPTS = 3
local MOST_PAGES = 10

local PROBLEMS = {
    closed = "the auction house closed",
    interrupted = "something else searched the auction house",
    busy = "the auction house isn't accepting requests. If its own search doesn't work either, restart the game",
    noAnswer = "the auction house didn't answer",
    failed = "the auction house reported an error",
}

local PRICE_SORTS = {
    { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
    { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false },
}
local LISTING_SORTS = {
    { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false },
    { sortOrder = Enum.AuctionHouseSortOrder.Bid, reverseSort = false },
}

ns.numRequests = 0

-- The running request, or nil:
--   send        makes the request
--   read(event, payload)
--               called for each auction house event. Returns true if it was the answer, or a function that asks for the next
--               page if there's more to come.
--   isBrowse    whether it uses the game's one list of search results, which any other search replaces
--   done(problem)
local active
local sending = false
local frame = CreateFrame("Frame")
frame:Hide()

local function Finish(problem)
    local finished = active
    active = nil
    frame:Hide()
    finished.done(problem and PROBLEMS[problem])
end

local function Queue()
    active.waitingSince, active.sentAt = GetTime(), nil
end

local function Start(request)
    assert(not active, "a request is already running")
    active = request
    active.attempts, active.pages = 0, 1
    Queue()
    frame:Show()
end

function ns.CancelRequest()
    active = nil
    frame:Hide()
end

frame:SetScript("OnUpdate", function()
    local now = GetTime()
    if active.waitingSince then
        if C_AuctionHouse.IsThrottledMessageSystemReady() then
            active.waitingSince, active.sentAt = nil, now
            active.attempts = active.attempts + 1
            ns.numRequests = ns.numRequests + 1
            sending = true
            active.send()
            sending = false
        elseif now - active.waitingSince > READY_TIMEOUT then
            Finish("busy")
        end
    elseif now - active.sentAt > ANSWER_TIMEOUT then
        Finish("noAnswer")
    end
end)

for _, event in ipairs({
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
    "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_CLOSED",
}) do
    frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event, payload)
    if not active then
        return
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Finish("closed")
    elseif not active.sentAt then
        return -- Nothing has been asked yet, so this is about something else.
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if active.attempts < MAX_ATTEMPTS then
            Queue()
        else
            Finish("busy")
        end
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if active.isBrowse then
            Finish("failed")
        end
    else
        local answer = active.read(event, payload)
        if type(answer) == "function" and active.pages < MOST_PAGES then
            active.send, active.attempts, active.pages = answer, 0, active.pages + 1
            Queue()
        elseif answer then
            Finish()
        end
    end
end)

for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
    hooksecurefunc(C_AuctionHouse, name, function()
        if active and active.isBrowse and not sending then
            Finish("interrupted")
        end
    end)
end

-- Prices -----------------------------------------------------------------------

-- Splits a list of items into batches that are safe to ask for at once.
function ns.SplitIntoBatches(itemIDs)
    local batches = {}
    for i, itemID in ipairs(itemIDs) do
        if (i - 1) % MOST_ITEMS == 0 then
            batches[#batches + 1] = {}
        end
        table.insert(batches[#batches], itemID)
    end
    return batches
end

-- Gets the lowest price of up to 100 items. onRow(itemID, row) is called for each, and row.totalQuantity is 0 if nobody is
-- selling it. Then done(problem), where `problem` is nil or says what went wrong.
function ns.RequestPrices(itemIDs, onRow, done)
    assert(#itemIDs > 0 and #itemIDs <= MOST_ITEMS, "asked for too many items")
    local keys, wanted = {}, {}
    for i, itemID in ipairs(itemIDs) do
        keys[i] = C_AuctionHouse.MakeItemKey(itemID)
        wanted[itemID] = true
    end
    Start({
        isBrowse = true,
        send = function()
            C_AuctionHouse.SearchForItemKeys(keys, PRICE_SORTS)
        end,
        read = function(event)
            if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and event ~= "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
                return false
            end
            local rows = C_AuctionHouse.GetBrowseResults()
            if not rows[1] or not wanted[rows[1].itemKey.itemID] then
                return false -- A late answer to someone else's search.
            end
            if not C_AuctionHouse.HasFullBrowseResults() then
                return C_AuctionHouse.RequestMoreBrowseResults
            end
            for _, row in ipairs(rows) do
                if wanted[row.itemKey.itemID] then
                    onRow(row.itemKey.itemID, row)
                end
            end
            return true
        end,
        done = done,
    })
end

-- Listings ---------------------------------------------------------------------

-- Both leave out the player's own, which they can't buy.
local function ReadCommodity(itemID)
    local listings = {}
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local result = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        local count = result and result.quantity - result.numOwnerItems or 0
        if count > 0 then
            listings[#listings + 1] = { price = result.unitPrice, count = count }
        end
    end
    return listings
end

local function ReadItem(itemKey)
    local listings = {}
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local result = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if result and result.buyoutAmount and not result.containsOwnerItem then
            listings[#listings + 1] = { price = result.buyoutAmount, count = result.quantity }
        end
    end
    return listings
end

-- Gets everything listed for one item, cheapest first. itemKey is from RequestPrices. Then done(problem, listings).
-- They're copied right away, because the next item search erases the game's own list.
function ns.RequestListings(itemKey, done)
    local itemID, listings = itemKey.itemID, nil
    Start({
        send = function()
            C_AuctionHouse.SendSearchQuery(itemKey, LISTING_SORTS, false)
        end,
        read = function(event, payload)
            if payload == itemID and event:find("^COMMODITY") then
                if not C_AuctionHouse.HasFullCommoditySearchResults(itemID) then
                    return function() C_AuctionHouse.RequestMoreCommoditySearchResults(itemID) end
                end
                listings = ReadCommodity(itemID)
            elseif type(payload) == "table" and payload.itemID == itemID and event:find("^ITEM") then
                if not C_AuctionHouse.HasFullItemSearchResults(itemKey) then
                    return function() C_AuctionHouse.RequestMoreItemSearchResults(itemKey) end
                end
                listings = ReadItem(itemKey)
            else
                return false
            end
            -- The game doesn't send them in order.
            table.sort(listings, function(a, b) return a.price < b.price end)
            return true
        end,
        done = function(problem)
            done(problem, listings)
        end,
    })
end
