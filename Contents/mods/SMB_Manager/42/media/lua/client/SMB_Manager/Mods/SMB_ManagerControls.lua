--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "ISUI/ISComboBox"
require "ISUI/ISLabel"
require "SMB_Manager/Mods/SMB_ManagerCatalog"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla spacing for the added controls.
local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_BUTTON_HGT = SMB_MANAGER_FONT_HGT_SMALL + 6 -- Vanilla ModSelector control height.
local SMB_MANAGER_MEDIUM_WIDTH = 560 -- Width below which each metadata field gets its own row.
local SMB_MANAGER_STATE_MODES = { "disabled", "favorite" } -- Optional list-state views beside the vanilla enabled checkbox.

local function smbControlsChanged(target)
    if target and target.smbSortCombo and target.smbSortCombo:getSelectedData() == "updated" and SMBManager.smbWorkshopRequestRefresh then
        SMBManager.smbWorkshopRequestRefresh()
    end
    if target and target.updateView then
        target:updateView()
    end
end

local function smbControlsSortChanged(target)
    local selected = target and target.smbSortCombo
        and target.smbSortCombo:getSelectedData() or nil
    if selected and SMBManager.smbCatalogRememberSort then
        SMBManager.smbCatalogRememberSort(selected)
    end
    if target and target.smbSortCombo and target.smbSortCombo:getSelectedData() == "updated" and SMBManager.smbWorkshopRequestRefresh then
        SMBManager.smbWorkshopRequestRefresh()
    end
    if target and target.updateView then
        target:updateView()
    end
end

local function smbControlsStateClicked(target, button)
    if not target or not button then
        return
    end
    local mode = button.internal or "all"
    target.smbStateMode = target.smbStateMode == mode and "all" or mode
    if target.smbStateMode == "disabled" and target.enabledModsTickbox then
        target.enabledModsTickbox:setSelected(1, false)
    end
    SMBManager.smbControlsUpdateStateButtons(target)
    if target.updateView then
        target:updateView()
    end
end

local function smbControlsGetLabelSlot(panel)
    local slot = 0
    for _, label in ipairs({panel.smbCategoryLabel, panel.smbCreatorLabel, panel.searchLabel, panel.smbSortLabel}) do
        if label then
            slot = math.max(slot, getTextManager():MeasureStringX(UIFont.Small, label:getName() or ""))
        end
    end
    return slot
end

local function smbControlsNormalizeLabels(panel)
    for _, label in ipairs({panel.smbCategoryLabel, panel.smbCreatorLabel, panel.searchLabel, panel.smbSortLabel}) do
        if label then
            label.font = UIFont.Small
            label:setHeight(SMB_MANAGER_BUTTON_HGT)
            label:setWidthToName()
        end
    end
end

local function smbControlsPositionLabelAndCombo(label, combo, y, left, width, labelSlot)
    label:setX(left)
    label:setY(y)
    local controlX = left + labelSlot + SMB_MANAGER_UI_BORDER_SPACING
    local available = math.max(1, left + width - controlX)
    combo:setX(controlX)
    combo:setY(y)
    combo:setWidth(available)
    combo:setHeight(SMB_MANAGER_BUTTON_HGT)
end

local function smbControlsPositionLabelAndEntry(label, entry, y, left, width, labelSlot)
    label:setX(left)
    label:setY(y)
    local controlX = left + labelSlot + SMB_MANAGER_UI_BORDER_SPACING
    local available = math.max(1, left + width - controlX)
    entry:setX(controlX)
    entry:setY(y)
    entry:setWidth(available)
    entry:setHeight(SMB_MANAGER_BUTTON_HGT)
end

local function smbControlsPositionStateButtons(panel, y, left, availableWidth)
    local right = left + availableWidth
    local rows = {}
    local row = {buttons = {}, width = 0}
    for _, mode in ipairs(SMB_MANAGER_STATE_MODES) do
        local button = panel.smbStateButtons[mode]
        local buttonWidth = math.min(button.smbNaturalWidth or button:getWidth(),
            math.max(1, availableWidth))
        button:setWidth(buttonWidth)
        local nextWidth = row.width + (#row.buttons > 0 and 5 or 0) + buttonWidth
        if #row.buttons > 0 and nextWidth > availableWidth then
            table.insert(rows, row)
            row = {buttons = {}, width = 0}
        end
        if #row.buttons > 0 then
            row.width = row.width + 5
        end
        row.width = row.width + buttonWidth
        table.insert(row.buttons, button)
    end
    if #row.buttons > 0 then
        table.insert(rows, row)
    end
    local rowY = y
    for _, positionedRow in ipairs(rows) do
        local x = right - positionedRow.width
        for _, button in ipairs(positionedRow.buttons) do
            button:setX(x)
            button:setY(rowY)
            button:setHeight(SMB_MANAGER_BUTTON_HGT)
            x = button:getRight() + 5
        end
        rowY = rowY + SMB_MANAGER_BUTTON_HGT + 5
    end
    panel.smbStateRows = {}
    for _, positionedRow in ipairs(rows) do
        local rowButtons = {}
        for _, button in ipairs(positionedRow.buttons) do
            table.insert(rowButtons, button)
        end
        table.insert(panel.smbStateRows, rowButtons)
    end
    return math.max(y, rowY - 5)
end

local function smbControlsPositionEnabledTickbox(panel, y, left)
    local tickbox = panel.enabledModsTickbox
    if not tickbox then
        return
    end
    tickbox:setVisible(true)
    tickbox:setX(left)
    tickbox:setY(y)
    tickbox:setHeight(SMB_MANAGER_BUTTON_HGT)
end

function SMBManager.smbControlsUpdateStateButtons(panel)
    if not panel or not panel.smbStateButtons then
        return
    end
    local selectedMode = panel.smbStateMode or "all"
    for _, mode in ipairs(SMB_MANAGER_STATE_MODES) do
        local button = panel.smbStateButtons[mode]
        local selected = mode == selectedMode
        if selected then
            button.backgroundColor = { r = 0.30, g = 0.20, b = 0.10, a = 1.0 }
            button.borderColor = { r = 0.90, g = 0.50, b = 0.10, a = 1.0 }
        else
            button.backgroundColor = { r = 0.0, g = 0.0, b = 0.0, a = 1.0 }
            button.borderColor = { r = 1.0, g = 1.0, b = 1.0, a = 0.7 }
        end
    end
end

function SMBManager.smbControlsLayout(panel)
    local filterPanel = panel.filterPanel
    local margin = SMB_MANAGER_UI_BORDER_SPACING
    smbControlsNormalizeLabels(panel)
    local labelSlot = smbControlsGetLabelSlot(panel)
    local rowY = margin + 1
    local controlsBottom = rowY + SMB_MANAGER_BUTTON_HGT
    filterPanel:setWidth(panel.width)
    if panel.width >= SMB_MANAGER_MEDIUM_WIDTH then
        local halfWidth = math.floor((panel.width - margin * 3) / 2)
        smbControlsPositionLabelAndCombo(panel.smbCategoryLabel, panel.filterCombo, rowY, margin + 1, halfWidth, labelSlot)
        smbControlsPositionLabelAndCombo(panel.smbCreatorLabel, panel.smbCreatorCombo, rowY, margin * 2 + halfWidth, halfWidth, labelSlot)
        controlsBottom = math.max(panel.filterCombo:getBottom(), panel.smbCreatorCombo:getBottom())
        rowY = controlsBottom + margin
        smbControlsPositionLabelAndCombo(panel.smbSortLabel, panel.smbSortCombo, rowY, margin + 1, halfWidth, labelSlot)
        smbControlsPositionLabelAndEntry(panel.searchLabel, panel.searchEntry, rowY, margin * 2 + halfWidth, halfWidth, labelSlot)
        controlsBottom = math.max(panel.searchEntry:getBottom(), panel.smbSortCombo:getBottom())
    else
        local fieldWidth = panel.width - margin * 2
        smbControlsPositionLabelAndCombo(panel.smbCategoryLabel, panel.filterCombo, rowY, margin + 1, fieldWidth, labelSlot)
        rowY = panel.filterCombo:getBottom() + margin
        smbControlsPositionLabelAndCombo(panel.smbCreatorLabel, panel.smbCreatorCombo, rowY, margin + 1, fieldWidth, labelSlot)
        rowY = panel.smbCreatorCombo:getBottom() + margin
        smbControlsPositionLabelAndCombo(panel.smbSortLabel, panel.smbSortCombo, rowY, margin + 1, fieldWidth, labelSlot)
        rowY = panel.smbSortCombo:getBottom() + margin
        smbControlsPositionLabelAndEntry(panel.searchLabel, panel.searchEntry, rowY, margin + 1, fieldWidth, labelSlot)
        controlsBottom = panel.searchEntry:getBottom()
    end
    rowY = controlsBottom + margin
    smbControlsPositionEnabledTickbox(panel, rowY, margin + 1)
    controlsBottom = smbControlsPositionStateButtons(panel, rowY, margin + 1, panel.width - margin * 2)
    filterPanel:setHeight(controlsBottom + margin)
    panel.favoriteButton:setY(filterPanel:getHeight() - panel.favoriteButton:getHeight())
    panel.modList:setY(filterPanel:getBottom() + margin)
    panel.modList:setHeight(math.max(SMB_MANAGER_BUTTON_HGT, panel.height - panel.modList:getY()))
    panel.modList:recalcSize()
end

function SMBManager.smbControlsRecalcSize(panel)
    panel.smbOriginalRecalcSize(panel)
    SMBManager.smbControlsLayout(panel)
    if panel.smbManagerControlsEnhanced then
        SMBManager.smbControlsBuildJoypadRows(panel)
    end
end

function SMBManager.smbControlsBuildJoypadRows(panel)
    local filterPanel = panel.filterPanel
    local focusedChild = filterPanel:getJoypadFocus()
    local joypadState = filterPanel:recordJoypadState()
    filterPanel:clearJoypadButtonsList()
    if panel.width >= SMB_MANAGER_MEDIUM_WIDTH then
        filterPanel:insertNewLineOfButtons(panel.filterCombo, panel.smbCreatorCombo)
        filterPanel:insertNewLineOfButtons(panel.smbSortCombo, panel.searchEntry)
    else
        filterPanel:insertNewLineOfButtons(panel.filterCombo)
        filterPanel:insertNewLineOfButtons(panel.smbCreatorCombo)
        filterPanel:insertNewLineOfButtons(panel.smbSortCombo)
        filterPanel:insertNewLineOfButtons(panel.searchEntry)
    end
    for index, row in ipairs(panel.smbStateRows or {}) do
        if index == 1 then
            filterPanel:insertNewLineOfButtons(panel.enabledModsTickbox, unpack(row))
        else
            filterPanel:insertNewLineOfButtons(unpack(row))
        end
    end
    if focusedChild and filterPanel.joyfocus and filterPanel.joyfocus.focus == filterPanel and filterPanel:setJoypadFocus(focusedChild, filterPanel.joyfocus) then
        return
    end
    filterPanel:restoreJoypadState(joypadState)
end

local function smbControlsAddSort(panel)
    local filterPanel = panel.filterPanel
    panel.smbSortLabel = ISLabel:new(0, 0, SMB_MANAGER_FONT_HGT_SMALL, getText("UI_SMB_Manager_Sort"), 1, 1, 1, 1, UIFont.Small, true)
    panel.smbSortLabel:initialise()
    filterPanel:addChild(panel.smbSortLabel)
    panel.smbSortCombo = ISComboBox:new(0, 0, 160, SMB_MANAGER_BUTTON_HGT, panel, smbControlsSortChanged)
    panel.smbSortCombo:initialise()
    panel.smbSortCombo:instantiate()
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortName"), "name")
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortCreator"), "creator")
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortUpdated"), "updated")
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortActive"), "active")
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortOrder"), "order")
    panel.smbSortCombo:addOptionWithData(getText("UI_SMB_Manager_SortSubscribed"), "subscribed")
    panel.smbSortCombo:setToolTipMap({ defaultTooltip = getText("UI_SMB_Manager_SortTooltip") })
    panel.smbSortCombo:selectData(SMBManager.smbCatalogSelectedSort())
    filterPanel:addChild(panel.smbSortCombo)
    if SMBManager.smbWorkshopRequestRefresh then
        SMBManager.smbWorkshopRequestRefresh()
    end
end

local function smbControlsAddCreator(panel)
    local filterPanel = panel.filterPanel
    panel.smbCreatorLabel = ISLabel:new(0, 0, SMB_MANAGER_FONT_HGT_SMALL, getText("UI_SMB_Manager_Creator"), 1, 1, 1, 1, UIFont.Small, true)
    panel.smbCreatorLabel:initialise()
    filterPanel:addChild(panel.smbCreatorLabel)
    panel.smbCreatorCombo = ISComboBox:new(0, 0, 240, SMB_MANAGER_BUTTON_HGT, panel, smbControlsChanged)
    panel.smbCreatorCombo:initialise()
    panel.smbCreatorCombo:instantiate()
    panel.smbCreatorCombo:setToolTipMap({ defaultTooltip = getText("UI_SMB_Manager_CreatorTooltip") })
    filterPanel:addChild(panel.smbCreatorCombo)
    SMBManager.smbCatalogRefreshOptions(panel)
end

local function smbControlsAddStateButtons(panel)
    panel.smbStateButtons = {}
    panel.smbStateMode = panel.smbStateMode == "enabled" and "all" or (panel.smbStateMode or "all")
    local labels = {
        all = getText("UI_SMB_Manager_StateAll"),
        disabled = getText("UI_SMB_Manager_StateDisabled"),
        favorite = getText("UI_SMB_Manager_StateFavorite"),
    }
    for _, mode in ipairs(SMB_MANAGER_STATE_MODES) do
        local text = labels[mode]
        local width = getTextManager():MeasureStringX(UIFont.Small, text) + SMB_MANAGER_UI_BORDER_SPACING * 2
        local button = ISButton:new(0, 0, width, SMB_MANAGER_BUTTON_HGT, text, panel, smbControlsStateClicked)
        button.internal = mode
        button:initialise()
        button:instantiate()
        button:setFont(UIFont.Small)
        button:ignoreWidthChange()
        button:ignoreHeightChange()
        button:setTooltip(getText("UI_SMB_Manager_StateTooltip"))
        button.smbNaturalWidth = width
        panel.filterPanel:addChild(button)
        panel.smbStateButtons[mode] = button
    end
    SMBManager.smbControlsUpdateStateButtons(panel)
end

local function smbControlsFindCategoryLabel(panel)
    local filterPanel = panel and panel.filterPanel or nil
    if not filterPanel then
        return nil
    end
    local vanillaName = getText("UI_modselector_filter")
    local smbName = getText("UI_SMB_Manager_Filter")
    local selected = nil
    for _, child in ipairs(filterPanel:getChildrenInOrder() or {}) do
        if child ~= panel.searchLabel and child.getName then
            local name = child:getName()
            if name == vanillaName or name == smbName then
                if not selected or name == vanillaName then
                    if selected then
                        selected:setVisible(false)
                    end
                    selected = child
                else
                    child:setVisible(false)
                end
            end
        end
    end
    return selected
end

local function smbControlsHideLegacyState(panel)
    if panel.smbStateLabel then
        panel.smbStateLabel:setVisible(false)
    end
    if panel.smbStateCombo then
        if not panel.smbLegacyStateMigrated then
            panel.smbStateMode = panel.smbStateCombo:getSelectedData() or "all"
        end
        panel.smbStateCombo:setVisible(false)
    end
    if panel.enabledModsTickbox then
        panel.enabledModsTickbox:setVisible(true)
    end
    if panel.smbHintLabel then
        panel.smbHintLabel:setVisible(false)
    end
    panel.isFavoriteMode = false
    panel.smbLegacyStateMigrated = true
end

function SMBManager.smbControlsEnhance(panel)
    if not panel or not panel.filterPanel or not panel.filterCombo or not panel.searchLabel or
            not panel.searchEntry or not panel.enabledModsTickbox or not panel.favoriteButton or not panel.modList then
        return false
    end
    if panel.smbManagerControlsEnhanced then
        smbControlsHideLegacyState(panel)
        if not panel.smbStateButtons then
            smbControlsAddStateButtons(panel)
        end
        panel.recalcSize = SMBManager.smbControlsRecalcSize
        panel.applyFilters = SMBManager.smbCatalogApplyFilters
        panel.updateView = SMBManager.smbCatalogUpdateView
        SMBManager.smbControlsLayout(panel)
        SMBManager.smbControlsBuildJoypadRows(panel)
        SMBManager.smbControlsUpdateStateButtons(panel)
        panel:updateView()
        return true
    end
    panel.smbCategoryLabel = smbControlsFindCategoryLabel(panel)
    if not panel.smbCategoryLabel then
        panel.smbCategoryLabel = ISLabel:new(0, 0, SMB_MANAGER_FONT_HGT_SMALL, getText("UI_SMB_Manager_Filter"), 1, 1, 1, 1, UIFont.Medium, true)
        panel.smbCategoryLabel:initialise()
        panel.filterPanel:addChild(panel.smbCategoryLabel)
    end
    smbControlsAddSort(panel)
    smbControlsAddCreator(panel)
    smbControlsHideLegacyState(panel)
    smbControlsAddStateButtons(panel)
    panel.smbCategoryLabel:setVisible(true)
    panel.smbCategoryLabel:setName(getText("UI_SMB_Manager_Filter"))
    panel.filterCombo:setToolTipMap({ defaultTooltip = getText("UI_SMB_Manager_TagsTooltip") })
    SMBManager.smbCatalogRefreshOptions(panel)
    panel.searchLabel:setName(getText("UI_SMB_Manager_Search"))
    panel.searchEntry:setTooltip(getText("UI_SMB_Manager_SearchTooltip"))
    panel.smbOriginalRecalcSize = panel.recalcSize
    panel.recalcSize = SMBManager.smbControlsRecalcSize
    panel.applyFilters = SMBManager.smbCatalogApplyFilters
    panel.updateView = SMBManager.smbCatalogUpdateView
    panel.favoriteButton:setVisible(false)
    panel.smbManagerControlsEnhanced = true
    SMBManager.smbControlsLayout(panel)
    SMBManager.smbControlsBuildJoypadRows(panel)
    panel:updateView()
    return true
end
