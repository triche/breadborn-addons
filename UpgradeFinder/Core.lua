local ADDON_NAME, ns = ...

-- Settings and the current scan. Tab.lua shows them.

local ALL_SLOTS = "all"

-- maxPrice is in copper, and 0 for no limit.
local DEFAULTS = { maxPrice = 0, minPercent = 0, levelsAhead = 0, slot = ALL_SLOTS }

ns.settings = CopyTable(DEFAULTS)

local isOpen = false
-- The latest scan, or nil. It's forgotten when the auction house closes, since prices go out of date.
--   results, running, numFound, the settings it was made with, and `outdated` once the character has changed since.
local session

local function Notify()
    if ns.OnChange then
        ns.OnChange()
    end
end

local function GetSlotSetting()
    for _, slot in ipairs(ns.SLOTS) do
        if slot.key == ns.settings.slot then
            return slot
        end
    end
end

function ns.SetSetting(name, value)
    if ns.settings[name] ~= value then
        ns.settings[name] = value
        Notify()
    end
end

-- Scanning ---------------------------------------------------------------------

function ns.IsScanning()
    return session ~= nil and session.running
end

function ns.Scan()
    local rater = QualityRatingAPI.NewRater()
    if not rater or not isOpen or ns.IsScanning() then
        return
    end
    local settings = ns.settings
    local slot = GetSlotSetting()
    local maxPrice = settings.maxPrice > 0 and settings.maxPrice or nil
    local new = {
        running = true,
        numFound = 0,
        spec = QualityRatingAPI.GetSpec(),
        slot = slot,
        maxPrice = maxPrice,
        levelsAhead = settings.levelsAhead,
    }
    new.results = ns.NewResults(rater, slot, maxPrice, function()
        new.running = false
        Notify()
    end)
    session = new
    ns.StartScan(ns.BuildQuery(slot, UnitLevel("player") + settings.levelsAhead), maxPrice, function(rows)
        new.numFound = new.numFound + #rows
        new.results:Add(rows)
        Notify()
    end, function(problem)
        new.results:Close(problem)
    end)
    Notify()
end

-- Keeps what's been found so far.
function ns.StopScanning()
    if ns.IsScanning() then
        ns.StopScan()
        session.results:Stop()
    end
end

-- What to show -----------------------------------------------------------------

-- Whether the scan looked at everything the settings ask for. If so, changing them only takes filtering.
local function IsCovered()
    local settings = ns.settings
    local price = settings.maxPrice > 0 and settings.maxPrice or math.huge
    return price <= (session.maxPrice or math.huge)
        and settings.levelsAhead <= session.levelsAhead
        and (not session.slot or session.slot == GetSlotSetting())
end

-- Upgrades that match the settings, as in Results:GetGroups, and how many there are.
function ns.GetGroups()
    if not session or session.running then
        return {}, 0
    end
    local settings = ns.settings
    local groups = session.results:GetGroups({
        minPercent = settings.minPercent,
        maxPrice = settings.maxPrice > 0 and settings.maxPrice or nil,
        maxLevel = UnitLevel("player") + settings.levelsAhead,
        slot = GetSlotSetting(),
    })
    local total = 0
    for _, group in ipairs(groups) do
        total = total + #group.upgrades
    end
    return groups, total
end

local function Count(number, noun)
    return ("%d %s%s"):format(number, noun, number == 1 and "" or "s")
end

-- Returns the status line, and a message for the empty list or nil if it isn't empty.
function ns.GetStatus()
    local spec, specName = QualityRatingAPI.GetSpec()
    if not spec then
        local message = "Quality Rating is off, or doesn't rate your class yet. Type /qr to choose a specialization."
        return "", message
    end
    local rating = ("Rating for %s."):format(specName)
    if not session then
        return rating, "Press Scan to look for upgrades."
    elseif session.running then
        return ("%s Scanning... %s so far."):format(rating, Count(session.numFound, "item")), "Scanning..."
    end

    local results = session.results
    local _, total = ns.GetGroups()
    local parts = { rating, ("%s from %s."):format(Count(total, "upgrade"), Count(results.numItems, "item")) }
    if results.numSkipped > 0 then
        parts[#parts + 1] = ("Skipped %s the game didn't load."):format(Count(results.numSkipped, "item"))
    end
    if results.problem then
        parts[#parts + 1] = ("|cffff8040Incomplete: %s.|r"):format(results.problem)
    end
    if session.outdated or session.spec ~= spec then
        parts[#parts + 1] = "|cffff8040You've changed gear or specialization, so scan again.|r"
    elseif not IsCovered() then
        parts[#parts + 1] = "|cffff8040Scan again to search with these settings.|r"
    end
    return table.concat(parts, " "), total == 0 and "No upgrades found." or nil
end

-- Events -----------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name == ADDON_NAME then
            self:UnregisterEvent("ADDON_LOADED")
            UpgradeFinderCharDB = UpgradeFinderCharDB or {}
            for setting, value in pairs(DEFAULTS) do
                if UpgradeFinderCharDB[setting] == nil then
                    UpgradeFinderCharDB[setting] = value
                end
            end
            ns.settings = UpgradeFinderCharDB
        end
    elseif event == "AUCTION_HOUSE_SHOW" then
        isOpen = true
        Notify()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        isOpen = false
        ns.StopScanning()
        session = nil
        Notify()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" and session then
        session.outdated = true
        Notify()
    end
end)
