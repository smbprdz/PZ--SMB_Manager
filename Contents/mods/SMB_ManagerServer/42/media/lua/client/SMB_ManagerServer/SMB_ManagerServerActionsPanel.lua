--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "ISUI/ISTextBox"

SMBManagerServerActionsPanel = ISPanel:derive("SMBManagerServerActionsPanel") -- Per-player operator actions over the vanilla surface.

local SMB_MANAGER_ACTIONS_MAX_WIDTH = 900 -- Maximum responsive panel width.
local SMB_MANAGER_ACTIONS_MAX_HEIGHT = 640 -- Maximum responsive panel height.
local SMB_MANAGER_ACTIONS_MARGIN = 16 -- Outer panel spacing.
local SMB_MANAGER_ACTIONS_GAP = 8 -- Gap between controls.
local SMB_MANAGER_ACTIONS_COMPACT_WIDTH = 680 -- Width breakpoint for single-pane navigation.
local SMB_MANAGER_ACTIONS_COMPACT_HEIGHT = 480 -- Height breakpoint for single-pane navigation.
local SMB_MANAGER_ACTIONS_ORDER = {"go_to", "bring", "inspect_inventory", "see_user_log", "note", "warn", "kick", "ban", "unban", "drop_powers"} -- Offered actions, least destructive first.
local SMB_MANAGER_ACTIONS_LABELS = { -- The game already names these; reuse its keys so every published language matches.
    go_to = "IGUI_UserList_Teleport",
    bring = "IGUI_UserList_TeleportToHim",
    inspect_inventory = "UI_SMB_ManagerServer_ActionsInventory",
    see_user_log = "IGUI_UserList_SeeUserLog",
    note = "UI_SMB_ManagerServer_ActionsNote",
    warn = "IGUI_UserList_AddWarningPoint",
    kick = "IGUI_UserList_Kick",
    ban = "IGUI_UserList_Ban",
    unban = "IGUI_UserList_UnBan",
    drop_powers = "UI_SMB_ManagerServer_ActionsDropPowers"
}
local SMB_MANAGER_ACTIONS_REFUSED = {"heal", "basic_needs", "mute"} -- Shown disabled with the reason, so the operator learns why instead of hunting for the button.
local SMB_MANAGER_ACTIONS_REFUSED_LABELS = {
    heal = "UI_SMB_ManagerServer_ActionsHeal",
    basic_needs = "UI_SMB_ManagerServer_ActionsBasicNeeds",
    mute = "UI_SMB_ManagerServer_ActionsMute"
}
local SMB_MANAGER_ACTIONS_REFUSED_REASONS = {
    heal = "UI_SMB_ManagerServer_ActionsNoVanilla",
    basic_needs = "UI_SMB_ManagerServer_ActionsNoVanilla",
    mute = "UI_SMB_ManagerServer_ActionsMuteLocal"
}

function smbManagerServerActionsPanelText(key)
    return getText(key)
end

function smbManagerServerActionsPanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_ACTIONS_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_ACTIONS_MARGIN * 2)
    local width = math.min(SMB_MANAGER_ACTIONS_MAX_WIDTH, availableWidth, math.max(360, math.floor(screenWidth * 0.9)))
    local height = math.min(SMB_MANAGER_ACTIONS_MAX_HEIGHT, availableHeight, math.max(320, math.floor(screenHeight * 0.94)))
    return width, height
end

function smbManagerServerActionsPanelSetControl(control, x, y, width, height)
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

function smbManagerServerActionsPanelSetPage(self, page)
    if page ~= "players" and page ~= "actions" then
        page = "players"
    end
    self.page = page
    self.smbLayoutKey = nil
end

function smbManagerServerActionsPanelLayout(self, force)
    local key = tostring(self:getWidth()) .. ":" .. tostring(self:getHeight()) .. ":" .. tostring(self.page)
    if force ~= true and self.smbLayoutKey == key then
        return self.layout
    end
    local margin = SMB_MANAGER_ACTIONS_MARGIN
    local gap = SMB_MANAGER_ACTIONS_GAP
    local width = self:getWidth()
    local height = self:getHeight()
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local labelHeight = fontHeight + 2
    local rowHeight = fontHeight + 6
    local buttonHeight = math.max(20, fontHeight + 8)
    local innerWidth = math.max(1, width - margin * 2)
    local compact = width < SMB_MANAGER_ACTIONS_COMPACT_WIDTH or height < SMB_MANAGER_ACTIONS_COMPACT_HEIGHT
    local footerY = math.max(0, height - margin - buttonHeight)
    local statusY = math.max(0, footerY - labelHeight)
    local tabsY = margin + labelHeight + gap
    local contentTop = compact and (tabsY + buttonHeight + gap) or tabsY
    local contentBottom = math.max(contentTop + 2, statusY - gap)
    local showPlayers = not compact or self.page == "players"
    local showActions = not compact or self.page == "actions"
    local leftWidth = compact and innerWidth or math.max(1, math.floor((innerWidth - gap) * 0.42))
    local rightX = compact and margin or (margin + leftWidth + gap)
    local rightWidth = compact and innerWidth or math.max(1, innerWidth - leftWidth - gap)

    local tabWidth = math.max(1, math.floor((innerWidth - gap) / 2))
    smbManagerServerActionsPanelSetControl(self.playersTab, margin, tabsY, tabWidth, buttonHeight)
    smbManagerServerActionsPanelSetControl(self.actionsTab, margin + tabWidth + gap, tabsY, math.max(1, innerWidth - tabWidth - gap), buttonHeight)
    for _, control in ipairs({self.playersTab, self.actionsTab}) do
        if control then
            control:setVisible(compact)
        end
    end

    local entryHeight = math.min(rowHeight, math.max(1, contentBottom - contentTop - 1))
    smbManagerServerActionsPanelSetControl(self.filterEntry, margin, contentTop, leftWidth, entryHeight)
    if self.filterEntry then
        self.filterEntry:setVisible(showPlayers)
    end
    local listTop = contentTop + entryHeight + gap
    smbManagerServerActionsPanelSetControl(self.playersList, margin, listTop, leftWidth, math.max(2, contentBottom - listTop))
    if self.playersList then
        self.playersList:setVisible(showPlayers)
    end

    local actionTop = contentTop + labelHeight
    local available = math.max(1, contentBottom - actionTop)
    local rows = #SMB_MANAGER_ACTIONS_ORDER + #SMB_MANAGER_ACTIONS_REFUSED
    local step = math.max(1, math.floor(available / rows))
    local slot = math.max(1, math.min(buttonHeight, step - 2))
    local index = 0
    for _, name in ipairs(SMB_MANAGER_ACTIONS_ORDER) do
        local control = self.actionButtons and self.actionButtons[name] or nil
        smbManagerServerActionsPanelSetControl(control, rightX, actionTop + step * index, rightWidth, slot)
        if control then
            control:setVisible(showActions)
        end
        index = index + 1
    end
    for _, name in ipairs(SMB_MANAGER_ACTIONS_REFUSED) do
        local control = self.actionButtons and self.actionButtons[name] or nil
        smbManagerServerActionsPanelSetControl(control, rightX, actionTop + step * index, rightWidth, slot)
        if control then
            control:setVisible(showActions)
            control:setEnable(false)
        end
        index = index + 1
    end
    self.targetLabelX = rightX
    self.targetLabelY = contentTop

    local footerWidth = math.max(1, math.floor((innerWidth - gap) / 2))
    smbManagerServerActionsPanelSetControl(self.refreshButton, margin, footerY, footerWidth, buttonHeight)
    smbManagerServerActionsPanelSetControl(self.closeButton, margin + footerWidth + gap, footerY, math.max(1, innerWidth - footerWidth - gap), buttonHeight)
    self.statusX = margin
    self.statusY = statusY

    self.layout = {margin = margin, gap = gap, compact = compact, contentTop = contentTop, contentBottom = contentBottom, leftWidth = leftWidth, rightWidth = rightWidth}
    self.smbLayoutKey = key
    smbManagerServerActionsPanelUpdateButtons(self)
    return self.layout
end

function smbManagerServerActionsPanelTrim(value)
    if type(value) ~= "string" then
        return ""
    end
    return string.gsub(value, "^%s*(.-)%s*$", "%1")
end

function smbManagerServerActionsPanelSelected(self)
    return type(self.selectedUsername) == "string" and self.selectedUsername or nil
end

function smbManagerServerActionsPanelUpdateButtons(self)
    local target = smbManagerServerActionsPanelSelected(self)
    local busy = self.pendingAction ~= nil
    for _, name in ipairs(SMB_MANAGER_ACTIONS_ORDER) do
        local control = self.actionButtons and self.actionButtons[name] or nil
        if control then
            local usable = target ~= nil and not busy
            if name == "drop_powers" then
                usable = not busy
            end
            control:setEnable(usable == true)
        end
    end
    if self.refreshButton then
        self.refreshButton:setEnable(not busy)
    end
end

function smbManagerServerActionsPanelRebuild(self)
    if not self.playersList then
        return
    end
    self.playersList:clear()
    local snapshot = type(SMBManagerServer) == "table" and type(SMBManagerServer.smbGetSnapshot) == "function"
        and SMBManagerServer.smbGetSnapshot() or nil
    local players = type(snapshot) == "table" and type(snapshot.players) == "table" and snapshot.players or {}
    local filter = string.lower(smbManagerServerActionsPanelTrim(self.filterEntry and self.filterEntry:getInternalText() or ""))
    local kept = {}
    for _, entry in ipairs(players) do
        local username = type(entry) == "table" and type(entry.username) == "string" and entry.username or nil
        if username then
            local access = type(entry.accessLevel) == "string" and entry.accessLevel or ""
            if filter == "" or string.find(string.lower(username), filter, 1, true)
                or string.find(string.lower(access), filter, 1, true) then
                self.playersList:addItem(username, entry)
                kept[#kept + 1] = username
            end
        end
    end
    local target = smbManagerServerActionsPanelSelected(self)
    if target ~= nil then
        local present = false
        for _, username in ipairs(kept) do
            if username == target then
                present = true
            end
        end
        if not present then
            self.selectedUsername = nil
        end
    end
    smbManagerServerActionsPanelUpdateButtons(self)
end

function smbManagerServerActionsPanelOnFilterTextChange(entry)
    local panel = SMBManagerServerActionsPanel.instance
    if not panel or entry ~= panel.filterEntry then
        return
    end
    smbManagerServerActionsPanelRebuild(panel)
end

function smbManagerServerActionsPanelPlayerDraw(self, y, item, alt)
    local entry = item.item
    local height = self.getItemHeight and self:getItemHeight() or 20
    self:drawRectBorder(0, y, self:getWidth(), height, 0.2, 0.4, 0.4, 0.4)
    self:drawText(type(entry) == "table" and entry.username or "", 6, y + 2, 0.85, 0.85, 0.85, 1, UIFont.Small)
    local access = type(entry) == "table" and type(entry.accessLevel) == "string" and entry.accessLevel or ""
    self:drawTextRight(access, self:getWidth() - 8, y + 2, 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + height
end

function smbManagerServerActionsPanelOnPlayerSelected(self, item)
    local panel = SMBManagerServerActionsPanel.instance
    if panel and type(item) == "table" and type(item.username) == "string" then
        panel.selectedUsername = item.username
        smbManagerServerActionsPanelUpdateButtons(panel)
    end
end

function smbManagerServerActionsPanelDispatch(dispatch, target, itemFullType, text, points)
    if dispatch == "teleport_user" then
        if type(teleportUserAction) ~= "function" then
            return false
        end
        local ok = pcall(teleportUserAction, "Teleport", target, "")
        return ok
    end
    if dispatch == "teleport_to_him" then
        if type(teleportToHimUserAction) ~= "function" then
            return false
        end
        local ok = pcall(teleportToHimUserAction, "TeleportToHim", target, "")
        return ok
    end
    if dispatch == "kick_user" or dispatch == "ban_user" or dispatch == "unban_user" then
        if type(banUnbanUserAction) ~= "function" then
            return false
        end
        local action = dispatch == "kick_user" and "Kick" or dispatch == "ban_user" and "Ban" or "UnBan"
        local ok = pcall(banUnbanUserAction, action, target, "")
        return ok
    end
    if dispatch == "see_user_log" then
        if type(requestUserlog) ~= "function" or type(ISPlayerStatsUserlogUI) ~= "table" then
            return false
        end
        local ok = pcall(function()
            requestUserlog(target)
            local modal = ISPlayerStatsUserlogUI:new(200, 200, 600, 550, nil, nil, target, {})
            modal:initialise()
            modal:addToUIManager()
        end)
        return ok
    end
    if dispatch == "manage_inventory" then
        if type(ISPlayerStatsManageInvUI) ~= "table" then
            return false
        end
        local ok = pcall(function()
            local other = type(getPlayerFromUsername) == "function" and getPlayerFromUsername(target) or nil
            local onlineId = other and other:getOnlineID() or -1
            local modal = ISPlayerStatsManageInvUI:new(100, 100, 900, 650, onlineId, target)
            modal:initialise()
            modal:addToUIManager()
        end)
        return ok
    end
    if dispatch == "add_warning_point" then
        if type(addWarningPoint) ~= "function" or type(text) ~= "string" or text == "" then
            return false
        end
        local ok = pcall(addWarningPoint, target, text, tonumber(points) or 1)
        return ok
    end
    if dispatch == "give_item" then
        if type(itemFullType) ~= "string" or itemFullType == "" or type(SendCommandToServer) ~= "function" then
            return false
        end
        local ok = pcall(SendCommandToServer, '/additem "' .. target .. '" "' .. itemFullType .. '"')
        return ok
    end
    if dispatch == "drop_powers" then
        local player = type(getPlayer) == "function" and getPlayer() or nil
        if not player then
            return false
        end
        local ok = pcall(function()
            player:setGodMod(false)
            player:setInvisible(false)
            player:setNoClip(false)
        end)
        if ok and type(sendPlayerExtraInfo) == "function" then
            pcall(sendPlayerExtraInfo, player)
        end
        return ok
    end
    return false
end

function smbManagerServerActionsPanelNeedsText(action)
    return action == "note" or action == "warn"
end

function smbManagerServerActionsPanelOnTextEntered(target, button, action)
    local panel = SMBManagerServerActionsPanel.instance
    if not panel or type(button) ~= "table" or button.internal ~= "OK" then
        return
    end
    local box = button.parent
    local text = box and box.entry and box.entry:getText() or nil
    if type(text) ~= "string" or text == "" then
        panel.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsTextEmpty")
        return
    end
    smbManagerServerActionsPanelSend(panel, action, text)
end

function smbManagerServerActionsPanelAskText(self, action)
    if type(ISTextBox) ~= "table" then
        return false
    end
    local title = smbManagerServerActionsPanelText(action == "warn"
        and "IGUI_UserList_AddWarningPoint" or "UI_SMB_ManagerServer_ActionsNote")
    local modal = ISTextBox:new(0, 0, 320, 200, title, "", self, smbManagerServerActionsPanelOnTextEntered, nil, action)
    modal:initialise()
    modal:addToUIManager()
    if type(modal.setAlwaysOnTop) == "function" then
        modal:setAlwaysOnTop(true)
    end
    return true
end

function smbManagerServerActionsPanelSend(self, action, text)
    if self.pendingAction ~= nil then
        return false
    end
    local target = smbManagerServerActionsPanelSelected(self)
    if type(target) ~= "string" then
        return false
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestPlayerAction) ~= "function" then
        return false
    end
    local extra = {text = text}
    if action == "warn" then
        extra.points = 1
    end
    local requestId = SMBManagerServer.smbRequestPlayerAction(action, target, extra)
    if type(requestId) ~= "string" then
        self.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_Unavailable")
        return false
    end
    self.pendingAction = action
    self.expectedRequestId = requestId
    self.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerActionsPanelUpdateButtons(self)
    return true
end

function smbManagerServerActionsPanelRequest(self, action)
    if self.pendingAction ~= nil then
        return false
    end
    local target = smbManagerServerActionsPanelSelected(self)
    if smbManagerServerActionsPanelNeedsText(action) then
        if type(target) ~= "string" then
            return false
        end
        return smbManagerServerActionsPanelAskText(self, action)
    end
    if action == "drop_powers" then
        target = type(getPlayer) == "function" and getPlayer() and getPlayer():getUsername() or nil
    end
    if type(target) ~= "string" then
        return false
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestPlayerAction) ~= "function" then
        return false
    end
    local requestId = SMBManagerServer.smbRequestPlayerAction(action, target)
    if type(requestId) ~= "string" then
        self.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_Unavailable")
        return false
    end
    self.pendingAction = action
    self.expectedRequestId = requestId
    self.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerActionsPanelUpdateButtons(self)
    return true
end

function smbManagerServerActionsPanelOnGrant(payload)
    local panel = SMBManagerServerActionsPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    if panel.expectedRequestId == nil or payload.requestId ~= panel.expectedRequestId then
        return
    end
    panel.expectedRequestId = nil
    panel.pendingAction = nil
    if payload.outcome ~= nil then
        panel.lastDispatch = "none"
        panel.lastDispatched = payload.outcome == "completed"
        if payload.outcome == "completed" then
            panel.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsGranted")
                .. " " .. tostring(payload.granted) .. " x " .. tostring(payload.itemFullType)
        else
            panel.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsGrantFailed")
                .. " " .. tostring(payload.granted) .. "/" .. tostring(payload.requested)
                .. " " .. tostring(payload.reason or payload.outcome)
        end
        smbManagerServerActionsPanelUpdateButtons(panel)
        return
    end
    if payload.recorded == true or payload.dispatch == "none" then
        panel.lastDispatch = "none"
        panel.lastDispatched = true
        panel.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsRecorded")
        smbManagerServerActionsPanelUpdateButtons(panel)
        return
    end
    local dispatched = smbManagerServerActionsPanelDispatch(payload.dispatch, payload.target, payload.itemFullType, payload.text, payload.points)
    panel.lastDispatch = payload.dispatch
    panel.lastDispatched = dispatched
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbSendPlayerActionLifecycle) == "function" then
        SMBManagerServer.smbSendPlayerActionLifecycle(payload.token, dispatched and "command_sent" or "dispatch_failed")
    end
    panel.stateText = smbManagerServerActionsPanelText(dispatched
        and "UI_SMB_ManagerServer_ActionsDispatched" or "UI_SMB_ManagerServer_ActionsDispatchFailed")
    smbManagerServerActionsPanelUpdateButtons(panel)
end

function smbManagerServerActionsPanelOnRefused(reason)
    local panel = SMBManagerServerActionsPanel.instance
    if not panel then
        return
    end
    panel.expectedRequestId = nil
    panel.pendingAction = nil
    panel.stateText = smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsRefused") .. " " .. tostring(reason)
    smbManagerServerActionsPanelUpdateButtons(panel)
end

function smbManagerServerActionsPanelOnClick(self, button)
    local internal = type(button) == "table" and button.internal or nil
    if internal == "ACTIONS_CLOSE" then
        self:close()
        return
    end
    if internal == "ACTIONS_REFRESH" then
        smbManagerServerActionsPanelRebuild(self)
        return
    end
    if internal == "ACTIONS_PLAYERS_TAB" then
        smbManagerServerActionsPanelSetPage(self, "players")
        smbManagerServerActionsPanelLayout(self, true)
        return
    end
    if internal == "ACTIONS_ACTIONS_TAB" then
        smbManagerServerActionsPanelSetPage(self, "actions")
        smbManagerServerActionsPanelLayout(self, true)
        return
    end
    if type(internal) == "string" and string.sub(internal, 1, 8) == "ACTIONS_" then
        smbManagerServerActionsPanelRequest(self, string.sub(internal, 9))
    end
end

function smbManagerServerActionsPanelPrerender(self)
    ISPanel.prerender(self)
    local margin = SMB_MANAGER_ACTIONS_MARGIN
    self:drawText(smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsTitle"), margin, margin, 1, 1, 1, 1, UIFont.Small)
    if self.targetLabelX then
        local target = smbManagerServerActionsPanelSelected(self)
        self:drawText(target or smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsNoSelection"),
            self.targetLabelX, self.targetLabelY, 1, 1, 1, 1, UIFont.Small)
    end
    if self.statusX and type(self.stateText) == "string" then
        self:drawText(self.stateText, self.statusX, self.statusY, 0.7, 0.7, 0.7, 1, UIFont.Small)
    end
end

function smbManagerServerActionsPanelFitViewport(self, force)
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerActionsPanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerActionsPanelLayout(self, true)
    return true
end

function smbManagerServerActionsPanelInitialise(self)
    ISPanel.initialise(self)
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local rowHeight = fontHeight + 6

    self.filterEntry = ISTextEntryBox:new("", 0, 0, 100, rowHeight)
    self.filterEntry:initialise()
    self.filterEntry:instantiate()
    self.filterEntry.onTextChange = smbManagerServerActionsPanelOnFilterTextChange
    self:addChild(self.filterEntry)

    self.playersList = ISScrollingListBox:new(0, 0, 100, 100)
    self.playersList:initialise()
    self.playersList:instantiate()
    self.playersList.itemheight = rowHeight
    self.playersList.drawBorder = true
    self.playersList.doDrawItem = smbManagerServerActionsPanelPlayerDraw
    self.playersList.onmousedown = smbManagerServerActionsPanelOnPlayerSelected
    self:addChild(self.playersList)

    self.actionButtons = {}
    for _, name in ipairs(SMB_MANAGER_ACTIONS_ORDER) do
        local button = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText(SMB_MANAGER_ACTIONS_LABELS[name]), self, smbManagerServerActionsPanelOnClick)
        button.internal = "ACTIONS_" .. name
        button:initialise()
        self.actionButtons[name] = button
        self:addChild(button)
    end
    for _, name in ipairs(SMB_MANAGER_ACTIONS_REFUSED) do
        local button = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText(SMB_MANAGER_ACTIONS_REFUSED_LABELS[name]), self, smbManagerServerActionsPanelOnClick)
        button.internal = "ACTIONS_REFUSED_" .. name
        button.tooltip = smbManagerServerActionsPanelText(SMB_MANAGER_ACTIONS_REFUSED_REASONS[name])
        button:initialise()
        button:setEnable(false)
        self.actionButtons[name] = button
        self:addChild(button)
    end

    self.playersTab = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsPlayers"), self, smbManagerServerActionsPanelOnClick)
    self.playersTab.internal = "ACTIONS_PLAYERS_TAB"
    self.playersTab:initialise()
    self:addChild(self.playersTab)

    self.actionsTab = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText("UI_SMB_ManagerServer_ActionsActions"), self, smbManagerServerActionsPanelOnClick)
    self.actionsTab.internal = "ACTIONS_ACTIONS_TAB"
    self.actionsTab:initialise()
    self:addChild(self.actionsTab)

    self.refreshButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerActionsPanelOnClick)
    self.refreshButton.internal = "ACTIONS_REFRESH"
    self.refreshButton:initialise()
    self:addChild(self.refreshButton)

    self.closeButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerActionsPanelText("UI_btn_close"), self, smbManagerServerActionsPanelOnClick)
    self.closeButton.internal = "ACTIONS_CLOSE"
    self.closeButton:initialise()
    self:addChild(self.closeButton)

    smbManagerServerActionsPanelLayout(self, true)
    smbManagerServerActionsPanelRebuild(self)
end

function smbManagerServerActionsPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerActionsPanel.instance = nil
end

function smbManagerServerActionsPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.selectedUsername = nil
    panel.pendingAction = nil
    panel.expectedRequestId = nil
    panel.lastDispatch = nil
    panel.lastDispatched = nil
    panel.page = "players"
    panel.stateText = nil
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerActionsPanel.instance = panel
    return panel
end

function smbManagerServerActionsPanelOpen()
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbCanReadPlayerHistory) ~= "function"
        or not SMBManagerServer.smbCanReadPlayerHistory() then
        return nil
    end
    if SMBManagerServerActionsPanel.instance then
        SMBManagerServerActionsPanel.instance:bringToTop()
        return SMBManagerServerActionsPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerActionsPanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerActionsPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    return panel
end

function smbManagerServerActionsPanelOnTick()
    if SMBManagerServerActionsPanel.instance then
        smbManagerServerActionsPanelFitViewport(SMBManagerServerActionsPanel.instance, false)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerActionsPanel, "prerender", smbManagerServerActionsPanelPrerender)
rawset(SMBManagerServerActionsPanel, "initialise", smbManagerServerActionsPanelInitialise)
rawset(SMBManagerServerActionsPanel, "close", smbManagerServerActionsPanelClose)
rawset(SMBManagerServerActionsPanel, "new", smbManagerServerActionsPanelNew)
Events.OnTick.Add(smbManagerServerActionsPanelOnTick)
