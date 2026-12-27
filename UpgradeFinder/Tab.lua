local _, ns = ...

-- The tab in the auction house window.

local TAB_ID = "UpgradeFinder"
local ROW_HEIGHT = 22
local NORMAL_R, NORMAL_G, NORMAL_B = 1, 0.82, 0
local PAD = 8

-- From the right edge.
local COLUMNS = {
    { key = "price", title = "Buyout", width = 130 },
    { key = "change", title = "Upgrade", width = 95 },
    { key = "rating", title = "Rating", width = 70 },
    { key = "level", title = "Req. level", width = 75 },
}

local LibAHTab = LibStub("LibAHTab-1-0")
local tab

-- Opens the item on Blizzard's own buy page, which looks up its auctions and handles paying.
local function OpenItem(upgrade)
    ns.StopScanning()
    AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
    AuctionHouseFrame:SelectBrowseResult(upgrade.row)
end

-- Rows -------------------------------------------------------------------------

local function CreateColumns(parent, font)
    local right = -PAD
    for _, column in ipairs(COLUMNS) do
        local text = parent:CreateFontString(nil, "ARTWORK", font)
        text:SetPoint("RIGHT", right, 0)
        text:SetWidth(column.width)
        text:SetJustifyH("RIGHT")
        text:SetWordWrap(false)
        parent[column.key] = text
        right = right - column.width
    end
    return right
end

local function OnRowClick(row)
    if not HandleModifiedItemClick(row.upgrade.link) then
        OpenItem(row.upgrade)
    end
end

local function OnRowEnter(row)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(row.upgrade.link)
    GameTooltip:Show()
end

local function CreateRow(row)
    row.created = true

    row.stripe = row:CreateTexture(nil, "BACKGROUND")
    row.stripe:SetAllPoints()
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
    row.icon:SetPoint("LEFT", PAD, 0)

    local right = CreateColumns(row, "GameFontHighlight")
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", right, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.heading = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.heading:SetPoint("LEFT", PAD, 0)

    row:SetScript("OnClick", OnRowClick)
    row:SetScript("OnEnter", OnRowEnter)
    row:SetScript("OnLeave", GameTooltip_Hide)
end

-- `data` is either { heading } or { upgrade }.
local function ShowRow(row, data)
    if not row.created then
        CreateRow(row)
    end
    local upgrade = data.upgrade
    row.upgrade = upgrade
    row:EnableMouse(upgrade ~= nil)
    row.heading:SetText(data.heading or "")
    row.icon:SetShown(upgrade ~= nil)
    row.stripe:SetColorTexture(1, 1, 1, upgrade and 0.02 or 0.08)
    if not upgrade then
        for _, key in ipairs({ "name", "price", "change", "rating", "level" }) do
            row[key]:SetText("")
        end
        return
    end

    row.icon:SetTexture(upgrade.icon)
    local quality = ColorManager.GetColorDataForItemQuality(upgrade.quality)
    row.name:SetText(quality and quality.color:WrapTextInColorCode(upgrade.name) or upgrade.name)
    row.price:SetText(GetMoneyString(upgrade.price, true))
    row.rating:SetText(("%.1f%s"):format(upgrade.rating, upgrade.unrated and "*" or ""))
    row.change:SetText(upgrade.percent and ("|cff40ff40%+.1f%%|r"):format(upgrade.percent)
        or upgrade.emptySlot and "|cff40ff40Empty slot|r"
        or ("|cff40ff40%+.1f|r"):format(upgrade.change))
    local tooHigh = upgrade.level > UnitLevel("player")
    row.level:SetText(upgrade.level == 0 and "" or tooHigh and ("|cffff4040%d|r"):format(upgrade.level) or upgrade.level)
end

-- Showing the current state ----------------------------------------------------

local function Refresh()
    if not tab or not tab:IsVisible() then
        return
    end
    local status, message = ns.GetStatus()
    tab.status:SetText(status)
    tab.message:SetText(message or "")
    tab.scan:SetText(ns.IsScanning() and "Stop" or "Scan")
    tab.scan:SetEnabled(QualityRatingAPI.GetSpec() ~= nil)

    local rows, anyUnrated = {}, false
    for _, group in ipairs(ns.GetGroups()) do
        rows[#rows + 1] = { heading = ("%s (%d)"):format(group.slot.name, #group.upgrades) }
        for _, upgrade in ipairs(group.upgrades) do
            rows[#rows + 1] = { upgrade = upgrade }
            anyUnrated = anyUnrated or upgrade.unrated
        end
    end
    tab.note:SetShown(anyUnrated)
    tab.scrollBox:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
end
ns.OnChange = Refresh

-- Building the tab -------------------------------------------------------------

local function ScanOrStop()
    if ns.IsScanning() then
        ns.StopScanning()
    else
        ns.Scan()
    end
end

local function OnEnterPressed(box)
    box:ClearFocus()
    ns.Scan()
end

local function CreateLabel(text, field, xOffset)
    local label = tab:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    label:SetPoint("BOTTOMLEFT", field, "TOPLEFT", xOffset or 0, 3)
    label:SetText(text)
end

local function CreateNumberBox(setting, maxLetters)
    local box = CreateFrame("EditBox", nil, tab, "InputBoxTemplate")
    box:SetSize(44, 20)
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(maxLetters)
    box:SetNumber(ns.settings[setting])
    box:SetScript("OnEnterPressed", OnEnterPressed)
    box:SetScript("OnTextChanged", function()
        ns.SetSetting(setting, box:GetNumber())
    end)
    return box
end

local function CreateControls()
    local price = CreateFrame("Frame", "UpgradeFinderMaxPrice", tab, "MoneyInputFrameTemplate")
    price:SetPoint("TOPLEFT", 76, -44)
    if ns.settings.maxPrice > 0 then
        MoneyInputFrame_SetCopper(price, ns.settings.maxPrice)
    end
    MoneyInputFrame_SetOnValueChangedFunc(price, function()
        ns.SetSetting("maxPrice", MoneyInputFrame_GetCopper(price))
    end)
    CreateLabel("Max price (blank for any)", price, -4)

    local percent = CreateNumberBox("minPercent", 4)
    percent:SetPoint("LEFT", price, "RIGHT", 34, 0)
    CreateLabel("Min upgrade %", percent, -5)

    local levels = CreateNumberBox("levelsAhead", 2)
    levels:SetPoint("LEFT", percent, "RIGHT", 56, 0)
    CreateLabel("Levels ahead", levels, -5)

    for _, box in ipairs({ price.gold, price.silver, price.copper }) do
        box:SetScript("OnEnterPressed", OnEnterPressed)
    end
    MoneyInputFrame_SetNextFocus(price, percent)
    percent:SetScript("OnTabPressed", function() levels:SetFocus() end)
    levels:SetScript("OnTabPressed", function() price.gold:SetFocus() end)

    local slot = CreateFrame("DropdownButton", nil, tab, "WowStyle1DropdownTemplate")
    slot:SetWidth(130)
    slot:SetPoint("LEFT", levels, "RIGHT", 50, 0)
    slot:SetupMenu(function(_, menu)
        local function IsSelected(key)
            return ns.settings.slot == key
        end
        local function Select(key)
            ns.SetSetting("slot", key)
        end
        menu:CreateRadio("All slots", IsSelected, Select, "all")
        for _, choice in ipairs(ns.SLOTS) do
            menu:CreateRadio(choice.name, IsSelected, Select, choice.key)
        end
    end)
    CreateLabel("Slot", slot)

    tab.scan = CreateFrame("Button", nil, tab, "UIPanelButtonTemplate")
    tab.scan:SetSize(100, 24)
    tab.scan:SetPoint("LEFT", slot, "RIGHT", 24, 0)
    tab.scan:SetScript("OnClick", ScanOrStop)
end

local function CreateList()
    local inset = CreateFrame("Frame", nil, tab, "InsetFrameTemplate")
    inset:SetPoint("TOPLEFT", 4, -92)
    inset:SetPoint("BOTTOMRIGHT", -26, 34)

    local header = CreateFrame("Frame", nil, tab)
    header:SetPoint("BOTTOMLEFT", inset, "TOPLEFT", 3, 0)
    header:SetPoint("BOTTOMRIGHT", inset, "TOPRIGHT", -3, 0)
    header:SetHeight(18)
    CreateColumns(header, "GameFontNormalSmall")
    for _, column in ipairs(COLUMNS) do
        header[column.key]:SetText(column.title)
    end
    local name = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    name:SetPoint("LEFT", PAD, 0)
    name:SetText("Item")

    tab.scrollBox = CreateFrame("Frame", nil, tab, "WowScrollBoxList")
    tab.scrollBox:SetPoint("TOPLEFT", inset, 3, -3)
    tab.scrollBox:SetPoint("BOTTOMRIGHT", inset, -3, 3)
    local scrollBar = CreateFrame("EventFrame", nil, tab, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", inset, "TOPRIGHT", 7, -2)
    scrollBar:SetPoint("BOTTOMLEFT", inset, "BOTTOMRIGHT", 7, 2)

    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", ShowRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(tab.scrollBox, scrollBar, view)

    tab.message = tab:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    tab.message:SetPoint("CENTER", inset)
    tab.message:SetWidth(500)
end

-- Beside the character's money, which Blizzard shows at the bottom left on every tab.
local function CreateStatus()
    tab.status = tab:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    tab.status:SetPoint("LEFT", tab, "BOTTOMLEFT", 176, 16)
    tab.status:SetPoint("RIGHT", tab, "BOTTOMRIGHT", -12, 16)
    tab.status:SetJustifyH("LEFT")
    tab.status:SetMaxLines(2)

    tab.note = tab:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    tab.note:SetPoint("TOPRIGHT", -30, -30)
    tab.note:SetText("* has effects the rating doesn't count")
end

-- LibAHTab adds the tab without breaking Blizzard's own buttons, which adding one directly can do, even in combat later.
local function CreateTab()
    tab = CreateFrame("Frame", nil, AuctionHouseFrame)
    tab:SetAllPoints()
    CreateControls()
    CreateList()
    CreateStatus()
    LibAHTab:CreateTab(TAB_ID, tab, "Upgrades", "UpgradeFinder")
    tab:SetScript("OnShow", Refresh)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
events:SetScript("OnEvent", function(self, _, interaction)
    if interaction == Enum.PlayerInteractionType.Auctioneer and AuctionHouseFrame then
        self:UnregisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
        CreateTab()
    end
end)
