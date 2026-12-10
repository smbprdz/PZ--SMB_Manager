--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "OptionScreens/ModSelector/MapOrderUI"
require "ISUI/ISModalDialog"
require "SMB_Manager/Maps/SMB_ManagerMapViewer"

SMBManager = SMBManager or {} -- Shared client namespace for the map-order adapter.

local function smbManagerRemoveButtonFromRows(selector, button)
    if selector.joypadButtonsY then
        for _, row in ipairs(selector.joypadButtonsY) do
            for index = #row, 1, -1 do
                if row[index] == button then
                    table.remove(row, index)
                end
            end
        end
    end
    if selector.allJoypadButtons then
        for index = #selector.allJoypadButtons, 1, -1 do
            if selector.allJoypadButtons[index] == button then
                table.remove(selector.allJoypadButtons, index)
            end
        end
    end
end

local function smbManagerReadMapList(values)
    local result = {}
    if not values then
        return result
    end
    for index = 0, values:size() - 1 do
        result[#result + 1] = tostring(values:get(index))
    end
    return result
end

local function smbManagerWriteMapList(values, desired)
    values:clear()
    for _, value in ipairs(desired or {}) do
        values:add(value)
    end
end

local function smbManagerSameMapSequence(left, right)
    if #left ~= #right then
        return false
    end
    for index, value in ipairs(left) do
        if right[index] ~= value then
            return false
        end
    end
    return true
end

local function smbManagerCaptureMapBaseline(model)
    local selector = model and model.view or nil
    local activeMods = model and model:getActiveMods() or nil
    if not selector or not activeMods then
        return
    end
    selector.smbManagerMapBaseline = {
        mods = smbManagerReadMapList(activeMods:getMods()),
        maps = smbManagerReadMapList(activeMods:getMapOrder()),
    }
end

local function smbManagerMapBaselineChanged(selector)
    local baseline = selector and selector.smbManagerMapBaseline or nil
    local model = selector and selector.model or nil
    local activeMods = model and model:getActiveMods() or nil
    if not baseline or not activeMods then
        return false
    end
    return not smbManagerSameMapSequence(baseline.mods, smbManagerReadMapList(activeMods:getMods())) or
        not smbManagerSameMapSequence(baseline.maps, smbManagerReadMapList(activeMods:getMapOrder()))
end

local function smbManagerRestoreMapBaseline(selector)
    local baseline = selector and selector.smbManagerMapBaseline or nil
    local model = selector and selector.model or nil
    local activeMods = model and model:getActiveMods() or nil
    if not baseline or not activeMods then
        return true
    end
    smbManagerWriteMapList(activeMods:getMods(), baseline.mods)
    smbManagerWriteMapList(activeMods:getMapOrder(), baseline.maps)
    model:refreshMods()
    return smbManagerSameMapSequence(baseline.mods, smbManagerReadMapList(activeMods:getMods())) and
        smbManagerSameMapSequence(baseline.maps, smbManagerReadMapList(activeMods:getMapOrder()))
end

local function smbManagerShowBackConfirmation(selector)
    selector:setVisible(false)
    local width = 300
    local height = 100
    local modal = ISModalDialog:new(
        (getCore():getScreenWidth() - width) / 2,
        (getCore():getScreenHeight() - height) / 2,
        width,
        height,
        getText("UI_mods_backAccept"),
        true,
        selector,
        selector.acceptChanges
    )
    modal:initialise()
    modal:addToUIManager()
    modal:bringToTop()
    if selector.joyfocus then
        selector.joyfocus.focus = modal
        updateJoypadFocus(selector.joyfocus)
    end
end

local function smbManagerShowWorkshopPending(selector)
    local width = 500
    local height = 150
    local modal = ISModalDialog:new(
        (getCore():getScreenWidth() - width) / 2,
        (getCore():getScreenHeight() - height) / 2,
        width,
        height,
        getText("UI_SMB_Manager_WorkshopOperationPending"),
        false,
        selector,
        nil
    )
    modal:initialise()
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    if selector.joyfocus then
        modal.prevFocus = selector
        selector.joyfocus.focus = modal
        updateJoypadFocus(selector.joyfocus)
    end
end

local function smbManagerCloseSelectorWithoutSaving(selector)
    selector:setVisible(false)
    if selector.joyfocus then
        selector:clearJoypadFocus()
        selector.joyfocus.focus = selector.returnToUI
        updateJoypadFocus(selector.joyfocus)
    end
end

local function smbManagerPatchMapOrderEscape()
    if not ModSelector or not ModSelector.MapOrderUI then
        return
    end
    local mapOrderUI = ModSelector.MapOrderUI
    if mapOrderUI.smbManagerEscapePatched then
        return
    end
    mapOrderUI.smbManagerOriginalOnKeyRelease = mapOrderUI.onKeyRelease
    mapOrderUI.onKeyRelease = SMBManager.smbMapOrderOnKeyRelease
    mapOrderUI.smbManagerEscapePatched = true
end

function SMBManager.smbMapOrderOnKeyRelease(self, key)
    if key == Keyboard.KEY_ESCAPE then
        if self.backButton then
            self.backButton:forceClick()
        end
        return
    end
    if self.smbManagerOriginalOnKeyRelease then
        return self.smbManagerOriginalOnKeyRelease(self, key)
    end
end

function SMBManager.smbMapsModelReloadMods(model)
    local startedAt = getTimestampMs()
    model.smbManagerOriginalReloadMods(model)
    local vanillaMs = getTimestampMs() - startedAt
    local panel = model.view and model.view.modListPanel or nil
    if panel then
        panel.smbCatalogOptionsSource = nil
        panel.smbCatalogOptionsCount = nil
    end
    smbManagerCaptureMapBaseline(model)
    if SMBManager.smbMissingInvalidate then
        SMBManager.smbMissingInvalidate()
    end
    if SMBManager.smbResetRefreshBaseline then
        SMBManager.smbResetRefreshBaseline(model.view)
    end
    if SMBManager.smbWorkshopOnInventoryReloaded then
        SMBManager.smbWorkshopOnInventoryReloaded(model)
    end
end

function SMBManager.smbMapsSelectorOnOptionMouseDown(selector, button, x, y)
    if button.internal == "MODSORDER" and SMBManager.smbOrderOpenVanilla then
        SMBManager.smbOrderOpenVanilla(selector)
        return
    end
    if button.internal == "ACCEPT" and SMBManager.smbWorkshopQueryIsRunning and SMBManager.smbWorkshopQueryIsRunning() then
        smbManagerShowWorkshopPending(selector)
        return
    end
    if button.internal == "BACK" and smbManagerMapBaselineChanged(selector) then
        smbManagerShowBackConfirmation(selector)
        return
    end
    return selector.smbManagerOriginalOnOptionMouseDown(selector, button, x, y)
end

local function smbManagerBindModOrderButton(selector)
    local button = selector and selector.modOrderbtn or nil
    if not button or button.onclick == SMBManager.smbMapsSelectorOnOptionMouseDown then
        return
    end
    button.smbManagerOriginalOnClick = button.onclick
    button.onclick = SMBManager.smbMapsSelectorOnOptionMouseDown
end

function SMBManager.smbMapsSelectorAcceptChanges(selector, button)
    if button.internal ~= "YES" then
        local ok, restored = pcall(smbManagerRestoreMapBaseline, selector)
        if not ok or not restored then
            selector:setVisible(true, selector.joyfocus)
            return
        end
        for id, modData in pairs(selector.model.mods) do
            if selector.model.favs[id] ~= modData.defaultFav then
                selector.model.favs[id] = modData.defaultFav
            end
        end
        selector.smbManagerMapBaseline = nil
        smbManagerCloseSelectorWithoutSaving(selector)
        return
    end
    if SMBManager.smbWorkshopQueryIsRunning and SMBManager.smbWorkshopQueryIsRunning() then
        selector:setVisible(true, selector.joyfocus)
        smbManagerShowWorkshopPending(selector)
        return
    end
    return selector.smbManagerOriginalAcceptChanges(selector, button)
end

function SMBManager.smbMapsSelectorOnAccept(selector)
    selector.smbManagerMapBaseline = nil
    return selector.smbManagerOriginalOnAccept(selector)
end

local function smbManagerPatchMapLifecycle()
    if ModSelector and ModSelector.smbManagerMapWarmupPatched and ModSelector.smbManagerOriginalMapsPrerender then
        ModSelector.prerender = ModSelector.smbManagerOriginalMapsPrerender
        ModSelector.smbManagerOriginalMapsPrerender = nil
        ModSelector.smbManagerMapWarmupPatched = nil
    end
    if ModSelector and ModSelector.Model and not ModSelector.Model.smbManagerMapLifecyclePatched then
        ModSelector.Model.smbManagerOriginalReloadMods = ModSelector.Model.reloadMods
        ModSelector.Model.reloadMods = SMBManager.smbMapsModelReloadMods
        ModSelector.Model.smbManagerMapLifecyclePatched = true
    end
    if ModSelector and not ModSelector.smbManagerMapLifecyclePatched then
        ModSelector.smbManagerOriginalOnOptionMouseDown = ModSelector.onOptionMouseDown
        ModSelector.smbManagerOriginalAcceptChanges = ModSelector.acceptChanges
        ModSelector.smbManagerOriginalOnAccept = ModSelector.onAccept
        ModSelector.onOptionMouseDown = SMBManager.smbMapsSelectorOnOptionMouseDown
        ModSelector.acceptChanges = SMBManager.smbMapsSelectorAcceptChanges
        ModSelector.onAccept = SMBManager.smbMapsSelectorOnAccept
        ModSelector.smbManagerMapLifecyclePatched = true
    end
end

function SMBManager.smbMapsEnhance(selector)
    if not selector then
        return
    end
    smbManagerPatchMapOrderEscape()
    smbManagerPatchMapLifecycle()
    smbManagerBindModOrderButton(selector)
    local mapOrderButton = selector.mapOrderbtn
    if not mapOrderButton then
        return
    end
    if not selector.smbManagerMapOrderHidden then
        smbManagerRemoveButtonFromRows(selector, mapOrderButton)
        selector.smbManagerMapOrderHidden = true
    end
    mapOrderButton:setVisible(false)
    mapOrderButton.enable = false
end
