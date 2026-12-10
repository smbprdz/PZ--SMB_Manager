--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"

SMBManagerServerLivePanel = ISPanel:derive("SMBManagerServerLivePanel") -- Live server event feed for staff.

local SMB_MANAGER_SERVER_LIVE_MAX_WIDTH = 900 -- Maximum responsive panel width.
local SMB_MANAGER_SERVER_LIVE_MAX_HEIGHT = 700 -- Maximum responsive panel height.
local SMB_MANAGER_SERVER_LIVE_MARGIN = 16 -- Outer panel spacing.
local SMB_MANAGER_SERVER_LIVE_GAP = 8 -- Gap between controls.
local SMB_MANAGER_SERVER_LIVE_MAX_ROWS = 300 -- Rows kept on the client.
local SMB_MANAGER_SERVER_LIVE_RENEW_MS = 10000 -- Subscription renewal period.
local SMB_MANAGER_SERVER_LIVE_STALE_MS = 25000 -- Silence after which the feed reads as disconnected.
local SMB_MANAGER_SERVER_LIVE_STATUS_MS = 250 -- Status line refresh period.
local SMB_MANAGER_SERVER_LIVE_FAMILIES = {"all", "base", "items", "cheat", "admin", "death", "fire", "build", "vehicle", "session", "technical"} -- Family filter cycle.
local SMB_MANAGER_SERVER_LIVE_COLORS = {red = {r = 1, g = 0.4, b = 0.35}, amber = {r = 0.95, g = 0.8, b = 0.35}, default = {r = 0.9, g = 0.9, b = 0.9}} -- Severity colours.

function smbManagerServerLivePanelText(key)
    return getText(key)
end

function smbManagerServerLivePanelNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value then
            return math.floor(value)
        end
    end
    return 0
end

function smbManagerServerLivePanelSuffix(value)
    local text = tostring(value or "")
    if #text <= 8 then
        return text
    end
    return string.sub(text, #text - 7)
end

function smbManagerServerLivePanelActionText(action)
    if type(smbManagerServerPlayerHistoryPanelActionText) == "function" then
        return smbManagerServerPlayerHistoryPanelActionText(action)
    end
    local key = "UI_SMB_ManagerServer_HistoryAction_" .. tostring(action or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(action or "")
    end
    return text
end

function smbManagerServerLivePanelDetailText(detail)
    if type(smbManagerServerPlayerHistoryPanelDetailText) == "function" then
        return smbManagerServerPlayerHistoryPanelDetailText(detail)
    end
    local key = "UI_SMB_ManagerServer_HistoryDetail_" .. tostring(detail or "unknown")
    local text = getText(key)
    if text == key then
        return tostring(detail or "")
    end
    return text
end

function smbManagerServerLivePanelFamilyText(family)
    return getText("UI_SMB_ManagerServer_LiveFamily_" .. tostring(family or "all"))
end

function smbManagerServerLivePanelClock(timestamp)
    timestamp = tonumber(timestamp)
    if not timestamp or type(os) ~= "table" or type(os.date) ~= "function" then
        return "--:--:--"
    end
    local shifted = timestamp
    if type(smbManagerLocalUtcOffsetMs) == "function" then
        local ok, offset = pcall(smbManagerLocalUtcOffsetMs, timestamp)
        if ok and type(offset) == "number" and offset == offset then
            shifted = timestamp + offset
        end
    end
    local formatted, text = pcall(os.date, "!%H:%M:%S", shifted / 1000)
    if formatted and type(text) == "string" then
        return text
    end
    return "--:--:--"
end

function smbManagerServerLivePanelParty(label, first, second, third)
    if type(label) == "string" and label ~= "" then
        return label
    end
    local ref = first or second or third
    if ref == nil or ref == "" then
        return "-"
    end
    return smbManagerServerLivePanelSuffix(ref)
end

function smbManagerServerLivePanelPosition(event)
    if event.positionX ~= nil and event.positionY ~= nil and event.positionZ ~= nil then
        return tostring(event.positionX) .. "," .. tostring(event.positionY) .. "," .. tostring(event.positionZ)
    end
    if event.containerPositionText ~= nil and event.containerPositionText ~= "" then
        return tostring(event.containerPositionText)
    end
    return "-"
end

function smbManagerServerLivePanelDetail(event)
    if event.itemCount ~= nil and event.itemCount ~= "" then
        return getText("UI_SMB_ManagerServer_LiveItems", tostring(event.itemCount), tostring(event.itemTypesText or "-"))
    end
    if event.applianceType ~= nil and event.applianceType ~= "" then
        local state = event.activatedAfter == nil and "" or getText(event.activatedAfter == true and "UI_SMB_ManagerServer_Evidence_On" or "UI_SMB_ManagerServer_Evidence_Off")
        return tostring(event.applianceType) .. (state ~= "" and (" " .. state) or "")
    end
    if event.cause ~= nil and event.cause ~= "" then
        return smbManagerServerLivePanelDetailText(event.cause)
    end
    if event.rule ~= nil and event.rule ~= "" then
        return smbManagerServerLivePanelDetailText(event.rule)
    end
    if event.command ~= nil and event.command ~= "" then
        return tostring(event.command)
    end
    local value = event.detail or event.reason
    if value ~= nil and value ~= "" then
        return smbManagerServerLivePanelDetailText(value)
    end
    return "-"
end

function smbManagerServerLivePanelSeverity(event)
    local action = tostring(event.action or "")
    if event.category == "guard" or event.actorAllowed == false or action == "fire_started" then
        return "red"
    end
    if event.category == "moderation" or (event.category == "administration" and string.find(action, "^admin_character_") == nil) then
        return "amber"
    end
    return "default"
end

function smbManagerServerLivePanelBuildEntry(event, previous)
    local entry = previous or {}
    entry.event = event
    local title = smbManagerServerLivePanelClock(event.timestampUtc) .. "  " .. smbManagerServerLivePanelActionText(event.action)
    if event.provisional == true then
        title = getText("UI_SMB_ManagerServer_LiveRowInProgress", title)
    end
    local actor = smbManagerServerLivePanelParty(event.actorLabel, event.actorAccountRef, event.actorCharacterRef, event.actorLoginRef)
    local target = smbManagerServerLivePanelParty(event.targetLabel, event.targetAccountRef, event.targetCharacterRef, event.targetLoginRef)
    entry.title = title
    entry.detail = getText("UI_SMB_ManagerServer_LiveRowLine2", actor, target, smbManagerServerLivePanelPosition(event), smbManagerServerLivePanelDetail(event))
    entry.severity = smbManagerServerLivePanelSeverity(event)
    entry.search = string.lower(table.concat({actor, target, tostring(event.action or ""), smbManagerServerLivePanelActionText(event.action), tostring(event.actorAccountRef or ""), tostring(event.targetAccountRef or "")}, " "))
    entry.evidence = nil
    return entry
end

function smbManagerServerLivePanelEvidence(entry, panel)
    if entry.evidence == nil then
        entry.evidence = false
        if type(smbManagerServerPlayerHistoryPanelEventEvidence) == "function" then
            local ok, text = pcall(smbManagerServerPlayerHistoryPanelEventEvidence, entry.event, panel)
            if ok and type(text) == "string" then
                entry.evidence = text
            end
        end
    end
    return entry.evidence or nil
end

function smbManagerServerLivePanelTrim(value)
    local text = tostring(value or "")
    text = string.gsub(text, "^%s+", "")
    return string.gsub(text, "%s+$", "")
end

function smbManagerServerLivePanelFilterText(self)
    if not self.filterEntry or not self.filterEntry.getText then
        return ""
    end
    return string.lower(smbManagerServerLivePanelTrim(self.filterEntry:getText()))
end

function smbManagerServerLivePanelRedraw(self)
    self.list:clear()
    local query = smbManagerServerLivePanelFilterText(self)
    local rowHeight = getTextManager():getFontHeight(UIFont.Small) * 2 + 12
    local shown = 0
    for index = 1, #self.entries do
        local entry = self.entries[index]
        if query == "" or string.find(entry.search, query, 1, true) ~= nil then
            local row = self.list:addItem(entry.title, entry, smbManagerServerLivePanelEvidence(entry, self))
            row.height = rowHeight
            shown = shown + 1
        end
    end
    self.list.selected = -1
    self.shownCount = shown
    self.dirty = false
end

function smbManagerServerLivePanelRowDraw(self, y, item, alt)
    if not item.height then
        item.height = self.itemheight
    end
    local entry = item.item or {}
    if self.selected == item.index then
        self:drawSelection(0, y, self:getWidth(), item.height - 1)
    elseif self.mouseoverselected == item.index and self:isMouseOver() and not self:isMouseOverScrollBar() then
        self:drawMouseOverHighlight(0, y, self:getWidth(), item.height - 1)
    end
    self:drawRectBorder(0, y, self:getWidth(), item.height, 0.45, 0.4, 0.4, 0.4)
    local color = SMB_MANAGER_SERVER_LIVE_COLORS[entry.severity] or SMB_MANAGER_SERVER_LIVE_COLORS.default
    self:drawText(tostring(entry.title or ""), 8, y + 4, color.r, color.g, color.b, 1, UIFont.Small)
    self:drawText(tostring(entry.detail or ""), 8, y + 6 + getTextManager():getFontHeight(UIFont.Small), 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + item.height
end

function smbManagerServerLivePanelRemoveKey(self, key)
    local entry = self.provisionalEntries[key]
    self.provisionalEntries[key] = nil
    if entry == nil then
        return false
    end
    for index = 1, #self.entries do
        if self.entries[index] == entry then
            table.remove(self.entries, index)
            return true
        end
    end
    return false
end

function smbManagerServerLivePanelTrimEntries(self)
    while #self.entries > SMB_MANAGER_SERVER_LIVE_MAX_ROWS do
        local removed = table.remove(self.entries)
        if removed and removed.key ~= nil then
            self.provisionalEntries[removed.key] = nil
        end
    end
end

function smbManagerServerLivePanelOnEvents(payload)
    local panel = SMBManagerServerLivePanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    panel.lastMessageMs = smbManagerServerLivePanelNowMs()
    panel.connected = true
    panel.denied = false
    if type(payload.serverTimeUtcMs) == "number" then
        panel.serverTimeUtcMs = payload.serverTimeUtcMs
    end
    if tonumber(payload.gap) and tonumber(payload.gap) > 0 then
        panel.gapCount = panel.gapCount + math.floor(tonumber(payload.gap))
    end
    panel.catchingUp = payload.more == true
    local events = type(payload.events) == "table" and payload.events or {}
    local newest = nil
    for index = 1, #events do
        local event = events[index]
        if type(event) == "table" then
            table.insert(panel.entries, 1, smbManagerServerLivePanelBuildEntry(event, nil))
            newest = tonumber(event.timestampUtc) or newest
        end
    end
    if newest and type(payload.serverTimeUtcMs) == "number" then
        panel.delayMs = math.max(0, payload.serverTimeUtcMs - newest)
    end
    local provisional = type(payload.provisional) == "table" and payload.provisional or {}
    for index = 1, #provisional do
        local row = provisional[index]
        if type(row) == "table" and type(row.key) == "string" then
            local existing = panel.provisionalEntries[row.key]
            if existing then
                smbManagerServerLivePanelBuildEntry(row, existing)
            else
                local entry = smbManagerServerLivePanelBuildEntry(row, nil)
                entry.key = row.key
                panel.provisionalEntries[row.key] = entry
                table.insert(panel.entries, 1, entry)
            end
        end
    end
    local finished = type(payload.provisionalDone) == "table" and payload.provisionalDone or {}
    for index = 1, #finished do
        smbManagerServerLivePanelRemoveKey(panel, finished[index])
    end
    smbManagerServerLivePanelTrimEntries(panel)
    if tonumber(payload.lastSequence) then
        panel.lastSequence = tonumber(payload.lastSequence)
    end
    panel.dirty = true
end

function smbManagerServerLivePanelOnDenied(payload)
    local panel = SMBManagerServerLivePanel.instance
    if not panel then
        return
    end
    panel.denied = true
    panel.connected = false
    panel.deniedReason = type(payload) == "table" and payload.reason or nil
end

function smbManagerServerLivePanelSubscribe(self, fresh)
    local after = nil
    if fresh ~= true then
        after = self.lastSequence
    end
    local requested = SMBManagerServer.smbRequestLive(true, self.family, after)
    self.lastSubscribeMs = smbManagerServerLivePanelNowMs()
    if not requested then
        self.connected = false
    end
    return requested
end

function smbManagerServerLivePanelReset(self)
    self.entries = {}
    self.provisionalEntries = {}
    self.lastSequence = nil
    self.gapCount = 0
    self.delayMs = nil
    self.catchingUp = false
    self.dirty = true
    smbManagerServerLivePanelRedraw(self)
end

function smbManagerServerLivePanelStatusText(self, now)
    if self.denied == true then
        return getText("UI_SMB_ManagerServer_LiveDenied")
    end
    local state = nil
    if self.connected ~= true then
        return getText("UI_SMB_ManagerServer_LiveConnecting")
    elseif now - self.lastMessageMs > SMB_MANAGER_SERVER_LIVE_STALE_MS then
        return getText("UI_SMB_ManagerServer_LiveStale")
    elseif self.paused == true then
        state = getText("UI_SMB_ManagerServer_LivePaused")
    elseif self.catchingUp == true then
        state = getText("UI_SMB_ManagerServer_LiveCatchingUp")
    else
        state = getText("UI_SMB_ManagerServer_LiveConnected")
    end
    local delay = self.delayMs and string.format("%.1f", self.delayMs / 1000) or "-"
    local line = getText("UI_SMB_ManagerServer_LiveStatusLine", state, tostring(self.shownCount or 0), delay)
    if self.gapCount > 0 then
        line = line .. " | " .. getText("UI_SMB_ManagerServer_LiveGapNote", tostring(self.gapCount))
    end
    return line
end

function smbManagerServerLivePanelUpdateTitles(self)
    self.familyButton:setTitle(getText("UI_SMB_ManagerServer_LiveFilter", smbManagerServerLivePanelFamilyText(self.family)))
    self.familyButton.tooltip = getText("UI_SMB_ManagerServer_LiveFilterTooltip")
    self.pauseButton:setTitle(getText(self.paused == true and "UI_SMB_ManagerServer_LiveResume" or "UI_SMB_ManagerServer_LivePause"))
end

function smbManagerServerLivePanelOnClick(self, button)
    if not button then
        return
    end
    if button.internal == "LIVE_CLOSE" then
        self:close()
    elseif button.internal == "LIVE_FILTER" then
        local values = SMB_MANAGER_SERVER_LIVE_FAMILIES
        local nextValue = values[1]
        for index = 1, #values do
            if values[index] == self.family then
                nextValue = values[index % #values + 1]
            end
        end
        self.family = nextValue
        smbManagerServerLivePanelUpdateTitles(self)
        smbManagerServerLivePanelReset(self)
        smbManagerServerLivePanelSubscribe(self, true)
    elseif button.internal == "LIVE_PAUSE" then
        self.paused = self.paused ~= true
        smbManagerServerLivePanelUpdateTitles(self)
        if self.paused ~= true then
            smbManagerServerLivePanelRedraw(self)
        end
    elseif button.internal == "LIVE_CLEAR" then
        smbManagerServerLivePanelReset(self)
    end
end

function smbManagerServerLivePanelOnFilterTextChange(entry)
    local panel = entry and entry.smbLivePanel or nil
    if not panel then
        return
    end
    smbManagerServerLivePanelRedraw(panel)
end

function smbManagerServerLivePanelOnDoubleClick(self, entry)
    if type(entry) ~= "table" or type(entry.event) ~= "table" then
        return
    end
    local ref = entry.event.targetAccountRef or entry.event.actorAccountRef
    if ref and type(smbManagerServerPlayerHistoryPanelOpenAccount) == "function" then
        smbManagerServerPlayerHistoryPanelOpenAccount(ref)
    end
end

function smbManagerServerLivePanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_LIVE_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_LIVE_MARGIN * 2)
    local width = math.min(SMB_MANAGER_SERVER_LIVE_MAX_WIDTH, availableWidth, math.max(360, math.floor(screenWidth * 0.8)))
    local height = math.min(SMB_MANAGER_SERVER_LIVE_MAX_HEIGHT, availableHeight, math.max(360, math.floor(screenHeight * 0.9)))
    return width, height
end

function smbManagerServerLivePanelSetControl(control, x, y, width, height)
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

function smbManagerServerLivePanelLayout(self, force)
    local width = self:getWidth()
    local height = self:getHeight()
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local mediumHeight = getTextManager():getFontHeight(UIFont.Medium)
    local key = tostring(width) .. ":" .. tostring(height) .. ":" .. tostring(smallHeight) .. ":" .. tostring(mediumHeight)
    if force ~= true and self.smbLayoutKey == key and self.smbLayout then
        return self.smbLayout
    end
    local margin = math.min(SMB_MANAGER_SERVER_LIVE_MARGIN, math.max(8, math.floor(width * 0.025)))
    local gap = SMB_MANAGER_SERVER_LIVE_GAP
    local titleY = 12
    local stateY = titleY + mediumHeight + 6
    local buttonHeight = smallHeight + 10
    local controlsY = stateY + smallHeight + 6
    local contentWidth = width - margin * 2
    local closeSize = math.max(buttonHeight, smallHeight + 10)
    local usable = contentWidth - gap * 3
    local entryWidth = math.floor(usable * 0.34)
    local familyWidth = math.floor(usable * 0.26)
    local pauseWidth = math.floor(usable * 0.2)
    local clearWidth = usable - entryWidth - familyWidth - pauseWidth
    smbManagerServerLivePanelSetControl(self.filterEntry, margin, controlsY, entryWidth, buttonHeight)
    smbManagerServerLivePanelSetControl(self.familyButton, margin + entryWidth + gap, controlsY, familyWidth, buttonHeight)
    smbManagerServerLivePanelSetControl(self.pauseButton, margin + entryWidth + familyWidth + gap * 2, controlsY, pauseWidth, buttonHeight)
    smbManagerServerLivePanelSetControl(self.clearButton, margin + entryWidth + familyWidth + pauseWidth + gap * 3, controlsY, clearWidth, buttonHeight)
    local listTop = controlsY + buttonHeight + gap
    smbManagerServerLivePanelSetControl(self.list, margin, listTop, contentWidth, height - margin - listTop)
    smbManagerServerLivePanelSetControl(self.closeButton, width - margin - closeSize, titleY, closeSize, closeSize)
    self.smbLayout = {margin = margin, titleY = titleY, stateY = stateY}
    self.smbLayoutKey = key
    return self.smbLayout
end

function smbManagerServerLivePanelPrerender(self)
    ISPanel.prerender(self)
    local layout = smbManagerServerLivePanelLayout(self, false)
    local now = smbManagerServerLivePanelNowMs()
    if self.dirty == true and self.paused ~= true then
        smbManagerServerLivePanelRedraw(self)
    end
    if self.statusAtMs == nil or now - self.statusAtMs >= SMB_MANAGER_SERVER_LIVE_STATUS_MS then
        self.statusText = smbManagerServerLivePanelStatusText(self, now)
        self.statusAtMs = now
    end
    self:drawText(smbManagerServerLivePanelText("UI_SMB_ManagerServer_LiveTitle"), layout.margin, layout.titleY, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(tostring(self.statusText or ""), layout.margin, layout.stateY, 0.72, 0.82, 0.72, 1, UIFont.Small)
end

function smbManagerServerLivePanelFitViewport(self, force)
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerLivePanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerLivePanelLayout(self, true)
    return true
end

function smbManagerServerLivePanelInitialise(self)
    ISPanel.initialise(self)
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    self.filterEntry = ISTextEntryBox:new("", 0, 0, 100, smallHeight + 10)
    self.filterEntry.font = UIFont.Small
    self.filterEntry.smbLivePanel = self
    self.filterEntry.onTextChange = smbManagerServerLivePanelOnFilterTextChange
    self.filterEntry:setPlaceholderText(smbManagerServerLivePanelText("UI_SMB_ManagerServer_LivePlayerPlaceholder"))
    self.filterEntry:initialise()
    self.filterEntry:instantiate()
    if self.filterEntry.setClearButton then
        self.filterEntry:setClearButton(true)
    end
    self:addChild(self.filterEntry)
    self.familyButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerLivePanelOnClick)
    self.familyButton.internal = "LIVE_FILTER"
    self.familyButton:initialise()
    self.familyButton:instantiate()
    self:addChild(self.familyButton)
    self.pauseButton = ISButton:new(0, 0, 100, 30, "", self, smbManagerServerLivePanelOnClick)
    self.pauseButton.internal = "LIVE_PAUSE"
    self.pauseButton:initialise()
    self.pauseButton:instantiate()
    self:addChild(self.pauseButton)
    self.clearButton = ISButton:new(0, 0, 100, 30, smbManagerServerLivePanelText("UI_SMB_ManagerServer_LiveClear"), self, smbManagerServerLivePanelOnClick)
    self.clearButton.internal = "LIVE_CLEAR"
    self.clearButton:initialise()
    self.clearButton:instantiate()
    self:addChild(self.clearButton)
    self.list = ISScrollingListBox:new(0, 0, 100, 100)
    self.list:initialise()
    self.list:instantiate()
    self.list.font = UIFont.Small
    self.list.fontHgt = smallHeight
    self.list.itemheight = smallHeight * 2 + 12
    self.list.doDrawItem = smbManagerServerLivePanelRowDraw
    self.list:setOnMouseDoubleClick(self, smbManagerServerLivePanelOnDoubleClick)
    self:addChild(self.list)
    self.closeButton = ISButton:new(0, 0, 30, 30, "X", self, smbManagerServerLivePanelOnClick)
    self.closeButton.internal = "LIVE_CLOSE"
    self.closeButton:initialise()
    self.closeButton:instantiate()
    self.closeButton.tooltip = smbManagerServerLivePanelText("UI_SMB_ManagerServer_Close")
    self:addChild(self.closeButton)
    smbManagerServerLivePanelUpdateTitles(self)
    smbManagerServerLivePanelLayout(self, true)
end

function smbManagerServerLivePanelClose(self)
    if not self.denied then
        SMBManagerServer.smbRequestLive(false)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerLivePanel.instance = nil
end

function smbManagerServerLivePanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r = 0, g = 0, b = 0, a = 0.9}
    panel.borderColor = {r = 0.4, g = 0.4, b = 0.4, a = 1}
    panel.moveWithMouse = true
    panel.entries = {}
    panel.provisionalEntries = {}
    panel.family = "all"
    panel.paused = false
    panel.dirty = false
    panel.connected = false
    panel.denied = false
    panel.catchingUp = false
    panel.gapCount = 0
    panel.shownCount = 0
    panel.lastMessageMs = 0
    panel.lastSubscribeMs = 0
    panel.lastSequence = nil
    panel.delayMs = nil
    panel.statusText = ""
    panel.statusAtMs = nil
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerLivePanel.instance = panel
    return panel
end

function smbManagerServerLivePanelOpen()
    if not SMBManagerServer.smbCanReadAudit() then
        return nil
    end
    if SMBManagerServerLivePanel.instance then
        SMBManagerServerLivePanel.instance:bringToTop()
        return SMBManagerServerLivePanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerLivePanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerLivePanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerLivePanelSubscribe(panel, true)
    return panel
end

function smbManagerServerLivePanelOnTick()
    local panel = SMBManagerServerLivePanel.instance
    if not panel then
        return
    end
    smbManagerServerLivePanelFitViewport(panel, false)
    if panel.denied ~= true and smbManagerServerLivePanelNowMs() - panel.lastSubscribeMs >= SMB_MANAGER_SERVER_LIVE_RENEW_MS then
        smbManagerServerLivePanelSubscribe(panel, false)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerLivePanel, "prerender", smbManagerServerLivePanelPrerender)
rawset(SMBManagerServerLivePanel, "initialise", smbManagerServerLivePanelInitialise)
rawset(SMBManagerServerLivePanel, "close", smbManagerServerLivePanelClose)
rawset(SMBManagerServerLivePanel, "new", smbManagerServerLivePanelNew)
Events.OnTick.Add(smbManagerServerLivePanelOnTick)
