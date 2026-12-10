--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "ISUI/ISContextMenu"

SMBManagerServerPlayerHistoryPanel = ISPanel:derive("SMBManagerServerPlayerHistoryPanel") -- Read-only player history navigator.

local SMB_MANAGER_SERVER_HISTORY_PANEL_MAX_WIDTH = 1000 -- Maximum responsive panel width.
local SMB_MANAGER_SERVER_HISTORY_PANEL_MAX_HEIGHT = 720 -- Maximum responsive panel height.
local SMB_MANAGER_SERVER_HISTORY_PANEL_MARGIN = 16 -- Outer panel spacing.
local SMB_MANAGER_SERVER_HISTORY_PANEL_GAP = 8 -- Gap between controls.
local SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE = 32 -- Characters or events per read page.
local SMB_MANAGER_SERVER_HISTORY_PANEL_LIFECYCLE_EXPORT_LIMIT = 2048 -- Lifecycle events written by one selected-character export.
local SMB_MANAGER_SERVER_HISTORY_PANEL_MATERIAL_EXPORT_LIMIT = 512 -- Ledger events written by one subject export file.
local SMB_MANAGER_SERVER_HISTORY_SCOPE_VALUES = {"lifecycle", "material", "account", "stats"} -- Selectable event scopes.
local SMB_MANAGER_SERVER_HISTORY_PERIOD_VALUES = {"all", "1h", "24h", "7d", "30d", "90d"} -- Period choices for ledger reads and exports.
local SMB_MANAGER_SERVER_HISTORY_PERIOD_MS = {["1h"] = 3600000, ["24h"] = 86400000, ["7d"] = 604800000, ["30d"] = 2592000000, ["90d"] = 7776000000} -- Period length in milliseconds.
local SMB_MANAGER_SERVER_HISTORY_PANEL_COMPACT_WIDTH = 700 -- Width breakpoint for single-pane navigation.
local SMB_MANAGER_SERVER_HISTORY_PANEL_COMPACT_HEIGHT = 500 -- Height breakpoint for single-pane navigation.
local SMB_MANAGER_SERVER_HISTORY_STATUS_FILTERS = {"all", "active", "dead", "replaced"} -- Local character status filters.
local SMB_MANAGER_SERVER_HISTORY_LIFECYCLE_ACTION_FILTERS = {"all", "character_first_seen", "character_joined", "character_reconnected", "character_left", "character_died", "character_replaced", "identity_rejected", "account_identity_promoted"} -- Local lifecycle action filters.
local SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS = {"all", "transaction_pickUpMoveable", "transaction_rotateMoveable", "transaction_scrapMoveable", "transaction_placeMoveable", "transaction_dropOnFloor", "inventory_transfer_requested", "inventory_transfer_completed", "inventory_transfer_terminal", "inventory_replace_requested", "inventory_replace_completed", "inventory_replace_terminal", "trade_item_add_requested", "trade_item_add_returned", "trade_item_remove_requested", "trade_item_remove_returned", "trade_state_requested", "trade_state_returned", "trade_item_transfer_completed", "trade_item_transfer_terminal", "trade_finalization_completed", "trade_finalization_terminal", "build_action_requested", "build_action_accepted", "build_action_completed", "build_action_terminal", "build_object_added_completed", "sledgehammer_destroy_requested", "sledgehammer_destroy_completed", "sledgehammer_destroy_terminal", "world_build_gap", "vehicle_enter_requested", "vehicle_enter_completed", "vehicle_enter_terminal", "vehicle_exit_requested", "vehicle_exit_completed", "vehicle_exit_terminal", "vehicle_switch_seat_requested", "vehicle_switch_seat_completed", "vehicle_switch_seat_terminal", "vehicle_usage_gap", "pvp_hit_observed", "pvp_death_candidate", "inventory_runtime_gap", "door_locked", "door_unlocked", "door_opened_restricted", "door_closed_restricted", "window_toggled_restricted", "window_smashed", "padlock_added", "padlock_removed", "code_lock_changed", "barricade_added", "barricade_removed", "object_attacked", "vehicle_locked", "vehicle_unlocked", "vehicle_hotwire", "vehicle_started_without_key", "vehicle_door_opened", "vehicle_door_forced", "vehicle_window_smashed", "vehicle_admin_cheat", "vehicle_remove_command", "command_blocked", "admin_command", "ban_user", "unban_user", "ban_ip", "unban_ip", "ban_steamid", "unban_steamid", "kick_user", "set_access_level", "moderation_sensor_gap", "power_changed", "power_baseline", "support_denied", "support_survival_requested", "support_survival_observed", "admin_character_first_seen", "admin_character_joined", "admin_character_reconnected", "admin_character_left", "admin_character_died", "admin_character_replaced", "admin_character_observed", "character_death", "base_items_taken", "base_items_put", "base_items_member_summary", "inventory_sensor_gap", "fire_spread_summary", "appliance_toggled", "combat_sensor_gap"} -- Local material action filters.

function smbManagerServerPlayerHistoryPanelText(key)
    return getText(key)
end

function smbManagerServerPlayerHistoryPanelSuffix(value)
    local text = tostring(value or "")
    if #text <= 8 then
        return text
    end
    return string.sub(text, #text - 7)
end

function smbManagerServerPlayerHistoryPanelStatusText(status)
    local key = "UI_SMB_ManagerServer_HistoryStatus_" .. tostring(status or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(status or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Unknown"))
    end
    return text
end

function smbManagerServerPlayerHistoryPanelActionText(action)
    local key = "UI_SMB_ManagerServer_HistoryAction_" .. tostring(action or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(action or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Unknown"))
    end
    return text
end

function smbManagerServerPlayerHistoryPanelDetailText(detail)
    local key = "UI_SMB_ManagerServer_HistoryDetail_" .. tostring(detail or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(detail or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Unknown"))
    end
    return text
end

function smbManagerServerPlayerHistoryPanelRelationText(relation)
    local key = "UI_SMB_ManagerServer_HistoryRelation_" .. tostring(relation or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(relation or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Unknown"))
    end
    return text
end

function smbManagerServerPlayerHistoryPanelScopeText(scope)
    local key = "UI_SMB_ManagerServer_HistoryScope_" .. tostring(scope or "material")
    local text = getText(key)
    if text == key then
        return tostring(scope or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Unknown"))
    end
    return text
end

function smbManagerServerPlayerHistoryPanelLedgerScope(self)
    return self.eventScope == "material" or self.eventScope == "account"
end

function smbManagerServerPlayerHistoryPanelActionFilters(self)
    if self.eventScope=="stats" then return {"all"} end
    if smbManagerServerPlayerHistoryPanelLedgerScope(self) and SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS[#SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS] ~= "fire_observation_gap" then
        table.insert(SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS,"fire_ignited")
        table.insert(SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS,"fire_started")
        table.insert(SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS,"fire_observation_gap")
    end
    return smbManagerServerPlayerHistoryPanelLedgerScope(self) and SMB_MANAGER_SERVER_HISTORY_MATERIAL_ACTION_FILTERS or SMB_MANAGER_SERVER_HISTORY_LIFECYCLE_ACTION_FILTERS
end

function smbManagerServerPlayerHistoryPanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_HISTORY_PANEL_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_HISTORY_PANEL_MARGIN * 2)
    local width = math.min(SMB_MANAGER_SERVER_HISTORY_PANEL_MAX_WIDTH, availableWidth, math.max(360, math.floor(screenWidth * 0.9)))
    local height = math.min(SMB_MANAGER_SERVER_HISTORY_PANEL_MAX_HEIGHT, availableHeight, math.max(360, math.floor(screenHeight * 0.94)))
    return width, height
end

function smbManagerServerPlayerHistoryPanelSetControl(control, x, y, width, height)
    if not control then
        return
    end
    control:setAnchorTop(true)
    control:setAnchorBottom(false)
    control:setAnchorLeft(true)
    control:setAnchorRight(false)
    control:setX(math.floor(x))
    control:setY(math.floor(y))
    control:setWidth(math.max(1, math.floor(width)))
    control:setHeight(math.max(1, math.floor(height)))
    if control.vscroll then
        control.vscroll:setAnchorRight(false)
        control.vscroll:setAnchorBottom(false)
        control.vscroll:setX(control:getWidth() - control.vscroll:getWidth())
        control.vscroll:setHeight(control:getHeight())
    end
end

function smbManagerServerPlayerHistoryPanelSetCompactPage(self, page)
    if page ~= "accounts" and page ~= "characters" and page ~= "events" then
        page = "accounts"
    end
    self.compactPage = page
    if not self.compactMode then
        self.accountList:setVisible(true)
        self.characterList:setVisible(true)
        self.timelineList:setVisible(true)
        self.accountsTab:setVisible(false)
        self.charactersTab:setVisible(false)
        self.eventsTab:setVisible(false)
        return
    end
    self.accountList:setVisible(page == "accounts")
    self.characterList:setVisible(page == "characters")
    self.timelineList:setVisible(page == "events")
    self.accountsTab:setVisible(true)
    self.charactersTab:setVisible(true)
    self.eventsTab:setVisible(true)
    self.accountsTab.enable = page ~= "accounts"
    self.charactersTab.enable = page ~= "characters"
    self.eventsTab.enable = page ~= "events"
end

function smbManagerServerPlayerHistoryPanelUpdateCompactTabs(self)
    smbManagerServerPlayerHistoryPanelSetCompactPage(self, self.compactPage)
end

function smbManagerServerPlayerHistoryPanelLayout(self, force)
    local width = self:getWidth()
    local height = self:getHeight()
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local mediumHeight = getTextManager():getFontHeight(UIFont.Medium)
    local key = tostring(width) .. ":" .. tostring(height) .. ":" .. tostring(smallHeight) .. ":" .. tostring(mediumHeight)
    if force ~= true and self.smbLayoutKey == key and self.smbLayout then
        return self.smbLayout
    end
    local margin = math.min(SMB_MANAGER_SERVER_HISTORY_PANEL_MARGIN, math.max(8, math.floor(width * 0.025)))
    local gap = SMB_MANAGER_SERVER_HISTORY_PANEL_GAP
    local titleY = 12
    local stateY = titleY + mediumHeight + 6
    local buttonHeight = smallHeight + 10
    local filterY = stateY + smallHeight + 6
    local filterHeight = buttonHeight
    local wide = width >= 850
    local compact = width < SMB_MANAGER_SERVER_HISTORY_PANEL_COMPACT_WIDTH or height < SMB_MANAGER_SERVER_HISTORY_PANEL_COMPACT_HEIGHT
    local footerRows = compact and height < 300 and 1 or (wide and 1 or 2)
    local footerY = height - margin - buttonHeight * footerRows - gap * (footerRows - 1)
    local listsBottom = footerY - gap
    local contentWidth = width - margin * 2
    local tabsY = filterY + filterHeight + gap
    local listsTop = compact and (tabsY + buttonHeight + gap) or (filterY + filterHeight + smallHeight + 10)
    local contentHeight = math.max(1, listsBottom - listsTop)
    local closeSize = math.max(buttonHeight, smallHeight + 10)
    local accountX = margin
    local accountY = compact and listsTop or (listsTop + smallHeight + 4)
    local accountWidth = contentWidth
    local accountHeight = 1
    local characterX = margin
    local characterY = accountY
    local characterWidth = contentWidth
    local characterHeight = 1
    local timelineX = margin
    local timelineY = accountY
    local timelineWidth = contentWidth
    local timelineHeight = 1
    local accountLabelY = listsTop
    local characterLabelY = listsTop
    local timelineLabelY = listsTop
    local filterWidth = math.floor((contentWidth - gap * 3) * 0.4)
    local filterButtonWidth = math.floor((contentWidth - gap * 3 - filterWidth) / 3)
    if compact then
        accountWidth = contentWidth
        characterWidth = contentWidth
        timelineWidth = contentWidth
        accountHeight = contentHeight
        characterHeight = contentHeight
        timelineHeight = contentHeight
        characterX = accountX
        timelineX = accountX
        characterY = accountY
        timelineY = accountY
        characterLabelY = accountLabelY
        timelineLabelY = accountLabelY
    elseif wide then
        accountWidth = math.floor((contentWidth - gap * 2) * 0.25)
        characterWidth = math.floor((contentWidth - gap * 2) * 0.33)
        timelineWidth = contentWidth - gap * 2 - accountWidth - characterWidth
        characterX = accountX + accountWidth + gap
        timelineX = characterX + characterWidth + gap
        accountHeight = contentHeight - smallHeight - 4
        characterHeight = accountHeight
        timelineHeight = accountHeight
        characterY = accountY
        timelineY = accountY
        characterLabelY = accountLabelY
        timelineLabelY = accountLabelY
    else
        local labelGap = smallHeight + 4
        local listSpace = contentHeight - labelGap * 3 - gap * 2
        accountHeight = math.max(45, math.floor(listSpace * 0.24))
        characterHeight = math.max(55, math.floor(listSpace * 0.3))
        timelineHeight = math.max(65, listSpace - accountHeight - characterHeight)
        characterLabelY = accountY + accountHeight + gap
        characterY = characterLabelY + labelGap
        timelineLabelY = characterY + characterHeight + gap
        timelineY = timelineLabelY + labelGap
    end
    smbManagerServerPlayerHistoryPanelSetControl(self.filterEntry, margin, filterY, filterWidth, filterHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.scopeFilterButton, margin + filterWidth + gap, filterY, filterButtonWidth, filterHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.statusFilterButton, margin + filterWidth + gap + filterButtonWidth + gap, filterY, filterButtonWidth, filterHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.actionFilterButton, margin + filterWidth + gap + (filterButtonWidth + gap) * 2, filterY, contentWidth - filterWidth - filterButtonWidth * 2 - gap * 3, filterHeight)
    local tabWidth = math.floor((contentWidth - gap * 2) / 3)
    smbManagerServerPlayerHistoryPanelSetControl(self.accountsTab, margin, tabsY, tabWidth, buttonHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.charactersTab, margin + tabWidth + gap, tabsY, tabWidth, buttonHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.eventsTab, margin + (tabWidth + gap) * 2, tabsY, contentWidth - tabWidth * 2 - gap * 2, buttonHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.closeButton, width - margin - closeSize, titleY, closeSize, closeSize)
    smbManagerServerPlayerHistoryPanelSetControl(self.accountList, accountX, accountY, accountWidth, accountHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.characterList, characterX, characterY, characterWidth, characterHeight)
    smbManagerServerPlayerHistoryPanelSetControl(self.timelineList, timelineX, timelineY, timelineWidth, timelineHeight)
    local buttonGap = gap
    if wide and not compact then
        local buttonWidth = math.floor((contentWidth - buttonGap * 6) / 7)
        smbManagerServerPlayerHistoryPanelSetControl(self.previousButton, margin, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.nextButton, margin + buttonWidth + buttonGap, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.olderButton, margin + (buttonWidth + buttonGap) * 2, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.returnButton, margin + (buttonWidth + buttonGap) * 3, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.periodButton, margin + (buttonWidth + buttonGap) * 4, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.exportButton, margin + (buttonWidth + buttonGap) * 5, footerY, buttonWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.refreshButton, margin + (buttonWidth + buttonGap) * 6, footerY, contentWidth - buttonWidth * 6 - buttonGap * 6, buttonHeight)
    elseif not compact then
        local navigationWidth = math.floor((contentWidth - buttonGap * 2) / 3)
        local actionY = footerY + buttonHeight + buttonGap
        local actionWidth = math.floor((contentWidth - buttonGap * 3) / 4)
        smbManagerServerPlayerHistoryPanelSetControl(self.previousButton, margin, footerY, navigationWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.nextButton, margin + navigationWidth + buttonGap, footerY, navigationWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.olderButton, margin + (navigationWidth + buttonGap) * 2, footerY, contentWidth - navigationWidth * 2 - buttonGap * 2, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.returnButton, margin, actionY, actionWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.periodButton, margin + actionWidth + buttonGap, actionY, actionWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.exportButton, margin + (actionWidth + buttonGap) * 2, actionY, actionWidth, buttonHeight)
        smbManagerServerPlayerHistoryPanelSetControl(self.refreshButton, margin + (actionWidth + buttonGap) * 3, actionY, contentWidth - actionWidth * 3 - buttonGap * 3, buttonHeight)
    else
        local compactButtonWidth = math.floor((contentWidth - buttonGap * 6) / 7)
        if footerRows == 1 then
            smbManagerServerPlayerHistoryPanelSetControl(self.previousButton, margin, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.nextButton, margin + compactButtonWidth + buttonGap, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.olderButton, margin + (compactButtonWidth + buttonGap) * 2, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.returnButton, margin + (compactButtonWidth + buttonGap) * 3, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.periodButton, margin + (compactButtonWidth + buttonGap) * 4, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.exportButton, margin + (compactButtonWidth + buttonGap) * 5, footerY, compactButtonWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.refreshButton, margin + (compactButtonWidth + buttonGap) * 6, footerY, contentWidth - compactButtonWidth * 6 - buttonGap * 6, buttonHeight)
        else
            local navigationWidth = math.floor((contentWidth - buttonGap * 2) / 3)
            local actionY = footerY + buttonHeight + buttonGap
            local actionWidth = math.floor((contentWidth - buttonGap * 3) / 4)
            smbManagerServerPlayerHistoryPanelSetControl(self.previousButton, margin, footerY, navigationWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.nextButton, margin + navigationWidth + buttonGap, footerY, navigationWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.olderButton, margin + (navigationWidth + buttonGap) * 2, footerY, contentWidth - navigationWidth * 2 - buttonGap * 2, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.returnButton, margin, actionY, actionWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.periodButton, margin + actionWidth + buttonGap, actionY, actionWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.exportButton, margin + (actionWidth + buttonGap) * 2, actionY, actionWidth, buttonHeight)
            smbManagerServerPlayerHistoryPanelSetControl(self.refreshButton, margin + (actionWidth + buttonGap) * 3, actionY, contentWidth - actionWidth * 3 - buttonGap * 3, buttonHeight)
        end
    end
    self.compactMode = compact
    smbManagerServerPlayerHistoryPanelUpdateCompactTabs(self)
    smbManagerServerPlayerHistoryPanelUpdateCompactTitles(self)
    self.smbLayout = {
        margin = margin,
        titleY = titleY,
        stateY = stateY,
        filterY = filterY,
        accountLabelX = accountX,
        accountLabelY = accountLabelY,
        characterLabelX = characterX,
        characterLabelY = characterLabelY,
        timelineLabelX = timelineX,
        timelineLabelY = timelineLabelY,
        titleWidth = contentWidth - closeSize - gap,
        footerY = footerY,
        footerRows = footerRows,
        compact = compact,
        tabsY = tabsY,
        wide = wide
    }
    self.smbLayoutKey = key
    return self.smbLayout
end

function smbManagerServerPlayerHistoryPanelAccountDraw(self, y, item, alt)
    if not item.height then
        item.height = self.itemheight
    end
    if self.selected == item.index then
        self:drawSelection(0, y, self:getWidth(), item.height - 1)
    elseif self.mouseoverselected == item.index and self:isMouseOver() and not self:isMouseOverScrollBar() then
        self:drawMouseOverHighlight(0, y, self:getWidth(), item.height - 1)
    end
    self:drawRectBorder(0, y, self:getWidth(), item.height, 0.45, 0.4, 0.4, 0.4)
    self:drawText(tostring(item.text or ""), 8, y + math.floor((item.height - self.fontHgt) / 2), 0.88, 0.88, 0.88, 1, self.font)
    return y + item.height
end

function smbManagerServerPlayerHistoryPanelCharacterDraw(self, y, item, alt)
    if not item.height then
        item.height = self.itemheight
    end
    local record = item.item or {}
    if self.selected == item.index then
        self:drawSelection(0, y, self:getWidth(), item.height - 1)
    elseif self.mouseoverselected == item.index and self:isMouseOver() and not self:isMouseOverScrollBar() then
        self:drawMouseOverHighlight(0, y, self:getWidth(), item.height - 1)
    end
    self:drawRectBorder(0, y, self:getWidth(), item.height, 0.45, 0.4, 0.4, 0.4)
    local label = tostring(record.label or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryUnnamed"))
    local detail = getText("UI_SMB_ManagerServer_HistoryCharacterDetail", smbManagerServerPlayerHistoryPanelStatusText(record.status), tostring(record.generation or 0), tostring(record.sessions or 0))
    self:drawText(label, 8, y + 4, 0.95, 0.8, 0.35, 1, UIFont.Small)
    self:drawText(detail, 8, y + 6 + getTextManager():getFontHeight(UIFont.Small), 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + item.height
end

function smbManagerServerPlayerHistoryPanelEventDraw(self, y, item, alt)
    if not item.height then
        item.height = self.itemheight
    end
    local event = item.item or {}
    if self.selected == item.index then
        self:drawSelection(0, y, self:getWidth(), item.height - 1)
    elseif self.mouseoverselected == item.index and self:isMouseOver() and not self:isMouseOverScrollBar() then
        self:drawMouseOverHighlight(0, y, self:getWidth(), item.height - 1)
    end
    self:drawRectBorder(0, y, self:getWidth(), item.height, 0.45, 0.4, 0.4, 0.4)
    local session = event.sessionId and (" [" .. smbManagerServerPlayerHistoryPanelSuffix(event.sessionId) .. "]") or ""
    local title = "#" .. tostring(event.sequence or 0) .. session .. "  " .. smbManagerServerPlayerHistoryPanelActionText(event.action)
    if event.metric then title=getText("UI_SMB_ManagerServer_Stats_"..event.metric) end
    local value = event.detail or event.reason
    if event.action == "character_died" and event.authorityQuality == "causal_candidate" then
        value = getText("UI_SMB_ManagerServer_HistoryPvpCandidate", event.actorLabel or event.actorCharacterRef or "?", event.weapon or "?")
    elseif event.action == "character_died" and event.deathCause then
        local killer = smbManagerServerPlayerHistoryPanelCharacterLabel(SMBManagerServerPlayerHistoryPanel.instance, event.deathKillerCharacterRef)
        value = getText("UI_SMB_ManagerServer_HistoryDeathCause", smbManagerServerPlayerHistoryPanelDetailText(event.deathCause), killer or event.deathWeapon or "")
    elseif event.action == "character_death" and event.cause then
        local killer = smbManagerServerPlayerHistoryPanelCharacterLabel(SMBManagerServerPlayerHistoryPanel.instance, event.actorCharacterRef)
        value = getText("UI_SMB_ManagerServer_HistoryDeathCause", smbManagerServerPlayerHistoryPanelDetailText(event.cause), killer or event.weapon or "")
    end
    value = value and value ~= "" and smbManagerServerPlayerHistoryPanelDetailText(value) or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryNoReason")
    local detail = getText("UI_SMB_ManagerServer_HistoryEventDetail", smbManagerServerPlayerHistoryPanelScopeText(event.scope), smbManagerServerPlayerHistoryPanelRelationText(event.relation), value)
    if event.metric then
        detail=tostring(event.value)
        if event.metric=="metres" or event.metric=="vehicleMetres" or event.metric=="weightGrams" then
            detail=string.format("%.2f",tonumber(event.value)/1000)
        elseif event.metric=="realSeconds" then
            detail=string.format("%.2f",tonumber(event.value)/3600)
        end
    end
    self:drawText(title, 8, y + 4, 0.95, 0.8, 0.35, 1, UIFont.Small)
    self:drawText(detail, 8, y + 6 + getTextManager():getFontHeight(UIFont.Small), 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + item.height
end

function smbManagerServerPlayerHistoryPanelCharacterLabel(panel, ref)
    if not ref or type(panel) ~= "table" then
        return nil
    end
    for _, record in ipairs(panel.characterRecords or {}) do
        if record.characterRef == ref then
            return tostring(record.label or "") .. " [" .. smbManagerServerPlayerHistoryPanelSuffix(ref) .. "]"
        end
    end
    return nil
end

function smbManagerServerPlayerHistoryPanelAccountLabel(panel, ref)
    if not ref then
        return nil
    end
    local suffix = smbManagerServerPlayerHistoryPanelSuffix(ref)
    if type(panel) == "table" then
        for _, record in ipairs(panel.characterRecords or {}) do
            if record.accountRef == ref then
                return tostring(record.accountLabel or record.label or "") .. " [" .. suffix .. "]"
            end
        end
    end
    return suffix
end

function smbManagerServerPlayerHistoryPanelEventEvidence(event, panel)
    if type(event) ~= "table" then
        return nil
    end
    local parts = {}
    local function add(label, value)
        if value ~= nil and tostring(value) ~= "" then
            local clean = string.gsub(tostring(value), "[<>%c]", " ")
            parts[#parts + 1] = getText("UI_SMB_ManagerServer_Evidence_" .. label) .. ": " .. clean
        end
    end
    local function subject(ref)
        if not ref then return nil end
        for _, record in ipairs(panel and panel.characterRecords or {}) do
            if record.characterRef == ref then return record.label .. " [" .. smbManagerServerPlayerHistoryPanelSuffix(ref) .. "]" end
        end
        return ref
    end
    local timestamp = tonumber(event.timestampUtc or event.timestampMs)
    local localDate, utcDate = nil, nil
    if timestamp and os and type(os.date) == "function" then
        local ok, value = pcall(os.date, "!%Y-%m-%d %H:%M:%S", timestamp / 1000)
        if ok then utcDate = value end
        if type(smbManagerLocalUtcOffsetMs) == "function" then
            local read, offset = pcall(smbManagerLocalUtcOffsetMs, timestamp)
            if read and type(offset) == "number" and offset == offset and offset ~= 0 then
                local shifted, value2 = pcall(os.date, "!%Y-%m-%d %H:%M:%S", (timestamp + offset) / 1000)
                if shifted then localDate = value2 end
            end
        end
    end
    if localDate then
        add("time", localDate)
        add("timeUtc", utcDate)
    else
        add("timeUtc", utcDate or timestamp)
    end
    add("event", tostring(event.sessionId or "") .. ":" .. tostring(event.sequence or ""))
    add("result", event.result)
    add("outcome", event.outcome or event.reason)
    local function yesNo(value)
        if value == nil then return nil end
        return getText(value == true and "UI_SMB_ManagerServer_Evidence_Yes" or "UI_SMB_ManagerServer_Evidence_No")
    end
    local function joined(...)
        local out = {}
        local args = {...}
        for index = 1, 4 do
            local item = args[index]
            if item ~= nil and tostring(item) ~= "" then out[#out + 1] = tostring(item) end
        end
        return #out > 0 and table.concat(out, " ") or nil
    end
    local ledgerActor = event.actorLabel or subject(event.actorCharacterRef or event.actorLoginRef)
    if ledgerActor == nil and event.actorAccountRef then ledgerActor = smbManagerServerPlayerHistoryPanelAccountLabel(panel, event.actorAccountRef) end
    add("actor", ledgerActor)
    add("target", event.targetLabel or subject(event.targetCharacterRef or event.targetLoginRef or event.characterRef))
    if event.targetAccountRef and (event.baseKind or event.inSafehouse ~= nil or event.actorAllowed ~= nil or event.tier) then
        add("baseOwner", event.targetLabel or smbManagerServerPlayerHistoryPanelAccountLabel(panel, event.targetAccountRef))
    end
    if event.actorAllowed ~= nil then
        add("role", getText(event.actorAllowed == false and "UI_SMB_ManagerServer_Evidence_RoleOutsider" or "UI_SMB_ManagerServer_Evidence_RoleMember"))
    end
    add("baseKind", event.baseKind)
    add("tier", event.tier)
    add("items", joined(event.itemCount, event.itemTypesText and ("(" .. event.itemTypesText .. ")") or nil))
    add("taken", event.takenCount)
    add("put", event.putCount)
    add("rejected", event.rejectedCount)
    add("container", joined(event.containerType, event.containerPositionText))
    add("topContainers", event.topContainersText)
    add("vehicle", joined(event.script, event.vehicleSqlId and ("#" .. tostring(event.vehicleSqlId)) or nil))
    add("key", yesNo(event.actorHasKey))
    add("lock", (event.lockedBefore ~= nil or event.lockedAfter ~= nil) and (tostring(event.lockedBefore) .. " > " .. tostring(event.lockedAfter)) or nil)
    add("hits", event.hitCount)
    add("guardRule", event.rule and smbManagerServerPlayerHistoryPanelDetailText(event.rule) or nil)
    add(event.category == "guard" and "guardCommand" or "adminCommand", joined(event.module, event.command))
    add("commandArgs", event.commandArgs)
    add("actorSource", event.actorSource)
    add("attribution", event.actorAttribution)
    add("power", event.power)
    add("cause", joined(event.cause and smbManagerServerPlayerHistoryPanelDetailText(event.cause) or nil, event.causeQuality and ("[" .. tostring(event.causeQuality) .. "]") or nil))
    add("cause", event.deathCause and smbManagerServerPlayerHistoryPanelDetailText(event.deathCause) or nil)
    add("fireIncident", event.incidentId)
    add("tilesBurned", event.tilesBurned)
    add("fromOutside", yesNo(event.spreadFromOutside))
    local probableActor = event.probableActorCharacterRef and subject(event.probableActorCharacterRef)
        or smbManagerServerPlayerHistoryPanelAccountLabel(panel, event.probableActorAccountRef)
    add("probableCause", joined(event.probableCauseKind, probableActor and ("- " .. probableActor) or nil))
    add("nearby", event.nearbyPlayersText)
    add("appliance", joined(event.applianceType, event.activatedAfter ~= nil and getText(event.activatedAfter == true and "UI_SMB_ManagerServer_Evidence_On" or "UI_SMB_ManagerServer_Evidence_Off") or nil, event.via))
    add("item", event.itemType or event.runtimeItemId)
    add("action", event.transactionAction or event.vehicleAction or event.worldAction)
    add("location", event.positionX and (tostring(event.positionX) .. "," .. tostring(event.positionY) .. "," .. tostring(event.positionZ)) or nil)
    add("source", event.sourceContainerLocator)
    add("destination", event.destinationContainerLocator)
    add("before", event.previousHours or event.beforeValue or event.targetBefore)
    add("after", event.observedHours or event.afterValue or event.targetAfter)
    add("weapon", event.weapon)
    add("origin", event.fireOrigin)
    add("nearFire", event.objectsAtIgnition)
    add("damage", event.observedDamage)
    add("quality", event.authorityQuality)
    add("correlation", event.correlationId)
    add("hit", event.sourceAuditSequence)
    add("death", event.combatSequence and (tostring(event.combatSessionId) .. ":" .. tostring(event.combatSequence)))
    add("delta", event.correlationDeltaMs)
    add("detail", event.detail or event.reason)
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, " <LINE> ")
end

function smbManagerServerPlayerHistoryPanelTrim(value)
    local text = tostring(value or "")
    text = string.gsub(text, "^%s+", "")
    return string.gsub(text, "%s+$", "")
end

function smbManagerServerPlayerHistoryPanelFilterText(self)
    if not self.filterEntry or not self.filterEntry.getText then
        return ""
    end
    return string.lower(smbManagerServerPlayerHistoryPanelTrim(self.filterEntry:getText()))
end

function smbManagerServerPlayerHistoryPanelCharacterMatches(self, record)
    if type(record) ~= "table" then
        return false
    end
    if self.statusFilter ~= "all" and record.status ~= self.statusFilter then
        return false
    end
    local query = smbManagerServerPlayerHistoryPanelFilterText(self)
    if query == "" then
        return true
    end
    local haystack = table.concat({
        tostring(record.label or ""),
        tostring(record.accountLabel or ""),
        tostring(record.characterRef or ""),
        tostring(record.accountRef or ""),
        tostring(record.loginRef or ""),
        tostring(record.status or ""),
        smbManagerServerPlayerHistoryPanelStatusText(record.status)
    }, " ")
    return string.find(string.lower(haystack), query, 1, true) ~= nil
end

function smbManagerServerPlayerHistoryPanelEventMatches(self, event)
    return type(event) == "table" and (self.actionFilter == "all" or event.action == self.actionFilter)
end

function smbManagerServerPlayerHistoryPanelCycle(current, values)
    for index, value in ipairs(values) do
        if value == current then
            return values[index % #values + 1]
        end
    end
    return values[1]
end

function smbManagerServerPlayerHistoryPanelUpdateFilterTitles(self)
    local allText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryFilterAll")
    local statusText = self.statusFilter == "all" and allText or smbManagerServerPlayerHistoryPanelStatusText(self.statusFilter)
    local actionText = self.actionFilter == "all" and allText or smbManagerServerPlayerHistoryPanelActionText(self.actionFilter)
    local scopeText = smbManagerServerPlayerHistoryPanelScopeText(self.eventScope)
    self.scopeFilterButton:setTitle(scopeText)
    self.statusFilterButton:setTitle(getText("UI_SMB_ManagerServer_HistoryStatusFilter", statusText))
    self.actionFilterButton:setTitle(getText("UI_SMB_ManagerServer_HistoryActionFilter", actionText))
    self.scopeFilterButton.tooltip = getText("UI_SMB_ManagerServer_HistoryScopeFilter", scopeText)
    self.statusFilterButton.tooltip = getText("UI_SMB_ManagerServer_HistoryStatusFilter", statusText)
    self.actionFilterButton.tooltip = getText("UI_SMB_ManagerServer_HistoryActionFilter", actionText)
end

function smbManagerServerPlayerHistoryPanelFilterState(self, count, events)
    local allText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryFilterAll")
    if events == true then
        local actionText = self.actionFilter == "all" and allText or smbManagerServerPlayerHistoryPanelActionText(self.actionFilter)
        return getText("UI_SMB_ManagerServer_HistoryEventFilterState", actionText, tostring(count or 0))
    end
    local statusText = self.statusFilter == "all" and allText or smbManagerServerPlayerHistoryPanelStatusText(self.statusFilter)
    return getText("UI_SMB_ManagerServer_HistoryCharacterFilterState", statusText, tostring(count or 0))
end

function smbManagerServerPlayerHistoryPanelValidAccountRef(ref)
    if type(ref) ~= "string" then
        return false
    end
    if type(SMBManagerServerPlayerIdentity) == "table" and type(SMBManagerServerPlayerIdentity.smbValidRef) == "function" then
        return SMBManagerServerPlayerIdentity.smbValidRef(ref, "acct") == true
    end
    return #ref == 37 and string.match(ref, "^acct_[0-9A-F]+$") ~= nil
end

function smbManagerServerPlayerHistoryPanelSelectedAccount(self)
    if not self.selectedAccountKey then
        return nil
    end
    for _, account in ipairs(self.accountOrder or {}) do
        if account.key == self.selectedAccountKey then
            return account
        end
    end
    return nil
end

function smbManagerServerPlayerHistoryPanelSubject(self)
    if self.eventScope == "account" then
        local account = smbManagerServerPlayerHistoryPanelSelectedAccount(self)
        local ref = account and account.accountRef or nil
        if smbManagerServerPlayerHistoryPanelValidAccountRef(ref) then
            return "account", ref
        end
        return nil, nil
    end
    local characterRef = self.selectedCharacter and self.selectedCharacter.characterRef or nil
    if characterRef then
        return "character", characterRef
    end
    return nil, nil
end

function smbManagerServerPlayerHistoryPanelPeriodStart(self)
    local span = SMB_MANAGER_SERVER_HISTORY_PERIOD_MS[self.exportPeriod]
    if not span or type(getTimestampMs) ~= "function" then
        return nil
    end
    local ok, now = pcall(getTimestampMs)
    now = tonumber(ok and now or nil)
    if not now then
        return nil
    end
    return math.max(0, math.floor(now) - span)
end

function smbManagerServerPlayerHistoryPanelUpdateExportTitle(self)
    if not self.exportButton then
        return
    end
    local short = self.compactMode == true and self:getWidth() < 500
    if self.exportCursor then
        self.exportButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryExportMoreShort" or "UI_SMB_ManagerServer_HistoryExportMore"))
    else
        self.exportButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryExportShort" or "UI_SMB_ManagerServer_HistoryExport"))
    end
    if self.periodButton then
        local periodText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryPeriod_" .. tostring(self.exportPeriod or "all"))
        self.periodButton:setTitle(short and periodText or getText("UI_SMB_ManagerServer_HistoryPeriodButton", periodText))
        self.periodButton.tooltip = getText("UI_SMB_ManagerServer_HistoryPeriodTooltip", periodText)
    end
end

function smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
    self.exportCursor = nil
    self.lastExport = nil
    if self.exportButton then
        self.exportButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportTooltip")
    end
    smbManagerServerPlayerHistoryPanelUpdateExportTitle(self)
end

function smbManagerServerPlayerHistoryPanelUpdateCompactTitles(self)
    local short = self.compactMode == true and self:getWidth() < 500
    self.previousButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryPreviousShort" or "UI_SMB_ManagerServer_HistoryPrevious"))
    self.nextButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryNextShort" or "UI_SMB_ManagerServer_HistoryNext"))
    self.olderButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryOlderShort" or "UI_SMB_ManagerServer_HistoryOlder"))
    smbManagerServerPlayerHistoryPanelUpdateExportTitle(self)
    self.refreshButton:setTitle(smbManagerServerPlayerHistoryPanelText(short and "UI_SMB_ManagerServer_HistoryRefreshShort" or "UI_SMB_ManagerServer_Refresh"))
    self.previousButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryPrevious")
    self.nextButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryNext")
    self.olderButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryOlder")
    self.refreshButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Refresh")
    if not self.lastExport then
        self.exportButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportTooltip")
    end
end

function smbManagerServerPlayerHistoryPanelSafeExportFile(value)
    if type(value) ~= "string" or #value > 320 then
        return nil
    end
    local material = string.match(value, "^SMB_ManagerServer/Audit/exports/subject%-character%-%x+%-%d+%-%d+%-%d+%.json$") ~= nil
        or string.match(value, "^SMB_ManagerServer/Audit/exports/subject%-account%-%x+%-%d+%-%d+%-%d+%.json$") ~= nil
    local lifecycle = string.match(value, "^SMB_ManagerServer/PlayerHistory/server_[0-9A-F]+/world_[0-9A-F]+/exports/character%-[0-9A-F]+%-[0-9]+%-[0-9]+%-[0-9]+%-[0-9A-F]+%.json$") ~= nil
    if not material and not lifecycle then
        return nil
    end
    return value
end

function smbManagerServerPlayerHistoryPanelSafeExportTextFile(value)
    if type(value) ~= "string" or #value > 320 then
        return nil
    end
    if string.match(value, "^SMB_ManagerServer/Audit/exports/subject%-character%-%x+%-%d+%-%d+%-%d+%.txt$") == nil
        and string.match(value, "^SMB_ManagerServer/Audit/exports/subject%-account%-%x+%-%d+%-%d+%-%d+%.txt$") == nil then
        return nil
    end
    return value
end

function smbManagerServerPlayerHistoryPanelFilteredCharacterCount(self)
    local count = 0
    for _, record in ipairs(self.characterRecords or {}) do
        if smbManagerServerPlayerHistoryPanelCharacterMatches(self, record) then
            count = count + 1
        end
    end
    return count
end

function smbManagerServerPlayerHistoryPanelRebuildTimeline(self)
    self.timelineList:clear()
    local count = 0
    for _, event in ipairs(self.timelineEvents or {}) do
        if smbManagerServerPlayerHistoryPanelEventMatches(self, event) then
            local row = self.timelineList:addItem(smbManagerServerPlayerHistoryPanelActionText(event.action), event, smbManagerServerPlayerHistoryPanelEventEvidence(event, self))
            row.height = getTextManager():getFontHeight(UIFont.Small) * 2 + 12
            count = count + 1
        end
    end
    self.timelineList.selected = -1
    self.filteredEventCount = count
end

function smbManagerServerPlayerHistoryPanelAccountKey(record)
    return tostring(record.accountRef or "") .. "|" .. tostring(record.loginRef or "")
end

function smbManagerServerPlayerHistoryPanelFillCharacters(self, accountKey, preservedCharacterRef)
    self.characterList:clear()
    self.timelineList:clear()
    self.selectedCharacter = nil
    self.timelineCursor = nil
    self.timelineHasMore = false
    local records = self.charactersByAccount[accountKey] or {}
    for index, record in ipairs(records) do
        local row = self.characterList:addItem(tostring(record.label or ""), record)
        row.height = getTextManager():getFontHeight(UIFont.Small) * 2 + 12
        if record.characterRef == preservedCharacterRef then
            self.characterList.selected = index
            self.selectedCharacter = record
        end
    end
    if not self.selectedCharacter then
        self.characterList.selected = -1
        self.timelineEvents = {}
        if preservedCharacterRef then
            self.expectedRequestId = nil
            self.pendingMode = nil
        end
        self.stateText = #records > 0 and smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistorySelectCharacter") or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEmptyCharacters")
    else
        smbManagerServerPlayerHistoryPanelRebuildTimeline(self)
    end
end

function smbManagerServerPlayerHistoryPanelRebuildAccounts(self)
    local preservedAccountKey = self.selectedAccountKey
    local preservedCharacterRef = self.selectedCharacter and self.selectedCharacter.characterRef or nil
    self.accountList:clear()
    self.characterList:clear()
    self.charactersByAccount = {}
    self.accountOrder = {}
    for _, record in ipairs(self.characterRecords or {}) do
        if smbManagerServerPlayerHistoryPanelCharacterMatches(self, record) then
            local key = smbManagerServerPlayerHistoryPanelAccountKey(record)
            if not self.charactersByAccount[key] then
                self.charactersByAccount[key] = {}
                table.insert(self.accountOrder, {key = key, accountRef = record.accountRef, loginRef = record.loginRef, accountLabel = record.accountLabel})
            end
            table.insert(self.charactersByAccount[key], record)
        end
    end
    local preservedAccountIndex = nil
    for index, account in ipairs(self.accountOrder) do
        local count = #(self.charactersByAccount[account.key] or {})
        local text = getText("UI_SMB_ManagerServer_HistoryAccountRow", smbManagerServerPlayerHistoryPanelSuffix(account.accountRef), smbManagerServerPlayerHistoryPanelSuffix(account.loginRef), tostring(count))
        if type(account.accountLabel) == "string" and account.accountLabel ~= "" then
            text = getText("UI_SMB_ManagerServer_HistoryAccountRowNamed", account.accountLabel, smbManagerServerPlayerHistoryPanelSuffix(account.accountRef), smbManagerServerPlayerHistoryPanelSuffix(account.loginRef), tostring(count))
        end
        self.accountList:addItem(text, account)
        if account.key == preservedAccountKey then
            preservedAccountIndex = index
        end
    end
    if preservedAccountIndex then
        self.accountList.selected = preservedAccountIndex
        self.selectedAccountKey = preservedAccountKey
        smbManagerServerPlayerHistoryPanelFillCharacters(self, preservedAccountKey, preservedCharacterRef)
        if preservedCharacterRef and not self.selectedCharacter then
            smbManagerServerPlayerHistoryPanelSetCompactPage(self, "characters")
        end
    else
        self.accountList.selected = -1
        self.selectedAccountKey = nil
        self.selectedCharacter = nil
        self.timelineEvents = {}
        self.timelineList:clear()
        if preservedCharacterRef then
            self.expectedRequestId = nil
            self.pendingMode = nil
        end
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "accounts")
    end
end

function smbManagerServerPlayerHistoryPanelSelectAccount(self, account)
    if self.pendingMode ~= nil or type(account) ~= "table" or not account.key then
        return
    end
    self.expectedRequestId = nil
    self.expectedCharacterRef = nil
    self.pendingMode = nil
    smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
    self.selectedAccountKey = account.key
    self.timelineEvents = {}
    smbManagerServerPlayerHistoryPanelFillCharacters(self, account.key)
    if self.eventScope == "account" then
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "events")
        smbManagerServerPlayerHistoryPanelRequestTimeline(self, nil)
        return
    end
    smbManagerServerPlayerHistoryPanelSetCompactPage(self, "characters")
end

function smbManagerServerPlayerHistoryPanelSelectPendingAccount(self)
    local ref = self.pendingAccountRef
    if not ref then
        return false
    end
    self.pendingAccountRef = nil
    for index, account in ipairs(self.accountOrder or {}) do
        if account.accountRef == ref then
            self.accountList.selected = index
            smbManagerServerPlayerHistoryPanelSelectAccount(self, account)
            return true
        end
    end
    return false
end

function smbManagerServerPlayerHistoryPanelOpenAccount(accountRef)
    if not smbManagerServerPlayerHistoryPanelValidAccountRef(accountRef) then
        return nil
    end
    local existing = SMBManagerServerPlayerHistoryPanel.instance
    local panel = smbManagerServerPlayerHistoryPanelOpen()
    if not panel then
        return nil
    end
    panel.eventScope = "account"
    panel.actionFilter = "all"
    panel.timelineCursor = nil
    panel.timelineHasMore = false
    panel.timelineEvents = {}
    panel.timelineList:clear()
    smbManagerServerPlayerHistoryPanelUpdateFilterTitles(panel)
    smbManagerServerPlayerHistoryPanelResetExportReceipt(panel)
    panel.pendingAccountRef = accountRef
    if existing and panel.pendingMode == nil then
        smbManagerServerPlayerHistoryPanelRebuildAccounts(panel)
        if not smbManagerServerPlayerHistoryPanelSelectPendingAccount(panel) then
            panel.pendingAccountRef = accountRef
            smbManagerServerPlayerHistoryPanelRequestCharacters(panel, 0)
        end
    end
    return panel
end

function smbManagerServerPlayerHistoryPanelSelectEvent(self, event)
    if type(event) ~= "table" then
        return
    end
    self.selectedEvent = event
    smbManagerServerPlayerHistoryPanelUpdateReturn(self)
end

function smbManagerServerPlayerHistoryPanelOnEventSelected(self, item)
    local panel = SMBManagerServerPlayerHistoryPanel.instance
    if panel then
        smbManagerServerPlayerHistoryPanelSelectEvent(panel, item)
    end
end

function smbManagerServerPlayerHistoryPanelReturnable(self)
    local event = self.selectedEvent
    if type(event) ~= "table" or self.eventScope ~= "material" then
        return nil
    end
    if event.itemTypeQuality ~= "full" or type(event.itemFullType) ~= "string" or event.itemFullType == "" then
        return nil
    end
    local subject = self.selectedCharacter and self.selectedCharacter.characterRef or nil
    local sequence = tonumber(event.sequence)
    local sessionId = type(event.sessionId) == "string" and event.sessionId or nil
    if type(subject) ~= "string" or not sequence or not sessionId then
        return nil
    end
    return {subjectRef = subject, sequence = sequence, sessionId = sessionId, itemFullType = event.itemFullType}
end

function smbManagerServerPlayerHistoryPanelUpdateReturn(self)
    if not self.returnButton then
        return
    end
    local candidate = smbManagerServerPlayerHistoryPanelReturnable(self)
    self.returnButton.enable = candidate ~= nil and self.pendingMode == nil and self.pendingReturn == nil
    self.returnButton.tooltip = candidate ~= nil and candidate.itemFullType
        or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReturnUnavailable")
end

function smbManagerServerPlayerHistoryPanelRequestReturn(self)
    local candidate = smbManagerServerPlayerHistoryPanelReturnable(self)
    if candidate == nil or self.pendingReturn ~= nil then
        return false
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestPlayerAction) ~= "function" then
        return false
    end
    local requestId = SMBManagerServer.smbRequestPlayerAction("return_item", nil,
        {originSubjectRef = candidate.subjectRef, originSequence = candidate.sequence, originSessionId = candidate.sessionId})
    if type(requestId) ~= "string" then
        return false
    end
    self.pendingReturn = requestId
    self.returnState = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerPlayerHistoryPanelUpdateReturn(self)
    return true
end

function smbManagerServerPlayerHistoryPanelOnActionGrant(payload)
    local panel = SMBManagerServerPlayerHistoryPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    if panel.pendingReturn == nil or payload.requestId ~= panel.pendingReturn then
        return
    end
    panel.pendingReturn = nil
    if payload.outcome == "completed" then
        panel.returnState = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReturnSent")
    else
        panel.returnState = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReturnFailed")
            .. " " .. tostring(payload.reason or payload.outcome or "unknown")
    end
    smbManagerServerPlayerHistoryPanelUpdateReturn(panel)
end

function smbManagerServerPlayerHistoryPanelOnActionRefused(requestId, reason)
    local panel = SMBManagerServerPlayerHistoryPanel.instance
    if not panel or panel.pendingReturn == nil or requestId ~= panel.pendingReturn then
        return
    end
    panel.pendingReturn = nil
    panel.returnState = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReturnRefused") .. " " .. tostring(reason)
    smbManagerServerPlayerHistoryPanelUpdateReturn(panel)
end

function smbManagerServerPlayerHistoryPanelOnFilterTextChange(entry)
    local panel = entry and entry.smbHistoryPanel or nil
    if not panel then
        return
    end
    smbManagerServerPlayerHistoryPanelRebuildAccounts(panel)
    smbManagerServerPlayerHistoryPanelResetExportReceipt(panel)
    panel.stateText = smbManagerServerPlayerHistoryPanelFilterState(panel, smbManagerServerPlayerHistoryPanelFilteredCharacterCount(panel), false)
end

function smbManagerServerPlayerHistoryPanelRequestTimeline(self, cursor)
    if self.eventScope == "account" then
        local _, accountRef = smbManagerServerPlayerHistoryPanelSubject(self)
        if not accountRef then
            self.timelineEvents = {}
            self.timelineList:clear()
            self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEmptyTimeline")
            return false
        end
        local requestedAccount, accountReason = SMBManagerServer.smbRequestAudit("subject", {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE, cursor = cursor, subjectKind = "account", subjectRef = accountRef, subjectRelation = "any", fromUtcMs = smbManagerServerPlayerHistoryPanelPeriodStart(self)})
        if not requestedAccount then
            print("SMB Manager Server: history request rejected reason=" .. tostring(accountReason or "request_unavailable"))
            self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryRequestFailed")
            return false
        end
        local pendingAccount = SMBManagerServer.smbGetAudit()
        self.expectedRequestId = pendingAccount and pendingAccount.requestId or nil
        self.expectedCharacterRef = nil
        self.expectedSubjectKind = "account"
        self.expectedSubjectRef = accountRef
        self.pendingMode = "subject"
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
        return true
    end
    if not self.selectedCharacter or not self.selectedCharacter.characterRef then
        return false
    end
    self.expectedSubjectKind = nil
    self.expectedSubjectRef = nil
    local material = self.eventScope == "material"
    if self.eventScope=="stats" then
        if not SMBManagerServer.smbRequestPlayerHistory("stats",{characterRef=self.selectedCharacter.characterRef}) then
            self.stateText=smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryRequestFailed");return false
        end
        self.expectedRequestId=SMBManagerServer.smbGetPlayerHistory().requestId
        self.expectedCharacterRef=self.selectedCharacter.characterRef
        self.pendingMode="stats"
        self.stateText=smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
        return true
    end
    local options = material
        and {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE, cursor = cursor, subjectKind = "character", subjectRef = self.selectedCharacter.characterRef, subjectRelation = "any", fromUtcMs = smbManagerServerPlayerHistoryPanelPeriodStart(self)}
        or {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE, cursor = cursor, characterRef = self.selectedCharacter.characterRef}
    local requested, reason
    if material then
        requested, reason = SMBManagerServer.smbRequestAudit("subject", options)
    else
        requested, reason = SMBManagerServer.smbRequestPlayerHistory("timeline", options)
    end
    if not requested then
        print("SMB Manager Server: history request rejected reason=" .. tostring(reason or "request_unavailable"))
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryRequestFailed")
        return false
    end
    local pending = material and SMBManagerServer.smbGetAudit() or SMBManagerServer.smbGetPlayerHistory()
    self.expectedRequestId = pending and pending.requestId or nil
    self.expectedCharacterRef = self.selectedCharacter.characterRef
    self.pendingMode = material and "subject" or "timeline"
    self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
    return true
end

function smbManagerServerPlayerHistoryPanelRequestExport(self)
    if self.eventScope=="stats" then return false end
    local ledger = smbManagerServerPlayerHistoryPanelLedgerScope(self)
    local subjectKind, subjectRef = smbManagerServerPlayerHistoryPanelSubject(self)
    if ledger and self.eventScope == "account" and not subjectRef then
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEmptyTimeline")
        return false
    end
    if self.pendingMode ~= nil or not self.selectedCharacter and self.eventScope ~= "account" or not subjectRef then
        return false
    end
    local canExport = ledger
        and type(SMBManagerServer.smbCanExportAudit) == "function" and SMBManagerServer.smbCanExportAudit()
        or not ledger and type(SMBManagerServer.smbCanExportPlayerHistory) == "function" and SMBManagerServer.smbCanExportPlayerHistory()
    if not canExport then
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportDenied")
        return false
    end
    local options = ledger
        and {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_MATERIAL_EXPORT_LIMIT, cursor = self.exportCursor, subjectKind = subjectKind, subjectRef = subjectRef, subjectRelation = "any", fromUtcMs = smbManagerServerPlayerHistoryPanelPeriodStart(self)}
        or {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_LIFECYCLE_EXPORT_LIMIT, characterRef = self.selectedCharacter.characterRef}
    local requested
    if ledger then
        requested = SMBManagerServer.smbRequestAudit("subject_export", options)
    else
        requested = SMBManagerServer.smbRequestPlayerHistory("export", options)
    end
    if not requested then
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryRequestFailed")
        return false
    end
    local pending = ledger and SMBManagerServer.smbGetAudit() or SMBManagerServer.smbGetPlayerHistory()
    self.expectedRequestId = pending and pending.requestId or nil
    self.expectedCharacterRef = subjectKind == "character" and subjectRef or nil
    self.expectedSubjectKind = ledger and subjectKind or nil
    self.expectedSubjectRef = ledger and subjectRef or nil
    self.pendingMode = ledger and "subject_export" or "export"
    self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
    return true
end

function smbManagerServerPlayerHistoryPanelSelectCharacter(self, record)
    if self.pendingMode ~= nil or type(record) ~= "table" or not record.characterRef then
        return
    end
    if self.selectedCharacter and self.selectedCharacter.characterRef == record.characterRef
        and type(self.timelineEvents) == "table" and #self.timelineEvents > 0 then
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "events")
        return
    end
    self.expectedRequestId = nil
    self.expectedCharacterRef = nil
    self.pendingMode = nil
    smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
    self.selectedCharacter = record
    self.timelineCursor = nil
    self.timelineHasMore = false
    self.timelineEvents = {}
    self.timelineList:clear()
    smbManagerServerPlayerHistoryPanelSetCompactPage(self, "events")
    smbManagerServerPlayerHistoryPanelRequestTimeline(self, nil)
end

function smbManagerServerPlayerHistoryPanelRequestCharacters(self, offset)
    local value = math.max(0, math.floor(tonumber(offset) or 0))
    local cursor = value > 0 and ("offset:" .. tostring(value)) or nil
    if not SMBManagerServer.smbRequestPlayerHistory("characters", {limit = SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE, cursor = cursor}) then
        self.stateText = SMBManagerServer.smbCanReadPlayerHistory() and smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryRequestFailed") or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_NotAuthorized")
        return false
    end
    local pending = SMBManagerServer.smbGetPlayerHistory()
    self.expectedRequestId = pending and pending.requestId or nil
    self.pendingMode = "characters"
    self.characterOffset = value
    self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
    return true
end

function smbManagerServerPlayerHistoryPanelApplyCharacters(self, payload)
    smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
    self.selectedAccountKey = nil
    self.selectedCharacter = nil
    self.timelineEvents = {}
    self.characterRecords = type(payload.characters) == "table" and payload.characters or {}
    self.characterHasMore = payload.hasMore == true and payload.nextCursor ~= nil
    self.characterNextCursor = payload.nextCursor
    smbManagerServerPlayerHistoryPanelRebuildAccounts(self)
    smbManagerServerPlayerHistoryPanelSetCompactPage(self, "accounts")
    self.stateText = #self.accountOrder > 0 and smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistorySelectAccount") or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEmpty")
    smbManagerServerPlayerHistoryPanelSelectPendingAccount(self)
end

function smbManagerServerPlayerHistoryPanelApplyTimeline(self, payload)
    self.timelineEvents = type(payload.events) == "table" and payload.events or {}
    if self.eventScope == "lifecycle" then
        for index = 1, #self.timelineEvents do
            local event = self.timelineEvents[index]
            if type(event) == "table" then
                event.scope = event.scope or "lifecycle"
                event.relation = event.relation or "target"
            end
        end
    end
    smbManagerServerPlayerHistoryPanelRebuildTimeline(self)
    self.timelineHasMore = payload.hasMore == true and payload.nextCursor ~= nil
    self.timelineCursor = payload.nextCursor
    smbManagerServerPlayerHistoryPanelSetCompactPage(self, "events")
    if payload.scanTruncated == true then
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryPartial")
    else
        self.stateText = self.filteredEventCount > 0 and smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReady") or smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEmptyTimeline")
    end
end

function smbManagerServerPlayerHistoryPanelApplyExport(self, payload)
    local exportFile = smbManagerServerPlayerHistoryPanelSafeExportFile(payload.exportFile)
    local count = tonumber(payload.count)
    local receiptSequence = tonumber(payload.receiptSequence)
    local firstSequence = tonumber(payload.firstSequence)
    local lastSequence = tonumber(payload.lastSequence)
    local material = payload.mode == "subject_export"
    local expectedHashLength = material and 8 or 32
    local exportLimit = material and SMB_MANAGER_SERVER_HISTORY_PANEL_MATERIAL_EXPORT_LIMIT or SMB_MANAGER_SERVER_HISTORY_PANEL_LIFECYCLE_EXPORT_LIMIT
    local hashValid = type(payload.contentHash) == "string" and #payload.contentHash == expectedHashLength and string.match(payload.contentHash, "^[0-9A-F]+$") ~= nil
    local countValid = count and count == math.floor(count) and count >= 0 and count <= exportLimit
    local receiptValid = receiptSequence and receiptSequence == math.floor(receiptSequence) and receiptSequence >= 1
    local sequenceValid = count == 0 or (firstSequence and lastSequence and firstSequence == math.floor(firstSequence) and lastSequence == math.floor(lastSequence) and firstSequence >= 1 and firstSequence <= lastSequence)
    local expectedKind = self.expectedSubjectKind or "character"
    local expectedRef = self.expectedSubjectRef or self.expectedCharacterRef
    local identityValid = material
        and payload.subjectKind == expectedKind and payload.subjectRef == expectedRef and payload.subjectRelation == "any"
        or not material and payload.characterRef == self.expectedCharacterRef
    if not identityValid or not exportFile or not hashValid or not countValid or not receiptValid or not sequenceValid then
        self.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportMismatch")
        return
    end
    self.lastExport = payload
    self.lastExport.exportFile = exportFile
    local textFile = material and smbManagerServerPlayerHistoryPanelSafeExportTextFile(payload.exportTextFile) or nil
    self.lastExport.exportTextFile = textFile
    self.exportButton.tooltip = textFile and (exportFile .. " <LINE> " .. textFile) or exportFile
    self.exportCursor = nil
    if material and payload.hasMore == true and type(payload.nextCursor) == "string" and string.match(payload.nextCursor, "^before:%d+:[%w]+:%d+$") then
        self.exportCursor = payload.nextCursor
    end
    smbManagerServerPlayerHistoryPanelUpdateExportTitle(self)
    self.stateText = getText("UI_SMB_ManagerServer_HistoryExportReady", tostring(payload.count or 0), smbManagerServerPlayerHistoryPanelSuffix(payload.contentHash))
    if material then
        self.stateText = getText("UI_SMB_ManagerServer_HistoryExportSaved", tostring(payload.count or 0), string.match(exportFile, "([^/]+)$") or exportFile)
            .. (self.exportCursor and (" " .. smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportHasMore")) or "")
    end
end

function smbManagerServerPlayerHistoryPanelDriftNames(payload)
    local named = {}
    for _, key in ipairs({"missingMods", "missingWorkshopItems"}) do
        local rows = type(payload) == "table" and payload[key] or nil
        if type(rows) == "table" then
            for _, name in ipairs(rows) do
                if type(name) == "string" and name ~= "" and #named < 6 then
                    named[#named + 1] = name
                end
            end
        end
    end
    if #named < 1 then
        return ""
    end
    return " " .. getText("UI_SMB_ManagerServer_HistoryModsetDriftNames", table.concat(named, ", "))
end

function smbManagerServerPlayerHistoryPanelStatsText(payload)
    local first = type(payload) == "table" and type(payload.events) == "table" and payload.events[1] or nil
    if type(first) ~= "table" then
        return getText("UI_SMB_ManagerServer_StatsNotMeasured")
    end
    local since = tostring(first.sinceUtc or "?")
    if type(os) == "table" and type(os.date) == "function" and type(first.sinceUtc) == "number" then
        local reached, text = pcall(os.date, "%Y-%m-%d", math.floor(first.sinceUtc / 1000))
        if reached and type(text) == "string" then
            since = text
        end
    end
    return getText("UI_SMB_ManagerServer_StatsMeasured", since, tostring(math.floor((tonumber(first.ageMs) or 0) / 1000)))
end

function smbManagerServerPlayerHistoryPanelOnResponse(payload)
    local panel = SMBManagerServerPlayerHistoryPanel.instance
    if not panel or type(payload) ~= "table" or payload.requestId ~= panel.expectedRequestId or payload.mode ~= panel.pendingMode then
        return
    end
    if payload.ok==true and (payload.mode == "timeline" or payload.mode == "stats") and payload.characterRef ~= panel.expectedCharacterRef then
        return
    end
    if payload.ok == true and payload.mode == "subject" and (payload.subjectKind ~= (panel.expectedSubjectKind or "character") or payload.subjectRef ~= (panel.expectedSubjectRef or panel.expectedCharacterRef) or payload.subjectRelation ~= "any") then
        return
    end
    panel.expectedRequestId = nil
    panel.pendingMode = nil
    if payload.ok ~= true then
        if payload.reason == "capability_denied" then
            panel.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_NotAuthorized")
        elseif payload.reason == "stats_not_measured_yet" then
            panel.stateText = getText("UI_SMB_ManagerServer_StatsNotMeasured")
        elseif payload.reason == "modset_drift" or payload.reason == "workshop_unverified" then
            panel.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryModsetDrift")
                .. smbManagerServerPlayerHistoryPanelDriftNames(payload)
        else
            panel.stateText = getText("UI_SMB_ManagerServer_HistoryFailureReason", tostring(payload.reason or "unknown"))
        end
        panel.expectedCharacterRef = nil
        panel.expectedSubjectKind = nil
        panel.expectedSubjectRef = nil
        return
    end
    if payload.mode == "characters" then
        smbManagerServerPlayerHistoryPanelApplyCharacters(panel, payload)
    elseif (payload.mode == "timeline" or payload.mode == "subject" or payload.mode == "stats") and (panel.selectedCharacter or payload.mode == "subject" and payload.subjectKind == "account") then
        smbManagerServerPlayerHistoryPanelApplyTimeline(panel, payload)
        if payload.mode=="stats" then panel.stateText=smbManagerServerPlayerHistoryPanelStatsText(payload) end
    elseif payload.mode == "export" or payload.mode == "subject_export" then
        smbManagerServerPlayerHistoryPanelApplyExport(panel, payload)
    end
    panel.expectedCharacterRef = nil
    panel.expectedSubjectKind = nil
    panel.expectedSubjectRef = nil
end

function smbManagerServerPanelOnPlayerHistory(payload)
    smbManagerServerPlayerHistoryPanelOnResponse(payload)
end

function smbManagerServerPlayerHistoryPanelOnAudit(payload)
    smbManagerServerPlayerHistoryPanelOnResponse(payload)
end

function smbManagerServerPlayerHistoryPanelOnClick(self, button)
    if not button then
        return
    end
    local filter = button.internal
    if ISContextMenu and ISContextMenu.get and not button.smbFilterChoice
        and (filter == "HISTORY_SCOPE_FILTER" or filter == "HISTORY_STATUS_FILTER" or filter == "HISTORY_ACTION_FILTER") then
        if self.pendingMode ~= nil then return end
        local values = filter == "HISTORY_SCOPE_FILTER" and SMB_MANAGER_SERVER_HISTORY_SCOPE_VALUES
            or filter == "HISTORY_STATUS_FILTER" and SMB_MANAGER_SERVER_HISTORY_STATUS_FILTERS
            or smbManagerServerPlayerHistoryPanelActionFilters(self)
        self:setAlwaysOnTop(false)
        local menu = ISContextMenu.get(0, self:getAbsoluteX() + button:getX(), self:getAbsoluteY() + button:getBottom())
        for _, value in ipairs(values) do
            local label = value == "all" and smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryFilterAll")
                or filter == "HISTORY_SCOPE_FILTER" and smbManagerServerPlayerHistoryPanelScopeText(value)
                or filter == "HISTORY_STATUS_FILTER" and smbManagerServerPlayerHistoryPanelStatusText(value)
                or smbManagerServerPlayerHistoryPanelActionText(value)
            menu:addOption(label, self, function(panel, selected)
                smbManagerServerPlayerHistoryPanelOnClick(panel, {internal=filter, smbFilterChoice=selected})
            end, value)
        end
        menu:setAlwaysOnTop(true)
        menu:bringToTop()
        return
    end
    if button.internal == "HISTORY_CLOSE" then
        self:close()
    elseif button.internal == "HISTORY_ACCOUNTS_TAB" then
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "accounts")
    elseif button.internal == "HISTORY_CHARACTERS_TAB" then
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "characters")
    elseif button.internal == "HISTORY_EVENTS_TAB" then
        smbManagerServerPlayerHistoryPanelSetCompactPage(self, "events")
    elseif button.internal == "HISTORY_STATUS_FILTER" then
        self.statusFilter = button.smbFilterChoice or smbManagerServerPlayerHistoryPanelCycle(self.statusFilter, SMB_MANAGER_SERVER_HISTORY_STATUS_FILTERS)
        smbManagerServerPlayerHistoryPanelUpdateFilterTitles(self)
        smbManagerServerPlayerHistoryPanelRebuildAccounts(self)
        smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
        self.stateText = smbManagerServerPlayerHistoryPanelFilterState(self, smbManagerServerPlayerHistoryPanelFilteredCharacterCount(self), false)
    elseif button.internal == "HISTORY_SCOPE_FILTER" then
        if self.pendingMode ~= nil then
            return
        end
        self.eventScope = button.smbFilterChoice or smbManagerServerPlayerHistoryPanelCycle(self.eventScope, SMB_MANAGER_SERVER_HISTORY_SCOPE_VALUES)
        if self.eventScope=="stats" then self.statusFilter="all" end
        smbManagerServerPlayerHistoryPanelRebuildAccounts(self)
        self.actionFilter = "all"
        self.timelineCursor = nil
        self.timelineHasMore = false
        self.timelineEvents = {}
        self.timelineList:clear()
        smbManagerServerPlayerHistoryPanelUpdateFilterTitles(self)
        smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
        if self.selectedCharacter or self.eventScope == "account" and smbManagerServerPlayerHistoryPanelSelectedAccount(self) then
            smbManagerServerPlayerHistoryPanelRequestTimeline(self, nil)
        end
    elseif button.internal == "HISTORY_PERIOD" then
        if self.pendingMode ~= nil then
            return
        end
        self.exportPeriod = smbManagerServerPlayerHistoryPanelCycle(self.exportPeriod, SMB_MANAGER_SERVER_HISTORY_PERIOD_VALUES)
        smbManagerServerPlayerHistoryPanelResetExportReceipt(self)
        if self.pendingMode == nil and smbManagerServerPlayerHistoryPanelLedgerScope(self)
            and (self.selectedCharacter or self.eventScope == "account" and smbManagerServerPlayerHistoryPanelSelectedAccount(self)) then
            self.timelineCursor = nil
            self.timelineHasMore = false
            self.timelineEvents = {}
            self.timelineList:clear()
            smbManagerServerPlayerHistoryPanelRequestTimeline(self, nil)
        end
    elseif button.internal == "HISTORY_ACTION_FILTER" then
        self.actionFilter = button.smbFilterChoice or smbManagerServerPlayerHistoryPanelCycle(self.actionFilter, smbManagerServerPlayerHistoryPanelActionFilters(self))
        smbManagerServerPlayerHistoryPanelUpdateFilterTitles(self)
        smbManagerServerPlayerHistoryPanelRebuildTimeline(self)
        self.stateText = smbManagerServerPlayerHistoryPanelFilterState(self, self.filteredEventCount or 0, true)
    elseif self.pendingMode ~= nil then
        return
    elseif button.internal == "HISTORY_REFRESH" then
        if self.eventScope=="stats" and self.selectedCharacter then smbManagerServerPlayerHistoryPanelRequestTimeline(self,nil);return end
        smbManagerServerPlayerHistoryPanelRequestCharacters(self, 0)
    elseif button.internal == "HISTORY_PREVIOUS" then
        smbManagerServerPlayerHistoryPanelRequestCharacters(self, math.max(0, self.characterOffset - SMB_MANAGER_SERVER_HISTORY_PANEL_PAGE_SIZE))
    elseif button.internal == "HISTORY_NEXT" and self.characterHasMore then
        local offset = tonumber(string.match(tostring(self.characterNextCursor or ""), "^offset:(%d+)$"))
        if offset then
            smbManagerServerPlayerHistoryPanelRequestCharacters(self, offset)
        end
    elseif button.internal == "HISTORY_OLDER" and self.timelineHasMore then
        smbManagerServerPlayerHistoryPanelRequestTimeline(self, self.timelineCursor)
    elseif button.internal == "HISTORY_RETURN" then
        smbManagerServerPlayerHistoryPanelRequestReturn(self)
    elseif button.internal == "HISTORY_EXPORT" then
        smbManagerServerPlayerHistoryPanelRequestExport(self)
    end
end

function smbManagerServerPlayerHistoryPanelPrerender(self)
    ISPanel.prerender(self)
    local layout = smbManagerServerPlayerHistoryPanelLayout(self, false)
    self:drawText(smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryTitle"), layout.margin, layout.titleY, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(tostring(self.stateText or ""), layout.margin, layout.stateY, 0.72, 0.82, 0.72, 1, UIFont.Small)
    if not layout.compact then
        self:drawText(smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryAccounts"), layout.accountLabelX, layout.accountLabelY, 1, 0.8, 0.35, 1, UIFont.Small)
        self:drawText(smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryCharacters"), layout.characterLabelX, layout.characterLabelY, 1, 0.8, 0.35, 1, UIFont.Small)
        self:drawText(smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEvents"), layout.timelineLabelX, layout.timelineLabelY, 1, 0.8, 0.35, 1, UIFont.Small)
    end
    self.previousButton.enable = self.characterOffset > 0 and self.pendingMode == nil
    self.nextButton.enable = self.characterHasMore == true and self.pendingMode == nil
    self.olderButton.enable = self.timelineHasMore == true and self.pendingMode == nil
    local ledger = smbManagerServerPlayerHistoryPanelLedgerScope(self)
    local canExport = ledger
        and type(SMBManagerServer.smbCanExportAudit) == "function" and SMBManagerServer.smbCanExportAudit()
        or not ledger and type(SMBManagerServer.smbCanExportPlayerHistory) == "function" and SMBManagerServer.smbCanExportPlayerHistory()
    local hasSubject = self.selectedCharacter ~= nil
    if self.eventScope == "account" then
        local _, accountSubject = smbManagerServerPlayerHistoryPanelSubject(self)
        hasSubject = accountSubject ~= nil
    end
    self.exportButton.enable = self.eventScope~="stats" and hasSubject and self.pendingMode == nil and canExport == true
    self.periodButton.enable = ledger and self.pendingMode == nil
    self.refreshButton.enable = self.pendingMode == nil
end

function smbManagerServerPlayerHistoryPanelFitViewport(self, force)
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerPlayerHistoryPanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerPlayerHistoryPanelLayout(self, true)
    return true
end

function smbManagerServerPlayerHistoryPanelInitialise(self)
    ISPanel.initialise(self)
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    self.filterEntry = ISTextEntryBox:new("", 0, 0, 100, smallHeight + 10)
    self.filterEntry.font = UIFont.Small
    self.filterEntry.smbHistoryPanel = self
    self.filterEntry.onTextChange = smbManagerServerPlayerHistoryPanelOnFilterTextChange
    self.filterEntry:setPlaceholderText(smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryFilterPlaceholder"))
    self.filterEntry:initialise()
    self.filterEntry:instantiate()
    if self.filterEntry.setClearButton then
        self.filterEntry:setClearButton(true)
    end
    self:addChild(self.filterEntry)
    self.scopeFilterButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerPlayerHistoryPanelOnClick)
    self.scopeFilterButton.internal = "HISTORY_SCOPE_FILTER"
    self.scopeFilterButton:initialise()
    self.scopeFilterButton:instantiate()
    self:addChild(self.scopeFilterButton)
    self.statusFilterButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerPlayerHistoryPanelOnClick)
    self.statusFilterButton.internal = "HISTORY_STATUS_FILTER"
    self.statusFilterButton:initialise()
    self.statusFilterButton:instantiate()
    self:addChild(self.statusFilterButton)
    self.actionFilterButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerPlayerHistoryPanelOnClick)
    self.actionFilterButton.internal = "HISTORY_ACTION_FILTER"
    self.actionFilterButton:initialise()
    self.actionFilterButton:instantiate()
    self:addChild(self.actionFilterButton)
    self.accountsTab = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryAccountsShort"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.accountsTab.internal = "HISTORY_ACCOUNTS_TAB"
    self.accountsTab:initialise()
    self.accountsTab:instantiate()
    self:addChild(self.accountsTab)
    self.charactersTab = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryCharactersShort"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.charactersTab.internal = "HISTORY_CHARACTERS_TAB"
    self.charactersTab:initialise()
    self.charactersTab:instantiate()
    self:addChild(self.charactersTab)
    self.eventsTab = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryEventsShort"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.eventsTab.internal = "HISTORY_EVENTS_TAB"
    self.eventsTab:initialise()
    self.eventsTab:instantiate()
    self:addChild(self.eventsTab)
    self.accountList = ISScrollingListBox:new(0, 0, 100, 100)
    self.accountList:initialise()
    self.accountList:instantiate()
    self.accountList.font = UIFont.Small
    self.accountList.fontHgt = smallHeight
    self.accountList.itemheight = smallHeight + 12
    self.accountList.doDrawItem = smbManagerServerPlayerHistoryPanelAccountDraw
    self.accountList:setOnMouseDownFunction(self, smbManagerServerPlayerHistoryPanelSelectAccount)
    self:addChild(self.accountList)
    self.characterList = ISScrollingListBox:new(0, 0, 100, 100)
    self.characterList:initialise()
    self.characterList:instantiate()
    self.characterList.font = UIFont.Small
    self.characterList.fontHgt = smallHeight
    self.characterList.itemheight = smallHeight * 2 + 12
    self.characterList.doDrawItem = smbManagerServerPlayerHistoryPanelCharacterDraw
    self.characterList:setOnMouseDownFunction(self, smbManagerServerPlayerHistoryPanelSelectCharacter)
    self:addChild(self.characterList)
    self.timelineList = ISScrollingListBox:new(0, 0, 100, 100)
    self.timelineList:initialise()
    self.timelineList:instantiate()
    self.timelineList.font = UIFont.Small
    self.timelineList.fontHgt = smallHeight
    self.timelineList.itemheight = smallHeight * 2 + 12
    self.timelineList.doDrawItem = smbManagerServerPlayerHistoryPanelEventDraw
    self.timelineList.onmousedown = smbManagerServerPlayerHistoryPanelOnEventSelected
    self:addChild(self.timelineList)
    self.closeButton = ISButton:new(0, 0, 30, 30, "X", self, smbManagerServerPlayerHistoryPanelOnClick)
    self.closeButton.internal = "HISTORY_CLOSE"
    self.closeButton:initialise()
    self.closeButton:instantiate()
    self.closeButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Close")
    self:addChild(self.closeButton)
    self.previousButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryPrevious"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.previousButton.internal = "HISTORY_PREVIOUS"
    self.previousButton:initialise()
    self.previousButton:instantiate()
    self:addChild(self.previousButton)
    self.nextButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryNext"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.nextButton.internal = "HISTORY_NEXT"
    self.nextButton:initialise()
    self.nextButton:instantiate()
    self:addChild(self.nextButton)
    self.olderButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryOlder"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.olderButton.internal = "HISTORY_OLDER"
    self.olderButton:initialise()
    self.olderButton:instantiate()
    self:addChild(self.olderButton)
    self.returnButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryReturn"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.returnButton.internal = "HISTORY_RETURN"
    self.returnButton:initialise()
    self.returnButton.enable = false
    self:addChild(self.returnButton)
    self.periodButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerPlayerHistoryPanelOnClick)
    self.periodButton.internal = "HISTORY_PERIOD"
    self.periodButton:initialise()
    self.periodButton:instantiate()
    self:addChild(self.periodButton)
    self.exportButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExport"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.exportButton.internal = "HISTORY_EXPORT"
    self.exportButton:initialise()
    self.exportButton:instantiate()
    self.exportButton.tooltip = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_HistoryExportTooltip")
    self:addChild(self.exportButton)
    self.refreshButton = ISButton:new(0, 0, 100, 30, smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerPlayerHistoryPanelOnClick)
    self.refreshButton.internal = "HISTORY_REFRESH"
    self.refreshButton:initialise()
    self.refreshButton:instantiate()
    self:addChild(self.refreshButton)
    smbManagerServerPlayerHistoryPanelUpdateFilterTitles(self)
    smbManagerServerPlayerHistoryPanelLayout(self, true)
end

function smbManagerServerPlayerHistoryPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerPlayerHistoryPanel.instance = nil
end

function smbManagerServerPlayerHistoryPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.charactersByAccount = {}
    panel.accountOrder = {}
    panel.characterRecords = {}
    panel.timelineEvents = {}
    panel.characterOffset = 0
    panel.characterHasMore = false
    panel.characterNextCursor = nil
    panel.timelineHasMore = false
    panel.timelineCursor = nil
    panel.selectedAccountKey = nil
    panel.selectedCharacter = nil
    panel.compactPage = "accounts"
    panel.statusFilter = "all"
    panel.actionFilter = "all"
    panel.eventScope = "lifecycle"
    panel.exportPeriod = "all"
    panel.exportCursor = nil
    panel.expectedSubjectKind = nil
    panel.expectedSubjectRef = nil
    panel.filteredEventCount = 0
    panel.expectedRequestId = nil
    panel.expectedCharacterRef = nil
    panel.pendingMode = nil
    panel.lastExport = nil
    panel.selectedEvent = nil
    panel.pendingReturn = nil
    panel.returnState = nil
    panel.stateText = smbManagerServerPlayerHistoryPanelText("UI_SMB_ManagerServer_Waiting")
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerPlayerHistoryPanel.instance = panel
    return panel
end

function smbManagerServerPlayerHistoryPanelOpen()
    if not SMBManagerServer.smbCanReadPlayerHistory() then
        return nil
    end
    if SMBManagerServerPlayerHistoryPanel.instance then
        SMBManagerServerPlayerHistoryPanel.instance:bringToTop()
        return SMBManagerServerPlayerHistoryPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerPlayerHistoryPanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerPlayerHistoryPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerPlayerHistoryPanelRequestCharacters(panel, 0)
    return panel
end

function smbManagerServerPlayerHistoryPanelOnTick()
    if SMBManagerServerPlayerHistoryPanel.instance then
        smbManagerServerPlayerHistoryPanelFitViewport(SMBManagerServerPlayerHistoryPanel.instance, false)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerPlayerHistoryPanel, "prerender", smbManagerServerPlayerHistoryPanelPrerender)
rawset(SMBManagerServerPlayerHistoryPanel, "initialise", smbManagerServerPlayerHistoryPanelInitialise)
rawset(SMBManagerServerPlayerHistoryPanel, "close", smbManagerServerPlayerHistoryPanelClose)
rawset(SMBManagerServerPlayerHistoryPanel, "new", smbManagerServerPlayerHistoryPanelNew)
Events.OnTick.Add(smbManagerServerPlayerHistoryPanelOnTick)
