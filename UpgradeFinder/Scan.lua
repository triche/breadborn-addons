local _, ns = ...

-- Reads the auction house's item list, up to 500 items per request, cheapest first. It never asks about single auctions,
-- which the game limits much more tightly.

local READY_TIMEOUT = 10 -- The game's request limit can get stuck until it's restarted.
local ANSWER_TIMEOUT = 20
local MAX_ATTEMPTS = 3

local PROBLEMS = {
    stopped = "you stopped it",
    closed = "the auction house closed",
    interrupted = "something else searched the auction house",
    busy = "the auction house isn't accepting requests. If its own search doesn't work either, restart the game",
    noAnswer = "the auction house didn't answer",
    failed = "the auction house reported an error",
}

local scan -- The running scan, or nil.
local sending = false
local frame = CreateFrame("Frame")
frame:Hide()

local function Finish(problem)
    local finished = scan
    scan = nil
    frame:Hide()
    finished.onDone(problem and PROBLEMS[problem], finished.requests)
end

-- Asks for the next page as soon as the game allows it.
local function QueueRequest()
    scan.waitingSince, scan.sentAt = GetTime(), nil
end

local function SendRequest()
    scan.waitingSince, scan.sentAt = nil, GetTime()
    scan.attempts = scan.attempts + 1
    scan.requests = scan.requests + 1
    sending = true
    if scan.hasFirstPage then
        C_AuctionHouse.RequestMoreBrowseResults()
    else
        C_AuctionHouse.SendBrowseQuery(scan.query)
    end
    sending = false
end

local function ReadPage(rows)
    scan.attempts = 0
    for _, row in ipairs(rows) do
        if row.minPrice < scan.lastPrice then
            scan.inOrder = false
        end
        scan.lastPrice = row.minPrice
    end
    scan.onRows(rows)

    -- Only trust the budget as a stopping point while prices really do arrive in order.
    local pastBudget = scan.maxPrice and scan.inOrder and scan.lastPrice > scan.maxPrice
    if pastBudget or C_AuctionHouse.HasFullBrowseResults() then
        Finish()
    elseif #rows == 0 then
        Finish("noAnswer")
    else
        QueueRequest()
    end
end

frame:SetScript("OnUpdate", function()
    local now = GetTime()
    if scan.waitingSince then
        if C_AuctionHouse.IsThrottledMessageSystemReady() then
            SendRequest()
        elseif now - scan.waitingSince > READY_TIMEOUT then
            Finish("busy")
        end
    elseif now - scan.sentAt > ANSWER_TIMEOUT then
        Finish("noAnswer")
    end
end)

frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
frame:RegisterEvent("AUCTION_HOUSE_BROWSE_FAILURE")
frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
frame:SetScript("OnEvent", function(_, event, addedRows)
    if not scan then
        return
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Finish("closed")
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        Finish("failed")
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        -- The first page. The game can also send this later, for a change to rows we've already read.
        if scan.sentAt and not scan.hasFirstPage then
            scan.hasFirstPage = true
            ReadPage(C_AuctionHouse.GetBrowseResults())
        end
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        -- Scrolling Blizzard's own list also asks for the next page. Every page counts, whoever asked for it.
        if scan.hasFirstPage then
            ReadPage(addedRows)
        end
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and scan.sentAt then
        if scan.attempts < MAX_ATTEMPTS then
            QueueRequest()
        else
            Finish("busy")
        end
    end
end)

-- The game keeps one list of results for everyone, so another search replaces ours.
for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
    hooksecurefunc(C_AuctionHouse, name, function()
        if scan and not sending then
            Finish("interrupted")
        end
    end)
end

-- onRows(rows) gets each page. onDone(problem, requests) is called once; `problem` is nil if everything up to maxPrice was
-- read, or says why not. maxPrice can be nil.
function ns.StartScan(query, maxPrice, onRows, onDone)
    assert(not scan, "a scan is already running")
    scan = {
        query = query, maxPrice = maxPrice, onRows = onRows, onDone = onDone,
        requests = 0, attempts = 0, lastPrice = 0, inOrder = true,
    }
    QueueRequest()
    frame:Show()
end

function ns.StopScan()
    if scan then
        Finish("stopped")
    end
end
