-- Tests for CraftingProfit against a small fake game. Not part of the addon.
--
--   lua CraftingProfit/tools/profit_test.lua
--
-- WoW uses Lua 5.1, but newer versions run these too.

local folder = arg[0]:match("^(.*)tools/[^/]*$") or "../"
local unpack = unpack or table.unpack

-- The fake game ----------------------------------------------------------------

local game, ns

Enum = { ItemBind = { None = 0, OnAcquire = 1, OnEquip = 2, OnUse = 3, Quest = 4 } }

function UnitName() return game.vendor.name end
function GetRealZoneText() return game.vendor.zone end
function GetMerchantNumItems() return #game.vendor.items end
function GetMerchantItemID(index) return game.vendor.items[index][1] end
function CreateFrame()
    local frame = { events = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(_, script) self.script = script end
    game.frames[#game.frames + 1] = frame
    return frame
end

local function Fire(event, ...)
    for _, frame in ipairs(game.frames) do
        if frame.events[event] then
            frame:script(event, ...)
        end
    end
end

-- needs = { ingredient, count, ingredient, count, ... }
local function AddRecipe(id, item, made, needs)
    local slots = {}
    for i = 1, #needs, 2 do
        slots[#slots + 1] = { required = true, reagents = { { itemID = needs[i] } }, quantityRequired = needs[i + 1] }
    end
    game.recipes[id] = { name = "Recipe " .. id, outputItemID = item, quantityMin = made, reagentSlotSchematics = slots }
    ns.RECIPES[#ns.RECIPES + 1] = id
    game.known[id] = true
end

-- Each item sold: { item, price, for how many, left (-1 for unlimited), whether it needs something besides money }
local function VisitVendor(name, zone, items)
    game.vendor = { name = name, zone = zone, items = items }
    Fire("MERCHANT_SHOW")
end

local function Reset()
    game = { frames = {}, recipes = {}, known = {}, items = {}, requested = {} }
    CraftingProfitDB = nil
    C_SpellBook = { IsSpellKnown = function(id) return game.known[id] or false end }
    C_TradeSkillUI = { GetRecipeSchematic = function(id) return game.recipes[id] end }
    C_Item = {
        GetItemInfo = function(id)
            local item = game.items[id]
            if item then
                return item.name, "link", 1, 1, 1, "", "", 20, "", 134400, item.sellPrice, 7, 0, item.bind or 0
            end
        end,
        RequestLoadItemDataByID = function(id) game.requested[id] = true end,
    }
    C_MerchantFrame = {
        GetItemInfo = function(index)
            local _, price, count, left, extended = unpack(game.vendor.items[index])
            return { price = price, stackCount = count, numAvailable = left, hasExtendedCost = extended or false }
        end,
    }
    ns = {}
    for _, file in ipairs({ "Recipes", "Vendors", "Costs" }) do
        assert(loadfile(folder .. file .. ".lua"))("CraftingProfit", ns)
    end
    ns.RECIPES, ns.COOLDOWNS, ns.RANDOM_ITEMS, ns.VENDOR_PRICES = {}, {}, {}, {}
end

local function Equal(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
    end
end

-- Tests ------------------------------------------------------------------------

local tests = {}

function tests.reads_known_recipes()
    AddRecipe(1, 101, 2, { 201, 3, 202, 1 })
    AddRecipe(2, 102, 1, { 201, 1 })
    AddRecipe(3, nil, 0, { 201, 1 }) -- An enchant, which makes no item.
    game.known[2] = false
    ns.COOLDOWNS[1] = 3600
    local recipes = ns.GetKnownRecipes()
    Equal(#recipes, 1, "recipes")
    local recipe = recipes[1]
    Equal(recipe.item, 101, "item")
    Equal(recipe.made, 2, "made")
    Equal(recipe.cooldown, 3600, "cooldown")
    Equal(#recipe.reagents, 2, "reagents")
    Equal(recipe.reagents[1].item, 201, "reagent")
    Equal(recipe.reagents[1].count, 3, "count")
end

function tests.says_what_can_be_auctioned()
    game.items = {
        [1] = { name = "Free", sellPrice = 5 },
        [2] = { name = "Binds when equipped", sellPrice = 5, bind = 2 },
        [3] = { name = "Binds when picked up", sellPrice = 5, bind = 1 },
        [4] = { name = "Quest", bind = 4 },
        [5] = { name = "Random stats", sellPrice = 5 },
    }
    ns.RANDOM_ITEMS[5] = true
    local text = ""
    for id = 1, 5 do
        text = text .. (ns.GetItemDetails(id).canAuction and "yes " or "no ")
    end
    Equal(text, "yes yes no no no ")
    Equal(ns.GetItemDetails(3).sellPrice, 5, "vendor pays")
end

function tests.asks_for_items_that_are_not_loaded()
    Equal(ns.GetItemDetails(1), nil, "details")
    assert(game.requested[1])
    game.items[1] = { name = "Late", sellPrice = 1 }
    Equal(ns.GetItemDetails(1).name, "Late", "name")
end

function tests.starts_from_the_shipped_prices()
    ns.VENDOR_PRICES[201] = { 25, 5 }
    Equal(ns.GetVendorPrice(201), 5, "price of one")
    Equal(ns.GetVendorPrice(202), nil, "unknown item")
end

function tests.learns_prices_from_vendors()
    AddRecipe(1, 101, 1, { 201, 1, 202, 1, 203, 1, 204, 1 })
    ns.VENDOR_PRICES[201] = { 25, 5 }
    VisitVendor("Ann", "Town", {
        { 201, 20, 5, -1 },
        { 202, 7, 1, -1 },
        { 203, 7, 1, -1, true }, -- Costs something besides money.
        { 204, 0, 1, -1 },
        { 999, 7, 1, -1 }, -- Nothing uses it.
    })
    Equal(ns.GetVendorPrice(201), 4, "discounted price")
    Equal(ns.GetVendorPrice(202), 7, "new price")
    Equal(ns.GetVendorPrice(203), nil, "needs another currency")
    Equal(ns.GetVendorPrice(204), nil, "free")
    Equal(CraftingProfitDB.vendorPrices[999], nil, "not an ingredient")
end

function tests.remembers_limited_stock()
    AddRecipe(1, 101, 1, { 201, 1 })
    VisitVendor("Ann", "Town", { { 201, 30, 1, 5 } })
    VisitVendor("Ann", "Town", { { 201, 30, 1, 2 } }) -- Someone bought three.
    Equal(ns.GetVendorPrice(201), nil, "not always in stock")
    local limited = ns.GetLimitedStock(201)
    Equal(limited.price, 30, "price")
    Equal(limited.stock, 5, "the most seen")
    Equal(limited.vendor .. ", " .. limited.zone, "Ann, Town", "where")
end

function tests.assumes_one_if_only_seen_sold_out()
    AddRecipe(1, 101, 1, { 201, 1 })
    VisitVendor("Ann", "Town", { { 201, 30, 1, 0 } })
    Equal(ns.GetLimitedStock(201).stock, 1, "stock")
end

function tests.unlimited_beats_limited()
    AddRecipe(1, 101, 1, { 201, 1 })
    VisitVendor("Ann", "Town", { { 201, 30, 1, 5 } })
    VisitVendor("Bob", "City", { { 201, 40, 1, -1 } })
    VisitVendor("Ann", "Town", { { 201, 30, 1, 5 } })
    Equal(ns.GetVendorPrice(201), 40, "price")
    Equal(ns.GetLimitedStock(201), nil, "limited")
end

-- Costs ------------------------------------------------------------------------

-- listings = { [item] = { price, count, price, count, ... } }. A number instead means "only the lowest price is known".
local function Market(listings, extra)
    local market = { listings = {}, vendor = {}, limited = {}, sale = {}, vendorPays = {}, owned = {} }
    for item, list in pairs(listings) do
        local tiers = {}
        if type(list) == "number" then
            tiers = { { price = list, count = 1000 }, estimated = true }
        else
            for i = 1, #list, 2 do
                tiers[#tiers + 1] = { price = list[i], count = list[i + 1] }
            end
        end
        market.listings[item] = tiers
    end
    for name, value in pairs(extra or {}) do
        market[name] = value
    end
    return market
end

-- needs = { item, count, ... }
local function Recipe(item, made, needs, cooldown)
    local reagents = {}
    for i = 1, #needs, 2 do
        reagents[#reagents + 1] = { item = needs[i], count = needs[i + 1] }
    end
    return { item = item, made = made, reagents = reagents, cooldown = cooldown }
end

-- Evaluates the first recipe, knowing all of them.
local function Evaluate(recipes, market)
    return ns.NewCosts(recipes, market):Evaluate(recipes[1])
end

local function Costs(offer)
    return offer and table.concat(offer.costs, " ") or "none"
end

-- The ingredients as text, such as "3 ore (auction 3); 1 bar [2 ore (vendor 2)]".
local function Describe(nodes)
    local texts = {}
    for i, node in ipairs(nodes) do
        local text = node.count .. " " .. node.item
        if node.recipe then
            text = text .. " [" .. Describe(node.ingredients) .. "]"
        else
            local parts = {}
            for n, part in ipairs(node.parts or {}) do
                parts[n] = part.source .. " " .. part.count
            end
            text = text .. " (" .. table.concat(parts, ", ") .. ")"
        end
        texts[i] = text
    end
    return table.concat(texts, "; ")
end

function tests.takes_the_auction_cut_like_the_game()
    -- What five real sales paid, read from the player's mail.
    for total, cut in pairs({ [2184] = 109, [2316] = 115, [1206] = 60, [1424] = 71, [1095] = 54 }) do
        local result = Evaluate({ Recipe("x", 1, { "a", 1 }) }, Market({ a = { 1, 1 } }, { sale = { x = total } }))
        Equal(result.auctionIncome, total - cut, "income from " .. total)
    end
end

function tests.adds_up_a_simple_craft()
    local result = Evaluate({ Recipe("x", 2, { "a", 3, "thread", 1 }) },
        Market({ a = { 10, 100 } }, { vendor = { thread = 5 }, sale = { x = 100 }, vendorPays = { x = 7 } }))
    Equal(result.usual.costs[1], 35, "cost")
    Equal(result.auctionIncome, 190, "two sold, less the cut")
    Equal(result.vendorIncome, 14, "vendor income")
    Equal(result.limited, nil, "limited stock offer")
    Equal(Describe(result.usual.ingredients), "3 a (auction 3); 1 thread (vendor 1)")
end

function tests.pays_the_real_price_for_the_full_amount()
    local market = Market({ bar = { 1, 1, 50, 100 } }, { sale = { x = 300 } })
    local result = Evaluate({ Recipe("x", 1, { "bar", 5 }) }, market)
    Equal(result.usual.costs[1], 1 + 4 * 50, "one cheap bar and four expensive ones")
    Equal(result.usual.costs[2], 5 * 50, "the cheap one is gone")
end

function tests.later_crafts_cost_more_until_there_is_no_profit()
    local market = Market({ a = { 10, 2, 20, 2, 90, 2, 200, 9 } }, { sale = { x = 100 } })
    local result = Evaluate({ Recipe("x", 1, { "a", 1 }) }, market)
    Equal(Costs(result.usual), "10 10 20 20 90 90 200", "costs")
    Equal(ns.CountCrafts(result.usual, result.auctionIncome, 1), 6, "any profit")
    Equal(ns.CountCrafts(result.usual, result.auctionIncome, 50), 4, "50 profit")
    Equal(ns.CountCrafts(result.usual, result.auctionIncome, 86), 0, "86 profit")
end

function tests.stops_when_ingredients_run_out()
    local market = Market({ a = { 10, 5 } }, { sale = { x = 100 } })
    Equal(Costs(Evaluate({ Recipe("x", 1, { "a", 2 }) }, market).usual), "20 20", "costs")
    Equal(Evaluate({ Recipe("x", 1, { "a", 6 }) }, market).usual, nil, "not enough for one")
    Equal(Evaluate({ Recipe("x", 1, { "a", 1, "b", 1 }) }, market).usual, nil, "an ingredient has no price")
end

function tests.a_cooldown_allows_one_craft()
    local market = Market({ a = { 10, 50 } }, { sale = { x = 100 } })
    Equal(Costs(Evaluate({ Recipe("x", 1, { "a", 1 }, 86400) }, market).usual), "10", "costs")
end

function tests.uses_whichever_vendor_or_auction_is_cheaper()
    local market = Market({ a = { 3, 2, 9, 50 } }, { vendor = { a = 5 }, sale = { x = 1000 } })
    local result = Evaluate({ Recipe("x", 1, { "a", 6 }) }, market)
    Equal(result.usual.costs[1], 2 * 3 + 4 * 5, "cost")
    Equal(Describe(result.usual.ingredients), "6 a (auction 2, vendor 4)")
end

function tests.rounds_part_coppers_up()
    local market = Market({}, { vendor = { spice = 2.2 }, sale = { x = 1000 } })
    Equal(Evaluate({ Recipe("x", 1, { "spice", 1 }) }, market).usual.costs[1], 3, "one")
    Equal(Evaluate({ Recipe("x", 1, { "spice", 5 }) }, market).usual.costs[1], 11, "five")
end

function tests.crafts_an_ingredient_when_that_is_cheaper()
    local recipes = { Recipe("sword", 1, { "bar", 4 }), Recipe("bar", 1, { "ore", 2 }) }
    local market = Market({ bar = { 30, 100 }, ore = { 10, 100 } }, { sale = { sword = 500 } })
    local result = Evaluate(recipes, market)
    Equal(result.usual.costs[1], 80, "cost from ore")
    Equal(Describe(result.usual.ingredients), "4 bar [8 ore (auction 8)]")
    market.listings.bar = { { price = 15, count = 100 } }
    Equal(Evaluate(recipes, market).usual.costs[1], 60, "cost when bars are cheaper")
end

function tests.changes_its_mind_as_prices_rise()
    local recipes = { Recipe("sword", 1, { "bar", 1 }), Recipe("bar", 1, { "ore", 1 }) }
    local market = Market({ bar = { 30, 3 }, ore = { 10, 2, 50, 2 } }, { sale = { sword = 60 } })
    Equal(Costs(Evaluate(recipes, market).usual), "10 10 30 30 30 50 50", "costs")
end

function tests.follows_long_chains()
    local recipes = { Recipe("x", 1, { "e", 1 }) }
    for from, to in pairs({ e = "d", d = "c", c = "b", b = "a" }) do
        recipes[#recipes + 1] = Recipe(from, 1, { to, 2 })
    end
    local result = Evaluate(recipes, Market({ a = { 1, 1000 } }, { sale = { x = 17 } }))
    Equal(result.usual.costs[1], 16, "cost")
end

function tests.survives_recipes_that_go_in_circles()
    local recipes = { Recipe("x", 1, { "water", 1 }), Recipe("water", 1, { "earth", 1 }), Recipe("earth", 1, { "water", 1 }) }
    Equal(Evaluate(recipes, Market({ earth = { 5, 9 } }, { sale = { x = 6 } })).usual.costs[1], 5, "water from earth")
    Equal(Evaluate(recipes, Market({}, { sale = { x = 6 } })).usual, nil, "nothing to start from")
    -- A product is never an ingredient of itself.
    recipes = { Recipe("water", 1, { "earth", 1 }), Recipe("earth", 1, { "water", 1 }) }
    Equal(Evaluate(recipes, Market({ water = { 5, 9 } }, { sale = { water = 6 } })).usual.costs[1], 5, "bought water")
end

function tests.a_recipe_loop_is_not_free_money()
    -- Each makes 2 of the other, so going round in circles would seem to get cheaper every time.
    local recipes = { Recipe("fire", 2, { "water", 1 }), Recipe("water", 2, { "fire", 1 }) }
    Equal(Evaluate(recipes, Market({ water = { 8, 1 } }, { sale = { fire = 4 } })).usual.costs[1], 8, "cost")
end

function tests.uses_each_owned_item_once()
    local recipes = { Recipe("x", 1, { "bar", 1, "rod", 1 }), Recipe("bar", 1, { "ore", 3 }), Recipe("rod", 1, { "ore", 3 }) }
    local market = Market({ ore = { 10, 50 } }, { sale = { x = 1000 }, owned = { ore = 4 } })
    Equal(Evaluate(recipes, market).usual.savings, 40, "savings")
end

function tests.a_profit_equal_to_the_margin_counts()
    local result = Evaluate({ Recipe("x", 1, { "a", 1 }) }, Market({ a = { 45, 3 } }, { sale = { x = 100 } }))
    Equal(ns.CountCrafts(result.usual, result.auctionIncome, 50), 3, "crafts")
    Equal(ns.CountCrafts(result.usual, result.auctionIncome, 51), 0, "crafts just short of the margin")
end

function tests.never_counts_on_a_cooldown_for_ingredients()
    local recipes = { Recipe("sword", 1, { "arcanite", 1 }), Recipe("arcanite", 1, { "thorium", 1 }, 86400) }
    local market = Market({ arcanite = { 90, 5 }, thorium = { 1, 50 } }, { sale = { sword = 500 } })
    Equal(Evaluate(recipes, market).usual.costs[1], 90, "cost")
end

function tests.shares_the_cost_when_a_craft_makes_several()
    -- One craft of bronze makes 2 bars for 20, and each x needs 1.
    local recipes = { Recipe("x", 1, { "bronze", 1 }), Recipe("bronze", 2, { "copper", 1, "tin", 1 }) }
    local market = Market({ copper = { 8, 2, 100, 1 }, tin = { 12, 9 } }, { sale = { x = 60 } })
    Equal(Costs(Evaluate(recipes, market).usual), "10 10 10 10 56 56", "costs")
end

function tests.does_not_sell_the_same_listing_twice()
    -- Both ingredients use the same ore, and only 4 are cheap.
    local recipes = { Recipe("x", 1, { "bar", 1, "rod", 1 }), Recipe("bar", 1, { "ore", 3 }), Recipe("rod", 1, { "ore", 3 }) }
    local market = Market({ ore = { 1, 4, 10, 50 } }, { sale = { x = 1000 } })
    Equal(Evaluate(recipes, market).usual.costs[1], 4 * 1 + 2 * 10, "cost")
end

function tests.shows_both_margins_for_limited_stock()
    local market = Market({ dye = { 50, 100 }, a = { 1, 100 } },
        { limited = { dye = { price = 5, stock = 3 } }, sale = { x = 100 } })
    local result = Evaluate({ Recipe("x", 1, { "dye", 1, "a", 1 }) }, market)
    Equal(result.usual.costs[1], 51, "from the auction house")
    Equal(Costs(result.limited), "6 6 6", "from the vendor, until it runs out")
    Equal(Describe(result.limited.ingredients), "1 dye (limited 1); 1 a (auction 1)")
end

function tests.tops_up_limited_stock_from_auctions()
    local market = Market({ dye = { 50, 100 } }, { limited = { dye = { price = 5, stock = 3 } }, sale = { x = 1000 } })
    local recipes = { Recipe("x", 1, { "dye", 4 }) }
    Equal(Costs(Evaluate(recipes, market).limited), "65", "three from the vendor and one from auctions")
    market.listings.dye = nil
    local result = Evaluate(recipes, market)
    Equal(result.limited, nil, "can't get a fourth")
    Equal(result.usual, nil, "none on the auction house")
end

function tests.finds_limited_stock_deep_in_a_chain()
    local recipes = { Recipe("x", 1, { "bar", 1 }), Recipe("bar", 1, { "flux", 1 }) }
    local market = Market({ bar = { 40, 9 } }, { limited = { flux = { price = 5, stock = 1 } }, sale = { x = 100 } })
    local result = Evaluate(recipes, market)
    Equal(Costs(result.limited), "5", "with the vendor's stock")
    Equal(result.usual.costs[1], 40, "without it")
end

function tests.ignores_limited_stock_that_does_not_help()
    local market = Market({ dye = { 4, 100 } }, { limited = { dye = { price = 5, stock = 3 } }, sale = { x = 100 } })
    Equal(Evaluate({ Recipe("x", 1, { "dye", 1 }) }, market).limited, nil, "limited offer")
end

function tests.what_you_own_changes_savings_but_not_cost()
    local recipes = { Recipe("x", 1, { "bar", 4 }), Recipe("bar", 1, { "ore", 2 }) }
    local market = Market({ ore = { 10, 1000 } }, { sale = { x = 100 } })
    local function Savings(owned)
        market.owned = owned
        local offer = Evaluate(recipes, market).usual
        Equal(offer.costs[1], 80, "cost")
        return offer.savings
    end
    Equal(Savings({}), 0, "nothing")
    Equal(Savings({ ore = 3 }), 30, "some ore")
    Equal(Savings({ ore = 500 }), 80, "more ore than it needs")
    Equal(Savings({ bar = 1 }), 20, "a bar")
    Equal(Savings({ bar = 1, ore = 500 }), 80, "a bar, and ore for the rest")
    Equal(Savings({ bar = 4, ore = 500 }), 80, "all the bars, so the ore isn't needed")
end

function tests.savings_never_exceed_the_cost()
    local recipes = { Recipe("x", 1, { "bronze", 1 }), Recipe("bronze", 2, { "copper", 1 }) }
    local market = Market({ copper = { 10, 9 } }, { sale = { x = 100 }, owned = { copper = 5 } })
    local offer = Evaluate(recipes, market).usual
    Equal(offer.costs[1], 5, "half of a craft that makes two")
    Equal(offer.savings, 5, "savings")
end

function tests.marks_costs_that_still_need_checking()
    local market = Market({ a = 10, b = 7, c = { 5, 50 } }, { sale = { x = 1000 } })
    local result = Evaluate({ Recipe("x", 1, { "a", 5, "c", 1 }) }, market)
    Equal(result.usual.estimated, true, "five at an assumed price")
    Equal(result.usual.unchecked.a, true, "a needs reading")
    Equal(result.usual.unchecked.c, nil, "c is already read")
    result = Evaluate({ Recipe("x", 1, { "b", 1, "c", 1 }) }, market)
    Equal(result.usual.estimated, false, "the lowest price is always real")
    Equal(result.usual.unchecked.b, true, "but later crafts still need it")
end

function tests.says_when_nobody_would_buy_it()
    local result = Evaluate({ Recipe("x", 1, { "a", 1 }) }, Market({ a = { 10, 5 } }, { sale = { x = 0 }, vendorPays = { x = 0 } }))
    Equal(result.auctionIncome, nil, "auction")
    Equal(result.vendorIncome, nil, "vendor")
    Equal(result.usual.costs[1], 10, "cost is still known")
end

-- Checks thousands of made-up markets against a separate, simpler calculation: replay the ingredient list as real purchases
-- and make sure everything was for sale, was enough, and cost what was claimed.
function tests.random_markets_add_up()
    math.randomseed(12345)
    local items = { "a", "b", "c", "d", "e", "f", "g" }
    local function Replay(nodes, share, market, used)
        local cost = 0
        for _, node in ipairs(nodes) do
            local got = node.fromSpare or 0
            for _, part in ipairs(node.parts or {}) do
                got = got + part.count
                cost = cost + part.cost * share
                if part.source == "vendor" then
                    assert(math.abs(part.cost - market.vendor[node.item] * part.count) < 0.001, "wrong vendor price")
                else
                    local key = part.source .. node.item
                    used[key] = (used[key] or 0) + part.count
                end
            end
            if node.recipe then
                local made = node.crafts * node.recipe.made
                local rest = node.count - got
                assert(made >= rest, "didn't make enough")
                for i, reagent in ipairs(node.recipe.reagents) do
                    Equal(node.ingredients[i].count, reagent.count * node.crafts, "ingredients for the crafts")
                end
                cost = cost + Replay(node.ingredients, share * rest / made, market, used)
                got = node.count
            end
            Equal(got, node.count, "amount of " .. node.item)
        end
        return cost
    end

    local checked = 0
    for _ = 1, 4000 do
        local market, recipes = Market({}, { sale = { x = 100000 } }), {}
        for i, item in ipairs(items) do
            if math.random(3) > 1 then
                local tiers, price = {}, math.random(1, 50)
                for n = 1, math.random(1, 4) do
                    tiers[n] = { price = price, count = math.random(1, 12) }
                    price = price + math.random(1, 40)
                end
                market.listings[item] = tiers
            end
            market.vendor[item] = math.random(5) == 1 and math.random(1, 60) or nil
            market.limited[item] = math.random(5) == 1 and { price = math.random(1, 20), stock = math.random(1, 4) } or nil
            if i > 1 and math.random(2) == 1 then
                recipes[#recipes + 1] = Recipe(item, math.random(1, 3), { items[math.random(#items)], math.random(1, 3),
                    items[math.random(i - 1)], math.random(1, 2) })
            end
        end
        table.insert(recipes, 1, Recipe("x", 1, { items[math.random(#items)], math.random(1, 6), items[math.random(#items)], 1 }))
        local result = Evaluate(recipes, market)
        for _, kind in ipairs({ "usual", "limited" }) do
            local offer = result[kind]
            if offer then
                local used, usesSpare = {}, false
                local function LookForSpare(nodes)
                    for _, node in ipairs(nodes) do
                        usesSpare = usesSpare or node.fromSpare ~= nil
                        LookForSpare(node.ingredients or {})
                    end
                end
                LookForSpare(offer.ingredients)
                local cost = Replay(offer.ingredients, 1, market, used)
                if not usesSpare then -- Leftovers are paid for where they were made, so the simple sum doesn't cover them.
                    assert(math.abs(math.ceil(cost - 0.001) - offer.costs[1]) <= 1, "the parts don't add up to the cost")
                    checked = checked + 1
                end
                for _, item in ipairs(items) do
                    local forSale = 0
                    for _, tier in ipairs(market.listings[item] or {}) do
                        forSale = forSale + tier.count
                    end
                    assert((used["auction" .. item] or 0) <= forSale, "bought more than there was")
                    assert((used["limited" .. item] or 0) <= (market.limited[item] or { stock = 0 }).stock, "more than the stock")
                end
                assert(kind == "limited" or not used["limited"], "used limited stock")
            end
        end
        if result.usual and result.limited then
            assert(result.limited.costs[1] < result.usual.costs[1], "the limited offer isn't cheaper")
        end
    end
    assert(checked > 2000, "too few useful cases: " .. checked)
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
