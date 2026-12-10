--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "OptionScreens/MainOptions"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_CONFIG_SPACING = 10 -- Vanilla spacing around the action.
local SMB_MANAGER_CONFIG_FONT_HGT = getTextManager():getFontHeight(UIFont.Small) -- Current small-font height.
local SMB_MANAGER_CONFIG_BUTTON_HGT = SMB_MANAGER_CONFIG_FONT_HGT + 6 -- Vanilla ModSelector button height.

local function smbConfigModsView()
    if not MainOptions or not MainOptions.instance or not MainOptions.instance.tabs then
        return nil
    end
    local name = getText("UI_mainscreen_mods")
    local accepted, view = pcall(MainOptions.instance.tabs.getView, MainOptions.instance.tabs, name)
    if accepted and view then
        return name
    end
    return nil
end

function SMBManager.smbConfigRestoreSelector(screen)
    if SMBManager.smbAudioCancel and screen.smbAudioPanel then
        SMBManager.smbAudioCancel(screen.smbAudioPanel)
    elseif SMBManager.smbAudioStopPreview and screen.smbAudioPanel then
        SMBManager.smbAudioStopPreview(screen.smbAudioPanel)
    end
    screen:setVisible(false)
    local selector = SMBManager.smbConfigReturnTo
    SMBManager.smbConfigReturnTo = nil
    if SMBManager.smbConfigOriginalClose then
        MainOptions.close = SMBManager.smbConfigOriginalClose
        SMBManager.smbConfigOriginalClose = nil
    end
    local live = ModSelector and ModSelector.instance or nil
    if selector and live and selector == live and selector.javaObject then
        selector:setVisible(true, selector.joyfocus)
        return
    end
    print("SMB Manager: mod config mirror selector stale, falling back to vanilla close.")
    MainOptions.close(screen)
end

local function smbConfigPressed(selector)
    local viewName = smbConfigModsView()
    if not viewName then
        print("SMB Manager: mod config mirror unavailable reason=no_mods_tab.")
        return
    end
    getSoundManager():playUISound("UIActivateMainMenuItem")
    SMBManager.smbConfigReturnTo = selector
    SMBManager.smbConfigOriginalClose = MainOptions.close
    MainOptions.close = SMBManager.smbConfigRestoreSelector
    selector:setVisible(false)
    local loaded, failure = pcall(MainOptions.instance.toUI, MainOptions.instance)
    if not loaded then
        print("SMB Manager: mod config mirror toUI failed detail=" .. tostring(failure) .. ".")
    end
    MainOptions.instance:setVisible(true, selector.joyfocus)
    MainOptions.instance:bringToTop()
    MainOptions.instance.tabs:activateView(viewName)
end

function SMBManager.smbConfigPosition(selector)
    local button = selector and selector.smbConfigButton or nil
    if not button then
        return
    end
    local anchor = selector.smbResetLuaButton or selector.helpButton or selector.backButton
    button:setX(SMB_MANAGER_CONFIG_SPACING)
    if anchor then
        button:setY(anchor:getY())
    end
end

function SMBManager.smbConfigEnhance(selector)
    if SMBManager.smbConfigOriginalClose then
        MainOptions.close = SMBManager.smbConfigOriginalClose
        SMBManager.smbConfigOriginalClose = nil
        SMBManager.smbConfigReturnTo = nil
    end
    if not selector or selector.smbConfigButton then
        return
    end
    if not selector.backButton then
        return
    end
    local text = getText("UI_SMB_Manager_ModConfig")
    local width = getTextManager():MeasureStringX(UIFont.Small, text) + SMB_MANAGER_CONFIG_SPACING * 2
    local button = ISButton:new(0, 0, width, SMB_MANAGER_CONFIG_BUTTON_HGT, text, selector, smbConfigPressed)
    button.internal = "SMB_MOD_CONFIG"
    button:initialise()
    button:instantiate()
    button:setFont(UIFont.Small)
    button:setAnchorLeft(true)
    button:setAnchorRight(false)
    button:setAnchorTop(false)
    button:setAnchorBottom(true)
    button.borderColor = {r = 1, g = 1, b = 1, a = 0.1}
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    button:setTooltip(getText("UI_SMB_Manager_ModConfigTooltip"))
    selector:addChild(button)
    selector.smbConfigButton = button
    SMBManager.smbConfigPosition(selector)
end
