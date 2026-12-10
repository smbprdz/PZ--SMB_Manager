--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISRichTextPanel"

SMBManagerServerErrorsPanel = ISPanel:derive("SMBManagerServerErrorsPanel") -- The dedicated server's own errors, for staff.
local SMB_ERRORS_PANEL_MARGIN = 16 -- Outer margin of the window.
local SMB_ERRORS_PANEL_GAP = 8 -- Gap between controls.
local SMB_ERRORS_PANEL_MAX_WIDTH = 980 -- Widest window.
local SMB_ERRORS_PANEL_MAX_HEIGHT = 760 -- Tallest window.
local SMB_ERRORS_PANEL_MAX_PAGES = 20 -- List pages fetched at most for one view.
local SMB_ERRORS_PANEL_TIMEOUT_MS = 15000 -- Time before a pending request is shown as failed.
local SMB_ERRORS_PANEL_COPIED_MS = 3000 -- Time the copied state stays on a button.
local SMB_ERRORS_PANEL_SHORT_LIMIT = 900 -- Characters that fit a Steam comment.

function smbManagerServerErrorsPanelText(key, ...)
    return getText(key, ...)
end

function smbManagerServerErrorsPanelNow()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        if ok and tonumber(value) then
            return tonumber(value)
        end
    end
    return 0
end

function smbManagerServerErrorsPanelMarkup(value, keepLines)
    local text = type(value) == "string" and value or tostring(value or "")
    local out = {}
    local newline = false
    for index = 1, #text do
        local character = string.sub(text, index, index)
        if character == "\r" or character == "\n" then
            if keepLines and not newline then
                out[#out + 1] = " <LINE> "
                newline = true
            elseif not keepLines then
                out[#out + 1] = " "
            end
        else
            if character == "<" then
                character = "("
            elseif character == ">" then
                character = ")"
            end
            out[#out + 1] = character
            newline = false
        end
    end
    return table.concat(out)
end

function smbManagerServerErrorsPanelParse(lines)
    local rows = {}
    for line in string.gmatch(lines or "", "[^\n]+") do
        local name, tokens = string.match(line, "^([^\t]+)\t(.*)$")
        if name then
            local row = {name = name}
            for item in string.gmatch(tokens, "[^|]+") do
                local key, value = string.match(item, "^(%w+)=(.*)$")
                if key then
                    row[key] = value
                end
            end
            rows[#rows + 1] = row
        end
    end
    return rows
end

function smbManagerServerErrorsPanelSend(self, payload)
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" or type(SMBManagerServer.smbNewRequestId) ~= "function" then
        return false
    end
    payload.schema = SMBManagerServer.ERRORS_SCHEMA
    payload.requestId = SMBManagerServer.smbNewRequestId()
    self.pending = {requestId = payload.requestId, mode = payload.mode, at = smbManagerServerErrorsPanelNow(), page = payload.page, kind = payload.kind}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.ERRORS_REQUEST, payload)
    return true
end

function smbManagerServerErrorsPanelRequestList(self, page)
    if page == 1 then
        self.collected = {}
    end
    self.statusKey = "UI_SMB_ManagerServer_ErrorsLoading"
    return smbManagerServerErrorsPanelSend(self, {mode = "list", page = page})
end

function smbManagerServerErrorsPanelEntries(self)
    local view = SMBManager.ErrorView
    local entries = {}
    for _, row in ipairs(view.smbFilter(self.rows, "needs")) do
        entries[#entries + 1] = {row = row}
    end
    for _, row in ipairs(view.smbFilter(self.rows, "all")) do
        if not view.smbNeedsYou(row) then
            entries[#entries + 1] = {row = row}
        end
    end
    local harmless = view.smbHarmlessGroups(self.rows)
    if #harmless > 0 then
        entries[#entries + 1] = {header = true, count = #harmless}
        if self.harmlessOpen then
            for _, row in ipairs(harmless) do
                entries[#entries + 1] = {row = row}
            end
        end
    end
    return entries
end

function smbManagerServerErrorsPanelFillList(self)
    self.list:clear()
    for _, entry in ipairs(smbManagerServerErrorsPanelEntries(self)) do
        local label
        if entry.header then
            label = smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorHarmlessSection", tostring(entry.count))
        else
            label = SMBManager.ErrorView.smbRowTitle(entry.row)
        end
        self.list:addItem(label, entry)
    end
end

function smbManagerServerErrorsPanelRowDraw(self, y, item, alt)
    local entry = item.item
    local height = self.itemheight
    if self.selected == item.index then
        self:drawRect(0, y, self:getWidth(), height - 1, 0.25, 0.7, 0.35, 0.15)
    end
    self:drawRectBorder(0, y, self:getWidth(), height, 0.3, 0.4, 0.4, 0.4)
    if entry.header then
        self:drawText((self.parent.harmlessOpen and "- " or "+ ") .. item.text, 10, y + 4, 0.75, 0.75, 0.75, 1, UIFont.Small)
        return y + height
    end
    local needs = SMBManager.ErrorView.smbNeedsYou(entry.row)
    local status = SMBManager.ErrorView.smbStatusLabel(entry.row)
    local r, g, b = 0.7, 0.7, 0.7
    if needs then
        r, g, b = 1, 0.45, 0.4
    end
    self:drawText(status, 10, y + 4, r, g, b, 1, UIFont.Small)
    self:drawText(item.text, 10, y + 4 + getTextManager():getFontHeight(UIFont.Small), 1, 1, 1, 1, UIFont.Small)
    return y + height
end

function smbManagerServerErrorsPanelTechnical(value)
    local source = type(value) == "string" and value or tostring(value or "")
    local out = {}
    local fenced = false
    local position = 1
    while position <= #source do
        local stop = string.find(source, "\n", position, true)
        local line = string.sub(source, position, (stop or (#source + 1)) - 1)
        position = (stop or #source) + 1
        line = (string.gsub(line, "\r$", ""))
        local machine = string.find(line, "^<!%-%- smb ") or string.find(line, "^|%s*%-%-%-")
            or string.find(line, "^|%s*Field%s*|%s*Value%s*|%s*$")
        if string.find(line, "^```") then
            fenced = not fenced
        elseif fenced then
            out[#out + 1] = line
        elseif not machine then
            local key, cell = string.match(line, "^|%s*(.-)%s*|%s*(.*)|%s*$")
            if key then
                out[#out + 1] = key .. ": " .. (string.gsub(cell, "%s+$", ""))
            else
                out[#out + 1] = (string.gsub(line, "^#+%s*", ""))
            end
        end
    end
    return table.concat(out, "\n")
end

function smbManagerServerErrorsPanelRich(self)
    local row = self.selectedRow
    if not row then
        return ""
    end
    local view = SMBManager.ErrorView
    local what, affect, act = view.smbSections(row, {workshop = row.workshop ~= nil and row.workshop ~= ""})
    local text = "<CENTRE> <H1> " .. smbManagerServerErrorsPanelMarkup(view.smbRowTitle(row), false) .. " <LINE> <LINE> "
    text = text .. "<LEFT> <H2> " .. smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorWhatHappened") .. " <LINE> <TEXT> "
        .. smbManagerServerErrorsPanelMarkup(what, true) .. " <LINE> <LINE> "
    text = text .. "<H2> " .. smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorQAffect") .. " <LINE> <TEXT> "
        .. smbManagerServerErrorsPanelMarkup(affect, true) .. " <LINE> <LINE> "
    text = text .. "<H2> " .. smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorQDo") .. " <LINE> <TEXT> "
        .. smbManagerServerErrorsPanelMarkup(act, true) .. " <LINE> <LINE> "
    text = text .. "<TEXT> " .. smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorCopyNote") .. " <LINE> "
    if self.technicalOpen then
        text = text .. "<LINE> <H2> " .. smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorTechnical") .. " <LINE> <TEXT> "
        local technical = self.reportText and smbManagerServerErrorsPanelTechnical(self.reportText) or smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsLoading")
        text = text .. smbManagerServerErrorsPanelMarkup(technical, true)
    end
    return text
end

function smbManagerServerErrorsPanelShowDetail(self, row)
    self.selectedRow = row
    self.reportText = nil
    self.technicalOpen = false
    self.detailMode = true
    self.detail:setText(smbManagerServerErrorsPanelRich(self))
    self.detail:paginate()
    self.detail:setYScroll(0)
    smbManagerServerErrorsPanelSend(self, {mode = "detail", name = row.name})
    smbManagerServerErrorsPanelUpdateMode(self)
end

function smbManagerServerErrorsPanelUpdateMode(self)
    local detail = self.detailMode == true
    self.list:setVisible(not detail)
    self.detail:setVisible(detail)
    self.backButton:setVisible(detail)
    self.shortButton:setVisible(detail)
    self.fullButton:setVisible(detail)
    self.technicalButton:setVisible(detail)
    self.refreshButton:setVisible(not detail)
end

function smbManagerServerErrorsPanelStatus(self)
    if self.failureReason then
        return smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsFailed", tostring(self.failureReason))
    end
    if self.pending and self.pending.mode == "list" then
        return smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsLoading")
    end
    local counts = SMBManager.ErrorView.smbCounts(self.rows)
    return smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsSummary", tostring(counts.needs), tostring(counts.harmless))
end

function smbManagerServerErrorsPanelOnResponse(module, command, payload)
    local self = SMBManagerServerErrorsPanel.instance
    if not self or module ~= SMBManagerServer.MODULE or command ~= SMBManagerServer.ERRORS_RESPONSE or type(payload) ~= "table" then
        return
    end
    if not self.pending or payload.requestId ~= self.pending.requestId then
        return
    end
    local pending = self.pending
    self.pending = nil
    if payload.ok ~= true then
        if pending.mode == "list" then
            self.failureReason = tostring(payload.reason or "unknown")
        elseif pending.mode == "detail" then
            self.reportText = smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsFailed", tostring(payload.reason or "unknown"))
        end
        return
    end
    self.failureReason = nil
    if pending.mode == "list" then
        self.session = payload.session
        self.collected = self.collected or {}
        self.collected[#self.collected + 1] = type(payload.lines) == "string" and payload.lines or ""
        local page = tonumber(payload.page) or 1
        local pages = tonumber(payload.pages) or 1
        if page < pages and page < SMB_ERRORS_PANEL_MAX_PAGES then
            smbManagerServerErrorsPanelRequestList(self, page + 1)
            return
        end
        local rows = smbManagerServerErrorsPanelParse(table.concat(self.collected, "\n"))
        self.rows = SMBManager.ErrorView.smbGroup(rows)
        smbManagerServerErrorsPanelFillList(self)
        return
    end
    if pending.mode == "detail" then
        self.reportText = type(payload.text) == "string" and payload.text or ""
        if self.technicalOpen then
            self.detail:setText(smbManagerServerErrorsPanelRich(self))
            self.detail:paginate()
        end
        return
    end
    local text = type(payload.text) == "string" and payload.text or ""
    if pending.kind == "short" then
        text = SMBManager.ErrorView.smbShortFallback(text, SMB_ERRORS_PANEL_SHORT_LIMIT)
    end
    local button = pending.kind == "short" and self.shortButton or self.fullButton
    if text ~= "" and Clipboard then
        local copied = pcall(Clipboard.setClipboard, text)
        if copied then
            button:setTitle(smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorCopied"))
            button.smbCopiedAt = smbManagerServerErrorsPanelNow()
        end
    end
end

function smbManagerServerErrorsPanelOnClick(self, button)
    if not button then
        return
    end
    local internal = button.internal
    if internal == "ERRORS_CLOSE" then
        self:close()
    elseif internal == "ERRORS_REFRESH" then
        smbManagerServerErrorsPanelRequestList(self, 1)
    elseif internal == "ERRORS_BACK" then
        self.detailMode = false
        smbManagerServerErrorsPanelUpdateMode(self)
    elseif internal == "ERRORS_TECHNICAL" then
        self.technicalOpen = not self.technicalOpen
        self.detail:setText(smbManagerServerErrorsPanelRich(self))
        self.detail:paginate()
    elseif (internal == "ERRORS_SHORT" or internal == "ERRORS_FULL") and self.selectedRow and self.session then
        smbManagerServerErrorsPanelSend(self, {mode = "copy", kind = internal == "ERRORS_SHORT" and "short" or "full",
            group = self.selectedRow.group ~= nil and self.selectedRow.group ~= "" and self.selectedRow.group or self.selectedRow.name,
            session = self.session})
    end
end

function smbManagerServerErrorsPanelOnSelect(self, entry)
    if type(entry) ~= "table" then
        return
    end
    if entry.header then
        self.harmlessOpen = not self.harmlessOpen
        smbManagerServerErrorsPanelFillList(self)
        return
    end
    smbManagerServerErrorsPanelShowDetail(self, entry.row)
end

function smbManagerServerErrorsPanelLayout(self)
    local width, height = self:getWidth(), self:getHeight()
    local small = getTextManager():getFontHeight(UIFont.Small)
    local medium = getTextManager():getFontHeight(UIFont.Medium)
    local buttonHeight = small + 10
    local top = SMB_ERRORS_PANEL_MARGIN + medium + small + SMB_ERRORS_PANEL_GAP * 2
    local bottom = height - SMB_ERRORS_PANEL_MARGIN - buttonHeight
    local content = width - SMB_ERRORS_PANEL_MARGIN * 2
    for _, control in ipairs({self.list, self.detail}) do
        control:setX(SMB_ERRORS_PANEL_MARGIN)
        control:setY(top)
        control:setWidth(content)
        control:setHeight(math.max(40, bottom - top - SMB_ERRORS_PANEL_GAP))
    end
    local buttonWidth = math.floor((content - SMB_ERRORS_PANEL_GAP * 3) / 4)
    local x = SMB_ERRORS_PANEL_MARGIN
    for _, button in ipairs({self.backButton, self.technicalButton, self.shortButton, self.fullButton}) do
        button:setX(x)
        button:setY(bottom)
        button:setWidth(buttonWidth)
        button:setHeight(buttonHeight)
        x = x + buttonWidth + SMB_ERRORS_PANEL_GAP
    end
    self.refreshButton:setX(SMB_ERRORS_PANEL_MARGIN)
    self.refreshButton:setY(bottom)
    self.refreshButton:setWidth(buttonWidth)
    self.refreshButton:setHeight(buttonHeight)
    self.closeButton:setX(width - SMB_ERRORS_PANEL_MARGIN - buttonHeight)
    self.closeButton:setY(SMB_ERRORS_PANEL_MARGIN)
    self.closeButton:setWidth(buttonHeight)
    self.closeButton:setHeight(buttonHeight)
end

function smbManagerServerErrorsPanelPrerender(self)
    ISPanel.prerender(self)
    local now = smbManagerServerErrorsPanelNow()
    if self.pending and now - self.pending.at > SMB_ERRORS_PANEL_TIMEOUT_MS then
        local mode = self.pending.mode
        self.pending = nil
        if mode == "list" then
            self.failureReason = "timeout"
        end
    end
    for _, button in ipairs({self.shortButton, self.fullButton}) do
        if button.smbCopiedAt and now - button.smbCopiedAt >= SMB_ERRORS_PANEL_COPIED_MS then
            button.smbCopiedAt = nil
            button:setTitle(button.smbTitle)
        end
    end
    local small = getTextManager():getFontHeight(UIFont.Small)
    self:drawText(smbManagerServerErrorsPanelText("UI_SMB_ManagerServer_ErrorsTitle"), SMB_ERRORS_PANEL_MARGIN, SMB_ERRORS_PANEL_MARGIN, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(smbManagerServerErrorsPanelStatus(self), SMB_ERRORS_PANEL_MARGIN,
        SMB_ERRORS_PANEL_MARGIN + getTextManager():getFontHeight(UIFont.Medium) + 4, 0.72, 0.82, 0.72, 1, UIFont.Small)
    if self.list:isVisible() and #self.list.items == 0 and not self.pending and not self.failureReason then
        self:drawText(smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorNoneNeeds"), SMB_ERRORS_PANEL_MARGIN + 8,
            self.list:getY() + 8 + small, 0.8, 0.8, 0.8, 1, UIFont.Small)
    end
end

function smbManagerServerErrorsPanelAddButton(self, internal, key)
    local button = ISButton:new(0, 0, 100, 30, smbManagerServerErrorsPanelText(key), self, smbManagerServerErrorsPanelOnClick)
    button.internal = internal
    button.smbTitle = button.title
    button:initialise()
    button:instantiate()
    button.borderColor = {r = 0.4, g = 0.4, b = 0.4, a = 1}
    self:addChild(button)
    return button
end

function smbManagerServerErrorsPanelInitialise(self)
    ISPanel.initialise(self)
    local small = getTextManager():getFontHeight(UIFont.Small)
    self.list = ISScrollingListBox:new(0, 0, 100, 100)
    self.list:initialise()
    self.list:instantiate()
    self.list.font = UIFont.Small
    self.list.itemheight = small * 2 + 12
    self.list.doDrawItem = smbManagerServerErrorsPanelRowDraw
    self.list.parent = self
    self.list:setOnMouseDownFunction(self, smbManagerServerErrorsPanelOnSelect)
    self:addChild(self.list)
    self.detail = ISRichTextPanel:new(0, 0, 100, 100)
    self.detail:initialise()
    self.detail.background = false
    self.detail.autosetheight = false
    self.detail.clip = true
    self:addChild(self.detail)
    self.detail:addScrollBars()
    self.backButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_BACK", "UI_SMB_Manager_ErrorBack")
    self.technicalButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_TECHNICAL", "UI_SMB_Manager_ErrorTechnical")
    self.shortButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_SHORT", "UI_SMB_Manager_ErrorCopy")
    self.fullButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_FULL", "UI_SMB_Manager_ErrorCopyFull")
    self.refreshButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_REFRESH", "UI_SMB_ManagerServer_Refresh")
    self.closeButton = smbManagerServerErrorsPanelAddButton(self, "ERRORS_CLOSE", "UI_SMB_ManagerServer_Close")
    self.closeButton:setTitle("X")
    self.shortButton.tooltip = smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorCopyTooltip")
    self.fullButton.tooltip = smbManagerServerErrorsPanelText("UI_SMB_Manager_ErrorCopyFullTooltip")
    smbManagerServerErrorsPanelLayout(self)
    smbManagerServerErrorsPanelUpdateMode(self)
end

function smbManagerServerErrorsPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerErrorsPanel.instance = nil
end

function smbManagerServerErrorsPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r = 0, g = 0, b = 0, a = 0.9}
    panel.borderColor = {r = 0.4, g = 0.4, b = 0.4, a = 1}
    panel.moveWithMouse = true
    panel.rows = {}
    panel.collected = {}
    panel.detailMode = false
    panel.harmlessOpen = false
    panel.technicalOpen = false
    SMBManagerServerErrorsPanel.instance = panel
    return panel
end

function smbManagerServerErrorsPanelOpen()
    if type(SMBManagerServer.smbCanReadAudit) ~= "function" or not SMBManagerServer.smbCanReadAudit()
            or type(SMBManager) ~= "table" or type(SMBManager.ErrorView) ~= "table" then
        return nil
    end
    if SMBManagerServerErrorsPanel.instance then
        SMBManagerServerErrorsPanel.instance:bringToTop()
        return SMBManagerServerErrorsPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width = math.min(SMB_ERRORS_PANEL_MAX_WIDTH, math.max(360, screenWidth - 40))
    local height = math.min(SMB_ERRORS_PANEL_MAX_HEIGHT, math.max(320, screenHeight - 40))
    local panel = SMBManagerServerErrorsPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerErrorsPanelRequestList(panel, 1)
    return panel
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerErrorsPanel, "prerender", smbManagerServerErrorsPanelPrerender)
rawset(SMBManagerServerErrorsPanel, "initialise", smbManagerServerErrorsPanelInitialise)
rawset(SMBManagerServerErrorsPanel, "close", smbManagerServerErrorsPanelClose)
rawset(SMBManagerServerErrorsPanel, "new", smbManagerServerErrorsPanelNew)
if Events and Events.OnServerCommand and Events.OnServerCommand.Add then
    Events.OnServerCommand.Add(smbManagerServerErrorsPanelOnResponse)
end
