local _, ns = ...

local HEADER = "Skill-up colors"
local HEADER_R, HEADER_G, HEADER_B = 1, 0.82, 0
local PASSED_R, PASSED_G, PASSED_B = 0.5, 0.5, 0.5

local COLORS = {
    yellow = { 1, 1, 0 },
    green = { 0.25, 0.75, 0.25 },
    gray = { 0.5, 0.5, 0.5 },
}
local STEPS = {
    { key = "yellow", label = "Orange to yellow" },
    { key = "green", label = "Yellow to green" },
    { key = "gray", label = "Green to gray" },
}

local function GetThresholds(recipeID)
    local entry = recipeID and ns.Thresholds[recipeID]
    if not entry then
        return nil
    end
    local yellow, gray = entry[1], entry[2]
    return { yellow = yellow, green = math.floor((yellow + gray) / 2), gray = gray }
end

local function GetSkillLevel()
    local info = C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
    if info and type(info.skillLevel) == "number" and info.skillLevel > 0 then
        return info.skillLevel
    end
end

-- Ranked recipes share a list row; the thresholds belong to the rank the player would actually craft.
local function ResolveRecipeInfo(recipeInfo)
    if Professions and Professions.GetHighestLearnedRecipe then
        local ok, highest = pcall(Professions.GetHighestLearnedRecipe, recipeInfo)
        if ok and highest then
            return highest
        end
    end
    return recipeInfo
end

local function AddThresholdLines(tooltip, recipeInfo)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) or not recipeInfo then
        return false
    end
    recipeInfo = ResolveRecipeInfo(recipeInfo)
    local t = GetThresholds(recipeInfo.recipeID)
    if not t then
        return false
    end

    local skill = GetSkillLevel()
    tooltip:AddLine(" ")
    tooltip:AddLine(HEADER, HEADER_R, HEADER_G, HEADER_B)
    local nextShown = false
    for i, step in ipairs(STEPS) do
        local value = t[step.key]
        local following = STEPS[i + 1] and t[STEPS[i + 1].key]
        -- Skip a color the recipe never actually shows (e.g. yellow and gray at the same skill).
        if not following or value < following then
            local r, g, b = unpack(COLORS[step.key])
            local right = tostring(value)
            if skill and skill >= value then
                right = ("%d  (reached)"):format(value)
            elseif skill and not nextShown then
                nextShown = true
                right = ("%d  (%d more)"):format(value, value - skill)
            end
            tooltip:AddDoubleLine(step.label, right, r, g, b, r, g, b)
        end
    end
    if recipeInfo.learned == false then
        tooltip:AddLine("Not learned yet", PASSED_R, PASSED_G, PASSED_B)
    end
    tooltip:Show()
    return true
end

-- Recipe list rows -----------------------------------------------------------

-- Blizzard's row OnLeave already hides GameTooltip, so only OnEnter needs handling.
local function OnRecipeListEnter(_, row, data)
    local recipeInfo = data and data.recipeInfo
    if not row or not recipeInfo or not GetThresholds(ResolveRecipeInfo(recipeInfo).recipeID) then
        return
    end

    -- Blizzard already shows a tooltip on the label when the recipe name is truncated; extend that one.
    local owner = GameTooltip:GetOwner()
    if not (GameTooltip:IsShown() and (owner == row or owner == row.Label)) then
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        GameTooltip:SetText(recipeInfo.name or "", 1, 1, 1)
    end
    AddThresholdLines(GameTooltip, recipeInfo)
end

if EventRegistry then
    EventRegistry:RegisterCallback("Professions.RecipeListOnEnter", OnRecipeListEnter, ns)
end

-- Crafted item icon on the recipe details page ---------------------------------

-- The icon rebuilds its tooltip every frame (OnUpdate -> SetRecipeResultItem), so append from a
-- tooltip post-call instead of OnEnter, or the lines would be wiped immediately.
local function OnTooltipPostCall(tooltip)
    if tooltip ~= GameTooltip then
        return
    end
    local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
    if not form or not form.OutputIcon or tooltip:GetOwner() ~= form.OutputIcon then
        return
    end
    local recipeInfo = form.GetRecipeInfo and form:GetRecipeInfo() or form.currentRecipeInfo
    AddThresholdLines(tooltip, recipeInfo)
end

if TooltipDataProcessor and TooltipDataProcessor.AllTypes then
    TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, OnTooltipPostCall)
end
