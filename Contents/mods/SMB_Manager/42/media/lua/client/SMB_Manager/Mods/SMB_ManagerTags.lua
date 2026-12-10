--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_TAG_ALL = "__SMB_ALL_TAGS__" -- Stable data value for the unfiltered tag option.
local SMB_MANAGER_TAG_UNKNOWN = "__SMB_UNKNOWN_TAGS__" -- Stable data value for mods without authoritative tags.
local SMB_MANAGER_TAG_INDEX = require "SMB_Manager/Mods/SMB_ManagerTagIndex" -- Generated official Workshop tag snapshot.

local SMB_MANAGER_TAG_TEXT_KEYS = { -- Translation key for each official B42 Workshop tag.
    ["Build 42"] = "UI_SMB_Manager_Tag_Build42",
    ["Animals"] = "UI_SMB_Manager_Tag_Animals",
    ["Audio"] = "UI_SMB_Manager_Tag_Audio",
    ["Balance"] = "UI_SMB_Manager_Tag_Balance",
    ["Building"] = "UI_SMB_Manager_Tag_Building",
    ["Clothing/Armor"] = "UI_SMB_Manager_Tag_ClothingArmor",
    ["Farming"] = "UI_SMB_Manager_Tag_Farming",
    ["Food"] = "UI_SMB_Manager_Tag_Food",
    ["Framework"] = "UI_SMB_Manager_Tag_Framework",
    ["Hardmode"] = "UI_SMB_Manager_Tag_Hardmode",
    ["Interface"] = "UI_SMB_Manager_Tag_Interface",
    ["Items"] = "UI_SMB_Manager_Tag_Items",
    ["Language/Translation"] = "UI_SMB_Manager_Tag_LanguageTranslation",
    ["Literature"] = "UI_SMB_Manager_Tag_Literature",
    ["Map"] = "UI_SMB_Manager_Tag_Map",
    ["Military"] = "UI_SMB_Manager_Tag_Military",
    ["Misc"] = "UI_SMB_Manager_Tag_Misc",
    ["Models"] = "UI_SMB_Manager_Tag_Models",
    ["Multiplayer"] = "UI_SMB_Manager_Tag_Multiplayer",
    ["Pop Culture"] = "UI_SMB_Manager_Tag_PopCulture",
    ["QOL"] = "UI_SMB_Manager_Tag_QOL",
    ["Realistic"] = "UI_SMB_Manager_Tag_Realistic",
    ["Silly/Fun"] = "UI_SMB_Manager_Tag_SillyFun",
    ["Skills"] = "UI_SMB_Manager_Tag_Skills",
    ["Textures"] = "UI_SMB_Manager_Tag_Textures",
    ["Traits"] = "UI_SMB_Manager_Tag_Traits",
    ["Vehicles"] = "UI_SMB_Manager_Tag_Vehicles",
    ["Weapons"] = "UI_SMB_Manager_Tag_Weapons",
    ["WIP"] = "UI_SMB_Manager_Tag_WIP",
}

local SMB_MANAGER_CANONICAL_TAGS = {} -- Case-insensitive lookup for exact official tag names.
for _, tag in ipairs(SMB_MANAGER_TAG_INDEX.vocabulary or {}) do
    SMB_MANAGER_CANONICAL_TAGS[string.lower(tag)] = tag
end

local function smbTagsTrim(value)
    return string.match(tostring(value or ""), "^%s*(.-)%s*$") or ""
end

local function smbTagsGetWorkshopID(modInfo)
    local workshopID = modInfo and modInfo:getWorkshopID() or nil
    if not workshopID then
        return ""
    end
    return tostring(workshopID)
end

local function smbTagsFromDeclaredCategory(modData)
    local raw = modData and modData.category or ""
    if raw == "" and modData and modData.modInfo then
        raw = modData.modInfo:getCategory() or ""
    end
    local tags = {}
    local seen = {}
    for value in string.gmatch(tostring(raw), "[^,;]+") do
        local canonical = SMB_MANAGER_CANONICAL_TAGS[string.lower(smbTagsTrim(value))]
        if canonical and not seen[canonical] then
            tags[#tags + 1] = canonical
            seen[canonical] = true
        end
    end
    return tags
end

function SMBManager.smbTagsGetAllValue()
    return SMB_MANAGER_TAG_ALL
end

function SMBManager.smbTagsGetUnknownValue()
    return SMB_MANAGER_TAG_UNKNOWN
end

function SMBManager.smbTagsGetLabel(tag)
    local key = SMB_MANAGER_TAG_TEXT_KEYS[tag]
    return key and getText(key) or tostring(tag or "")
end

function SMBManager.smbTagsGetForMod(modData)
    if not modData then
        return {}, "none"
    end
    if modData.smbManagerTags then
        return modData.smbManagerTags, modData.smbManagerTagsSource
    end
    local workshopID = smbTagsGetWorkshopID(modData.modInfo)
    local indexed = workshopID ~= "" and SMB_MANAGER_TAG_INDEX.items[workshopID] or nil
    local tags = {}
    local source = "none"
    if indexed then
        for _, tag in ipairs(indexed) do
            tags[#tags + 1] = tag
        end
        source = "steam-snapshot"
    else
        tags = smbTagsFromDeclaredCategory(modData)
        if #tags > 0 then
            source = "mod-info"
        end
    end
    modData.smbManagerTags = tags
    modData.smbManagerTagsSource = source
    return tags, source
end

function SMBManager.smbTagsHas(modData, expected)
    for _, tag in ipairs(SMBManager.smbTagsGetForMod(modData)) do
        if tag == expected then
            return true
        end
    end
    return false
end

function SMBManager.smbTagsGetDisplayValue(modData)
    local labels = {}
    for _, tag in ipairs(SMBManager.smbTagsGetForMod(modData)) do
        labels[#labels + 1] = SMBManager.smbTagsGetLabel(tag)
    end
    if #labels == 0 then
        return getText("UI_SMB_Manager_TagsUnknown")
    end
    return table.concat(labels, ", ")
end

function SMBManager.smbTagsRefreshOptions(panel)
    if not panel or not panel.filterCombo or not panel.model or not panel.model.sortedMods then
        return
    end
    local counts = {}
    local unknownCount = 0
    for _, modData in ipairs(panel.model.sortedMods) do
        local tags = SMBManager.smbTagsGetForMod(modData)
        if #tags == 0 then
            unknownCount = unknownCount + 1
        else
            for _, tag in ipairs(tags) do
                counts[tag] = (counts[tag] or 0) + 1
            end
        end
    end
    local signatureParts = { tostring(#panel.model.sortedMods), tostring(unknownCount) }
    for _, tag in ipairs(SMB_MANAGER_TAG_INDEX.vocabulary or {}) do
        signatureParts[#signatureParts + 1] = tag .. "=" .. tostring(counts[tag] or 0)
    end
    local signature = table.concat(signatureParts, "\31")
    if panel.smbTagSignature == signature then
        return
    end
    local selectedData = panel.filterCombo:getSelectedData() or SMB_MANAGER_TAG_ALL
    panel.filterCombo:clear()
    panel.filterCombo:setSelected(0)
    panel.filterCombo:addOptionWithData(getText("UI_SMB_Manager_TagsAll"), SMB_MANAGER_TAG_ALL)
    if unknownCount > 0 then
        panel.filterCombo:addOptionWithData(getText("UI_SMB_Manager_TagsUnknown") .. " (" .. tostring(unknownCount) .. ")", SMB_MANAGER_TAG_UNKNOWN)
    end
    for _, tag in ipairs(SMB_MANAGER_TAG_INDEX.vocabulary or {}) do
        local count = counts[tag] or 0
        if count > 0 then
            panel.filterCombo:addOptionWithData(SMBManager.smbTagsGetLabel(tag) .. " (" .. tostring(count) .. ")", tag)
        end
    end
    panel.filterCombo:selectData(selectedData)
    if not panel.filterCombo:getSelectedData() then
        panel.filterCombo:selectData(SMB_MANAGER_TAG_ALL)
    end
    panel.smbTagSignature = signature
end

function SMBManager.smbTagsIndexInfo()
    return {
        source = SMB_MANAGER_TAG_INDEX.source,
        generatedAtUtc = SMB_MANAGER_TAG_INDEX.generatedAtUtc,
        schema = SMB_MANAGER_TAG_INDEX.schema,
    }
end
