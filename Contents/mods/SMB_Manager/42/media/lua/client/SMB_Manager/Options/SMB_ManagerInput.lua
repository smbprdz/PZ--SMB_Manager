--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_KEY_HANDLER_ATTACHED = false -- Idempotent keyboard event registration.

local function smbInputGetSelector()
    if ModSelector and ModSelector.instance and ModSelector.instance:isReallyVisible() then
        return ModSelector.instance
    end
    return nil
end

local function smbInputGetSelectedData(selector)
    if not selector or not selector.modListPanel or not selector.modListPanel.modList then
        return nil
    end
    local list = selector.modListPanel.modList
    if list.selected < 1 or list.selected > #list.items then
        return nil
    end
    return list.items[list.selected].item
end

local function smbInputToggleSelected(selector)
    local modData = smbInputGetSelectedData(selector)
    if not modData or not modData.modInfo then
        return
    end
    selector.model:forceActivateMods(modData.modInfo, not modData.isActive)
end

local function smbInputTargetIsBusy(selector)
    local panel = selector.modListPanel
    if panel.filterPanel and panel.filterPanel:isFocusOnControl() then
        return true
    end
    if panel.searchEntry and panel.searchEntry:isFocused() then
        return true
    end
    if panel.filterCombo and panel.filterCombo.expanded then
        return true
    end
    if panel.smbSortCombo and panel.smbSortCombo.expanded then
        return true
    end
    if panel.smbCreatorCombo and panel.smbCreatorCombo.expanded then
        return true
    end
    return UIManager.isModalVisible()
end

local function smbInputOnKeyStartPressed(key)
    local selector = smbInputGetSelector()
    if not selector or smbInputTargetIsBusy(selector) then
        return
    end
    local list = selector.modListPanel.modList
    if key == Keyboard.KEY_UP then
        list:onJoypadDirUp()
    elseif key == Keyboard.KEY_DOWN then
        list:onJoypadDirDown()
    elseif key == Keyboard.KEY_SPACE then
        smbInputToggleSelected(selector)
    end
end

function SMBManager.smbInputAttach()
    if SMB_MANAGER_KEY_HANDLER_ATTACHED then
        return
    end
    Events.OnKeyStartPressed.Add(smbInputOnKeyStartPressed)
    SMB_MANAGER_KEY_HANDLER_ATTACHED = true
end
