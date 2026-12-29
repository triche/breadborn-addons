-- Tests CraftingProfit's scan against a fake auction house, mostly for what's hard to make happen in the game. Not part of
-- the addon.
--
--   lua CraftingProfit/tools/scan_test.lua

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

function GetTime() return game.time end
function debugprofilestop() return game.workMs end
function CopyTable(source)
    local copy = {}
    for key, value in pairs(source) do
        copy[key] = value
    end
    return copy
end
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

-- game.onRequest(number, kind, itemID) can return "drop" or "ignore" to misbehave.
local function Request(kind, itemID, answer)
    game.log[#game.log + 1] = kind .. (itemID and " " .. itemID or "")
    assert(game.time >= game.readyAt, "sent a request before the game was ready")
    game.readyAt = game.time + 0.5
    local behavior = game.onRequest and game.onRequest(#game.log, kind, itemID)
    if behavior == "drop" then
        After(0.1, function() Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end)
    elseif behavior ~= "ignore" then
        After(0.2, answer)
    end
end

-- An item for sale. listings = { price, count, price, count, ... } in the order the game gives them.
local function Sell(itemID, listings, options)
    local item = { listings = {}, options = options or {} }
    for i = 1, #listings, 2 do
        item.listings[#item.listings + 1] = { price = listings[i], count = listings[i + 1] }
    end
    game.auctions[itemID] = item
end

local function Summary(itemID)
    local lowest, total = 0, 0
    for _, listing in ipairs(game.auctions[itemID] and game.auctions[itemID].listings or {}) do
        lowest = lowest == 0 and listing.price or math.min(lowest, listing.price)
        total = total + listing.count
    end
    return lowest, total
end

local function NewAuctionHouse()
    local held = {} -- The listings the game currently remembers.
    return {
        IsThrottledMessageSystemReady = function() return game.time >= game.readyAt end,
        MakeItemKey = function(itemID) return { itemID = itemID } end,
        SearchForItemKeys = function(keys)
            assert(#keys <= 100, "this would disconnect the player")
            Request("prices", nil, function()
                held, game.rows = {}, {}
                for i, key in ipairs(keys) do
                    local lowest, total = Summary(key.itemID)
                    game.rows[i] = { itemKey = { itemID = key.itemID, itemLevel = 5 }, minPrice = lowest, totalQuantity = total }
                end
                Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            end)
        end,
        SendBrowseQuery = function() held, game.rows = {}, {} end,
        SearchForFavorites = function() end,
        RequestMoreBrowseResults = function() end,
        HasFullBrowseResults = function() return true end,
        GetBrowseResults = function() return game.rows end,
        SendSearchQuery = function(key)
            assert(key.itemLevel == 5, "didn't use the key from the price search")
            Request("listings", key.itemID, function()
                held[key.itemID] = game.auctions[key.itemID]
                if held[key.itemID].options.isItem then
                    Fire("ITEM_SEARCH_RESULTS_UPDATED", key)
                else
                    Fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
                end
            end)
        end,
        HasFullCommoditySearchResults = function(itemID) return not held[itemID].options.moreToCome end,
        RequestMoreCommoditySearchResults = function(itemID)
            Request("more", itemID, function()
                held[itemID].options.moreToCome = nil
                Fire("COMMODITY_SEARCH_RESULTS_ADDED", itemID)
            end)
        end,
        GetNumCommoditySearchResults = function(itemID) return held[itemID] and #held[itemID].listings or 0 end,
        GetCommoditySearchResultInfo = function(itemID, i)
            local listing = held[itemID].listings[i]
            return { unitPrice = listing.price, quantity = listing.count, numOwnerItems = i == held[itemID].options.mine and listing.count or 0 }
        end,
        HasFullItemSearchResults = function() return true end,
        GetNumItemSearchResults = function(key) return held[key.itemID] and #held[key.itemID].listings or 0 end,
        GetItemSearchResultInfo = function(key, i)
            local listing, options = held[key.itemID].listings[i], held[key.itemID].options
            return { buyoutAmount = i ~= options.bidOnly and listing.price or nil, quantity = listing.count, containsOwnerItem = i == options.mine }
        end,
    }
end

-- needs = { item, count, ... }
local function Learn(item, needs, options)
    options = options or {}
    local id = #ns.RECIPES + 1
    local slots = {}
    for i = 1, #needs, 2 do
        slots[#slots + 1] = { required = true, reagents = { { itemID = needs[i] } }, quantityRequired = needs[i + 1] }
    end
    ns.RECIPES[id] = id
    game.recipes[id] = { name = "Recipe " .. id, outputItemID = item, quantityMin = options.made or 1, reagentSlotSchematics = slots }
    game.items[item] = { sellPrice = options.vendorPays or 0, bind = options.binds and "OnAcquire" or "None" }
end

local function Reset()
    game = {
        time = 100, workMs = 0, readyAt = 0, log = {}, frames = {}, timers = {}, auctions = {}, rows = {},
        recipes = {}, items = {}, owned = {}, loaded = function() return true end,
    }
    CraftingProfitDB, CraftingProfitCharDB = nil, nil
    C_AuctionHouse = NewAuctionHouse()
    C_SpellBook = { IsSpellKnown = function() return true end }
    C_TradeSkillUI = { GetRecipeSchematic = function(id) return game.recipes[id] end }
    C_Item = {
        GetItemInfo = function(id)
            if game.loaded(id) then
                local item = game.items[id] or {}
                return "Item " .. id, "[Item " .. id .. "]", 1, 1, 1, "", "", 20, "", 1, item.sellPrice or 0, 7, 0, item.bind or "None"
            end
        end,
        RequestLoadItemDataByID = function() end,
        GetItemCount = function(id) return game.owned[id] or 0 end,
    }
    ns = {}
    for _, file in ipairs({ "Recipes", "Vendors", "Costs", "Requests", "Scan", "Core" }) do
        assert(loadfile(folder .. file .. ".lua"))("CraftingProfit", ns)
    end
    ns.RECIPES, ns.COOLDOWNS, ns.RANDOM_ITEMS, ns.VENDOR_PRICES = {}, {}, {}, {}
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
            if frame.shown and frame.scripts.OnUpdate then
                frame.scripts.OnUpdate(frame)
            end
        end
    end
end

local function Equal(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
    end
end

local function Contains(text, wanted)
    if not tostring(text):find(wanted, 1, true) then
        error(("expected %q in %q"):format(wanted, tostring(text)), 2)
    end
end

-- What's listed, such as "item 1 cost 50 profit 45 x3".
local function Listed(entries)
    local texts = {}
    for i, entry in ipairs(entries) do
        local summary = entry.needsStock and entry.limited or entry.usual
        texts[i] = ("item %d cost %d profit %d x%d%s"):format(entry.result.recipe.item, summary.cost, summary.profit, summary.count,
            summary.estimated and " ~" or "")
    end
    return table.concat(texts, "; ")
end

local function ScanAll(seconds)
    ns.Scan()
    Run(seconds or 60)
    assert(not ns.IsScanning(), "never finished")
    local auctions, vendors = ns.GetLists()
    return Listed(auctions), Listed(vendors)
end

-- Tests ------------------------------------------------------------------------

local tests = {}

function tests.finds_a_profit_and_checks_the_real_price()
    -- Ten are needed, but only one is cheap. The listings also arrive out of order.
    Learn(1, { 201, 10 })
    Sell(1, { 1000, 4 })
    Sell(201, { 50, 100, 1, 1, 20, 3 })
    Equal(ScanAll(), "item 1 cost 361 profit 589 x10")
    Equal(table.concat(game.log, ", "), "prices, listings 201", "requests")
    Equal(ns.GetScan().forSale[1], 4, "for sale")
end

function tests.does_not_check_what_cannot_be_worth_it()
    Learn(1, { 201, 10 })
    Learn(2, { 202, 1 })
    Sell(1, { 100, 4 })
    Sell(2, { 100, 4 })
    Sell(201, { 50, 100 }) -- Costs 500 at the very least.
    Sell(202, { 10, 100 })
    Equal(ScanAll(), "item 2 cost 10 profit 85 x99")
    Equal(table.concat(game.log, ", "), "prices, listings 202", "requests")
end

function tests.drops_a_craft_that_only_looked_good()
    Learn(1, { 201, 10 })
    Sell(1, { 200, 4 })
    Sell(201, { 1, 1, 90, 100 })
    Equal(ScanAll(), "")
    Contains(ns.GetStatus(), "0 profitable crafts from 1 recipe.")
end

function tests.drops_a_craft_that_cannot_be_finished()
    Learn(1, { 201, 10 })
    Sell(1, { 5000, 4 })
    Sell(201, { 1, 8, 2, 7 }, { mine = 2 }) -- 15 are listed, but 7 are the player's own.
    Equal(ScanAll(), "")
    Contains(ns.GetStatus(), "1 left out: an ingredient has no price.")
end

function tests.asks_for_at_most_100_items_at_once()
    for item = 1, 130 do
        Learn(item, { 1000 + item, 1 })
        Sell(item, { 10, 5 })
        Sell(1000 + item, { 100, 5 })
    end
    ScanAll()
    Equal(table.concat(game.log, ", "), "prices, prices, prices", "requests")
    Equal(pcall(ns.RequestPrices, ns.GetScan().items), false, "asking for all 260")
end

function tests.does_not_ask_about_items_that_cannot_be_listed()
    Learn(1, { 201, 1 }, { binds = true, vendorPays = 80 })
    Sell(1, { 9999, 1 }) -- Impossible, but it must be ignored either way.
    Sell(201, { 30, 9 })
    local auctions, vendors = ScanAll()
    Equal(auctions, "", "auctions")
    Equal(vendors, "item 1 cost 30 profit 50 x9", "vendor")
    Equal(ns.GetScan().forSale[1], nil, "asked about it")
end

function tests.margin_and_max_cost()
    for item, price in pairs({ [1] = 100, [2] = 200, [3] = 1000 }) do
        Learn(item, { 200 + item, 1 }, { vendorPays = item == 1 and 60 or 0 })
        Sell(item, { price, 9 })
        Sell(200 + item, { price / 2, 9 })
    end
    local auctions, vendors = ScanAll()
    Equal(auctions, "item 3 cost 500 profit 450 x9; item 2 cost 100 profit 90 x9; item 1 cost 50 profit 45 x9", "any profit")
    Equal(vendors, "", "listed once, as an auction")
    ns.SetSetting("margin", 90)
    auctions, vendors = ns.GetLists()
    Equal(Listed(auctions), "item 3 cost 500 profit 450 x9; item 2 cost 100 profit 90 x9", "margin")
    Equal(Listed(vendors), "item 1 cost 50 profit 10 x9", "the margin doesn't apply to vendors")
    ns.SetSetting("maxCost", 100)
    Equal(Listed((ns.GetLists())), "item 2 cost 100 profit 90 x9", "max cost")
end

function tests.a_lower_margin_only_checks_what_is_new()
    Learn(1, { 201, 2 })
    Learn(2, { 202, 2 })
    Sell(1, { 1000, 9 })
    Sell(2, { 100, 9 })
    Sell(201, { 10, 50 })
    Sell(202, { 10, 50 })
    ns.settings.margin = 500
    Equal(ScanAll(), "item 1 cost 20 profit 930 x25", "first")
    ns.SetSetting("margin", 50)
    Run(20)
    Equal(Listed((ns.GetLists())), "item 1 cost 20 profit 930 x25; item 2 cost 20 profit 75 x25", "after")
    Equal(table.concat(game.log, ", "), "prices, listings 201, listings 202", "requests")
end

function tests.shows_the_vendor_price_as_a_fallback()
    Learn(1, { 201, 1 }, { vendorPays = 40 })
    Sell(1, { 100, 9 })
    Sell(201, { 30, 9 })
    ScanAll()
    local entry = ns.GetLists()[1]
    Equal(entry.toVendor, false, "to a vendor")
    Equal(entry.vendorIncome, 40, "fallback")
end

function tests.limited_stock_only_crafts_come_last()
    Learn(1, { 201, 1 })
    Learn(2, { 202, 1 })
    Sell(1, { 100, 9 })
    Sell(2, { 1000, 9 })
    Sell(201, { 50, 9 })
    Sell(202, { 990, 9 })
    CraftingProfitDB = { limitedStock = { [202] = { 5, 1, stock = 2, vendor = "Ann", zone = "Town" } } }
    Equal(ScanAll(), "item 1 cost 50 profit 45 x9; item 2 cost 5 profit 945 x2")
    local entry = ns.GetLists()[2]
    Equal(entry.needsStock, true, "marked")
    Equal(entry.usual.profit, 950 - 990, "and what it would be without")
end

function tests.an_ingredient_without_a_buyout_is_not_free()
    Learn(1, { 201, 1 })
    Sell(1, { 100, 4 })
    Sell(201, { 0, 5 })
    Equal(ScanAll(), "")
    Contains(ns.GetStatus(), "1 left out: an ingredient has no price.")
end

function tests.never_auctions_a_random_item_that_is_also_an_ingredient()
    Learn(1, { 201, 1 })
    Learn(2, { 1, 1 })
    ns.RANDOM_ITEMS[1] = true
    Sell(1, { 100, 4 })
    Sell(2, { 500, 4 })
    Sell(201, { 10, 50 })
    Equal(ScanAll(), "item 2 cost 10 profit 465 x54") -- 50 made, and the 4 that are listed.
end

function tests.reads_every_page_of_listings()
    Learn(1, { 201, 10 })
    Sell(1, { 1000, 4 })
    Sell(201, { 50, 100 }, { moreToCome = true })
    Equal(ScanAll(), "item 1 cost 500 profit 450 x10")
    Equal(table.concat(game.log, ", "), "prices, listings 201, more 201", "requests")
end

function tests.reads_items_that_do_not_stack()
    Learn(1, { 201, 2 })
    Sell(1, { 1000, 4 })
    Sell(201, { 5, 1, 7, 1, 40, 1, 30, 1, 60, 1 }, { isItem = true, bidOnly = 1, mine = 2 })
    Equal(ScanAll(), "item 1 cost 70 profit 880 x1")
end

function tests.stops_checking_after_40_listings()
    for item = 1, 45 do
        Learn(item, { 1000 + item, 2 })
        Sell(item, { 1000 + item, 5 })
        Sell(1000 + item, { 10, 50 })
    end
    ScanAll(120)
    Contains(ns.GetStatus(), "5 ingredient prices not checked yet")
    local unchecked = 0
    for _, entry in ipairs((ns.GetLists())) do
        unchecked = unchecked + (entry.usual.estimated and 1 or 0)
    end
    Equal(unchecked, 5, "marked as estimates")
    Equal(ns.GetLists()[1].usual.estimated, false, "the best one was checked")
end

function tests.repeats_dropped_requests()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    game.onRequest = function(number) return number % 2 == 1 and "drop" end
    Equal(ScanAll(), "item 1 cost 20 profit 75 x25")
    Equal(ns.GetScan().problem, nil, "problem")
end

function tests.gives_up_after_repeated_drops()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    game.onRequest = function(number) return number > 1 and "drop" end
    Equal(ScanAll(), "item 1 cost 20 profit 75 x25 ~", "still listed, as an estimate")
    Contains(ns.GetStatus(), "isn't accepting requests")
    Equal(#game.log, 4, "requests")
end

function tests.gives_up_when_the_limit_is_stuck()
    Learn(1, { 201, 2 })
    game.readyAt = math.huge
    ScanAll()
    Contains(ns.GetStatus(), "isn't accepting requests")
    Equal(#game.log, 0, "requests")
end

function tests.gives_up_when_nothing_answers()
    Learn(1, { 201, 2 })
    game.onRequest = function() return "ignore" end
    ScanAll()
    Contains(ns.GetStatus(), "didn't answer")
end

function tests.stops_if_something_else_searches_during_the_first_pass()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    ns.Scan()
    After(0.1, C_AuctionHouse.SendBrowseQuery)
    Run(20)
    assert(not ns.IsScanning())
    Contains(ns.GetStatus(), "something else searched")
end

function tests.another_search_during_the_second_pass_does_no_harm()
    for item = 1, 6 do
        Learn(item, { 1000 + item, 2 })
        Sell(item, { 1000 + item, 5 })
        Sell(1000 + item, { 10, 50 })
    end
    ns.Scan()
    After(1.6, C_AuctionHouse.SendBrowseQuery) -- Between two answers. This erases the game's own copies.
    Run(60)
    Equal(ns.GetScan().problem, nil, "problem")
    for _, entry in ipairs((ns.GetLists())) do
        Equal(entry.usual.estimated, false, "estimated")
    end
end

function tests.ignores_answers_to_someone_else()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    ns.Scan()
    After(0.1, function()
        game.rows = { { itemKey = { itemID = 999 }, minPrice = 1, totalQuantity = 1 } }
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED", 999)
    end)
    Run(20)
    Equal(Listed((ns.GetLists())), "item 1 cost 20 profit 75 x25")
end

function tests.stop_keeps_what_was_found()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    game.onRequest = function(number) return number > 1 and "ignore" end
    ns.Scan()
    Run(3)
    assert(ns.IsScanning())
    ns.StopScanning()
    assert(not ns.IsScanning())
    Equal(Listed((ns.GetLists())), "item 1 cost 20 profit 75 x25 ~")
    Contains(ns.GetStatus(), "you stopped it")
    ns.SetSetting("margin", 5)
    assert(not ns.IsScanning(), "changing a setting started it again")
    game.onRequest = nil
    Equal(ScanAll(), "item 1 cost 20 profit 75 x25", "a new scan")
end

function tests.closing_the_auction_house_forgets_everything()
    Learn(1, { 201, 2 })
    Sell(1, { 100, 4 })
    Sell(201, { 10, 50 })
    ns.Scan()
    Run(0.6)
    Fire("AUCTION_HOUSE_CLOSED")
    Equal(ns.GetScan(), nil, "scan")
    Run(20)
    ns.Scan()
    Equal(ns.GetScan(), nil, "scanned while closed")
    Fire("AUCTION_HOUSE_SHOW")
    Equal(ScanAll(), "item 1 cost 20 profit 75 x25", "after reopening")
end

function tests.skips_items_that_never_load()
    Learn(1, { 201, 2 })
    Learn(2, { 201, 1 })
    Sell(1, { 100, 4 })
    Sell(2, { 100, 4 })
    Sell(201, { 10, 50 })
    game.loaded = function(id) return id ~= 1 end
    Equal(ScanAll(), "item 2 cost 10 profit 85 x50")
    Contains(ns.GetStatus(), "Skipped 1 the game didn't load.")
end

function tests.works_with_no_recipes()
    Equal(ScanAll(), "")
    local _, message = ns.GetStatus()
    Contains(message, "doesn't know any recipes")
end

-- The rows of the list, such as "craft 1; .201 x2 for 50".
local function Rows()
    local texts = {}
    for i, row in ipairs(ns.GetRows()) do
        local text = row.kind
        if row.kind == "craft" then
            text = "craft " .. row.item .. (row.isOpened and " open" or "") .. (row.onlyWithStock and " stock only" or "")
        elseif row.kind == "ingredient" then
            text = ("%s%d x%d for %d%s"):format(("."):rep(row.depth), row.item, row.count, row.cost,
                row.canOpen and "" or " fixed")
        elseif row.amount then
            text = text .. " " .. row.amount
        end
        texts[i] = text
    end
    return table.concat(texts, "; ")
end

function tests.opening_a_craft_shows_its_ingredients()
    Learn(1, { 201, 2, 202, 1 }, { vendorPays = 90 })
    Learn(201, { 301, 3 })
    Learn(2, { 301, 1 }, { binds = true, vendorPays = 50 })
    ns.VENDOR_PRICES[202] = { 5, 1 }
    game.owned = { [301] = 4 }
    Sell(1, { 200, 4 })
    Sell(201, { 90, 9 })
    Sell(301, { 10, 90 })
    ScanAll()
    -- Item 201 sells for 90 and costs 30, so it's worth listing too.
    Equal(Rows(), "heading; craft 1; craft 201; heading; craft 2", "closed")
    ns.ToggleCraft(1)
    Run(5)
    Equal(Rows(), "heading; craft 1 open; .201 x2 for 60 fixed; ..301 x6 for 60; .202 x1 for 5 fixed; savings 40; "
        .. "fallback 90; craft 201; heading; craft 2", "open")
    local rows = ns.GetRows()
    Equal(rows[4].have, 4, "have")
    Equal(rows[2].forSale, 4, "for sale")
    Equal(rows[#rows].forSale, nil, "for sale, for the vendor")
    ns.ToggleCraft(1)
    Equal(Rows(), "heading; craft 1; craft 201; heading; craft 2", "closed again")
end

function tests.shows_the_vendor_stock_line_even_when_closed()
    Learn(1, { 201, 1 })
    Learn(2, { 202, 1 })
    Sell(1, { 100, 9 })
    Sell(2, { 90, 9 })
    Sell(201, { 50, 9 })
    CraftingProfitDB = { limitedStock = {
        [201] = { 5, 1, stock = 2, vendor = "Ann", zone = "Town" },
        [202] = { 5, 1, stock = 2, vendor = "Ann", zone = "Town" }, -- Not on the auction house at all.
    } }
    ScanAll()
    Equal(Rows(), "heading; craft 1; stock; craft 2 stock only", "closed")
    ns.ToggleCraft(1)
    ns.ToggleCraft(2)
    Run(5)
    Equal(Rows(), "heading; craft 1 open; stock; .201 x1 for 50; stockTitle; .201 x1 for 5 fixed; "
        .. "craft 2 open stock only; .202 x1 for 5 fixed", "open")
end

function tests.opening_a_craft_checks_it_past_the_limit()
    for item = 1, 45 do
        Learn(item, { 1000 + item, 2 })
        Sell(item, { 1000 + item, 5 })
        Sell(1000 + item, { 10, 50 })
    end
    ScanAll(120)
    local last = ns.GetLists()[45]
    Equal(last.usual.estimated, true, "unchecked at first")
    local requests = #game.log
    ns.ToggleCraft(last.result.recipe.id)
    Run(20)
    Equal(ns.GetLists()[45].usual.estimated, false, "checked once opened")
    Equal(#game.log, requests + 1, "requests")
end

function tests.pausing_leaves_the_requests_to_someone_else()
    for item = 1, 6 do
        Learn(item, { 1000 + item, 2 })
        Sell(item, { 1000 + item, 5 })
        Sell(1000 + item, { 10, 50 })
    end
    ns.Scan()
    Run(1.5)
    assert(ns.IsScanning())
    ns.PauseScan()
    local requests = #game.log
    Run(10)
    Equal(#game.log, requests, "requests while paused")
    Equal(ns.GetScan().problem, nil, "problem")
    ns.ContinueScan()
    Run(20)
    for _, entry in ipairs((ns.GetLists())) do
        Equal(entry.usual.estimated, false, "estimated")
    end
end

function tests.knows_how_to_open_an_ingredient()
    Learn(1, { 201, 2, 202, 1 })
    ns.VENDOR_PRICES[202] = { 5, 1 }
    Sell(1, { 100, 4 })
    Sell(201, { 30, 5, 10, 50 })
    ScanAll()
    local result = ns.GetSearchResult(201)
    Equal(result.itemKey.itemID, 201, "item")
    Equal(result.minPrice, 10, "price")
    Equal(ns.GetSearchResult(202), nil, "not for sale")
end

function tests.explains_an_empty_list()
    Learn(1, { 201, 2 })
    local status, message = ns.GetStatus()
    Equal(status, "", "status")
    Contains(message, "Press Scan")
    ScanAll()
    status, message = ns.GetStatus()
    Contains(message, "No profitable crafts")
end

function tests.remembers_settings()
    CraftingProfitCharDB = { margin = 500 }
    Fire("ADDON_LOADED", "SomethingElse")
    Equal(ns.settings.margin, 0, "before loading")
    Fire("ADDON_LOADED", "CraftingProfit")
    Equal(ns.settings.margin, 500, "margin")
    Equal(ns.settings.maxCost, 0, "default")
    ns.SetSetting("maxCost", 700)
    Equal(CraftingProfitCharDB.maxCost, 700, "saved")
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
