--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "OptionScreens/ServerSettingsScreen"

SMBManager = SMBManager or {}

local SMB_MANAGER_SERVER_FLOW_RETRY_ATTACHED = false -- Whether the deferred attachment pass is active.
local SMB_MANAGER_SERVER_FLOW_RETRY_COUNT = 0 -- Frames already spent waiting for the vanilla page.
local SMB_MANAGER_SERVER_FLOW_RETRY_LIMIT = 120 -- Maximum frames allowed for a deferred attachment.

local function smbServerFlowReadDefaultMods()
    if type(ActiveMods) ~= "table" or type(ActiveMods.getById) ~= "function" then
        return nil
    end
    local reached, active = pcall(ActiveMods.getById, "default")
    if not reached or not active or type(active.getMods) ~= "function" then
        return nil
    end
    local listed, mods = pcall(active.getMods, active)
    if not listed or not mods or type(mods.size) ~= "function" then
        return nil
    end
    local sized, count = pcall(mods.size, mods)
    if not sized then
        return nil
    end
    local result = {}
    for index = 1, count do
        local read, modID = pcall(mods.get, mods, index - 1)
        if not read then
            return nil
        end
        result[index] = tostring(modID or "")
    end
    return result
end

local function smbServerFlowSameMods(left, right)
    if type(left) ~= "table" or type(right) ~= "table" or #left ~= #right then
        return false
    end
    for index, modID in ipairs(left) do
        if right[index] ~= modID then
            return false
        end
    end
    return true
end

local function smbServerFlowResetRequired(page)
    local baseline = page and page.smbManagerServerFlowBaseline or nil
    local current = smbServerFlowReadDefaultMods()
    if baseline and current and smbServerFlowSameMods(baseline, current) then
        return false
    end
    if type(ActiveMods) ~= "table" or type(ActiveMods.getById) ~= "function"
            or type(ActiveMods.requiresResetLua) ~= "function" then
        return false
    end
    local reached, active = pcall(ActiveMods.getById, "default")
    if not reached or not active then
        return false
    end
    local required, reset = pcall(ActiveMods.requiresResetLua, active)
    return required and reset == true
end

local function smbServerFlowCapture(page)
    if page then
        page.smbManagerServerFlowBaseline = smbServerFlowReadDefaultMods()
    end
end

local function smbServerFlowAboutToShow(page, ...)
    local original = page and page.smbManagerServerFlowOriginalAboutToShow or nil
    if type(original) ~= "function" then
        return
    end
    local result = original(page, ...)
    smbServerFlowCapture(page)
    return result
end

local function smbServerFlowSave(page)
    local reset = smbServerFlowResetRequired(page)
    page:settingsFromUI()
    local saved = page.settings:saveFiles()
    if saved == nil and type(page.smbManagerServerFlowOriginalSave) == "function" then
        print("SMB Manager: server settings save refused to the mod, vanilla save used.")
        page.smbManagerServerFlowBaseline = nil
        return page.smbManagerServerFlowOriginalSave(page)
    end
    page:setVisible(false)
    page.parent.initialSelectedSettings = page.settings:getName()
    page.parent.pageStart:aboutToShow()
    page.parent.pageStart:setVisible(true, JoypadState.getMainMenuJoypad())
    page.smbManagerServerFlowBaseline = nil
    print("SMB Manager: server settings save reset=" .. tostring(reset) .. ".")
    if reset then
        getCore():ResetLua("default", "ServerSettingsReturnToDefault")
    end
end

local function smbServerFlowCancel(page)
    local reset = smbServerFlowResetRequired(page)
    page:setVisible(false)
    page.parent.pageStart:setVisible(true, JoypadState.getMainMenuJoypad())
    page.smbManagerServerFlowBaseline = nil
    print("SMB Manager: server settings cancel reset=" .. tostring(reset) .. ".")
    if reset then
        getCore():ResetLua("default", "ServerSettingsReturnToDefault")
    end
end

local function smbServerFlowAttach()
    local screen = ServerSettingsScreen and ServerSettingsScreen.instance or nil
    local page = screen and screen.pageEdit or nil
    if not page or type(page.aboutToShow) ~= "function"
            or type(page.onButtonSave) ~= "function"
            or type(page.onButtonCancel) ~= "function"
            or not page.buttonAccept or not page.buttonCancel then
        return false
    end
    if page.smbManagerServerFlowAttached then
        return true
    end
    page.smbManagerServerFlowOriginalAboutToShow = page.aboutToShow
    page.smbManagerServerFlowOriginalSave = page.onButtonSave
    page.aboutToShow = smbServerFlowAboutToShow
    page.onButtonSave = smbServerFlowSave
    page.onButtonCancel = smbServerFlowCancel
    page.buttonAccept.onclick = smbServerFlowSave
    page.buttonCancel.onclick = smbServerFlowCancel
    page.smbManagerServerFlowAttached = true
    return true
end

local function smbServerFlowRetry()
    SMB_MANAGER_SERVER_FLOW_RETRY_COUNT = SMB_MANAGER_SERVER_FLOW_RETRY_COUNT + 1
    if smbServerFlowAttach()
            or SMB_MANAGER_SERVER_FLOW_RETRY_COUNT >= SMB_MANAGER_SERVER_FLOW_RETRY_LIMIT then
        Events.OnPreUIDraw.Remove(smbServerFlowRetry)
        SMB_MANAGER_SERVER_FLOW_RETRY_ATTACHED = false
        SMB_MANAGER_SERVER_FLOW_RETRY_COUNT = 0
    end
end

local function smbServerFlowSchedule()
    if SMB_MANAGER_SERVER_FLOW_RETRY_ATTACHED then
        return
    end
    SMB_MANAGER_SERVER_FLOW_RETRY_ATTACHED = true
    SMB_MANAGER_SERVER_FLOW_RETRY_COUNT = 0
    Events.OnPreUIDraw.Add(smbServerFlowRetry)
end

SMBManager.smbServerFlowAttach = smbServerFlowAttach
if not smbServerFlowAttach() then
    smbServerFlowSchedule()
end
Events.OnMainMenuEnter.Add(smbServerFlowSchedule)
