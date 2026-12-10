--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISModalDialog"
require "OptionScreens/ModSelector/ModSelectorModel"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local function smbSaveGuardReadList(javaList)
    local values = {}
    if not javaList then
        return values
    end
    for index = 0, javaList:size() - 1 do
        values[#values + 1] = tostring(javaList:get(index))
    end
    return values
end

local function smbSaveGuardToSet(values)
    local set = {}
    for _, value in ipairs(values) do
        set[value] = true
    end
    return set
end

local function smbSaveGuardOrderDiffers(left, right)
    if #left ~= #right then
        return true
    end
    for index = 1, #left do
        if left[index] ~= right[index] then
            return true
        end
    end
    return false
end

local function smbSaveGuardCompare(baseline, activeMods)
    local currentMods = smbSaveGuardReadList(activeMods:getMods())
    local currentMaps = smbSaveGuardReadList(activeMods:getMapOrder())
    local baselineMods = baseline.mods or {}
    local baselineSet = smbSaveGuardToSet(baselineMods)
    local currentSet = smbSaveGuardToSet(currentMods)
    local added = 0
    local removed = 0
    for _, modId in ipairs(currentMods) do
        if not baselineSet[modId] then
            added = added + 1
        end
    end
    for _, modId in ipairs(baselineMods) do
        if not currentSet[modId] then
            removed = removed + 1
        end
    end
    local mapsChanged = smbSaveGuardOrderDiffers(baseline.maps or {}, currentMaps)
    return added, removed, mapsChanged
end

local function smbSaveGuardWriteList(javaList, values)
    javaList:clear()
    for _, value in ipairs(values or {}) do
        javaList:add(value)
    end
end

local function smbSaveGuardCopyTable(values)
    local copied = {}
    for key, value in pairs(values or {}) do
        copied[key] = value
    end
    return copied
end

local function smbSaveGuardSameTable(left, right)
    for key, value in pairs(left or {}) do
        if (right or {})[key] ~= value then
            return false
        end
    end
    for key, value in pairs(right or {}) do
        if (left or {})[key] ~= value then
            return false
        end
    end
    return true
end

local function smbSaveGuardApplyState(model, state)
    local activeMods = model:getActiveMods()
    smbSaveGuardWriteList(activeMods:getMods(), state.mods)
    smbSaveGuardWriteList(activeMods:getMapOrder(), state.maps)
    model.favs = model.favs or {}
    for key in pairs(model.favs) do
        model.favs[key] = nil
    end
    for key, value in pairs(state.favorites or {}) do
        model.favs[key] = value
    end
    model:refreshMods()
end

local function smbSaveGuardStateMatches(model, state)
    local activeMods = model:getActiveMods()
    return not smbSaveGuardOrderDiffers(state.mods,
            smbSaveGuardReadList(activeMods:getMods()))
        and not smbSaveGuardOrderDiffers(state.maps,
            smbSaveGuardReadList(activeMods:getMapOrder()))
        and smbSaveGuardSameTable(state.favorites, model.favs)
end

local function smbSaveGuardRevertToBaseline(model)
    local baseline = model and model.smbSaveGuardBaseline or nil
    local activeMods = model and model:getActiveMods() or nil
    if not baseline or not activeMods then
        return false
    end
    local previous = {
        mods = smbSaveGuardReadList(activeMods:getMods()),
        maps = smbSaveGuardReadList(activeMods:getMapOrder()),
        favorites = smbSaveGuardCopyTable(model.favs)
    }
    local applied = pcall(smbSaveGuardApplyState, model, baseline)
    if applied and smbSaveGuardStateMatches(model, baseline) then
        return true
    end
    pcall(smbSaveGuardApplyState, model, previous)
    return false
end

function SMBManager.smbSaveGuardOnConfirm(model, button)
    local applied = button ~= nil and button.internal == "YES"
    if not applied and not smbSaveGuardRevertToBaseline(model) then
        print("SMB Manager: save guard rollback failed; write refused.")
        if model and model.view then
            model.view:setVisible(true, model.view.joyfocus)
        end
        return
    end
    print("SMB Manager: save guard resolved applied=" .. tostring(applied) .. ".")
    model.smbSaveGuardConfirmed = true
    model:acceptChanges()
end

local function smbSaveGuardShowPrompt(model, added, removed, mapsChanged)
    local selector = model.view
    local mapsText = mapsChanged and getText("UI_SMB_Manager_Yes") or getText("UI_SMB_Manager_No")
    local text = getText("UI_SMB_Manager_SaveGuardPrompt", tostring(added), tostring(removed), mapsText)
    local width, height, lines = SMBManager.smbModalMeasure(text)
    selector:setVisible(false)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width,
        height,
        text,
        true,
        model,
        SMBManager.smbSaveGuardOnConfirm
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:setCapture(true)
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    if selector.joyfocus then
        selector.joyfocus.focus = modal
        updateJoypadFocus(selector.joyfocus)
    end
    print("SMB Manager: save guard prompt added=" .. tostring(added) .. " removed=" .. tostring(removed) .. " mapsChanged=" .. tostring(mapsChanged) .. ".")
end

local function smbSaveGuardWritePreservingMissing(model)
    local saveFolder = model.loadGameFolder
    local activeMods = model:getActiveMods()
    local keptMods = smbSaveGuardReadList(activeMods and activeMods:getMods() or nil)
    local keptMaps = smbSaveGuardReadList(activeMods and activeMods:getMapOrder() or nil)
    model:saveModDataToFile()
    model.loadGameFolder = nil
    manipulateSavefile(saveFolder, "WriteModsDotTxt")
    local defaultMods = ActiveMods.getById("default")
    local currentMods = ActiveMods.getById("currentGame")
    currentMods:copyFrom(defaultMods)
    if LoadGameScreen.instance then
        LoadGameScreen.instance:onSavefileModsChanged(saveFolder)
        LoadGameScreen.instance:setVisible(true, model.joyfocus)
    end
end

function SMBManager.smbSaveGuardModelSetExistingSavefile(model, folder)
    model.smbSaveGuardOriginalSetExistingSavefile(model, folder)
    local savedMods = ActiveMods and ActiveMods.getById("currentGame") or nil
    model.smbSaveGuardBaseline = {
        mods = smbSaveGuardReadList(savedMods and savedMods:getMods() or nil),
        maps = smbSaveGuardReadList(savedMods and savedMods:getMapOrder() or nil),
        favorites = smbSaveGuardCopyTable(model.favs)
    }
end

function SMBManager.smbSaveGuardModelAcceptChanges(model)
    local selector = model.view
    local baseline = model.smbSaveGuardBaseline
    local activeMods = model:getActiveMods()
    local added = 0
    local removed = 0
    local mapsChanged = false
    if baseline and activeMods then
        added, removed, mapsChanged = smbSaveGuardCompare(baseline, activeMods)
    end
    if not model.loadGameFolder then
        model.smbSaveGuardConfirmed = nil
        model.smbSaveGuardBaseline = nil
        return model.smbSaveGuardOriginalAcceptChanges(model)
    end
    if model.smbSaveGuardConfirmed then
        model.smbSaveGuardConfirmed = nil
        model.smbSaveGuardBaseline = nil
        return smbSaveGuardWritePreservingMissing(model)
    end
    if not selector or not baseline or not activeMods then
        model.smbSaveGuardBaseline = nil
        return smbSaveGuardWritePreservingMissing(model)
    end
    if added == 0 and removed == 0 and not mapsChanged then
        model.smbSaveGuardBaseline = nil
        return smbSaveGuardWritePreservingMissing(model)
    end
    smbSaveGuardShowPrompt(model, added, removed, mapsChanged)
end

function SMBManager.smbSaveGuardEnhance()
    if not ModSelector or not ModSelector.Model then
        return false
    end
    if ModSelector.Model.smbSaveGuardPatched then
        return true
    end
    ModSelector.Model.smbSaveGuardOriginalAcceptChanges = ModSelector.Model.acceptChanges
    ModSelector.Model.acceptChanges = SMBManager.smbSaveGuardModelAcceptChanges
    ModSelector.Model.smbSaveGuardOriginalSetExistingSavefile = ModSelector.Model.setExistingSavefile
    ModSelector.Model.setExistingSavefile = SMBManager.smbSaveGuardModelSetExistingSavefile
    ModSelector.Model.smbSaveGuardPatched = true
    return true
end

SMBManager.smbSaveGuardEnhance()
