--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

require "ISUI/ISButton"
require "ISUI/ISLabel"

local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla ModSelector spacing.
local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small-font metric for the staged summary.

local function smbCountsContains(items, target)
    for _, item in ipairs(items or {}) do
        if item == target then
            return true
        end
    end
    return false
end

local function smbCountsAddQuickButtonToJoypad(selector, button)
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        if smbCountsContains(row, selector.acceptButton) and not smbCountsContains(row, button) then
            for index, rowButton in ipairs(row) do
                if rowButton == selector.acceptButton then
                    table.insert(row, index + 1, button)
                    break
                end
            end
        end
    end
    selector.allJoypadButtons = selector.allJoypadButtons or {}
    if not smbCountsContains(selector.allJoypadButtons, button) then
        table.insert(selector.allJoypadButtons, button)
    end
end

function SMBManager.smbCountsQuickAccept(selector, button)
    if SMBManager.smbOrderQuickAccept then
        SMBManager.smbOrderQuickAccept(selector)
    end
end

local function smbCountsEnsureQuickAcceptButton(selector)
    if selector.smbQuickAcceptButton then
        smbCountsAddQuickButtonToJoypad(selector, selector.smbQuickAcceptButton)
        return selector.smbQuickAcceptButton
    end
    local size = selector.acceptButton:getHeight()
    local button = ISButton:new(0, selector.acceptButton:getY(), size, size, ">>", selector, SMBManager.smbCountsQuickAccept)
    button.internal = "SMB_QUICK_ACCEPT"
    button:initialise()
    button:instantiate()
    button:setAnchorLeft(false)
    button:setAnchorRight(true)
    button:setAnchorTop(false)
    button:setAnchorBottom(true)
    button:enableAcceptColor()
    button:setFont(UIFont.Small)
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    selector:addChild(button)
    selector.smbQuickAcceptButton = button
    smbCountsAddQuickButtonToJoypad(selector, button)
    return button
end

local function smbCountsReadModel(selector)
    local active = 0
    local added = 0
    local removed = 0
    local sortedMods = selector and selector.model and selector.model.sortedMods or {}
    for _, modData in ipairs(sortedMods) do
        local isActive = modData.isActive == true
        local wasActive = modData.defaultActive == true
        if isActive then
            active = active + 1
        end
        if isActive and not wasActive then
            added = added + 1
        elseif wasActive and not isActive then
            removed = removed + 1
        end
    end
    return active, added, removed
end

local function smbCountsEnsureSummary(selector)
    local panel = selector and selector.modListPanel or nil
    local filterPanel = panel and panel.filterPanel or nil
    if not panel or not filterPanel then
        return nil
    end
    if not panel.smbCountsSummaryLabel then
        local label = ISLabel:new(0, 0, SMB_MANAGER_FONT_HGT_SMALL, "", 0.9, 0.9, 0.9, 0.9, UIFont.Small, false)
        label:initialise()
        filterPanel:addChild(label)
        panel.smbCountsSummaryLabel = label
    end
    return panel.smbCountsSummaryLabel
end

local function smbCountsRefreshSummary(selector, active, added, removed)
    local panel = selector and selector.modListPanel or nil
    local label = smbCountsEnsureSummary(selector)
    local tickbox = panel and panel.enabledModsTickbox or nil
    if not label or not tickbox then
        return
    end
    label:setName(getText("UI_SMB_Manager_ActiveSummary", active, added, removed))
    label:setWidthToName()
    label:setVisible(true)
    label:setX(tickbox:getRight() + SMB_MANAGER_UI_BORDER_SPACING)
    label:setY(tickbox:getY() + (tickbox:getHeight() - label:getHeight()) / 2)
end

local function smbCountsPositionFooter(selector)
    local acceptButton = selector and selector.acceptButton or nil
    if not acceptButton then
        return
    end
    local quickButton = selector.smbQuickAcceptButton
    if quickButton then
        local size = acceptButton:getHeight()
        quickButton:setWidth(size)
        quickButton:setHeight(size)
        quickButton:setX(selector.width - SMB_MANAGER_UI_BORDER_SPACING - size - 1)
        quickButton:setY(acceptButton:getY())
        acceptButton:setX(quickButton:getX() - acceptButton:getWidth() - SMB_MANAGER_UI_BORDER_SPACING)
    else
        acceptButton:setX(selector.width - SMB_MANAGER_UI_BORDER_SPACING - acceptButton:getWidth() - 1)
    end
    if selector.modOrderbtn then
        selector.modOrderbtn:setX(acceptButton:getX() - selector.modOrderbtn:getWidth() - SMB_MANAGER_UI_BORDER_SPACING)
        selector.modOrderbtn:setY(acceptButton:getY())
    end
    if selector.smbMapsButton and selector.modOrderbtn then
        selector.smbMapsButton:setX(math.max(SMB_MANAGER_UI_BORDER_SPACING, selector.modOrderbtn:getX() - selector.smbMapsButton:getWidth() - SMB_MANAGER_UI_BORDER_SPACING))
        selector.smbMapsButton:setY(selector.modOrderbtn:getY())
    end
end

function SMBManager.smbCountsRefresh(selector)
    local acceptButton = selector and selector.acceptButton or nil
    if not acceptButton then
        return
    end
    if not acceptButton.smbManagerMinimumWidth then
        acceptButton.smbManagerMinimumWidth = acceptButton:getWidth()
    end
    local active, added, removed = smbCountsReadModel(selector)
    local title = getText("UI_btn_accept")
    if acceptButton:getTitle() ~= title then
        acceptButton:setTitle(title)
        acceptButton:setWidthToTitle(acceptButton.smbManagerMinimumWidth)
    end
    acceptButton.tooltip = nil
    smbCountsRefreshSummary(selector, active, added, removed)
    if selector.smbQuickAcceptButton then
        selector.smbQuickAcceptButton:setTooltip(getText("UI_SMB_Manager_QuickAcceptTooltip"))
        selector.smbQuickAcceptButton.enable = acceptButton.enable
        selector.smbQuickAcceptButton:setVisible(acceptButton:isVisible())
    end
    smbCountsPositionFooter(selector)
end

function SMBManager.smbCountsEnhance(selector)
    if not selector or not selector.acceptButton then
        return
    end
    smbCountsEnsureQuickAcceptButton(selector)
    SMBManager.smbCountsRefresh(selector)
end
