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
    for _, file in ipairs({ "Recipes", "Vendors" }) do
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
