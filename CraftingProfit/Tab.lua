local _, ns = ...

-- The tab in the auction house window.

local TAB_ID = "CraftingProfit"
local ROW_HEIGHT = 22
local PAD = 8
local INDENT = 18
local FEW_FOR_SALE = 2 -- One or two listings say little about what an item really sells for.

local GREEN, RED, GRAY = "ff40ff40", "ffff4040", "ff909090"

-- From the right edge.
local COLUMNS = {
    { key = "make", title = "Can make", width = 70 },
    { key = "profit", title = "Profit", width = 110 },
    { key = "income", title = "Sells for", width = 110 },
    { key = "cost", title = "Cost", width = 110 },
    { key = "forSale", title = "For sale", width = 75 },
}
local SOURCE_WIDTH = 290 - 24 -- Where an ingredient comes from, across the last three columns.

local LibAHTab = LibStub("LibAHTab-1-0")
local tab

local function Color(text, color)
    return ("|c%s%s|r"):format(color, text)
end

local function Money(copper)
    return (copper < 0 and "-" or "") .. GetMoneyString(math.abs(copper), true)
end

-- Opens an ingredient on Blizzard's own buy page, which looks up its auctions and handles paying.
local function OpenItem(itemID)
    local result = ns.GetSearchResult(itemID)
    if result then
        ns.PauseScan()
        AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
        AuctionHouseFrame:SelectBrowseResult(result)
    end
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
    local data = row.data
    local item = data.item and ns.GetItemDetails(data.item)
    if item and HandleModifiedItemClick(item.link) then
        return
    elseif data.recipe then
        ns.ToggleCraft(data.recipe.id)
    elseif data.canOpen then
        OpenItem(data.item)
    end
end

local function OnRowEnter(row)
    local item = row.data.item and ns.GetItemDetails(row.data.item)
    if item then
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(item.link)
        if row.data.canOpen then
            GameTooltip:AddLine("Click to see its auctions.", 0.5, 0.5, 0.5)
        end
        GameTooltip:Show()
    end
end

local function CreateRow(row)
    row.created = true

    row.stripe = row:CreateTexture(nil, "BACKGROUND")
    row.stripe:SetAllPoints()
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.arrow = row:CreateTexture(nil, "ARTWORK")
    row.arrow:SetSize(14, 14)
    row.arrow:SetPoint("LEFT", PAD - 2, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)

    row.nameRight = CreateColumns(row, "GameFontHighlight")
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.source = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.source:SetPoint("RIGHT", -PAD, 0)
    row.source:SetWidth(SOURCE_WIDTH)
    row.source:SetJustifyH("LEFT")
    row.source:SetWordWrap(false)

    row:SetScript("OnClick", OnRowClick)
    row:SetScript("OnEnter", OnRowEnter)
    row:SetScript("OnLeave", GameTooltip_Hide)
end

-- Puts the icon, if there is one, and the name at `left`. Without columns, the name can use the whole row.
local function PlaceName(row, left, icon, hasColumns)
    row.icon:SetShown(icon ~= nil)
    if icon then
        row.icon:SetTexture(icon)
        row.icon:ClearAllPoints()
        row.icon:SetPoint("LEFT", left, 0)
        left = left + ROW_HEIGHT + 2
    end
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", left, 0)
    row.name:SetPoint("RIGHT", hasColumns and row.nameRight or -PAD, 0)
end

local function GetItemText(itemID, count, alwaysCount)
    local item = ns.GetItemDetails(itemID)
    local name = item and item.name or "Item " .. itemID
    local quality = item and ColorManager.GetColorDataForItemQuality(item.quality)
    if quality then
        name = quality.color:WrapTextInColorCode(name)
    end
    return (count > 1 or alwaysCount) and count .. " x " .. name or name, item and item.icon
end

local function GetSourceText(data)
    local texts = {}
    if data.fromSpare then
        texts[1] = "left over from another part"
    end
    for _, part in ipairs(data.parts or {}) do
        local text = "auction house"
        if part.source == "vendor" then
            text = "vendor"
        elseif part.source == "limited" then
            local stock = ns.GetLimitedStock(data.item)
            text = ("vendor, limited: %d at %s, %s"):format(stock.stock, stock.vendor, stock.zone)
        end
        texts[#texts + 1] = #data.parts > 1 and part.count .. " " .. text or text
    end
    if data.crafts then
        texts[#texts + 1] = data.crafts == 1 and "craft it" or ("craft it %d times"):format(data.crafts)
    end
    return table.concat(texts, "; ")
end

local function ShowSummary(row, summary)
    local mark = summary.estimated and "~" or ""
    row.cost:SetText(mark .. Money(summary.cost))
    row.profit:SetText(Color(mark .. Money(summary.profit), summary.profit > 0 and GREEN or RED))
    row.make:SetText(summary.count == ns.MOST_CRAFTS and summary.count .. "+" or summary.count)
end

local function GetCooldownText(seconds)
    local hours = seconds / 3600
    if hours < 1 then
        return ("%d minute"):format(seconds / 60)
    elseif hours < 48 then
        return ("%d hour"):format(hours + 0.5)
    end
    return ("%d day"):format(hours / 24 + 0.5)
end

local SHOW = {}

function SHOW.heading(row, data)
    PlaceName(row, PAD)
    row.name:SetText(Color(data.text, "ffffd100"))
    row.stripe:SetColorTexture(1, 1, 1, 0.08)
end

function SHOW.craft(row, data)
    local name, icon = GetItemText(data.item, data.count)
    if data.recipe.cooldown then
        name = name .. Color((" (%s cooldown)"):format(GetCooldownText(data.recipe.cooldown)), GRAY)
    end
    if data.onlyWithStock then
        name = name .. Color(" (with vendor stock)", GRAY)
    end
    PlaceName(row, PAD + 16, icon, true)
    row.name:SetText(name)
    row.arrow:SetTexture(data.isOpened and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
    row.arrow:Show()
    if data.forSale then
        row.forSale:SetText(data.forSale <= FEW_FOR_SALE and Color(data.forSale, GRAY) or data.forSale)
    end
    row.income:SetText(Money(data.income))
    ShowSummary(row, data.summary)
    row.stripe:SetColorTexture(1, 1, 1, 0.03)
end

function SHOW.stock(row, data)
    PlaceName(row, PAD + 16 + ROW_HEIGHT + 2, nil, true)
    row.name:SetText(Color("with vendor stock", GRAY))
    ShowSummary(row, data.summary)
    row.stripe:SetColorTexture(1, 1, 1, 0.03)
end

function SHOW.ingredient(row, data)
    local name, icon = GetItemText(data.item, data.count, true)
    PlaceName(row, PAD + 16 + data.depth * INDENT, icon, true)
    row.name:SetText(name)
    row.forSale:SetText(Color("have " .. data.have, data.have >= data.count and GREEN or GRAY))
    row.cost:SetText(Money(data.cost))
    row.source:SetText(GetSourceText(data))
end

local function ShowNote(row, text)
    PlaceName(row, PAD + 16 + INDENT)
    row.name:SetText(Color(text, GRAY))
end

function SHOW.stockTitle(row)
    ShowNote(row, "With vendor stock:")
end

function SHOW.savings(row, data)
    ShowNote(row, ("Your bags cover %s of this."):format(Money(data.amount)))
end

function SHOW.fallback(row, data)
    ShowNote(row, ("If it doesn't sell, a vendor pays %s."):format(Money(data.amount)))
end

local function ShowRow(row, data)
    if not row.created then
        CreateRow(row)
    end
    row.data = data
    for _, column in ipairs(COLUMNS) do
        row[column.key]:SetText("")
    end
    row.source:SetText("")
    row.arrow:Hide()
    row.stripe:SetColorTexture(0, 0, 0, 0)
    row:EnableMouse(data.item ~= nil or data.recipe ~= nil)
    SHOW[data.kind](row, data)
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

    local rows, anyEstimated = ns.GetRows(), false
    for _, row in ipairs(rows) do
        anyEstimated = anyEstimated or row.summary ~= nil and row.summary.estimated
    end
    tab.note:SetShown(anyEstimated)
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

local function CreateMoneyBox(name, setting, title)
    local box = CreateFrame("Frame", name, tab, "MoneyInputFrameTemplate")
    if ns.settings[setting] > 0 then
        MoneyInputFrame_SetCopper(box, ns.settings[setting])
    end
    MoneyInputFrame_SetOnValueChangedFunc(box, function()
        ns.SetSetting(setting, MoneyInputFrame_GetCopper(box))
    end)
    for _, part in ipairs({ box.gold, box.silver, box.copper }) do
        part:SetScript("OnEnterPressed", OnEnterPressed)
    end
    local label = tab:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    label:SetPoint("BOTTOMLEFT", box, "TOPLEFT", -4, 3)
    label:SetText(title)
    return box
end

local function CreateControls()
    local margin = CreateMoneyBox("CraftingProfitMargin", "margin", "Margin (blank for any)")
    margin:SetPoint("TOPLEFT", 76, -44)
    local maxCost = CreateMoneyBox("CraftingProfitMaxCost", "maxCost", "Max cost per craft (blank for any)")
    maxCost:SetPoint("LEFT", margin, "RIGHT", 40, 0)
    MoneyInputFrame_SetNextFocus(margin, maxCost.gold)
    MoneyInputFrame_SetNextFocus(maxCost, margin.gold)

    tab.scan = CreateFrame("Button", nil, tab, "UIPanelButtonTemplate")
    tab.scan:SetSize(100, 24)
    tab.scan:SetPoint("LEFT", maxCost, "RIGHT", 40, 0)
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
    tab.note:SetText("~ not checked yet, so it may cost more")
end

-- LibAHTab adds the tab without breaking Blizzard's own buttons, which adding one directly can do, even in combat later.
local function CreateTab()
    tab = CreateFrame("Frame", nil, AuctionHouseFrame)
    tab:SetAllPoints()
    CreateControls()
    CreateList()
    CreateStatus()
    LibAHTab:CreateTab(TAB_ID, tab, "Crafting", "CraftingProfit")
    tab:SetScript("OnShow", function()
        ns.ContinueScan() -- Opening an ingredient pauses it.
        Refresh()
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
events:SetScript("OnEvent", function(self, _, interaction)
    if interaction == Enum.PlayerInteractionType.Auctioneer and AuctionHouseFrame then
        self:UnregisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
        CreateTab()
    end
end)
