--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"

SMBManagerServerEventPanel = ISPanel:derive("SMBManagerServerEventPanel") -- Composes an authored event from the blocks the server declares.

local SMB_MANAGER_EVENT_PANEL_MAX_WIDTH = 900 -- Maximum responsive panel width.
local SMB_MANAGER_EVENT_PANEL_MAX_HEIGHT = 640 -- Maximum responsive panel height.
local SMB_MANAGER_EVENT_PANEL_MARGIN = 16 -- Outer panel spacing.
local SMB_MANAGER_EVENT_PANEL_GAP = 8 -- Gap between controls.
local SMB_MANAGER_EVENT_PANEL_COMPACT_WIDTH = 680 -- Width breakpoint for single-pane navigation.
local SMB_MANAGER_EVENT_PANEL_COMPACT_HEIGHT = 480 -- Height breakpoint for single-pane navigation.
local SMB_MANAGER_EVENT_PANEL_MAX_BLOCKS = 12 -- Mirror of the server ceiling.
local SMB_MANAGER_EVENT_PANEL_SCHEDULE_MS = 300000 -- Delay used by the schedule button.

function smbManagerServerEventPanelText(key)
    return getText(key)
end

function smbManagerServerEventPanelVocabulary()
    local snapshot = type(SMBManagerServer) == "table" and type(SMBManagerServer.smbGetSnapshot) == "function"
        and SMBManagerServer.smbGetSnapshot() or nil
    if type(snapshot) ~= "table" or type(snapshot.eventVocabulary) ~= "table" then
        return nil
    end
    return snapshot.eventVocabulary
end

function smbManagerServerEventPanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_EVENT_PANEL_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_EVENT_PANEL_MARGIN * 2)
    local width = math.min(SMB_MANAGER_EVENT_PANEL_MAX_WIDTH, availableWidth, math.max(360, math.floor(screenWidth * 0.9)))
    local height = math.min(SMB_MANAGER_EVENT_PANEL_MAX_HEIGHT, availableHeight, math.max(320, math.floor(screenHeight * 0.94)))
    return width, height
end

function smbManagerServerEventPanelSetControl(control, x, y, width, height)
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

function smbManagerServerEventPanelSetPage(self, page)
    if page ~= "kinds" and page ~= "blocks" then
        page = "kinds"
    end
    self.page = page
    self.smbLayoutKey = nil
end

function smbManagerServerEventPanelLayout(self, force)
    local key = tostring(self:getWidth()) .. ":" .. tostring(self:getHeight()) .. ":" .. tostring(self.page)
    if force ~= true and self.smbLayoutKey == key then
        return self.layout
    end
    local margin = SMB_MANAGER_EVENT_PANEL_MARGIN
    local gap = SMB_MANAGER_EVENT_PANEL_GAP
    local width = self:getWidth()
    local height = self:getHeight()
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local labelHeight = fontHeight + 2
    local rowHeight = fontHeight + 6
    local buttonHeight = math.max(20, fontHeight + 8)
    local innerWidth = math.max(1, width - margin * 2)
    local compact = width < SMB_MANAGER_EVENT_PANEL_COMPACT_WIDTH or height < SMB_MANAGER_EVENT_PANEL_COMPACT_HEIGHT
    local footerY = math.max(0, height - margin - buttonHeight)
    local statusY = math.max(0, footerY - labelHeight)
    local nameY = margin + labelHeight
    local tabsY = nameY + rowHeight + gap
    local contentTop = compact and (tabsY + buttonHeight + gap) or tabsY
    local editY = math.max(contentTop + 2, statusY - gap - buttonHeight - gap - rowHeight)
    local contentBottom = math.max(contentTop + 2, editY - gap)
    local showKinds = not compact or self.page == "kinds"
    local showBlocks = not compact or self.page == "blocks"
    local leftWidth = compact and innerWidth or math.max(1, math.floor((innerWidth - gap) * 0.42))
    local rightX = compact and margin or (margin + leftWidth + gap)
    local rightWidth = compact and innerWidth or math.max(1, innerWidth - leftWidth - gap)

    smbManagerServerEventPanelSetControl(self.nameEntry, margin, nameY, innerWidth, rowHeight)

    local tabWidth = math.max(1, math.floor((innerWidth - gap) / 2))
    smbManagerServerEventPanelSetControl(self.kindsTab, margin, tabsY, tabWidth, buttonHeight)
    smbManagerServerEventPanelSetControl(self.blocksTab, margin + tabWidth + gap, tabsY, math.max(1, innerWidth - tabWidth - gap), buttonHeight)
    for _, control in ipairs({self.kindsTab, self.blocksTab}) do
        if control then
            control:setVisible(compact)
        end
    end

    smbManagerServerEventPanelSetControl(self.kindsList, margin, contentTop, leftWidth, math.max(2, contentBottom - contentTop))
    smbManagerServerEventPanelSetControl(self.blocksList, rightX, contentTop, rightWidth, math.max(2, contentBottom - contentTop))
    if self.kindsList then
        self.kindsList:setVisible(showKinds)
    end
    if self.blocksList then
        self.blocksList:setVisible(showBlocks)
    end

    local editWidth = math.max(1, math.floor((innerWidth - gap * 3) / 4))
    smbManagerServerEventPanelSetControl(self.valueEntry, margin, editY, editWidth, rowHeight)
    smbManagerServerEventPanelSetControl(self.addButton, margin + editWidth + gap, editY, editWidth, rowHeight)
    smbManagerServerEventPanelSetControl(self.removeButton, margin + (editWidth + gap) * 2, editY, editWidth, rowHeight)
    smbManagerServerEventPanelSetControl(self.clearButton, margin + (editWidth + gap) * 3, editY, math.max(1, innerWidth - (editWidth + gap) * 3), rowHeight)

    local footerWidth = math.max(1, math.floor((innerWidth - gap * 3) / 4))
    smbManagerServerEventPanelSetControl(self.triggerButton, margin, footerY, footerWidth, buttonHeight)
    smbManagerServerEventPanelSetControl(self.scheduleButton, margin + footerWidth + gap, footerY, footerWidth, buttonHeight)
    smbManagerServerEventPanelSetControl(self.cancelButton, margin + (footerWidth + gap) * 2, footerY, footerWidth, buttonHeight)
    smbManagerServerEventPanelSetControl(self.closeButton, margin + (footerWidth + gap) * 3, footerY, math.max(1, innerWidth - (footerWidth + gap) * 3), buttonHeight)
    self.statusX = margin
    self.statusY = statusY

    self.layout = {margin = margin, gap = gap, compact = compact, contentTop = contentTop, contentBottom = contentBottom}
    self.smbLayoutKey = key
    smbManagerServerEventPanelUpdateButtons(self)
    return self.layout
end

function smbManagerServerEventPanelTrim(value)
    if type(value) ~= "string" then
        return ""
    end
    return string.gsub(value, "^%s*(.-)%s*$", "%1")
end

function smbManagerServerEventPanelSelectedKind(self)
    return type(self.selectedKind) == "string" and self.selectedKind or nil
end

function smbManagerServerEventPanelKindNeeds(self, kind)
    local vocabulary = smbManagerServerEventPanelVocabulary()
    local shape = vocabulary and vocabulary[kind] or nil
    if type(shape) ~= "table" then
        return nil
    end
    if shape.needsText == true then
        return "text"
    end
    if shape.needsSeconds == true then
        return "seconds"
    end
    if shape.needsCount == true then
        return "count"
    end
    return "none"
end

function smbManagerServerEventPanelUpdateButtons(self)
    local kind = smbManagerServerEventPanelSelectedKind(self)
    local busy = self.pendingRequest ~= nil
    local running = type(smbManagerServerEventRunnerIsRunning) == "function" and smbManagerServerEventRunnerIsRunning() == true
    if self.addButton then
        self.addButton:setEnable(kind ~= nil and #self.blocks < SMB_MANAGER_EVENT_PANEL_MAX_BLOCKS and not busy)
    end
    if self.removeButton then
        self.removeButton:setEnable(self.selectedBlock ~= nil and not busy)
    end
    if self.clearButton then
        self.clearButton:setEnable(#self.blocks > 0 and not busy)
    end
    if self.triggerButton then
        self.triggerButton:setEnable(#self.blocks > 0 and not busy and not running)
    end
    if self.scheduleButton then
        self.scheduleButton:setEnable(#self.blocks > 0 and not busy and not running)
    end
    if self.cancelButton then
        self.cancelButton:setEnable(running or self.lastToken ~= nil)
    end
end

function smbManagerServerEventPanelRebuild(self)
    if not self.kindsList or not self.blocksList then
        return
    end
    self.kindsList:clear()
    local vocabulary = smbManagerServerEventPanelVocabulary()
    if type(vocabulary) == "table" then
        local names = {}
        for kind in pairs(vocabulary) do
            names[#names + 1] = kind
        end
        table.sort(names)
        for _, kind in ipairs(names) do
            self.kindsList:addItem(kind, {kind = kind, shape = vocabulary[kind]})
        end
    end
    self.blocksList:clear()
    for index, block in ipairs(self.blocks) do
        self.blocksList:addItem(tostring(index) .. " " .. block.kind, block)
    end
    smbManagerServerEventPanelUpdateButtons(self)
end

function smbManagerServerEventPanelKindDraw(self, y, item, alt)
    local entry = item.item
    local height = self.getItemHeight and self:getItemHeight() or 20
    self:drawRectBorder(0, y, self:getWidth(), height, 0.2, 0.4, 0.4, 0.4)
    self:drawText(entry.kind, 6, y + 2, 0.85, 0.85, 0.85, 1, UIFont.Small)
    local shape = entry.shape
    local right = type(shape) == "table" and shape.affectsPlayers == true
        and smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventAffects") or ""
    self:drawTextRight(right, self:getWidth() - 8, y + 2, 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + height
end

function smbManagerServerEventPanelBlockDraw(self, y, item, alt)
    local block = item.item
    local height = self.getItemHeight and self:getItemHeight() or 20
    self:drawRectBorder(0, y, self:getWidth(), height, 0.2, 0.4, 0.4, 0.4)
    self:drawText(item.text, 6, y + 2, 0.85, 0.85, 0.85, 1, UIFont.Small)
    local value = block.text or block.seconds or block.count
    self:drawTextRight(tostring(value or ""), self:getWidth() - 8, y + 2, 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + height
end

function smbManagerServerEventPanelOnKindSelected(self, item)
    local panel = SMBManagerServerEventPanel.instance
    if panel and type(item) == "table" and type(item.kind) == "string" then
        panel.selectedKind = item.kind
        smbManagerServerEventPanelUpdateButtons(panel)
    end
end

function smbManagerServerEventPanelOnBlockSelected(self, item)
    local panel = SMBManagerServerEventPanel.instance
    if panel and type(item) == "table" then
        panel.selectedBlock = item
        smbManagerServerEventPanelUpdateButtons(panel)
    end
end

function smbManagerServerEventPanelAdd(self)
    local kind = smbManagerServerEventPanelSelectedKind(self)
    if kind == nil or #self.blocks >= SMB_MANAGER_EVENT_PANEL_MAX_BLOCKS then
        return false
    end
    local needs = smbManagerServerEventPanelKindNeeds(self, kind)
    if needs == nil then
        self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventUnknownBlock")
        return false
    end
    local raw = smbManagerServerEventPanelTrim(self.valueEntry and self.valueEntry:getInternalText() or "")
    local block = {kind = kind}
    if needs == "text" then
        if raw == "" then
            self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventNeedsText")
            return false
        end
        block.text = raw
    elseif needs == "seconds" or needs == "count" then
        local number = tonumber(raw)
        if not number or number ~= math.floor(number) or number < 1 then
            self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventNeedsNumber")
            return false
        end
        block[needs] = number
    end
    self.blocks[#self.blocks + 1] = block
    self.stateText = nil
    smbManagerServerEventPanelRebuild(self)
    return true
end

function smbManagerServerEventPanelRemove(self)
    if self.selectedBlock == nil then
        return false
    end
    local target = self.selectedBlock
    for index, block in ipairs(self.blocks) do
        if block == target then
            table.remove(self.blocks, index)
            self.selectedBlock = nil
            smbManagerServerEventPanelRebuild(self)
            return true
        end
    end
    return false
end

function smbManagerServerEventPanelDefinition(self)
    local name = smbManagerServerEventPanelTrim(self.nameEntry and self.nameEntry:getInternalText() or "")
    if name == "" or #self.blocks < 1 then
        return nil
    end
    local blocks = {}
    for index, block in ipairs(self.blocks) do
        blocks[index] = {kind = block.kind, text = block.text, seconds = block.seconds, count = block.count}
    end
    return {name = name, blocks = blocks}
end

function smbManagerServerEventPanelSend(self, startInMs)
    if self.pendingRequest ~= nil then
        return false
    end
    local definition = smbManagerServerEventPanelDefinition(self)
    if definition == nil then
        self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventNeedsNameAndBlocks")
        return false
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestEventTrigger) ~= "function" then
        return false
    end
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if not player then
        return false
    end
    local ok, x, y, z = pcall(function()
        return math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    end)
    if not ok or type(x) ~= "number" then
        return false
    end
    local requestId = SMBManagerServer.smbRequestEventTrigger(definition, x, y, z, startInMs)
    if type(requestId) ~= "string" then
        self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_Unavailable")
        return false
    end
    self.pendingRequest = requestId
    self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerEventPanelUpdateButtons(self)
    return true
end

function smbManagerServerEventPanelOnGrant(payload)
    local panel = SMBManagerServerEventPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    panel.pendingRequest = nil
    panel.lastToken = payload.token
    panel.stateText = smbManagerServerEventPanelText(payload.phase == "scheduled"
        and "UI_SMB_ManagerServer_EventScheduled" or "UI_SMB_ManagerServer_EventStarted")
    smbManagerServerEventPanelUpdateButtons(panel)
end

function smbManagerServerEventPanelOnRunnerResult(token, phase)
    local panel = SMBManagerServerEventPanel.instance
    if not panel or panel.lastToken ~= token then return end
    panel.stateText = smbManagerServerEventPanelText(phase == "finished"
        and "UI_SMB_ManagerServer_EventDispatched" or "UI_SMB_ManagerServer_EventDispatchFailed")
    panel.lastToken = nil
    smbManagerServerEventPanelUpdateButtons(panel)
end

function smbManagerServerEventPanelOnRefused(reason)
    local panel = SMBManagerServerEventPanel.instance
    if not panel then
        return
    end
    panel.pendingRequest = nil
    panel.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventRefused") .. " " .. tostring(reason)
    smbManagerServerEventPanelUpdateButtons(panel)
end

function smbManagerServerEventPanelCancel(self)
    if type(smbManagerServerEventRunnerIsRunning) == "function" and smbManagerServerEventRunnerIsRunning() then
        smbManagerServerEventRunnerCancel()
    elseif self.lastToken ~= nil and type(SMBManagerServer) == "table"
        and type(SMBManagerServer.smbRequestEventCancel) == "function" then
        SMBManagerServer.smbRequestEventCancel(self.lastToken)
    else
        return false
    end
    self.lastToken = nil
    self.stateText = smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventCancelled")
    smbManagerServerEventPanelUpdateButtons(self)
    return true
end

function smbManagerServerEventPanelOnClick(self, button)
    local internal = type(button) == "table" and button.internal or nil
    if internal == "EVENT_CLOSE" then
        self:close()
        return
    end
    if internal == "EVENT_ADD" then
        smbManagerServerEventPanelAdd(self)
        return
    end
    if internal == "EVENT_REMOVE" then
        smbManagerServerEventPanelRemove(self)
        return
    end
    if internal == "EVENT_CLEAR" then
        self.blocks = {}
        self.selectedBlock = nil
        smbManagerServerEventPanelRebuild(self)
        return
    end
    if internal == "EVENT_TRIGGER" then
        smbManagerServerEventPanelSend(self, 0)
        return
    end
    if internal == "EVENT_SCHEDULE" then
        smbManagerServerEventPanelSend(self, SMB_MANAGER_EVENT_PANEL_SCHEDULE_MS)
        return
    end
    if internal == "EVENT_CANCEL" then
        smbManagerServerEventPanelCancel(self)
        return
    end
    if internal == "EVENT_KINDS_TAB" then
        smbManagerServerEventPanelSetPage(self, "kinds")
        smbManagerServerEventPanelLayout(self, true)
        return
    end
    if internal == "EVENT_BLOCKS_TAB" then
        smbManagerServerEventPanelSetPage(self, "blocks")
        smbManagerServerEventPanelLayout(self, true)
        return
    end
end

function smbManagerServerEventPanelPrerender(self)
    ISPanel.prerender(self)
    local margin = SMB_MANAGER_EVENT_PANEL_MARGIN
    self:drawText(smbManagerServerEventPanelText("UI_SMB_ManagerServer_EventTitle"), margin, margin, 1, 1, 1, 1, UIFont.Small)
    if self.statusX then
        local kind = smbManagerServerEventPanelSelectedKind(self)
        local vocabulary = smbManagerServerEventPanelVocabulary()
        local shape = kind and vocabulary and vocabulary[kind] or nil
        local status = self.stateText
        if status == nil and type(shape) == "table" and type(shape.undo) == "string" then
            status = getText("UI_SMB_ManagerServer_EventUndo", shape.undo)
        end
        if type(status) == "string" then
            self:drawText(status, self.statusX, self.statusY, 0.7, 0.7, 0.7, 1, UIFont.Small)
        end
    end
end

function smbManagerServerEventPanelFitViewport(self, force)
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerEventPanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerEventPanelLayout(self, true)
    return true
end

function smbManagerServerEventPanelInitialise(self)
    ISPanel.initialise(self)
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local rowHeight = fontHeight + 6

    self.nameEntry = ISTextEntryBox:new("", 0, 0, 100, rowHeight)
    self.nameEntry:initialise()
    self.nameEntry:instantiate()
    self:addChild(self.nameEntry)

    self.valueEntry = ISTextEntryBox:new("", 0, 0, 100, rowHeight)
    self.valueEntry:initialise()
    self.valueEntry:instantiate()
    self:addChild(self.valueEntry)

    self.kindsList = ISScrollingListBox:new(0, 0, 100, 100)
    self.kindsList:initialise()
    self.kindsList:instantiate()
    self.kindsList.itemheight = rowHeight
    self.kindsList.drawBorder = true
    self.kindsList.doDrawItem = smbManagerServerEventPanelKindDraw
    self.kindsList.onmousedown = smbManagerServerEventPanelOnKindSelected
    self:addChild(self.kindsList)

    self.blocksList = ISScrollingListBox:new(0, 0, 100, 100)
    self.blocksList:initialise()
    self.blocksList:instantiate()
    self.blocksList.itemheight = rowHeight
    self.blocksList.drawBorder = true
    self.blocksList.doDrawItem = smbManagerServerEventPanelBlockDraw
    self.blocksList.onmousedown = smbManagerServerEventPanelOnBlockSelected
    self:addChild(self.blocksList)

    local function makeButton(title, internal)
        local button = ISButton:new(0, 0, 100, rowHeight, smbManagerServerEventPanelText(title), self, smbManagerServerEventPanelOnClick)
        button.internal = internal
        button:initialise()
        self:addChild(button)
        return button
    end

    self.kindsTab = makeButton("UI_SMB_ManagerServer_EventBlocksAvailable", "EVENT_KINDS_TAB")
    self.blocksTab = makeButton("UI_SMB_ManagerServer_EventComposed", "EVENT_BLOCKS_TAB")
    self.addButton = makeButton("UI_SMB_ManagerServer_EventAdd", "EVENT_ADD")
    self.removeButton = makeButton("UI_SMB_ManagerServer_EventRemove", "EVENT_REMOVE")
    self.clearButton = makeButton("UI_SMB_ManagerServer_EventClear", "EVENT_CLEAR")
    self.triggerButton = makeButton("UI_SMB_ManagerServer_EventTrigger", "EVENT_TRIGGER")
    self.scheduleButton = makeButton("UI_SMB_ManagerServer_EventSchedule", "EVENT_SCHEDULE")
    self.cancelButton = makeButton("UI_SMB_ManagerServer_EventCancel", "EVENT_CANCEL")
    self.closeButton = makeButton("UI_btn_close", "EVENT_CLOSE")

    smbManagerServerEventPanelLayout(self, true)
    smbManagerServerEventPanelRebuild(self)
end

function smbManagerServerEventPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerEventPanel.instance = nil
end

function smbManagerServerEventPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.blocks = {}
    panel.selectedKind = nil
    panel.selectedBlock = nil
    panel.pendingRequest = nil
    panel.lastToken = nil
    panel.page = "kinds"
    panel.stateText = nil
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerEventPanel.instance = panel
    return panel
end

function smbManagerServerEventPanelOpen()
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbCanSendSystemMessage) ~= "function"
        or not SMBManagerServer.smbCanSendSystemMessage() then
        return nil
    end
    if smbManagerServerEventPanelVocabulary() == nil then
        return nil
    end
    if SMBManagerServerEventPanel.instance then
        SMBManagerServerEventPanel.instance:bringToTop()
        return SMBManagerServerEventPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerEventPanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerEventPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    return panel
end

function smbManagerServerEventPanelOnTick()
    if SMBManagerServerEventPanel.instance then
        smbManagerServerEventPanelFitViewport(SMBManagerServerEventPanel.instance, false)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerEventPanel, "prerender", smbManagerServerEventPanelPrerender)
rawset(SMBManagerServerEventPanel, "initialise", smbManagerServerEventPanelInitialise)
rawset(SMBManagerServerEventPanel, "close", smbManagerServerEventPanelClose)
rawset(SMBManagerServerEventPanel, "new", smbManagerServerEventPanelNew)
Events.OnTick.Add(smbManagerServerEventPanelOnTick)
