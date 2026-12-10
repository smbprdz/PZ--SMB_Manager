--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "ISUI/ISTickBox"

SMBManagerServerStaffPanel = ISPanel:derive("SMBManagerServerStaffPanel") -- Staff authority management surface.

local SMB_MANAGER_SERVER_STAFF_MAX_WIDTH = 960 -- Maximum responsive panel width.
local SMB_MANAGER_SERVER_STAFF_MAX_HEIGHT = 680 -- Maximum responsive panel height.
local SMB_MANAGER_SERVER_STAFF_MARGIN = 16 -- Outer panel spacing.
local SMB_MANAGER_SERVER_STAFF_GAP = 8 -- Gap between controls.
local SMB_MANAGER_SERVER_STAFF_COMPACT_WIDTH = 720 -- Width breakpoint for single-pane navigation.
local SMB_MANAGER_SERVER_STAFF_COMPACT_HEIGHT = 520 -- Height breakpoint for single-pane navigation.
local SMB_MANAGER_SERVER_STAFF_CAPABILITIES = {"audit_read", "audit_export", "announce", "save_world", "quit_world", "player_history", "staff_manage"} -- Server capability order, mirrored from the authority module.
local SMB_MANAGER_SERVER_STAFF_CAPABILITY_KEYS = {audit_read = "UI_SMB_ManagerServer_StaffCapAuditRead", audit_export = "UI_SMB_ManagerServer_StaffCapAuditExport", announce = "UI_SMB_ManagerServer_StaffCapAnnounce", save_world = "UI_SMB_ManagerServer_StaffCapSaveWorld", quit_world = "UI_SMB_ManagerServer_StaffCapQuitWorld", player_history = "UI_SMB_ManagerServer_StaffCapPlayerHistory", staff_manage = "UI_SMB_ManagerServer_StaffCapStaffManage"} -- Localized capability labels.
local SMB_MANAGER_SERVER_STAFF_MAX_ROLE = 32 -- Authority role name ceiling.

function smbManagerServerStaffPanelText(key)
    return getText(key)
end

function smbManagerServerStaffPanelCapabilityText(capability)
    local key = SMB_MANAGER_SERVER_STAFF_CAPABILITY_KEYS[capability]
    if not key then
        return tostring(capability)
    end
    return smbManagerServerStaffPanelText(key)
end

function smbManagerServerStaffPanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_STAFF_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_STAFF_MARGIN * 2)
    local width = math.min(SMB_MANAGER_SERVER_STAFF_MAX_WIDTH, availableWidth, math.max(360, math.floor(screenWidth * 0.9)))
    local height = math.min(SMB_MANAGER_SERVER_STAFF_MAX_HEIGHT, availableHeight, math.max(320, math.floor(screenHeight * 0.94)))
    return width, height
end

function smbManagerServerStaffPanelSetControl(control, x, y, width, height)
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

function smbManagerServerStaffPanelPlace(control, x, y, width)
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
end

function smbManagerServerStaffPanelSetPage(self, page)
    if page ~= "holders" and page ~= "candidates" and page ~= "permissions" then
        page = "holders"
    end
    self.page = page
    self.smbLayoutKey = nil
end

function smbManagerServerStaffPanelLayout(self, force)
    local key = tostring(self:getWidth()) .. ":" .. tostring(self:getHeight()) .. ":" .. tostring(self.page)
    if force ~= true and self.smbLayoutKey == key then
        return self.layout
    end
    local margin = SMB_MANAGER_SERVER_STAFF_MARGIN
    local gap = SMB_MANAGER_SERVER_STAFF_GAP
    local width = self:getWidth()
    local height = self:getHeight()
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local labelHeight = fontHeight + 2
    local rowHeight = fontHeight + 6
    local buttonHeight = math.max(20, fontHeight + 8)
    local innerWidth = math.max(1, width - margin * 2)
    local compact = width < SMB_MANAGER_SERVER_STAFF_COMPACT_WIDTH or height < SMB_MANAGER_SERVER_STAFF_COMPACT_HEIGHT
    local footerY = math.max(0, height - margin - buttonHeight)
    local statusY = math.max(0, footerY - labelHeight)
    local tabsY = margin + fontHeight * 2 + 4 + gap
    local contentTop = compact and (tabsY + buttonHeight + gap) or tabsY
    local contentBottom = math.max(contentTop + 2, statusY - gap)
    local showHolders = not compact or self.page == "holders"
    local showCandidates = not compact or self.page == "candidates"
    local showPermissions = not compact or self.page == "permissions"
    local leftWidth = compact and innerWidth or math.max(1, math.floor((innerWidth - gap) * 0.44))
    local rightX = compact and margin or (margin + leftWidth + gap)
    local rightWidth = compact and innerWidth or math.max(1, innerWidth - leftWidth - gap)

    local tabWidth = math.max(1, math.floor((innerWidth - gap * 2) / 3))
    smbManagerServerStaffPanelSetControl(self.holdersTab, margin, tabsY, tabWidth, buttonHeight)
    smbManagerServerStaffPanelSetControl(self.candidatesTab, margin + tabWidth + gap, tabsY, tabWidth, buttonHeight)
    smbManagerServerStaffPanelSetControl(self.permissionsTab, margin + (tabWidth + gap) * 2, tabsY, math.max(1, innerWidth - (tabWidth + gap) * 2), buttonHeight)
    for _, control in ipairs({self.holdersTab, self.candidatesTab, self.permissionsTab}) do
        if control then
            control:setVisible(compact)
        end
    end

    local entryHeight = math.min(rowHeight, math.max(1, contentBottom - contentTop - 1))
    smbManagerServerStaffPanelSetControl(self.filterEntry, margin, contentTop, leftWidth, entryHeight)
    if self.filterEntry then
        self.filterEntry:setVisible(showHolders or showCandidates)
    end
    local listsTop = contentTop + entryHeight + gap
    local listsAvailable = math.max(2, contentBottom - listsTop)
    self.candidatesLabelX = nil
    if compact or listsAvailable <= gap + labelHeight + 2 then
        smbManagerServerStaffPanelSetControl(self.holdersList, margin, listsTop, leftWidth, listsAvailable)
        smbManagerServerStaffPanelSetControl(self.candidatesList, margin, listsTop, leftWidth, listsAvailable)
    else
        local split = math.max(1, math.floor((listsAvailable - gap - labelHeight) * 0.68))
        smbManagerServerStaffPanelSetControl(self.holdersList, margin, listsTop, leftWidth, split)
        smbManagerServerStaffPanelSetControl(self.candidatesList, margin, listsTop + split + gap + labelHeight, leftWidth, math.max(1, listsAvailable - split - gap - labelHeight))
        self.candidatesLabelX = margin
        self.candidatesLabelY = listsTop + split + gap
    end
    if self.holdersList then
        self.holdersList:setVisible(showHolders)
    end
    if self.candidatesList then
        self.candidatesList:setVisible(showCandidates)
    end

    local rightTop = contentTop + labelHeight * 2
    local roleHeight = math.min(rowHeight, math.max(1, contentBottom - rightTop - 1))
    smbManagerServerStaffPanelSetControl(self.roleEntry, rightX, rightTop, rightWidth, roleHeight)
    local ticksTop = rightTop + roleHeight + gap + labelHeight
    smbManagerServerStaffPanelPlace(self.capabilityTicks, rightX, ticksTop, rightWidth)
    local ticksFit = true
    if self.capabilityTicks then
        ticksFit = ticksTop + self.capabilityTicks:getHeight() <= contentBottom
        if not ticksFit then
            self.capabilityTicks:setY(math.max(0, contentTop))
        end
    end
    self.ticksFit = ticksFit
    self.roleLabelX = rightX
    self.roleLabelY = contentTop
    if self.roleEntry then
        self.roleEntry:setVisible(showPermissions)
    end
    if self.capabilityTicks then
        self.capabilityTicks:setVisible(showPermissions and ticksFit)
    end
    self.holderLabelX = rightX
    self.holderLabelY = contentTop
    self.capabilityLabelX = rightX
    self.capabilityLabelY = rightTop + roleHeight + gap
    self.showPermissions = showPermissions

    local footerWidth = math.max(1, math.floor((innerWidth - gap * 3) / 4))
    smbManagerServerStaffPanelSetControl(self.applyButton, margin, footerY, footerWidth, buttonHeight)
    smbManagerServerStaffPanelSetControl(self.revokeButton, margin + footerWidth + gap, footerY, footerWidth, buttonHeight)
    smbManagerServerStaffPanelSetControl(self.refreshButton, margin + (footerWidth + gap) * 2, footerY, footerWidth, buttonHeight)
    smbManagerServerStaffPanelSetControl(self.closeButton, margin + (footerWidth + gap) * 3, footerY, math.max(1, innerWidth - (footerWidth + gap) * 3), buttonHeight)
    self.statusX = margin
    self.statusY = statusY

    self.layout = {margin = margin, gap = gap, compact = compact, rowHeight = rowHeight, contentTop = contentTop, contentBottom = contentBottom, leftWidth = leftWidth, rightWidth = rightWidth}
    self.smbLayoutKey = key
    smbManagerServerStaffPanelUpdateButtons(self)
    return self.layout
end

function smbManagerServerStaffPanelTrim(value)
    if type(value) ~= "string" then
        return ""
    end
    return string.gsub(value, "^%s*(.-)%s*$", "%1")
end

function smbManagerServerStaffPanelFilterText(self)
    if not self.filterEntry or type(self.filterEntry.getInternalText) ~= "function" then
        return ""
    end
    return string.lower(smbManagerServerStaffPanelTrim(self.filterEntry:getInternalText()))
end

function smbManagerServerStaffPanelHolderLabel(entry)
    if type(entry) ~= "table" then
        return ""
    end
    if type(entry.label) == "string" and entry.label ~= "" then
        return entry.label
    end
    if type(entry.staffRef) == "string" then
        return string.sub(entry.staffRef, 7, 14)
    end
    return ""
end

function smbManagerServerStaffPanelMatches(self, entry)
    local filter = smbManagerServerStaffPanelFilterText(self)
    if filter == "" then
        return true
    end
    local label = string.lower(smbManagerServerStaffPanelHolderLabel(entry))
    if string.find(label, filter, 1, true) then
        return true
    end
    if type(entry.role) == "string" and string.find(string.lower(entry.role), filter, 1, true) then
        return true
    end
    if type(entry.staffRef) == "string" and string.find(string.lower(entry.staffRef), filter, 1, true) then
        return true
    end
    if type(entry.capabilities) == "table" then
        for _, capability in ipairs(SMB_MANAGER_SERVER_STAFF_CAPABILITIES) do
            if entry.capabilities[capability] == true and string.find(string.lower(smbManagerServerStaffPanelCapabilityText(capability)), filter, 1, true) then
                return true
            end
        end
    end
    return false
end

function smbManagerServerStaffPanelRoleCounts(self)
    local counts, order = {}, {}
    local grants = type(self.directory) == "table" and self.directory.grants or nil
    if type(grants) ~= "table" then
        return counts, order
    end
    for _, entry in ipairs(grants) do
        if entry.revoked ~= true and type(entry.role) == "string" then
            if counts[entry.role] == nil then
                counts[entry.role] = 0
                order[#order + 1] = entry.role
            end
            counts[entry.role] = counts[entry.role] + 1
        end
    end
    return counts, order
end

function smbManagerServerStaffPanelRoleSummary(self)
    local counts, order = smbManagerServerStaffPanelRoleCounts(self)
    if #order == 0 then
        return smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffNoRoles")
    end
    local parts = {}
    for _, role in ipairs(order) do
        parts[#parts + 1] = role .. " " .. tostring(counts[role])
    end
    return table.concat(parts, "   ")
end

function smbManagerServerStaffPanelSelectedEntry(self)
    if self.selectedRef == nil or type(self.directory) ~= "table" then
        return nil
    end
    for _, entry in ipairs(self.directory.grants or {}) do
        if entry.staffRef == self.selectedRef then
            return entry, false
        end
    end
    for _, entry in ipairs(self.directory.candidates or {}) do
        if entry.staffRef == self.selectedRef then
            return entry, true
        end
    end
    return nil
end

function smbManagerServerStaffPanelUpdateButtons(self)
    local entry, isCandidate = smbManagerServerStaffPanelSelectedEntry(self)
    local busy = self.expectedRequestId ~= nil
    local canApply = entry ~= nil and not busy
    local canRevoke = entry ~= nil and not isCandidate and entry.revoked ~= true and entry.isSelf ~= true and not busy
    if self.applyButton then
        self.applyButton:setEnable(canApply == true)
        self.applyButton.title = isCandidate and smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffGrant")
            or smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffApply")
    end
    if self.revokeButton then
        self.revokeButton:setEnable(canRevoke == true)
    end
    if self.refreshButton then
        self.refreshButton:setEnable(not busy)
    end
    if self.closeButton then
        self.closeButton:setEnable(true)
    end
end

function smbManagerServerStaffPanelLoadEditor(self, entry, isCandidate)
    if self.roleEntry then
        self.roleEntry:setText(entry ~= nil and type(entry.role) == "string" and entry.role or "")
    end
    if self.capabilityTicks then
        for index, capability in ipairs(SMB_MANAGER_SERVER_STAFF_CAPABILITIES) do
            local on = entry ~= nil and type(entry.capabilities) == "table" and entry.capabilities[capability] == true
            self.capabilityTicks:setSelected(index, on == true and not isCandidate)
        end
    end
end

function smbManagerServerStaffPanelSelect(self, entry, isCandidate)
    if type(entry) ~= "table" or type(entry.staffRef) ~= "string" then
        return
    end
    self.selectedRef = entry.staffRef
    smbManagerServerStaffPanelLoadEditor(self, entry, isCandidate)
    smbManagerServerStaffPanelUpdateButtons(self)
end

function smbManagerServerStaffPanelRebuild(self)
    if not self.holdersList or not self.candidatesList then
        return
    end
    self.holdersList:clear()
    self.candidatesList:clear()
    local directory = type(self.directory) == "table" and self.directory or {}
    for _, entry in ipairs(directory.grants or {}) do
        if smbManagerServerStaffPanelMatches(self, entry) then
            self.holdersList:addItem(smbManagerServerStaffPanelHolderLabel(entry), entry)
        end
    end
    for _, entry in ipairs(directory.candidates or {}) do
        if smbManagerServerStaffPanelMatches(self, entry) then
            self.candidatesList:addItem(smbManagerServerStaffPanelHolderLabel(entry), entry)
        end
    end
    if smbManagerServerStaffPanelSelectedEntry(self) == nil then
        self.selectedRef = nil
        smbManagerServerStaffPanelLoadEditor(self, nil, false)
    end
    smbManagerServerStaffPanelUpdateButtons(self)
end

function smbManagerServerStaffPanelOnFilterTextChange(entry)
    local panel = SMBManagerServerStaffPanel.instance
    if not panel or entry ~= panel.filterEntry then
        return
    end
    smbManagerServerStaffPanelRebuild(panel)
end

function smbManagerServerStaffPanelHolderDraw(self, y, item, alt)
    local entry = item.item
    local height = self.getItemHeight and self:getItemHeight() or 20
    local panel = SMBManagerServerStaffPanel.instance
    self:drawRectBorder(0, y, self:getWidth(), height, 0.2, 0.4, 0.4, 0.4)
    local label = smbManagerServerStaffPanelHolderLabel(entry)
    local red, green, blue = 0.85, 0.85, 0.85
    if entry.revoked == true then
        red, green, blue = 0.75, 0.45, 0.4
    elseif entry.online == true then
        red, green, blue = 0.6, 0.85, 0.6
    end
    self:drawText(label, 6, y + 2, red, green, blue, 1, UIFont.Small)
    local right = type(entry.role) == "string" and entry.role or ""
    if entry.revoked == true then
        right = right .. " " .. smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffRevoked")
    elseif entry.isSelf == true and panel then
        right = right .. " " .. smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffYou")
    end
    self:drawTextRight(right, self:getWidth() - 8, y + 2, 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + height
end

function smbManagerServerStaffPanelCandidateDraw(self, y, item, alt)
    local height = self.getItemHeight and self:getItemHeight() or 20
    self:drawRectBorder(0, y, self:getWidth(), height, 0.2, 0.4, 0.4, 0.4)
    self:drawText(smbManagerServerStaffPanelHolderLabel(item.item), 6, y + 2, 0.85, 0.85, 0.85, 1, UIFont.Small)
    return y + height
end

function smbManagerServerStaffPanelOnHolderSelected(self, item)
    local panel = SMBManagerServerStaffPanel.instance
    if panel and type(item) == "table" then
        smbManagerServerStaffPanelSelect(panel, item, false)
    end
end

function smbManagerServerStaffPanelOnCandidateSelected(self, item)
    local panel = SMBManagerServerStaffPanel.instance
    if panel and type(item) == "table" then
        smbManagerServerStaffPanelSelect(panel, item, true)
    end
end

function smbManagerServerStaffPanelCollectCapabilities(self)
    local capabilities = {}
    if not self.capabilityTicks then
        return capabilities
    end
    for index, capability in ipairs(SMB_MANAGER_SERVER_STAFF_CAPABILITIES) do
        capabilities[capability] = self.capabilityTicks:isSelected(index) == true
    end
    return capabilities
end

function smbManagerServerStaffPanelRequestDirectory(self)
    if self.expectedRequestId ~= nil then
        return false
    end
    local requestId = SMBManagerServer.smbRequestStaffDirectory()
    if type(requestId) ~= "string" then
        self.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Unavailable")
        return false
    end
    self.expectedRequestId = requestId
    self.pendingAction = "directory"
    self.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerStaffPanelUpdateButtons(self)
    return true
end

function smbManagerServerStaffPanelRequestManage(self, action)
    if self.expectedRequestId ~= nil then
        return false
    end
    local entry, isCandidate = smbManagerServerStaffPanelSelectedEntry(self)
    if entry == nil then
        return false
    end
    local role = smbManagerServerStaffPanelTrim(self.roleEntry and self.roleEntry:getInternalText() or "")
    local expectedEpoch = isCandidate and 0 or (tonumber(entry.epoch) or 0)
    local requestId
    if action == "revoke" then
        requestId = SMBManagerServer.smbRequestStaffManage("revoke", entry.staffRef, nil, nil, expectedEpoch)
    else
        if role == "" or #role > SMB_MANAGER_SERVER_STAFF_MAX_ROLE or string.match(role, "^[a-z_]+$") == nil then
            self.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffRoleInvalid")
            return false
        end
        requestId = SMBManagerServer.smbRequestStaffManage(isCandidate and "grant" or "update", entry.staffRef, role, smbManagerServerStaffPanelCollectCapabilities(self), expectedEpoch)
    end
    if type(requestId) ~= "string" then
        self.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Unavailable")
        return false
    end
    self.expectedRequestId = requestId
    self.pendingAction = action
    self.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Waiting")
    smbManagerServerStaffPanelUpdateButtons(self)
    return true
end

function smbManagerServerStaffPanelOnDirectory(payload)
    local panel = SMBManagerServerStaffPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    if panel.expectedRequestId == nil or payload.requestId ~= panel.expectedRequestId then
        return
    end
    panel.expectedRequestId = nil
    panel.pendingAction = nil
    panel.directory = payload
    panel.stateText = smbManagerServerStaffPanelRoleSummary(panel)
    smbManagerServerStaffPanelRebuild(panel)
end

function smbManagerServerStaffPanelOnManage(payload)
    local panel = SMBManagerServerStaffPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    if panel.expectedRequestId == nil or payload.requestId ~= panel.expectedRequestId then
        return
    end
    panel.expectedRequestId = nil
    panel.pendingAction = nil
    panel.lastReason = payload.reason
    if payload.ok == true then
        panel.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffCommitted")
        smbManagerServerStaffPanelUpdateButtons(panel)
        smbManagerServerStaffPanelRequestDirectory(panel)
        return
    end
    panel.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffRefused") .. " " .. tostring(payload.reason)
    smbManagerServerStaffPanelUpdateButtons(panel)
end

function smbManagerServerStaffPanelOnClick(self, button)
    local internal = type(button) == "table" and button.internal or nil
    if internal == "STAFF_CLOSE" then
        self:close()
        return
    end
    if internal == "STAFF_REFRESH" then
        smbManagerServerStaffPanelRequestDirectory(self)
        return
    end
    if internal == "STAFF_APPLY" then
        smbManagerServerStaffPanelRequestManage(self, "apply")
        return
    end
    if internal == "STAFF_REVOKE" then
        smbManagerServerStaffPanelRequestManage(self, "revoke")
        return
    end
    if internal == "STAFF_HOLDERS_TAB" then
        smbManagerServerStaffPanelSetPage(self, "holders")
        smbManagerServerStaffPanelLayout(self, true)
        return
    end
    if internal == "STAFF_CANDIDATES_TAB" then
        smbManagerServerStaffPanelSetPage(self, "candidates")
        smbManagerServerStaffPanelLayout(self, true)
        return
    end
    if internal == "STAFF_PERMISSIONS_TAB" then
        smbManagerServerStaffPanelSetPage(self, "permissions")
        smbManagerServerStaffPanelLayout(self, true)
        return
    end
end

function smbManagerServerStaffPanelSessionText(self)
    local directory = type(self.directory) == "table" and self.directory or nil
    local session = directory and directory.session or nil
    if type(session) ~= "table" or type(session.expiresInMs) ~= "number" then
        return smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffSessionUnknown")
    end
    local minutes = math.floor(session.expiresInMs / 60000)
    if minutes < 0 then
        minutes = 0
    end
    return getText("UI_SMB_ManagerServer_StaffSession", tostring(minutes), tostring(directory.authorityRevision or 0))
end

function smbManagerServerStaffPanelPrerender(self)
    ISPanel.prerender(self)
    local margin = SMB_MANAGER_SERVER_STAFF_MARGIN
    self:drawText(smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffTitle"), margin, margin, 1, 1, 1, 1, UIFont.Small)
    self:drawText(smbManagerServerStaffPanelSessionText(self), margin, margin + getTextManager():getFontHeight(UIFont.Small) + 2, 0.7, 0.7, 0.7, 1, UIFont.Small)
    if self.candidatesLabelX then
        self:drawText(smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffCandidates"), self.candidatesLabelX, self.candidatesLabelY, 0.7, 0.7, 0.7, 1, UIFont.Small)
    end
    if self.holderLabelX and self.showPermissions ~= false then
        local entry = smbManagerServerStaffPanelSelectedEntry(self)
        local label = entry ~= nil and smbManagerServerStaffPanelHolderLabel(entry) or smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffNoSelection")
        self:drawText(label, self.holderLabelX, self.holderLabelY, 1, 1, 1, 1, UIFont.Small)
        self:drawText(smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffRoleLabel"), self.roleLabelX, self.roleLabelY + getTextManager():getFontHeight(UIFont.Small) + 2, 0.6, 0.6, 0.6, 1, UIFont.Small)
        self:drawText(smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffPermissions"), self.capabilityLabelX, self.capabilityLabelY, 0.7, 0.7, 0.7, 1, UIFont.Small)
        if self.ticksFit == false then
            self:drawText(smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffTooSmall"), self.capabilityLabelX, self.capabilityLabelY + getTextManager():getFontHeight(UIFont.Small) + 2, 0.75, 0.6, 0.45, 1, UIFont.Small)
        end
    end
    if self.statusX and type(self.stateText) == "string" then
        self:drawText(self.stateText, self.statusX, self.statusY, 0.7, 0.7, 0.7, 1, UIFont.Small)
    end
end

function smbManagerServerStaffPanelFitViewport(self, force)
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerStaffPanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerStaffPanelLayout(self, true)
    return true
end

function smbManagerServerStaffPanelInitialise(self)
    ISPanel.initialise(self)
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local rowHeight = fontHeight + 6

    self.filterEntry = ISTextEntryBox:new("", 0, 0, 100, rowHeight)
    self.filterEntry:initialise()
    self.filterEntry:instantiate()
    self.filterEntry.onTextChange = smbManagerServerStaffPanelOnFilterTextChange
    self:addChild(self.filterEntry)

    self.holdersList = ISScrollingListBox:new(0, 0, 100, 100)
    self.holdersList:initialise()
    self.holdersList:instantiate()
    self.holdersList.itemheight = rowHeight
    self.holdersList.drawBorder = true
    self.holdersList.doDrawItem = smbManagerServerStaffPanelHolderDraw
    self.holdersList.onmousedown = smbManagerServerStaffPanelOnHolderSelected
    self:addChild(self.holdersList)

    self.candidatesList = ISScrollingListBox:new(0, 0, 100, 100)
    self.candidatesList:initialise()
    self.candidatesList:instantiate()
    self.candidatesList.itemheight = rowHeight
    self.candidatesList.drawBorder = true
    self.candidatesList.doDrawItem = smbManagerServerStaffPanelCandidateDraw
    self.candidatesList.onmousedown = smbManagerServerStaffPanelOnCandidateSelected
    self:addChild(self.candidatesList)

    self.roleEntry = ISTextEntryBox:new("", 0, 0, 100, rowHeight)
    self.roleEntry:initialise()
    self.roleEntry:instantiate()
    self:addChild(self.roleEntry)

    self.capabilityTicks = ISTickBox:new(0, 0, 100, fontHeight, "")
    self.capabilityTicks:initialise()
    self.capabilityTicks:instantiate()
    for _, capability in ipairs(SMB_MANAGER_SERVER_STAFF_CAPABILITIES) do
        self.capabilityTicks:addOption(smbManagerServerStaffPanelCapabilityText(capability))
    end
    self:addChild(self.capabilityTicks)

    self.holdersTab = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffHolders"), self, smbManagerServerStaffPanelOnClick)
    self.holdersTab.internal = "STAFF_HOLDERS_TAB"
    self.holdersTab:initialise()
    self:addChild(self.holdersTab)

    self.candidatesTab = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffCandidates"), self, smbManagerServerStaffPanelOnClick)
    self.candidatesTab.internal = "STAFF_CANDIDATES_TAB"
    self.candidatesTab:initialise()
    self:addChild(self.candidatesTab)

    self.permissionsTab = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffPermissions"), self, smbManagerServerStaffPanelOnClick)
    self.permissionsTab.internal = "STAFF_PERMISSIONS_TAB"
    self.permissionsTab:initialise()
    self:addChild(self.permissionsTab)

    self.applyButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffApply"), self, smbManagerServerStaffPanelOnClick)
    self.applyButton.internal = "STAFF_APPLY"
    self.applyButton:initialise()
    self:addChild(self.applyButton)

    self.revokeButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_StaffRevoke"), self, smbManagerServerStaffPanelOnClick)
    self.revokeButton.internal = "STAFF_REVOKE"
    self.revokeButton:initialise()
    self:addChild(self.revokeButton)

    self.refreshButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerStaffPanelOnClick)
    self.refreshButton.internal = "STAFF_REFRESH"
    self.refreshButton:initialise()
    self:addChild(self.refreshButton)

    self.closeButton = ISButton:new(0, 0, 100, rowHeight, smbManagerServerStaffPanelText("UI_btn_close"), self, smbManagerServerStaffPanelOnClick)
    self.closeButton.internal = "STAFF_CLOSE"
    self.closeButton:initialise()
    self:addChild(self.closeButton)

    smbManagerServerStaffPanelLayout(self, true)
end

function smbManagerServerStaffPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerStaffPanel.instance = nil
end

function smbManagerServerStaffPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.directory = nil
    panel.selectedRef = nil
    panel.expectedRequestId = nil
    panel.pendingAction = nil
    panel.lastReason = nil
    panel.page = "holders"
    panel.stateText = smbManagerServerStaffPanelText("UI_SMB_ManagerServer_Waiting")
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerStaffPanel.instance = panel
    return panel
end

function smbManagerServerStaffPanelOpen()
    if not SMBManagerServer.smbCanManageStaff() then
        return nil
    end
    if SMBManagerServerStaffPanel.instance then
        SMBManagerServerStaffPanel.instance:bringToTop()
        return SMBManagerServerStaffPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerStaffPanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerStaffPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerStaffPanelRequestDirectory(panel)
    return panel
end

function smbManagerServerStaffPanelOnTick()
    if SMBManagerServerStaffPanel.instance then
        smbManagerServerStaffPanelFitViewport(SMBManagerServerStaffPanel.instance, false)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerStaffPanel, "prerender", smbManagerServerStaffPanelPrerender)
rawset(SMBManagerServerStaffPanel, "initialise", smbManagerServerStaffPanelInitialise)
rawset(SMBManagerServerStaffPanel, "close", smbManagerServerStaffPanelClose)
rawset(SMBManagerServerStaffPanel, "new", smbManagerServerStaffPanelNew)
Events.OnTick.Add(smbManagerServerStaffPanelOnTick)
