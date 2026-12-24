local ADDON_NAME = ...
local PREFIX = "|cffffd100ShinyThings:|r "

local OUTLINE_CVARS = { "graphicsOutlineMode", "raidGraphicsOutlineMode" }

local function OutlinesOn()
    for _, cvar in ipairs(OUTLINE_CVARS) do
        local mode = C_CVar.GetCVar(cvar)
        if mode and mode ~= "0" then
            return true
        end
    end
    return false
end

-- Each thing is a set of CVars ShinyThings keeps applied while it's switched on. Add more entries here.
local THINGS = {
    {
        key = "questObjects",
        label = "Quest objects in the world",
        description = "Quest objects and items lying in the world sparkle, like on retail. Quest givers sparkle too; the game uses one setting for both.",
        cvars = {
            outlineModeShowLootEffectWhenDisabled = "1",
        },
        offMessage = "Quest object sparkles off. Restart the game (/reload is not enough) for the sparkles to go away.",
        -- The game only draws the sparkle while outlines are off; otherwise it draws the outline instead.
        hint = function(db)
            if db.enabled.outlinesOff == false and OutlinesOn() then
                return "Outlines are on, so quest objects get an outline instead of sparkles. Forever has no menu option for this; type /shiny outlines to turn them off."
            end
        end,
    },
    {
        key = "outlinesOff",
        label = "Turn off outlines (lets sparkles show)",
        description = "Quest objects show an outline instead of a sparkle while outlines are on, and Forever has no menu option to turn them off. This turns them off and keeps them off after graphics presets. It may also remove the Self Highlight outline around your character.",
        default = false,
        cvars = {
            graphicsOutlineMode = "0",
            raidGraphicsOutlineMode = "0",
        },
        offMessage = "Outlines are back to how you had them.",
    },
}

local WATCHED = { graphicsquality = true, raidgraphicsquality = true }
for _, thing in ipairs(THINGS) do
    for cvar in pairs(thing.cvars) do
        WATCHED[cvar:lower()] = true
    end
end

local db
local settings = {}
-- Values the player had before we changed them, restored at logout so removing the addon leaves no trace.
local originals = {}
local pendingAfterCombat = false
local checkScheduled = false
local loggingOut = false

local function Print(msg)
    print(PREFIX .. msg)
end

local function IsEnabled(thing)
    return db ~= nil and db.enabled[thing.key] ~= false
end

local function Enforce()
    if not db or loggingOut then
        return
    end
    if InCombatLockdown() then
        pendingAfterCombat = true
        return
    end
    for _, thing in ipairs(THINGS) do
        if IsEnabled(thing) then
            for cvar, wanted in pairs(thing.cvars) do
                local current = C_CVar.GetCVar(cvar)
                if current ~= nil and current ~= wanted then
                    originals[cvar] = current
                    pcall(C_CVar.SetCVar, cvar, wanted)
                end
            end
        end
    end
end

local function Restore(thing)
    for cvar in pairs(thing.cvars) do
        local original = originals[cvar]
        if original ~= nil then
            originals[cvar] = nil
            if C_CVar.GetCVar(cvar) ~= original then
                pcall(C_CVar.SetCVar, cvar, original)
            end
        end
    end
end

local function ScheduleEnforce(delay)
    if checkScheduled then
        return
    end
    checkScheduled = true
    C_Timer.After(delay, function()
        checkScheduled = false
        Enforce()
    end)
end

local function ShowHints()
    for _, thing in ipairs(THINGS) do
        if IsEnabled(thing) and thing.hint then
            local hint = thing.hint(db)
            if hint then
                Print(hint)
            end
        end
    end
end

local function OnThingToggled(thing, enabled)
    if enabled then
        Enforce()
        ShowHints()
    else
        Restore(thing)
        Print(thing.offMessage or (thing.label .. " off."))
    end
end

local function SetThingEnabled(thing, enabled)
    local setting = settings[thing.key]
    if setting then
        setting:SetValue(enabled)
    else
        db.enabled[thing.key] = enabled
        OnThingToggled(thing, enabled)
    end
end

local function RegisterOptions()
    if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting) then
        return
    end
    local category = Settings.RegisterVerticalLayoutCategory("ShinyThings")
    for _, thing in ipairs(THINGS) do
        local setting = Settings.RegisterAddOnSetting(category, "SHINYTHINGS_" .. thing.key:upper(), thing.key,
            db.enabled, Settings.VarType.Boolean, thing.label, thing.default ~= false)
        setting:SetValueChangedCallback(function(_, value)
            OnThingToggled(thing, value)
        end)
        Settings.CreateCheckbox(category, setting, thing.description)
        settings[thing.key] = setting
    end
    Settings.RegisterAddOnCategory(category)
end

local function FindThing(query)
    query = query:lower()
    for _, thing in ipairs(THINGS) do
        if thing.key:lower():sub(1, #query) == query then
            return thing
        end
    end
end

SLASH_SHINYTHINGS1 = "/shiny"
SLASH_SHINYTHINGS2 = "/shinythings"
SlashCmdList.SHINYTHINGS = function(msg)
    if not db then
        return
    end
    msg = (msg or ""):match("^%s*(.-)%s*$")
    if msg == "" then
        for _, thing in ipairs(THINGS) do
            local state = IsEnabled(thing) and "|cff00ff00on|r" or "|cffff0000off|r"
            Print(("%s (%s): %s"):format(thing.label, thing.key, state))
        end
        Print("Type /shiny <thing> to switch one on or off.")
        ShowHints()
        return
    end
    local thing = FindThing(msg)
    if not thing then
        Print("Unknown thing '" .. msg .. "'. Type /shiny to list them.")
        return
    end
    SetThingEnabled(thing, not IsEnabled(thing))
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("CVAR_UPDATE")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then
            return
        end
        self:UnregisterEvent("ADDON_LOADED")
        ShinyThingsDB = ShinyThingsDB or {}
        db = ShinyThingsDB
        db.enabled = db.enabled or {}
        for _, thing in ipairs(THINGS) do
            if db.enabled[thing.key] == nil then
                db.enabled[thing.key] = thing.default ~= false
            end
        end
        RegisterOptions()
    elseif event == "PLAYER_LOGIN" then
        Enforce()
        -- Account-synced settings can arrive after login and reset ours.
        C_Timer.After(5, function()
            Enforce()
            ShowHints()
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingAfterCombat then
            pendingAfterCombat = false
            Enforce()
        end
    elseif event == "PLAYER_LOGOUT" then
        loggingOut = true
        for _, thing in ipairs(THINGS) do
            Restore(thing)
        end
    elseif event == "CVAR_UPDATE" then
        -- Graphics presets reset our CVars; put them back once the preset has finished applying.
        if not loggingOut and type(arg1) == "string" and WATCHED[arg1:lower()] then
            ScheduleEnforce(1)
        end
    end
end)
