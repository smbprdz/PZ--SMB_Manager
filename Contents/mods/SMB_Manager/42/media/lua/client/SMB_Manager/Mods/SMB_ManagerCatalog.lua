--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_Manager/Mods/SMB_ManagerTags"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_SORT_MODE = "name" -- Sort mode used by the named comparator.
local SMB_MANAGER_SORT_ORDER = nil -- Active load-order index used by the named comparator.
local SMB_MANAGER_ALL_CREATORS = "__SMB_ALL_CREATORS__" -- Stable data value for the unfiltered creator option.
local SMB_MANAGER_SLOW_VIEW_MS = 120 -- Threshold above which a list rebuild is reported to the console.
local SMB_MANAGER_SORT_SELECTED = "updated" -- Sort mode preserved while the selector is rebuilt in this Lua session.
local SMB_MANAGER_SORT_MODES = {name = true, creator = true, updated = true, active = true, order = true, subscribed = true} -- Sort modes accepted from the selector.

local function smbCatalogNormalizeText(value)
    local text = tostring(value or "")
    return string.match(text, "^%s*(.-)%s*$") or ""
end

function SMBManager.smbCatalogGetAuthor(modData)
    if not modData or not modData.modInfo then
        return ""
    end
    if modData.smbManagerAuthor ~= nil then
        return modData.smbManagerAuthor
    end
    modData.smbManagerAuthor = smbCatalogNormalizeText(modData.modInfo:getAuthor())
    return modData.smbManagerAuthor
end

function SMBManager.smbCatalogGetAuthorLabel(modData)
    local author = SMBManager.smbCatalogGetAuthor(modData)
    if author == "" then
        return getText("UI_SMB_Manager_CreatorUnknown")
    end
    return author
end

local function smbCatalogCompareAuthorNames(left, right)
    local leftText = string.lower(left)
    local rightText = string.lower(right)
    if leftText == rightText then
        return left < right
    end
    return leftText < rightText
end

local function smbCatalogGetCreators(model)
    local authors = {}
    local seen = {}
    local hasUnknown = false
    for _, modData in ipairs(model.sortedMods) do
        local author = SMBManager.smbCatalogGetAuthor(modData)
        if author == "" then
            hasUnknown = true
        elseif not seen[author] then
            seen[author] = true
            table.insert(authors, author)
        end
    end
    table.sort(authors, smbCatalogCompareAuthorNames)
    return authors, hasUnknown
end

function SMBManager.smbCatalogRefreshCreatorOptions(panel)
    if not panel.smbCreatorCombo then
        return
    end
    local authors, hasUnknown = smbCatalogGetCreators(panel.model)
    local signature = table.concat(authors, "\31") .. (hasUnknown and "\31?" or "")
    if panel.smbCreatorSignature == signature then
        return
    end
    local selectedData = SMB_MANAGER_ALL_CREATORS
    if panel.smbCreatorCombo:getOptionCount() > 0 then
        selectedData = panel.smbCreatorCombo:getSelectedData()
    end
    panel.smbCreatorCombo:clear()
    panel.smbCreatorCombo:setSelected(0)
    panel.smbCreatorCombo:addOptionWithData(getText("UI_SMB_Manager_CreatorAll"), SMB_MANAGER_ALL_CREATORS)
    if hasUnknown then
        panel.smbCreatorCombo:addOptionWithData(getText("UI_SMB_Manager_CreatorUnknown"), "")
    end
    for _, author in ipairs(authors) do
        panel.smbCreatorCombo:addOptionWithData(author, author)
    end
    panel.smbCreatorCombo:selectData(selectedData)
    panel.smbCreatorSignature = signature
end

function SMBManager.smbCatalogRefreshOptions(panel)
    local sortedMods = panel and panel.model and panel.model.sortedMods or nil
    local count = sortedMods and #sortedMods or 0
    if panel.smbCatalogOptionsSource == sortedMods and panel.smbCatalogOptionsCount == count then
        return
    end
    SMBManager.smbTagsRefreshOptions(panel)
    SMBManager.smbCatalogRefreshCreatorOptions(panel)
    panel.smbCatalogOptionsSource = sortedMods
    panel.smbCatalogOptionsCount = count
end

function SMBManager.smbCatalogCompareInstallTime(leftTime, rightTime,
        leftName, rightName, leftId, rightId)
    leftTime = tonumber(leftTime) or 0
    rightTime = tonumber(rightTime) or 0
    if leftTime ~= rightTime then
        if leftTime == 0 then
            return false
        end
        if rightTime == 0 then
            return true
        end
        return leftTime > rightTime
    end
    leftName = string.lower(tostring(leftName or ""))
    rightName = string.lower(tostring(rightName or ""))
    if leftName ~= rightName then
        return leftName < rightName
    end
    return tostring(leftId or "") < tostring(rightId or "")
end

function SMBManager.smbCatalogRememberSort(mode)
    if SMB_MANAGER_SORT_MODES[mode] then
        SMB_MANAGER_SORT_SELECTED = mode
    end
    return SMB_MANAGER_SORT_SELECTED
end

function SMBManager.smbCatalogSelectedSort()
    return SMB_MANAGER_SORT_SELECTED
end

local function smbCatalogBuildOrderIndex(panel)
    local order = {}
    local mods = panel.model:getActiveMods():getMods()
    for index = 0, mods:size() - 1 do
        order[mods:get(index)] = index + 1
    end
    return order
end

local function smbCatalogCompareMods(left, right)
    if SMB_MANAGER_SORT_MODE == "active" and left.isActive ~= right.isActive then
        return left.isActive
    end
    if SMB_MANAGER_SORT_MODE == "order" then
        local leftOrder = SMB_MANAGER_SORT_ORDER[left.modId] or 2147483647
        local rightOrder = SMB_MANAGER_SORT_ORDER[right.modId] or 2147483647
        if leftOrder ~= rightOrder then
            return leftOrder < rightOrder
        end
    end
    if SMB_MANAGER_SORT_MODE == "updated" then
        local leftUpdated = SMBManager.smbWorkshopGetTimeUpdated and SMBManager.smbWorkshopGetTimeUpdated(left) or 0
        local rightUpdated = SMBManager.smbWorkshopGetTimeUpdated and SMBManager.smbWorkshopGetTimeUpdated(right) or 0
        if leftUpdated ~= rightUpdated then
            if leftUpdated == 0 then
                return false
            end
            if rightUpdated == 0 then
                return true
            end
            return leftUpdated > rightUpdated
        end
    end
    if SMB_MANAGER_SORT_MODE == "subscribed" then
        local leftInstalled = SMBManager.smbWorkshopGetTimeInstalled
            and SMBManager.smbWorkshopGetTimeInstalled(left) or 0
        local rightInstalled = SMBManager.smbWorkshopGetTimeInstalled
            and SMBManager.smbWorkshopGetTimeInstalled(right) or 0
        return SMBManager.smbCatalogCompareInstallTime(leftInstalled,
            rightInstalled, left.name, right.name, left.modId, right.modId)
    end
    if SMB_MANAGER_SORT_MODE == "creator" then
        local leftAuthor = string.lower(SMBManager.smbCatalogGetAuthor(left))
        local rightAuthor = string.lower(SMBManager.smbCatalogGetAuthor(right))
        if leftAuthor == "" and rightAuthor ~= "" then
            return false
        end
        if rightAuthor == "" and leftAuthor ~= "" then
            return true
        end
        if leftAuthor ~= rightAuthor then
            return leftAuthor < rightAuthor
        end
    end
    local leftName = string.lower(left.name or "")
    local rightName = string.lower(right.name or "")
    if leftName == rightName then
        return tostring(left.modId or "") < tostring(right.modId or "")
    end
    return leftName < rightName
end

local function smbCatalogSort(panel)
    SMB_MANAGER_SORT_MODE = panel.smbSortCombo and panel.smbSortCombo:getSelectedData() or "name"
    if SMB_MANAGER_SORT_MODE == "name" then
        return
    end
    SMB_MANAGER_SORT_ORDER = smbCatalogBuildOrderIndex(panel)
    table.sort(panel.model.currentMods, smbCatalogCompareMods)
    SMB_MANAGER_SORT_ORDER = nil
end

local function smbCatalogMatchesSearch(modData, searchWord)
    if searchWord == "" then
        return true
    end
    if not modData.smbManagerSearchText then
        local modInfo = modData.modInfo
        local workshopId = modInfo:getWorkshopID()
        local tagLabels = {}
        for _, tag in ipairs(SMBManager.smbTagsGetForMod(modData)) do
            tagLabels[#tagLabels + 1] = tag
            tagLabels[#tagLabels + 1] = SMBManager.smbTagsGetLabel(tag)
        end
        local values = {
            modInfo:getName(),
            modInfo:getId(),
            workshopId and tostring(workshopId) or "",
            SMBManager.smbCatalogGetAuthor(modData),
            SMBManager.smbCatalogGetAuthorLabel(modData),
            table.concat(tagLabels, "\31")
        }
        modData.smbManagerSearchText = string.lower(table.concat(values, "\31"))
    end
    return string.find(modData.smbManagerSearchText, searchWord, 1, true) ~= nil
end

function SMBManager.smbCatalogApplyFilters(panel)
    SMBManager.smbCatalogRefreshOptions(panel)
    local allTags = SMBManager.smbTagsGetAllValue()
    local unknownTags = SMBManager.smbTagsGetUnknownValue()
    local selectedTag = panel.filterCombo:getSelectedData() or allTags
    local searchWord = string.lower(panel.searchEntry:getInternalText())
    local stateData = panel.smbStateMode or "all"
    local creatorData = panel.smbCreatorCombo and panel.smbCreatorCombo:getSelectedData() or SMB_MANAGER_ALL_CREATORS
    local favoriteMode = stateData == "favorite"
    local onlyEnabled = panel.enabledModsTickbox and panel.enabledModsTickbox.selected[1] == true
    table.wipe(panel.model.currentMods)
    for _, modData in ipairs(panel.model.sortedMods) do
        local show = true
        local tags = SMBManager.smbTagsGetForMod(modData)
        if selectedTag == unknownTags and #tags > 0 then
            show = false
        elseif selectedTag ~= allTags and selectedTag ~= unknownTags and not SMBManager.smbTagsHas(modData, selectedTag) then
            show = false
        end
        if show and not smbCatalogMatchesSearch(modData, searchWord) then
            show = false
        end
        if show and creatorData ~= SMB_MANAGER_ALL_CREATORS and SMBManager.smbCatalogGetAuthor(modData) ~= creatorData then
            show = false
        end
        if show and favoriteMode and not modData.favorite then
            show = false
        end
        if show and onlyEnabled and not modData.isActive then
            show = false
        end
        if show and stateData == "disabled" and modData.isActive then
            show = false
        end
        if show then
            table.insert(panel.model.currentMods, modData)
        end
    end
    smbCatalogSort(panel)
end

function SMBManager.smbCatalogUpdateView(panel)
    local startedAt = getTimestampMs()
    local selectedData = panel.modList:getSelectedModData()
    local selectedIndex = 1
    panel:applyFilters()
    local filterMs = getTimestampMs() - startedAt
    panel.modList:clear()
    for index, modData in ipairs(panel.model.currentMods) do
        panel.modList:addItem("", modData)
        if selectedData == modData then
            selectedIndex = index
        end
    end
    if #panel.modList.items > 0 then
        panel.modList.selected = math.min(selectedIndex, #panel.modList.items)
        local nextData = panel.modList.items[panel.modList.selected].item
        if not panel.parent.modInfoPanel.modInfo or panel.parent.modInfoPanel.modInfo ~= nextData.modInfo then
            panel.modList:invokeOnMouseDownFunction()
        end
    else
        panel.modList.selected = -1
        panel.parent.modInfoPanel:setVisible(false)
    end
    if SMBManager.smbCountsRefresh then
        SMBManager.smbCountsRefresh(panel.parent)
    end
    local totalMs = getTimestampMs() - startedAt
    if totalMs >= SMB_MANAGER_SLOW_VIEW_MS then
        print("SMB Manager: slow mod list rebuild total=" .. tostring(totalMs) .. "ms filters=" .. tostring(filterMs) .. "ms rows=" .. tostring(#panel.model.currentMods) .. ".")
    end
end
