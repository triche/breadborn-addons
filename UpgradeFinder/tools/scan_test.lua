-- Tests the scan against a fake auction house, mostly for what's hard to make happen in the game. Not part of the addon.
--
--   lua5.1 UpgradeFinder/tools/scan_test.lua
--
-- WoW uses Lua 5.1. LuaJIT works too.

local folder = arg[0]:match("^(.*)tools/[^/]*$") or "../"

-- The fake game ----------------------------------------------------------------

local game, ns

local function Names()
    return setmetatable({}, { __index = function(_, name) return name end })
end
Enum = setmetatable({}, { __index = function(enums, name)
    enums[name] = Names()
    return enums[name]
end })
function CopyTable(source)
    local copy = {}
    for key, value in pairs(source) do
        copy[key] = value
    end
    return copy
end

function GetTime() return game.time end
function debugprofilestop() return game.workMs end
function UnitLevel() return 20 end
function UnitClass() return "Shaman", "SHAMAN" end
function strtrim(text) return text:match("^%s*(.-)%s*$") end
function hooksecurefunc(owner, name, hook)
    local original = owner[name]
    owner[name] = function(...)
        original(...)
        hook(...)
    end
end
function CreateFrame()
    local frame = { events = {}, scripts = {}, shown = true }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:UnregisterEvent(event) self.events[event] = nil end
    function frame:SetScript(name, script) self.scripts[name] = script end
    function frame:Show() self.shown = true end
    function frame:Hide() self.shown = false end
    game.frames[#game.frames + 1] = frame
    return frame
end

local function Fire(event, ...)
    for _, frame in ipairs(game.frames) do
        if frame.events[event] then
            frame.scripts.OnEvent(frame, event, ...)
        end
    end
end

local function After(seconds, action)
    game.timers[#game.timers + 1] = { time = game.time + seconds, action = action }
end

local function Page()
    local page = {}
    for i = #game.sent + 1, math.min(#game.sent + game.pageSize, #game.auctions) do
        page[#page + 1] = game.auctions[i]
    end
    for _, row in ipairs(page) do
        game.sent[#game.sent + 1] = row
    end
    return page
end

-- game.onRequest can return "drop" or "ignore" to misbehave.
local function Request(answer)
    game.requests = game.requests + 1
    assert(game.time >= game.readyAt, "sent a request before the game was ready")
    game.readyAt = game.time + 0.5
    local behavior = game.onRequest and game.onRequest(game.requests)
    if behavior == "drop" then
        After(0.1, function() Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end)
    elseif behavior ~= "ignore" then
        After(0.3, answer)
    end
end

local function NewAuctionHouse()
    return {
        IsThrottledMessageSystemReady = function() return game.time >= game.readyAt end,
        SendBrowseQuery = function(query)
            game.query = query
            Request(function()
                game.sent = {}
                Page()
                Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            end)
        end,
        RequestMoreBrowseResults = function()
            Request(function() Fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Page()) end)
        end,
        SearchForFavorites = function() end,
        SearchForItemKeys = function() end,
        HasFullBrowseResults = function() return #game.sent == #game.auctions end,
        GetBrowseResults = function() return game.sent end,
        GetItemKeyInfo = function(key)
            if game.loaded(key.itemID) then
                return { itemName = "Item " .. key.itemID, quality = 2, iconFileID = 1 }
            end
        end,
        GetItemKeySampleLink = function(key)
            if game.loaded(key.itemID) then
                local name = game.time >= game.namesReadyAt and "Item " .. key.itemID or ""
                return ("|Hitem:%d|h[%s]|h"):format(key.itemID, name)
            end
        end,
        GetItemKeyRequiredLevel = function() return 10 end,
    }
end

-- An auction, and what Quality Rating says about it: twice as good as what's worn, unless `rated` says otherwise.
local nextID = 0
local function Auction(price, rated)
    nextID = nextID + 1
    local result = { rating = 20, worn = 10, percent = 100, equipLoc = "INVTYPE_HEAD" }
    for field, value in pairs(rated or {}) do
        if value == "none" then
            value = nil
        end
        result[field] = value
    end
    game.rated[nextID] = result
    return { itemKey = { itemID = nextID }, minPrice = price, totalQuantity = 1 }
end

local function Reset()
    nextID = 0
    game = {
        time = 100, workMs = 0, readyAt = 0, requests = 0, pageSize = 3,
        frames = {}, timers = {}, sent = {}, auctions = {}, rated = {},
        known = { [9078] = true, [9077] = true, [9116] = true, [198] = true, [227] = true },
        loaded = function() return true end,
        ratingReadyAt = 0,
        namesReadyAt = 0,
    }
    C_AuctionHouse = NewAuctionHouse()
    C_SpellBook = { IsSpellKnown = function(spellID) return game.known[spellID] or false end }
    C_Item = {
        GetItemInfoInstant = function(itemID) return itemID, "", "", game.rated[itemID].equipLoc end,
        RequestLoadItemDataByID = function(itemID) game.requestedLoad = itemID end,
    }
    QualityRatingAPI = {
        GetSpec = function() return "enhancement", "Enhancement" end,
        NewRater = function()
            return { Rate = function(_, link)
                game.workMs = game.workMs + 1
                if game.time < game.ratingReadyAt then
                    return nil, "loading"
                end
                return game.rated[tonumber(link:match("%d+"))]
            end }
        end,
    }
    ns = {}
    for _, file in ipairs({ "Query", "Scan", "Results", "Core" }) do
        assert(loadfile(folder .. file .. ".lua"))("UpgradeFinder", ns)
    end
    Fire("AUCTION_HOUSE_SHOW")
end

local function Run(seconds)
    local stop = game.time + seconds
    while game.time < stop do
        game.time = game.time + 1 / 60
        for i = #game.timers, 1, -1 do
            if game.timers[i].time <= game.time then
                table.remove(game.timers, i).action()
            end
        end
        for _, frame in ipairs(game.frames) do
            local before = game.workMs
            if frame.shown and frame.scripts.OnUpdate then
                frame.scripts.OnUpdate(frame)
            end
            assert(game.workMs - before <= 7, "did too much work in one frame")
        end
    end
end

-- Scans and returns { problem, requests, prices, results }.
local function Scan(maxPrice, during)
    local outcome = { prices = {} }
    local results = ns.NewResults(QualityRatingAPI.NewRater(), nil, maxPrice, function(results)
        assert(not outcome.results, "finished twice")
        outcome.results = results
    end)
    ns.StartScan(ns.BuildQuery(nil, 20), maxPrice, function(rows) results:Add(rows) end, function(problem, requests)
        outcome.problem, outcome.requests = problem, requests
        results:Close(problem)
    end)
    if during then
        during()
    end
    Run(60)
    assert(outcome.results, "never finished")
    for _, upgrade in ipairs(outcome.results.upgrades) do
        outcome.prices[#outcome.prices + 1] = upgrade.price
    end
    table.sort(outcome.prices)
    outcome.prices = table.concat(outcome.prices, " ")
    return outcome
end

local function Equal(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
    end
end

local function List(...)
    for i, price in ipairs({ ... }) do
        game.auctions[i] = Auction(price)
    end
end

-- Tests ------------------------------------------------------------------------

local tests = {}

function tests.reads_every_page()
    List(1, 2, 3, 4, 5, 6, 7)
    local outcome = Scan()
    Equal(outcome.problem, nil, "problem")
    Equal(outcome.prices, "1 2 3 4 5 6 7", "prices")
    Equal(outcome.requests, 3, "requests")
end

function tests.stops_at_the_budget()
    List(1, 2, 3, 4, 5, 6, 7, 8, 9)
    local outcome = Scan(4)
    Equal(outcome.problem, nil, "problem")
    Equal(outcome.prices, "1 2 3 4", "prices")
    Equal(outcome.requests, 2, "requests")
end

function tests.reads_on_past_the_budget_if_prices_are_out_of_order()
    List(1, 9, 8, 2, 7, 3, 4)
    local outcome = Scan(4)
    Equal(outcome.prices, "1 2 3 4", "prices")
    Equal(outcome.requests, 3, "requests")
end

function tests.finishes_when_nothing_is_listed()
    local outcome = Scan()
    Equal(outcome.problem, nil, "problem")
    Equal(#outcome.results.upgrades, 0, "upgrades")
end

function tests.repeats_a_dropped_request()
    List(1, 2, 3, 4)
    game.onRequest = function(n) return n % 2 == 1 and "drop" end
    local outcome = Scan()
    Equal(outcome.problem, nil, "problem")
    Equal(outcome.prices, "1 2 3 4", "prices")
end

function tests.gives_up_after_repeated_drops()
    List(1, 2, 3, 4)
    game.onRequest = function(n) return n > 1 and "drop" end
    local outcome = Scan()
    assert(outcome.problem:find("isn't accepting"), outcome.problem)
    Equal(outcome.prices, "1 2 3", "prices kept")
    Equal(outcome.requests, 4, "requests")
end

function tests.gives_up_when_the_limit_is_stuck()
    List(1, 2, 3, 4)
    game.onRequest = function() After(0.2, function() game.readyAt = math.huge end) end
    local outcome = Scan()
    assert(outcome.problem:find("isn't accepting"), outcome.problem)
    Equal(outcome.prices, "1 2 3", "prices kept")
end

function tests.gives_up_when_nothing_answers()
    List(1, 2, 3, 4)
    game.onRequest = function(n) return n == 2 and "ignore" end
    local outcome = Scan()
    assert(outcome.problem:find("didn't answer"), outcome.problem)
    Equal(outcome.prices, "1 2 3", "prices kept")
end

function tests.stops_when_something_else_searches()
    List(1, 2, 3, 4)
    local outcome = Scan(nil, function() After(0.6, C_AuctionHouse.SearchForFavorites) end)
    assert(outcome.problem:find("something else"), outcome.problem)
    Equal(outcome.prices, "1 2 3", "prices kept")
end

function tests.stops_when_the_auction_house_closes()
    List(1, 2, 3, 4)
    local outcome = Scan(nil, function() After(0.6, function() Fire("AUCTION_HOUSE_CLOSED") end) end)
    assert(outcome.problem:find("closed"), outcome.problem)
    Equal(outcome.prices, "1 2 3", "prices kept")
end

function tests.counts_a_page_someone_else_asked_for_once()
    List(1, 2, 3, 4, 5, 6, 7, 8)
    local outcome = Scan(nil, function()
        After(0.4, function() Fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Page()) end)
        After(0.41, function() Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end)
    end)
    Equal(outcome.problem, nil, "problem")
    Equal(outcome.prices, "1 2 3 4 5 6 7 8", "prices")
end

function tests.waits_for_items_to_load_and_skips_those_that_never_do()
    List(1, 2, 3)
    local start = game.time
    game.loaded = function(itemID) return itemID == 1 or itemID == 2 and game.time > start + 3 end
    local outcome = Scan()
    Equal(outcome.prices, "1 2", "prices")
    Equal(outcome.results.numSkipped, 1, "skipped")
    Equal(outcome.problem, nil, "problem")
end

function tests.waits_for_quality_rating_to_be_ready()
    List(1, 2, 3)
    game.ratingReadyAt = game.time + 3
    local outcome = Scan()
    Equal(outcome.prices, "1 2 3", "prices")
    Equal(outcome.results.numSkipped, 0, "skipped")
end

-- The game can hand out a link reading "[]" just before the item's name loads.
function tests.waits_for_item_names()
    List(1, 2)
    game.namesReadyAt = game.time + 1
    local results = Scan().results
    Equal(#results.upgrades, 2, "upgrades")
    for _, upgrade in ipairs(results.upgrades) do
        assert(upgrade.link:find("[Item ", 1, true), upgrade.link)
    end
end

function tests.rates_many_items_without_stuttering()
    game.pageSize = 500
    for i = 1, 1200 do
        game.auctions[i] = Auction(i)
    end
    Equal(#Scan().results.upgrades, 1200, "upgrades")
end

function tests.keeps_only_upgrades_the_character_can_wear()
    local empty = { worn = 0, percent = "none", emptySlot = true }
    game.auctions = {
        Auction(1),
        Auction(2, { unusable = true }),
        Auction(3, { unmetRequirement = true }),
        Auction(4, { equipped = true, worn = "none", percent = "none" }),
        Auction(5, { rating = 9, percent = -10 }),
        Auction(6, { worn = "none", percent = "none" }), -- An off-hand while wearing a two-hander.
        Auction(7, empty),
        Auction(8, { rating = 0, worn = 0, percent = "none", emptySlot = true }),
        Auction(9, { equipLoc = "INVTYPE_BODY" }),
        Auction(10, { equipLoc = "INVTYPE_WEAPONOFFHAND" }), -- Can't dual wield.
        Auction(0),
    }
    table.sort(game.auctions, function(a, b) return a.minPrice < b.minPrice end)
    Equal(Scan().prices, "1 7", "prices")
end

function tests.groups_by_slot_and_sorts_best_first()
    game.auctions = {
        Auction(1, { rating = 11, percent = 10 }),
        Auction(2, { rating = 15, percent = 50 }),
        Auction(3, { rating = 12, percent = 20, equipLoc = "INVTYPE_ROBE" }),
        Auction(4, { rating = 15, percent = 50 }),
        Auction(5, { rating = 3, worn = 0, percent = "none", emptySlot = true, equipLoc = "INVTYPE_FINGER" }),
        Auction(6, { rating = 10.5, percent = 5, equipLoc = "INVTYPE_CHEST" }),
    }
    local groups = Scan().results:GetGroups({ minPercent = 10, maxLevel = 20 })
    local text = ""
    for _, group in ipairs(groups) do
        text = text .. group.slot.key
        for _, upgrade in ipairs(group.upgrades) do
            text = text .. " " .. upgrade.price
        end
        text = text .. "; "
    end
    Equal(text, "head 2 4 1; chest 3; finger 5; ", "groups")
end

local function SlotByKey(key)
    for _, slot in ipairs(ns.SLOTS) do
        if slot.key == key then
            return slot
        end
    end
end

local function Filters(slotKey)
    local parts = {}
    for i, filter in ipairs(ns.BuildQuery(slotKey and SlotByKey(slotKey), 20).itemClassFilters) do
        parts[i] = filter.subClassID .. (filter.inventoryType and "/" .. filter.inventoryType:match("Index(.*)Type") or "")
    end
    return table.concat(parts, " ")
end

function tests.asks_only_for_types_the_character_has_learned()
    Equal(Filters(nil), "Cloth Leather Generic Shield Mace1H Staff Totem", "all slots")
    Equal(Filters("chest"), "Cloth/Chest Leather/Chest Generic/Chest Cloth/Robe Leather/Robe Generic/Robe", "chest")
    Equal(Filters("finger"), "Generic/Finger", "finger")
    Equal(Filters("offhand"), "Generic/Holdable Shield", "off hand")
    Equal(Filters("ranged"), "Totem", "ranged")
    game.known[674] = true
    Equal(Filters("offhand"), "Generic/Holdable Shield Mace1H/Weaponoffhand", "off hand with dual wield")
    game.known = {}
    Equal(#ns.BuildQuery(nil, 20).itemClassFilters, 22, "filters when nothing is reported as learned")
end

-- The prices listed for the current settings, in order, then the status line and the message for an empty list.
local function Shown()
    local prices = {}
    for _, group in ipairs(ns.GetGroups()) do
        for _, upgrade in ipairs(group.upgrades) do
            prices[#prices + 1] = upgrade.price
        end
    end
    return table.concat(prices, " "), ns.GetStatus()
end

local function Contains(text, wanted)
    if not tostring(text):find(wanted, 1, true) then
        error(("expected %q in %q"):format(wanted, tostring(text)), 2)
    end
end

function tests.scans_with_the_settings()
    List(10, 20, 30, 40)
    ns.SetSetting("maxPrice", 20)
    ns.SetSetting("levelsAhead", 3)
    ns.SetSetting("slot", "head")
    ns.Scan()
    assert(ns.IsScanning())
    Run(10)
    assert(not ns.IsScanning())
    Equal(game.query.maxLevel, 23, "level")
    Equal(#game.query.itemClassFilters, 3, "filters")
    local prices, status, message = Shown()
    Equal(prices, "10 20", "prices")
    Equal(status, "Rating for Enhancement. 2 upgrades from 2 items.", "status")
    Equal(message, nil, "message")
end

function tests.changing_settings_filters_without_a_new_scan()
    game.auctions = {
        Auction(10, { rating = 11, percent = 10 }),
        Auction(20, { rating = 15, percent = 50 }),
        Auction(30, { rating = 20, percent = 100, equipLoc = "INVTYPE_FINGER" }),
    }
    ns.SetSetting("maxPrice", 30)
    ns.Scan()
    Run(10)
    local requests = game.requests
    Equal((Shown()), "20 10 30", "all")

    ns.SetSetting("minPercent", 50)
    local prices, status = Shown()
    Equal(prices, "20 30", "minimum upgrade")
    Equal(status, "Rating for Enhancement. 2 upgrades from 3 items.", "status")
    ns.SetSetting("maxPrice", 20)
    Equal((Shown()), "20", "lower price")
    ns.SetSetting("maxPrice", 30)
    ns.SetSetting("slot", "finger")
    Equal((Shown()), "30", "one slot")
    Equal(game.requests, requests, "requests")
end

function tests.says_when_the_settings_need_a_new_scan()
    List(10)
    ns.SetSetting("maxPrice", 30)
    ns.SetSetting("slot", "head")
    ns.Scan()
    Run(10)
    for _, change in ipairs({ { "maxPrice", 31, 30 }, { "maxPrice", 0, 30 }, { "levelsAhead", 1, 0 }, { "slot", "all", "head" } }) do
        assert(not ns.GetStatus():find("Scan again"), change[1])
        ns.SetSetting(change[1], change[2])
        Contains(ns.GetStatus(), "Scan again")
        ns.SetSetting(change[1], change[3])
    end
end

function tests.hides_items_above_the_level_setting()
    List(10)
    C_AuctionHouse.GetItemKeyRequiredLevel = function() return 22 end
    ns.SetSetting("levelsAhead", 2)
    ns.Scan()
    Run(10)
    Equal((Shown()), "10", "2 levels ahead")
    ns.SetSetting("levelsAhead", 1)
    Equal((Shown()), "", "1 level ahead")
end

function tests.stop_keeps_what_was_found()
    List(1, 2, 3, 4)
    ns.Scan()
    Run(0.7)
    ns.StopScanning()
    assert(not ns.IsScanning())
    local prices, status = Shown()
    Equal(prices, "1 2 3", "prices")
    Contains(status, "Incomplete: you stopped it")
    Run(10)
    Equal((Shown()), "1 2 3", "prices later")
end

function tests.can_stop_while_items_are_loading()
    List(1, 2)
    game.loaded = function(itemID) return itemID == 1 end
    ns.Scan()
    Run(1)
    assert(ns.IsScanning())
    ns.StopScanning()
    Contains(ns.GetStatus(), "Incomplete")
    ns.Scan()
    Run(20)
    Contains(ns.GetStatus(), "Skipped 1 item ")
end

function tests.forgets_the_scan_when_the_auction_house_closes()
    List(1, 2, 3, 4)
    ns.Scan()
    Run(0.7)
    Fire("AUCTION_HOUSE_CLOSED")
    Equal((Shown()), "", "prices")
    ns.Scan()
    assert(not ns.IsScanning(), "scanned while closed")
    Fire("AUCTION_HOUSE_SHOW")
    ns.Scan()
    Run(10)
    Equal((Shown()), "1 2 3 4", "prices after reopening")
end

function tests.says_when_ratings_are_out_of_date()
    List(1)
    ns.Scan()
    Run(10)
    Fire("PLAYER_EQUIPMENT_CHANGED")
    Contains(ns.GetStatus(), "changed gear")
    ns.Scan()
    Run(10)
    assert(not ns.GetStatus():find("changed gear"))
    QualityRatingAPI.GetSpec = function() return "restoration", "Restoration" end
    Contains(ns.GetStatus(), "changed gear")
end

function tests.explains_an_empty_list()
    local _, _, message = Shown()
    Contains(message, "Press Scan")
    ns.Scan()
    Run(10)
    _, _, message = Shown()
    Contains(message, "No upgrades found")
    QualityRatingAPI.GetSpec = function() end
    QualityRatingAPI.NewRater = function() end
    _, _, message = Shown()
    Contains(message, "/qr")
    ns.Scan()
    assert(not ns.IsScanning())
end

function tests.remembers_settings()
    UpgradeFinderCharDB = { maxPrice = 500 }
    Fire("ADDON_LOADED", "SomethingElse")
    Equal(ns.settings.maxPrice, 0, "before loading")
    Fire("ADDON_LOADED", "UpgradeFinder")
    Equal(ns.settings.maxPrice, 500, "saved price")
    Equal(ns.settings.slot, "all", "default slot")
    ns.SetSetting("minPercent", 15)
    Equal(UpgradeFinderCharDB.minPercent, 15, "saved percent")
end

local names, failures = {}, 0
for name in pairs(tests) do
    names[#names + 1] = name
end
table.sort(names)
for _, name in ipairs(names) do
    Reset()
    local ok, problem = pcall(tests[name])
    failures = failures + (ok and 0 or 1)
    io.write(ok and "ok    " or "FAIL  ", name, ok and "" or "\n      " .. tostring(problem), "\n")
end
io.write(("%d tests, %d failed\n"):format(#names, failures))
os.exit(failures == 0 and 0 or 1)
