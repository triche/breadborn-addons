local _, ns = ...

-- Works out what to ask the auction house for. The more the server filters out, the fewer requests a scan needs.

local WEAPON, ARMOR = Enum.ItemClass.Weapon, Enum.ItemClass.Armor
local W, A, I = Enum.ItemWeaponSubclass, Enum.ItemArmorSubclass, Enum.InventoryType

local DUAL_WIELD = 674

-- { item subclass, the spell a character knows once they've learned it }
local ARMOR_TYPES = { { A.Cloth, 9078 }, { A.Leather, 9077 }, { A.Mail, 8737 }, { A.Plate, 750 } }
local SHIELDS = { { A.Shield, 9116 } }
local ONE_HANDED = { { W.Axe1H, 196 }, { W.Mace1H, 198 }, { W.Sword1H, 201 }, { W.Dagger, 1180 }, { W.Unarmed, 15590 } }
local TWO_HANDED = { { W.Axe2H, 197 }, { W.Mace2H, 199 }, { W.Sword2H, 202 }, { W.Polearm, 200 }, { W.Staff, 227 } }
local RANGED = { { W.Bows, 264 }, { W.Guns, 266 }, { W.Crossbow, 5011 }, { W.Thrown, 2567 }, { W.Wand, 5009 } }
local RELICS = { DRUID = A.Idol, PALADIN = A.Libram, SHAMAN = A.Totem }

-- In the order they're listed. `armor` slots hold any armor type the character has learned, `other` ones only armor filed
-- under Miscellaneous.
ns.SLOTS = {
    { key = "head", name = "Head", armor = { I.IndexHeadType }, equipLocs = { "INVTYPE_HEAD" } },
    { key = "neck", name = "Neck", other = { I.IndexNeckType }, equipLocs = { "INVTYPE_NECK" } },
    { key = "shoulder", name = "Shoulder", armor = { I.IndexShoulderType }, equipLocs = { "INVTYPE_SHOULDER" } },
    { key = "back", name = "Back", armor = { I.IndexCloakType }, equipLocs = { "INVTYPE_CLOAK" } },
    { key = "chest", name = "Chest", armor = { I.IndexChestType, I.IndexRobeType },
        equipLocs = { "INVTYPE_CHEST", "INVTYPE_ROBE" } },
    { key = "wrist", name = "Wrist", armor = { I.IndexWristType }, equipLocs = { "INVTYPE_WRIST" } },
    { key = "hands", name = "Hands", armor = { I.IndexHandType }, equipLocs = { "INVTYPE_HAND" } },
    { key = "waist", name = "Waist", armor = { I.IndexWaistType }, equipLocs = { "INVTYPE_WAIST" } },
    { key = "legs", name = "Legs", armor = { I.IndexLegsType }, equipLocs = { "INVTYPE_LEGS" } },
    { key = "feet", name = "Feet", armor = { I.IndexFeetType }, equipLocs = { "INVTYPE_FEET" } },
    { key = "finger", name = "Finger", other = { I.IndexFingerType }, equipLocs = { "INVTYPE_FINGER" } },
    { key = "trinket", name = "Trinket", other = { I.IndexTrinketType }, equipLocs = { "INVTYPE_TRINKET" } },
    { key = "onehand", name = "One-hand", weapons = ONE_HANDED, equipLocs = { "INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND" } },
    { key = "twohand", name = "Two-hand", weapons = TWO_HANDED, equipLocs = { "INVTYPE_2HWEAPON" } },
    { key = "offhand", name = "Off hand", other = { I.IndexHoldableType }, shields = true, offHandWeapons = true,
        equipLocs = { "INVTYPE_WEAPONOFFHAND", "INVTYPE_SHIELD", "INVTYPE_HOLDABLE" } },
    { key = "ranged", name = "Ranged", weapons = RANGED, relics = true,
        equipLocs = { "INVTYPE_RANGED", "INVTYPE_RANGEDRIGHT", "INVTYPE_THROWN", "INVTYPE_RELIC" } },
}

local slotByEquipLoc = {}
for _, slot in ipairs(ns.SLOTS) do
    for _, equipLoc in ipairs(slot.equipLocs) do
        slotByEquipLoc[equipLoc] = slot
    end
end

function ns.CanDualWield()
    return C_SpellBook.IsSpellKnown(DUAL_WIELD)
end

-- The slot an item belongs to, or nil if it isn't something the character could wear there.
function ns.GetSlot(equipLoc)
    if equipLoc == "INVTYPE_WEAPONOFFHAND" and not ns.CanDualWield() then
        return nil
    end
    return slotByEquipLoc[equipLoc]
end

-- If the game reports nothing learned at all, these spells must have changed. Search everything then; the rating still
-- drops what the character can't use.
local function KnowsAnyArmor()
    for _, entry in ipairs(ARMOR_TYPES) do
        if C_SpellBook.IsSpellKnown(entry[2]) then
            return true
        end
    end
    return false
end

-- One filter per item type covers every slot, so searching everything is a single query. `slot` is nil for that.
local function GetFilters(slot)
    local filters = {}
    local checkLearned = KnowsAnyArmor()
    local function Add(classID, subClassID, inventoryType)
        filters[#filters + 1] = { classID = classID, subClassID = subClassID, inventoryType = inventoryType }
    end
    local function AddLearned(classID, types, inventoryType)
        for _, entry in ipairs(types) do
            if not checkLearned or C_SpellBook.IsSpellKnown(entry[2]) then
                Add(classID, entry[1], inventoryType)
            end
        end
    end
    local function AddRelics()
        local _, class = UnitClass("player")
        if RELICS[class] then
            Add(ARMOR, RELICS[class])
        end
    end

    if not slot then
        AddLearned(ARMOR, ARMOR_TYPES)
        Add(ARMOR, A.Generic)
        AddLearned(ARMOR, SHIELDS)
        AddLearned(WEAPON, ONE_HANDED)
        AddLearned(WEAPON, TWO_HANDED)
        AddLearned(WEAPON, RANGED)
        AddRelics()
        return filters
    end

    for _, inventoryType in ipairs(slot.armor or {}) do
        AddLearned(ARMOR, ARMOR_TYPES, inventoryType)
        Add(ARMOR, A.Generic, inventoryType) -- A few robes, for example.
    end
    for _, inventoryType in ipairs(slot.other or {}) do
        Add(ARMOR, A.Generic, inventoryType)
    end
    if slot.weapons then
        AddLearned(WEAPON, slot.weapons)
    end
    if slot.shields then
        AddLearned(ARMOR, SHIELDS)
    end
    if slot.offHandWeapons and ns.CanDualWield() then
        AddLearned(WEAPON, ONE_HANDED, I.IndexWeaponoffhandType)
    end
    if slot.relics then
        AddRelics()
    end
    return filters
end

function ns.BuildQuery(slot, maxLevel)
    local F = Enum.AuctionHouseFilter
    return {
        searchString = "",
        minLevel = 0,
        maxLevel = maxLevel,
        -- Cheapest first, so a scan can stop at the budget.
        sorts = {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
            { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false },
        },
        -- Everything but gray.
        filters = { F.CommonQuality, F.UncommonQuality, F.RareQuality, F.EpicQuality, F.LegendaryQuality, F.ArtifactQuality },
        itemClassFilters = GetFilters(slot),
    }
end
