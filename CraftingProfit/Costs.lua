local _, ns = ...

-- Works out what crafts cost and what they'd earn. It makes no game calls, so it can be tested on its own.
--
-- Where it has to simplify, it errs toward a higher cost. For example, it buys or crafts all of an ingredient that one
-- craft needs, and doesn't look for a cheaper mix of the two.

local CUT_PERCENT = 5
local MOST_CRAFTS = 99
ns.MOST_CRAFTS = MOST_CRAFTS

local Costs = {}
Costs.__index = Costs

-- `market` is everything known about prices:
--   listings[item]   { { price, count }, ..., estimated }, cheapest first. If `estimated`, only the lowest price is real and
--                    the rest are assumed to cost the same, so the true cost can only be higher.
--   vendor[item]     price of one at a vendor that always has it
--   limited[item]    { price, stock } at a vendor that only has a few
--   sale[item]       lowest buyout for one, if it can be auctioned
--   vendorPays[item] what a vendor pays for one
--   owned[item]      how many the player has
function ns.NewCosts(recipes, market)
    local makers = {}
    for _, recipe in ipairs(recipes) do
        -- Something with a cooldown can't be relied on as an ingredient. It's bought instead.
        if not recipe.cooldown then
            makers[recipe.item] = makers[recipe.item] or {}
            table.insert(makers[recipe.item], recipe)
        end
    end
    return setmetatable({ makers = makers, market = market }, Costs)
end

-- What's been used up so far: units bought from listings and from limited stock, and what's left over from crafts that make
-- more than was needed.
local function NewState()
    return { bought = {}, limited = {}, spare = {} }
end

local function CopyState(state)
    local copy = NewState()
    for name, list in pairs(state) do
        for item, value in pairs(list) do
            copy[name][item] = value
        end
    end
    return copy
end

-- Buying -----------------------------------------------------------------------

-- Buys the cheapest units there are. Returns { cost, parts, estimated }, or nil if there aren't enough. Each part is
-- { source = "auction", "vendor" or "limited", count, cost }.
function Costs:QuotePurchase(item, count, state, useLimited)
    local market = self.market
    local listings, vendorPrice = market.listings[item] or {}, market.vendor[item]
    local limited = useLimited and market.limited[item] or nil
    local limitedLeft = limited and limited.stock - (state.limited[item] or 0) or 0

    -- Find the first listing that isn't used up.
    local index, skip = 1, state.bought[item] or 0
    while listings[index] and skip >= listings[index].count do
        skip = skip - listings[index].count
        index = index + 1
    end
    local listingLeft = listings[index] and listings[index].count - skip or 0

    local cost, parts, bySource = 0, {}, {}
    local function Take(source, price, amount)
        cost = cost + price * amount
        local part = bySource[source]
        if not part then
            part = { source = source, count = 0, cost = 0 }
            bySource[source] = part
            parts[#parts + 1] = part
        end
        part.count, part.cost = part.count + amount, part.cost + price * amount
        count = count - amount
    end

    while count > 0 do
        local auctionPrice = listingLeft > 0 and listings[index].price or math.huge
        local limitedPrice = limitedLeft > 0 and limited.price or math.huge
        local usual = vendorPrice or math.huge
        if limitedPrice < auctionPrice and limitedPrice < usual then
            local amount = math.min(count, limitedLeft)
            limitedLeft = limitedLeft - amount
            Take("limited", limitedPrice, amount)
        elseif usual <= auctionPrice and usual < math.huge then
            Take("vendor", usual, count)
        elseif auctionPrice < math.huge then
            local amount = math.min(count, listingLeft)
            Take("auction", auctionPrice, amount)
            listingLeft = listingLeft - amount
            if listingLeft == 0 then
                index = index + 1
                listingLeft = listings[index] and listings[index].count or 0
            end
        else
            return nil
        end
    end

    -- The lowest price is always real, so buying a single unit is never an estimate.
    local fromAuction = bySource.auction and bySource.auction.count or 0
    return {
        cost = cost,
        parts = parts,
        estimated = listings.estimated and fromAuction > 0 and (state.bought[item] or 0) + fromAuction > 1 or false,
    }
end

-- Getting ingredients ------------------------------------------------------------

-- Gets `count` of an item the cheapest way and updates `state`. Returns nil if there's no way, or a node:
--   item, count, cost
--   parts       how it was bought, as in QuotePurchase, or nil
--   recipe, crafts, ingredients
--               the recipe that makes it, how many times, and a node for each ingredient, or nil if it was bought
--   estimated   true if its cost relies on listings that haven't been read
function Costs:Get(item, count, state, useLimited, making)
    local node = { item = item, count = count, cost = 0 }

    local spare = state.spare[item]
    if spare and spare.count > 0 then
        local used = math.min(count, spare.count)
        state.spare[item] = { count = spare.count - used, price = spare.price }
        node.cost = used * spare.price
        node.fromSpare = used
        count = count - used
        if count == 0 then
            return node
        end
    end

    local best = self:QuotePurchase(item, count, state, useLimited)
    local bestState
    for _, recipe in ipairs(not making[item] and self.makers[item] or {}) do
        local trial = self:QuoteCraft(recipe, count, state, useLimited, making, best and best.cost)
        if trial then
            best, bestState = trial, trial.state
        end
    end
    if not best then
        return nil
    end

    node.cost = node.cost + best.cost
    node.estimated = best.estimated
    if bestState then
        state.bought, state.limited, state.spare = bestState.bought, bestState.limited, bestState.spare
        node.recipe, node.crafts, node.ingredients = best.recipe, best.crafts, best.ingredients
        return node
    end
    node.parts = best.parts
    for _, part in ipairs(best.parts) do
        if part.source == "auction" then
            state.bought[item] = (state.bought[item] or 0) + part.count
        elseif part.source == "limited" then
            state.limited[item] = (state.limited[item] or 0) + part.count
        end
    end
    return node
end

-- Makes `count` with a recipe, if that costs less than `limit` (nil for any cost). If it makes more than needed, only the
-- share that's used counts as cost, and the rest is kept for later at the same price each.
function Costs:QuoteCraft(recipe, count, state, useLimited, making, limit)
    local crafts = math.ceil(count / recipe.made)
    local made = crafts * recipe.made
    local trial = { recipe = recipe, crafts = crafts, ingredients = {}, state = CopyState(state) }

    making[recipe.item] = true
    local total, possible = 0, true
    for i, reagent in ipairs(recipe.reagents) do
        local node = self:Get(reagent.item, reagent.count * crafts, trial.state, useLimited, making)
        if not node then
            possible = false
            break
        end
        trial.ingredients[i] = node
        trial.estimated = trial.estimated or node.estimated
        total = total + node.cost
        if limit and total * count / made >= limit then
            possible = false
            break
        end
    end
    making[recipe.item] = nil
    if not possible then
        return nil
    end

    trial.cost = total * count / made
    if made > count then
        trial.state.spare[recipe.item] = { count = made - count, price = total / made }
    end
    return trial
end

-- Whole crafts -------------------------------------------------------------------

local function UsesLimited(node)
    for _, part in ipairs(node.parts or {}) do
        if part.source == "limited" then
            return true
        end
    end
    for _, ingredient in ipairs(node.ingredients or {}) do
        if UsesLimited(ingredient) then
            return true
        end
    end
    return false
end

-- Finds the listings whose real prices still need to be read.
local function AddUnchecked(node, listings, found)
    for _, part in ipairs(node.parts or {}) do
        if part.source == "auction" and listings[node.item].estimated then
            found[node.item] = true
        end
    end
    for _, ingredient in ipairs(node.ingredients or {}) do
        AddUnchecked(ingredient, listings, found)
    end
end

-- What the player saves by using what they have. They use finished ingredients first, then the parts for the rest. `owned`
-- is reduced as it's used, and `share` is how much of a craft's cost was counted.
local function AddSavings(node, count, share, owned)
    local used = math.min(owned[node.item] or 0, count)
    if used > 0 then
        owned[node.item] = owned[node.item] - used
    end
    local saved = used * node.cost / node.count * share
    local rest = count - used
    if rest > 0 and node.recipe then
        local crafts = math.ceil(rest / node.recipe.made)
        local restShare = share * rest / (crafts * node.recipe.made)
        for _, ingredient in ipairs(node.ingredients) do
            saved = saved + AddSavings(ingredient, ingredient.count / node.crafts * crafts, restShare, owned)
        end
    end
    return saved
end

-- Crafts it again and again until it costs `stopAt` or more, there's nothing left to buy, or MOST_CRAFTS is reached. With a
-- cooldown, that's just once. With useLimited, it also stops when a craft no longer uses a vendor's limited stock.
function Costs:PriceCrafts(recipe, useLimited, stopAt)
    local offer = { costs = {}, estimated = false, unchecked = {} }
    local state = NewState()
    for n = 1, recipe.cooldown and 1 or MOST_CRAFTS do
        local making, total, ingredients = { [recipe.item] = true }, 0, {}
        local estimated, usesLimited = false, false
        for i, reagent in ipairs(recipe.reagents) do
            local node = self:Get(reagent.item, reagent.count, state, useLimited, making)
            if not node then
                return n > 1 and offer or nil
            end
            ingredients[i] = node
            total = total + node.cost
            estimated = estimated or node.estimated
            usesLimited = usesLimited or UsesLimited(node)
        end
        if useLimited and not usesLimited then
            return n > 1 and offer or nil
        end

        -- Some vendor prices are a fraction of a copper each. The tiny subtraction only absorbs rounding errors.
        local cost = math.ceil(total - 0.0001)
        offer.costs[n] = cost
        for _, node in ipairs(ingredients) do
            AddUnchecked(node, self.market.listings, offer.unchecked)
        end
        if n == 1 then
            offer.ingredients = ingredients
            offer.estimated = estimated or false
            local owned = {}
            for item, count in pairs(self.market.owned) do
                owned[item] = count
            end
            local savings = 0
            for _, node in ipairs(ingredients) do
                savings = savings + AddSavings(node, node.count, 1, owned)
            end
            offer.savings = math.floor(savings + 0.0001)
        end
        if cost >= stopAt then
            break
        end
    end
    return offer
end

-- Returns what a recipe costs and earns:
--   auctionIncome  what one craft leaves after the auction house's cut, or nil if it can't be auctioned or none are listed
--   vendorIncome   what a vendor pays for one craft, or nil if they don't buy it
--   usual          the offer without vendors' limited stock, or nil if it can't be made that way
--   limited        the offer with it, or nil if that isn't any cheaper
-- An offer has:
--   costs          the cost of the first craft, the second, and so on, for as long as any profit is left
--   ingredients    a node for each ingredient of the first craft, as in Costs:Get
--   savings        what the player's own items would save on the first craft. It's not taken off the cost.
--   estimated      true if the first craft's cost relies on listings that haven't been read
--   unchecked      those listings, and the ones later crafts rely on, as [item] = true
function Costs:Evaluate(recipe)
    local market = self.market
    local result = { recipe = recipe }
    local sale = market.sale[recipe.item]
    if sale and sale > 0 then
        local total = sale * recipe.made
        result.auctionIncome = total - math.floor(total * CUT_PERCENT / 100)
    end
    local vendorPays = market.vendorPays[recipe.item]
    if vendorPays and vendorPays > 0 then
        result.vendorIncome = vendorPays * recipe.made
    end
    local mostIncome = math.max(result.auctionIncome or 0, result.vendorIncome or 0)
    result.usual = self:PriceCrafts(recipe, false, mostIncome)
    result.limited = self:PriceCrafts(recipe, true, mostIncome)
    if result.usual and result.limited and result.limited.costs[1] >= result.usual.costs[1] then
        result.limited = nil
    end
    return result
end

-- How many crafts in a row each earn at least minProfit.
function ns.CountCrafts(offer, income, minProfit)
    local count = 0
    for _, cost in ipairs(offer.costs) do
        if income - cost < minProfit then
            break
        end
        count = count + 1
    end
    return count
end
