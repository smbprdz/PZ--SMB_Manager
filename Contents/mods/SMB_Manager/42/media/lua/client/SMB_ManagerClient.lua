--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "SMB_Manager/Options/SMB_ManagerLayoutViewModel"
require "SMB_Manager/Mods/SMB_ManagerCounts"
require "SMB_Manager/Mods/SMB_ManagerControls"
require "SMB_Manager/Mods/SMB_ManagerDetails"
require "SMB_Manager/Mods/SMB_ManagerMissing"
require "SMB_Manager/Options/SMB_ManagerInput"
require "SMB_Manager/Mods/SMB_ManagerListView"
require "SMB_Manager/Mods/SMB_ManagerOrder"
require "SMB_Manager/Mods/SMB_ManagerRange"
require "SMB_Manager/Maps/SMB_ManagerMaps"
require "SMB_Manager/Saves/SMB_ManagerReset"
require "SMB_Manager/Saves/SMB_ManagerSaveGuard"
require "SMB_Manager/SMB_ManagerRuntime"
require "SMB_Manager/Saves/SMB_ManagerSaveNow"
require "SMB_Manager/Saves/SMB_ManagerCopies"
require "SMB_Manager/Options/SMB_ManagerModOptions"
require "SMB_Manager/Options/SMB_ManagerAudio"
require "SMB_Manager/Options/SMB_ManagerConfigButton"
require "SMB_Manager/Saves/SMB_ManagerSaves"
require "SMB_Manager/Server/SMB_ManagerServerProbe"
require "SMB_Manager/Server/SMB_ManagerServerMods"
require "SMB_Manager/Server/SMB_ManagerServerSend"
require "SMB_Manager/Server/SMB_ManagerServerFlow"
require "SMB_Manager/Options/SMB_ManagerHelp"
require "SMB_Manager/Errors/SMB_ManagerDiagnostics"
require "SMB_Manager/Errors/SMB_ManagerErrorViewModel"
require "SMB_Manager/Errors/SMB_ManagerErrorPanel"
require "SMB_Manager/Errors/SMB_ManagerSelfTest"

local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla spacing for the ModSelector extension.
local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_BUTTON_HGT = SMB_MANAGER_FONT_HGT_SMALL + 6 -- Vanilla ModSelector button height.
local SMB_MANAGER_ENHANCE_RETRY_ATTACHED = false -- True while the bounded vanilla lifecycle handshake is attached.
local SMB_MANAGER_ENHANCE_RETRY_COUNT = 0 -- Frames consumed by the current lifecycle handshake.
local SMB_MANAGER_ENHANCE_RETRY_LIMIT = 120 -- Hard bound that prevents a persistent UI retry hook.

local function smbManagerOpenMaps(target, button)
    if target and button.internal == "SMB_MAPS" and SMBManager.smbMapsOpen then
        SMBManager.smbMapsOpen(target)
    end
end

local function smbManagerRemoveMapButtonFromJoypad(selector)
    local button = selector and selector.smbMapsButton or nil
    if not button then
        return
    end
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index = #row, 1, -1 do
            if row[index] == button then
                table.remove(row, index)
            end
        end
    end
    for index = #(selector.allJoypadButtons or {}), 1, -1 do
        if selector.allJoypadButtons[index] == button then
            table.remove(selector.allJoypadButtons, index)
        end
    end
end

local function smbManagerAttachMapButtonToFooter(selector)
    local button = selector and selector.smbMapsButton or nil
    local modOrderButton = selector and selector.modOrderbtn or nil
    if not button or not modOrderButton then
        return
    end
    smbManagerRemoveMapButtonFromJoypad(selector)
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index, candidate in ipairs(row) do
            if candidate == modOrderButton then
                table.insert(row, index, button)
                if selector.allJoypadButtons then
                    table.insert(selector.allJoypadButtons, button)
                end
                return
            end
        end
    end
end

local function smbManagerPositionMapButton(selector)
    if not selector.smbMapsButton or not selector.modOrderbtn then
        return
    end
    selector.smbMapsButton:setX(math.max(SMB_MANAGER_UI_BORDER_SPACING, selector.modOrderbtn:getX() - selector.smbMapsButton:getWidth() - SMB_MANAGER_UI_BORDER_SPACING))
    selector.smbMapsButton:setY(selector.modOrderbtn:getY())
    smbManagerAttachMapButtonToFooter(selector)
end

local function smbManagerAddMapButton(selector)
    if selector.smbMapsButton or not selector.modOrderbtn then
        return
    end
    local text = getText("UI_SMB_Manager_MapsButtonLabel")
    local width = SMB_MANAGER_UI_BORDER_SPACING * 2 + getTextManager():MeasureStringX(UIFont.Small, text)
    local button = ISButton:new(0, 0, width, SMB_MANAGER_BUTTON_HGT, text, selector, smbManagerOpenMaps)
    button.internal = "SMB_MAPS"
    button:initialise()
    button:instantiate()
    button:setFont(UIFont.Small)
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    button:setBackgroundRGBA(0.9, 0.45, 0.0, 0.25)
    button:setBackgroundColorMouseOverRGBA(0.9, 0.45, 0.0, 0.50)
    button:setBorderRGBA(0.9, 0.45, 0.0, 1.0)
    button.textColor = {r = 1.0, g = 1.0, b = 1.0, a = 1.0}
    button:setAnchorLeft(false)
    button:setAnchorRight(true)
    button:setAnchorTop(false)
    button:setAnchorBottom(true)
    button:setTooltip(getText("UI_SMB_Manager_MapsTooltip"))
    selector:addChild(button)
    selector.smbMapsButton = button
    smbManagerPositionMapButton(selector)
end

local function smbManagerEnhanceSelector()
    if not ModSelector or not ModSelector.instance or not ModSelector.instance.modListPanel then
        return false
    end
    local selector = ModSelector.instance
    if selector.smbManagerEnhanced then
        SMBManager.smbListViewEnhance(selector.modListPanel.modList)
        SMBManager.smbRangeEnhance(selector.modListPanel.modList)
        local controlsReady = SMBManager.smbControlsEnhance(selector.modListPanel)
        SMBManager.smbDetailsEnhance(selector.modInfoPanel)
        SMBManager.smbMapsEnhance(selector)
        SMBManager.smbOrderEnhance()
        SMBManager.smbResetEnhance(selector)
        SMBManager.smbMissingEnhance(selector)
        SMBManager.smbConfigEnhance(selector)
        SMBManager.smbCountsEnhance(selector)
        SMBManager.smbSaveGuardEnhance()
        smbManagerPositionMapButton(selector)
        return controlsReady == true
    end
    SMBManager.smbListViewEnhance(selector.modListPanel.modList)
    SMBManager.smbRangeEnhance(selector.modListPanel.modList)
    local controlsReady = SMBManager.smbControlsEnhance(selector.modListPanel)
    if not controlsReady then
        return false
    end
    SMBManager.smbDetailsEnhance(selector.modInfoPanel)
    smbManagerAddMapButton(selector)
    SMBManager.smbMapsEnhance(selector)
    SMBManager.smbOrderEnhance()
    SMBManager.smbResetEnhance(selector)
    SMBManager.smbMissingEnhance(selector)
    SMBManager.smbConfigEnhance(selector)
    SMBManager.smbCountsEnhance(selector)
    SMBManager.smbSaveGuardEnhance()
    selector.smbManagerEnhanced = true
    return true
end

local function smbManagerRetryEnhance()
    SMB_MANAGER_ENHANCE_RETRY_COUNT = SMB_MANAGER_ENHANCE_RETRY_COUNT + 1
    if smbManagerEnhanceSelector() or SMB_MANAGER_ENHANCE_RETRY_COUNT >= SMB_MANAGER_ENHANCE_RETRY_LIMIT then
        Events.OnPreUIDraw.Remove(smbManagerRetryEnhance)
        SMB_MANAGER_ENHANCE_RETRY_ATTACHED = false
        SMB_MANAGER_ENHANCE_RETRY_COUNT = 0
    end
end

local function smbManagerScheduleEnhanceRetry()
    if SMB_MANAGER_ENHANCE_RETRY_ATTACHED then
        return
    end
    SMB_MANAGER_ENHANCE_RETRY_ATTACHED = true
    SMB_MANAGER_ENHANCE_RETRY_COUNT = 0
    Events.OnPreUIDraw.Add(smbManagerRetryEnhance)
end

local function smbManagerOnMainMenuEnter()
    if not smbManagerEnhanceSelector() then
        smbManagerScheduleEnhanceRetry()
    end
    if LoadGameScreen and LoadGameScreen.instance then
        SMBManager.smbSavesEnhance(LoadGameScreen.instance)
    end
end

local function smbManagerOnResolutionChange()
    if not smbManagerEnhanceSelector() then
        smbManagerScheduleEnhanceRetry()
    end
    if ModSelector and ModSelector.instance then
        SMBManager.smbCountsRefresh(ModSelector.instance)
        smbManagerPositionMapButton(ModSelector.instance)
        SMBManager.smbMapsEnhance(ModSelector.instance)
        SMBManager.smbResetPosition(ModSelector.instance)
        SMBManager.smbMissingPosition(ModSelector.instance)
        SMBManager.smbConfigPosition(ModSelector.instance)
    end
end

if not smbManagerEnhanceSelector() and ModSelector and ModSelector.instance then
    smbManagerScheduleEnhanceRetry()
end
SMBManager.smbInputAttach()
SMBManager.smbOrderEnhance()
Events.OnMainMenuEnter.Add(smbManagerOnMainMenuEnter)
Events.OnResolutionChange.Add(smbManagerOnResolutionChange)
