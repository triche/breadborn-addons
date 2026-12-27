local _, ns = ...

local PREFIX = "|cffffd100UpgradeFinder:|r "
local LINES_PER_SLOT = 5
local COPPER = { g = 10000, s = 100, c = 1 }

local isOpen = false
local running = false

local function Print(message)
    print(PREFIX .. message)
end

local function FormatMoney(copper)
    local text = ""
    for _, unit in ipairs({ "g", "s", "c" }) do
        local amount = math.floor(copper / COPPER[unit])
        copper = copper - amount * COPPER[unit]
        if amount > 0 then
            text = text .. (text ~= "" and " " or "") .. amount .. unit
        end
    end
    return text
end

-- Temporary, until there's a tab ------------------------------------------------

local function PrintResults(results, minPercent, summary)
    local total = 0
    for _, group in ipairs(results:GetGroups(minPercent)) do
        total = total + #group.upgrades
        Print(("%s (%d)"):format(group.slot.name, #group.upgrades))
        for i = 1, math.min(#group.upgrades, LINES_PER_SLOT) do
            local upgrade = group.upgrades[i]
            local change = upgrade.percent and ("%+.1f%%"):format(upgrade.percent)
                or upgrade.emptySlot and "empty slot"
                or ("%+.1f"):format(upgrade.change)
            local note = upgrade.unrated and "  has effects the rating doesn't count" or ""
            print(("   %s  %.1f (%s)  %s  level %d%s"):format(upgrade.link, upgrade.rating, change,
                FormatMoney(upgrade.price), upgrade.level, note))
        end
    end
    Print(("%d upgrades from %d items. %s"):format(total, results.numItems, summary))
    if results.numSkipped > 0 then
        Print(("%d items were skipped because the game didn't load them."):format(results.numSkipped))
    end
    if results.problem then
        Print("This is incomplete: " .. results.problem .. ".")
    end
end

-- "2g50s 10% +3 finger", all optional and in any order.
local function ParseOptions(message)
    local options = { minPercent = 0, levelsAhead = 0 }
    message = message:lower()
    message = message:gsub("%+?(%d+%.?%d*)%%", function(percent)
        options.minPercent = tonumber(percent)
        return " "
    end)
    message = message:gsub("%+(%d+)", function(levels)
        options.levelsAhead = tonumber(levels)
        return " "
    end)
    message = message:gsub("(%d+)([gsc])", function(amount, unit)
        options.maxPrice = (options.maxPrice or 0) + tonumber(amount) * COPPER[unit]
        return " "
    end)
    local word = strtrim(message)
    if word == "" then
        return options
    end
    for _, slot in ipairs(ns.SLOTS) do
        if slot.key == word then
            options.slot = slot
            return options
        end
    end
end

local function Scan(options)
    local rater = QualityRatingAPI.NewRater()
    if not rater then
        Print("Quality Rating is off, or has no weights for your class. Type /qr to choose a specialization.")
        return
    end
    running = true
    local _, specName = QualityRatingAPI.GetSpec()
    local start, requests = GetTime(), 0
    local results = ns.NewResults(rater, options.slot, options.maxPrice, function(results)
        running = false
        PrintResults(results, options.minPercent, ("Rated for %s. %d requests, %.1f seconds."):format(specName, requests,
            GetTime() - start))
    end)
    Print("Scanning...")
    local query = ns.BuildQuery(options.slot, UnitLevel("player") + options.levelsAhead)
    ns.StartScan(query, options.maxPrice, function(rows)
        results:Add(rows)
    end, function(problem, numRequests)
        requests = numRequests
        results:Close(problem)
    end)
end

SLASH_UPGRADEFINDER1 = "/uf"
SLASH_UPGRADEFINDER2 = "/upgradefinder"
SlashCmdList.UPGRADEFINDER = function(message)
    if strtrim(message):lower() == "stop" then
        ns.StopScan()
        return
    end
    local options = ParseOptions(message)
    if not options then
        local keys = {}
        for i, slot in ipairs(ns.SLOTS) do
            keys[i] = slot.key
        end
        Print("Try /uf 2g50s 10% +3 finger: max price, minimum upgrade, levels ahead and slot, all optional.")
        Print("Slots: " .. table.concat(keys, ", "))
    elseif not isOpen then
        Print("Open the auction house first.")
    elseif running then
        Print("Already scanning. Type /uf stop to stop.")
    else
        Scan(options)
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(_, event)
    isOpen = event == "AUCTION_HOUSE_SHOW"
end)
