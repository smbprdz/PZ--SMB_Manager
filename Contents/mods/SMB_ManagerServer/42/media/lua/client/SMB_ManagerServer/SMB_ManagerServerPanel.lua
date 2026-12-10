--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISModalDialog"
require "ISUI/ISTextEntryBox"
require "ISUI/ISEquippedItem"
require "ISUI/AdminPanel/ISAdminPanelUI"
require "SMB_ManagerServer/SMB_ManagerServerPlayerHistoryPanel"
require "SMB_ManagerServer/SMB_ManagerServerVehicleClaimsPanel"
require "SMB_ManagerServer/SMB_ManagerServerVehicleClaimPreviewPanel"
require "Chat/ISChat"
require "Chat/ISAlert"

if type(SMBManagerServerPanel) == "table" and rawget(SMBManagerServerPanel, "smbManagerServerPanelLoaded") == true then
    return
end

SMBManagerServerPanel = ISPanel:derive("SMBManagerServerPanel") -- Vanilla-first live server panel.
local SMB_MANAGER_SERVER_PANEL_WIDTH = 920 -- Maximum panel width in logical pixels.
local SMB_MANAGER_SERVER_PANEL_HEIGHT = 700 -- Maximum panel height in logical pixels.
local SMB_MANAGER_SERVER_PANEL_MARGIN = 20 -- Minimum screen margin.
local SMB_MANAGER_SERVER_PANEL_INNER_MARGIN = 20 -- Content margin inside the detailed panel.
local SMB_MANAGER_SERVER_PANEL_GAP = 8 -- Responsive spacing between controls.
local SMB_MANAGER_SERVER_PANEL_MIN_SIZE = 320 -- Smallest bounded viewport dimension.
local SMB_MANAGER_SERVER_PANEL_MIN_BUTTON_WIDTH = 88 -- Minimum button width before rows wrap.
local SMB_MANAGER_SERVER_PANEL_ROW_HEIGHT = 38 -- Maximum-height player row.
local SMB_MANAGER_SERVER_PANEL_PLAYER_LIMIT = 4 -- Maximum player rows rendered.
local SMB_MANAGER_SERVER_PANEL_TIMEOUT_TICKS = 600 -- Read timeout in client ticks.
local SMB_MANAGER_SERVER_ADMIN_ORIGINAL_CREATE = ISAdminPanelUI.create -- Vanilla admin-panel builder.
local SMB_MANAGER_SERVER_ADMIN_ORIGINAL_RENDER = ISAdminPanelUI.render -- Vanilla admin-panel renderer.
local SMB_MANAGER_SERVER_ADMIN_ORIGINAL_UPDATE = ISAdminPanelUI.updateButtons -- Vanilla capability updater.
local SMB_MANAGER_SERVER_ADMIN_GAP = 10 -- Spacing between shell controls.
local SMB_MANAGER_SERVER_ADMIN_COLUMN_GAP = 26 -- Breathing room between our column and the vanilla panel.
local SMB_MANAGER_SERVER_ADMIN_MARGIN = 11 -- Vanilla admin-panel content margin.
local SMB_MANAGER_SERVER_ADMIN_SCREEN_MARGIN = 20 -- Minimum viewport margin.
local SMB_MANAGER_SERVER_ADMIN_PATCHED_CLASS = nil -- Current AdminPanel class identity.

function smbManagerServerPanelNumber(value, fallback)
    if type(value) ~= "number" then
        return fallback
    end
    return string.format("%.2f", value)
end

function smbManagerServerPanelText(key)
    local value = getText(key)
    if type(value) ~= "string" or value == "" then
        return key
    end
    return value
end

function smbManagerServerPanelBootstrapConfirm(self, button)
    self.smbManagerServerBootstrapDialog = nil
    if button and button.internal == "YES" then
        SMBManagerServer.smbRequestStaffBootstrap(true)
        smbManagerServerAdminSync(self)
    end
end

function smbManagerServerPanelBootstrap(self)
    if not SMBManagerServer.smbCanBootstrapStaff() or self.smbManagerServerBootstrapDialog then return end
    local text = smbManagerServerPanelText("UI_SMB_ManagerServer_StaffBootstrapPrompt")
    local modal = ISModalDialog:new(1, 1, 460, 180, text, true, self, smbManagerServerPanelBootstrapConfirm)
    modal:initialise()
    modal:setX(math.max(0, (getCore():getScreenWidth() - modal:getWidth()) / 2))
    modal:setY(math.max(0, (getCore():getScreenHeight() - modal:getHeight()) / 2))
    modal:addToUIManager()
    self.smbManagerServerBootstrapDialog = modal
end

function smbManagerServerPanelMeasure(text, font)
    return getTextManager():MeasureStringX(font or UIFont.Small, tostring(text or ""))
end

function smbManagerServerPanelSafePrefix(text, characterCount)
    local value = tostring(text or "")
    local limit = math.min(#value, math.max(0, math.floor(tonumber(characterCount) or 0)))
    local last = string.byte(value, limit)
    if limit < #value and last and last >= 55296 and last <= 56319 then
        limit = limit - 1
    end
    return string.sub(value, 1, limit)
end

function smbManagerServerPanelFitText(text, width, font)
    local value = tostring(text or "")
    local available = math.max(0, math.floor(tonumber(width) or 0))
    local selectedFont = font or UIFont.Small
    if available <= 0 then
        return ""
    end
    if smbManagerServerPanelMeasure(value, selectedFont) <= available then
        return value
    end
    local suffix = "..."
    if smbManagerServerPanelMeasure(suffix, selectedFont) > available then
        return ""
    end
    local low = 0
    local high = #value
    while low < high do
        local middle = math.floor((low + high + 1) / 2)
        local candidate = smbManagerServerPanelSafePrefix(value, middle) .. suffix
        if smbManagerServerPanelMeasure(candidate, selectedFont) <= available then
            low = middle
        else
            high = middle - 1
        end
    end
    return smbManagerServerPanelSafePrefix(value, low) .. suffix
end

function smbManagerServerPanelWrapText(text, width, font, maxLines)
    local value = tostring(text or "")
    local selectedFont = font or UIFont.Small
    local limit = math.max(1, math.floor(tonumber(maxLines) or 1))
    local lines = {}
    local words = {}
    local cursor = 1
    while cursor <= #value do
        local separator = string.find(value, " ", cursor, true)
        local word = separator and string.sub(value, cursor, separator - 1) or string.sub(value, cursor)
        if word ~= "" then
            table.insert(words, word)
        end
        if not separator then
            break
        end
        cursor = separator + 1
    end
    if #words == 0 then
        table.insert(lines, "")
        return lines
    end
    local current = ""
    local truncated = false
    for index = 1, #words do
        local word = words[index]
        local candidate = current == "" and word or current .. " " .. word
        if smbManagerServerPanelMeasure(candidate, selectedFont) <= width then
            current = candidate
        else
            if current ~= "" then
                table.insert(lines, current)
                if #lines >= limit then
                    truncated = true
                    break
                end
            end
            current = smbManagerServerPanelFitText(word, width, selectedFont)
        end
    end
    if not truncated and current ~= "" and #lines < limit then
        table.insert(lines, current)
    elseif current ~= "" and #lines == 0 then
        table.insert(lines, smbManagerServerPanelFitText(current, width, selectedFont))
    end
    if truncated and #lines > 0 then
        lines[#lines] = smbManagerServerPanelFitText(lines[#lines] .. " ...", width, selectedFont)
    end
    return lines
end

function smbManagerServerPanelDrawWrapped(self, text, x, y, width, maxLines, red, green, blue, alpha, font)
    local selectedFont = font or UIFont.Small
    local lineHeight = getTextManager():getFontHeight(selectedFont) + 2
    local lines = smbManagerServerPanelWrapText(text, width, selectedFont, maxLines)
    for index = 1, #lines do
        self:drawText(lines[index], x, y + (index - 1) * lineHeight, red, green, blue, alpha, selectedFont)
    end
    return y + #lines * lineHeight
end

function smbManagerServerPanelSnapshot(self)
    if self.pending then
        return nil
    end
    if not SMBManagerServer or type(SMBManagerServer.smbGetSnapshot) ~= "function" then
        return nil
    end
    return SMBManagerServer.smbGetSnapshot()
end

function smbManagerServerPanelStatus(self, snapshot)
    if self.requestFailed or self.timedOut then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Unavailable"), 0.9, 0.45, 0.35, 1
    end
    if self.pending then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Waiting"), 0.95, 0.7, 0.25, 1
    end
    if type(snapshot) ~= "table" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Unavailable"), 0.9, 0.45, 0.35, 1
    end
    if snapshot.ok ~= true then
        if snapshot.reason == "capability_denied" then
            return smbManagerServerPanelText("UI_SMB_ManagerServer_NotAuthorized"), 0.9, 0.45, 0.35, 1
        end
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Unavailable"), 0.9, 0.45, 0.35, 1
    end
    return smbManagerServerPanelText("UI_SMB_ManagerServer_Authorized"), 0.55, 0.85, 0.55, 1
end

function smbManagerServerPanelDrawField(self, label, value, x, y, width)
    local gap = SMB_MANAGER_SERVER_PANEL_GAP
    local labelWidth = math.min(math.floor(width * 0.46), math.max(70, smbManagerServerPanelMeasure(label, UIFont.Small) + gap))
    local valueX = x + labelWidth + gap
    local valueWidth = math.max(0, width - labelWidth - gap)
    self:drawText(smbManagerServerPanelFitText(label, labelWidth, UIFont.Small), x, y, 0.75, 0.75, 0.75, 1, UIFont.Small)
    self:drawText(smbManagerServerPanelFitText(value, valueWidth, UIFont.Small), valueX, y, 1, 1, 1, 1, UIFont.Small)
end

function smbManagerServerPanelPermissionText(permissions)
    if type(permissions) ~= "table" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionsUnavailable")
    end
    local labels = {}
    if permissions.seePlayersConnected == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionPlayers"))
    end
    if permissions.adminChat == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionChat"))
    end
    if permissions.displayServerMessage == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionMessage"))
    end
    if permissions.saveWorld == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionSave"))
    end
    if permissions.quitWorld == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionQuit"))
    end
    if permissions.auditRead == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionAuditRead"))
    end
    if permissions.auditExport == true then
        table.insert(labels, smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionAuditExport"))
    end
    if #labels == 0 then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_PermissionNone")
    end
    return table.concat(labels, ", ")
end

function smbManagerServerPanelDisplayMessage(text)
    return tostring(text or "")
end

function smbManagerServerAdminCollectionCount(collection)
    if type(collection) ~= "table" then
        return 0
    end
    local returned = tonumber(collection.returned)
    if returned and returned >= 0 then
        return math.floor(returned)
    end
    if type(collection.records) == "table" then
        return #collection.records
    end
    return 0
end

function smbManagerServerAdminSnapshotText(self)
    local bootstrap = SMBManagerServer.staffBootstrapState
    if type(bootstrap) == "table" and bootstrap.pending == true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Waiting")
    end
    if self and self.smbManagerServerSnapshotPending == true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Waiting")
    end
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    if type(snapshot) == "table" and snapshot.ok == true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_Authorized")
    end
    if type(bootstrap) == "table" and bootstrap.ok == true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_StaffCommitted")
    end
    if type(bootstrap) == "table" and bootstrap.ok == false then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_StaffRefused") .. " " .. tostring(bootstrap.reason)
    end
    if type(snapshot) == "table" and snapshot.reason == "authority_bootstrap_required" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_StaffBootstrapHint")
    end
    return smbManagerServerPanelText("UI_SMB_ManagerServer_Unavailable")
end

function smbManagerServerAdminTerritoryText()
    local payload = SMBManagerServer.smbGetTerritory and SMBManagerServer.smbGetTerritory() or nil
    if type(payload) ~= "table" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_ShellTerritoryUnavailable"), ""
    end
    if payload.pending == true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_ShellTerritoryWaiting"), ""
    end
    local territory = payload.ok == true and payload.territory or nil
    if type(territory) ~= "table" or territory.ok ~= true then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_ShellTerritoryUnavailable"), ""
    end
    local safehouses = smbManagerServerAdminCollectionCount(territory.safehouses)
    local zones = smbManagerServerAdminCollectionCount(territory.nonPvpZones)
    local factions = smbManagerServerAdminCollectionCount(territory.factions)
    local wars = smbManagerServerAdminCollectionCount(territory.wars)
    local protection = getText("UI_SMB_ManagerServer_ShellTerritorySummary", safehouses, zones)
    local conflict = getText("UI_SMB_ManagerServer_ShellConflictSummary", factions, wars)
    return protection, conflict
end

function smbManagerServerAdminSync(self)
    if not self or self.smbManagerServerShellBuilt ~= true then
        return
    end
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    local capabilities = type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities or {}
    if self.smbManagerServerDetailsButton then
        self.smbManagerServerDetailsButton.enable = SMBManagerServer.smbCanOpenPanel and SMBManagerServer.smbCanOpenPanel() or false
    end
    if self.smbManagerServerRefreshButton then
        self.smbManagerServerRefreshButton.enable = type(SMBManagerServer.smbRequestSnapshot) == "function"
    end
    if self.smbManagerServerTerritoryButton then
        self.smbManagerServerTerritoryButton.enable = type(SMBManagerServer.smbRequestTerritory) == "function" and capabilities.territoryRead ~= false
    end
    if self.smbManagerServerHistoryButton then
        self.smbManagerServerHistoryButton.enable = capabilities.playerHistoryRead == true and type(smbManagerServerPlayerHistoryPanelOpen) == "function"
    end
    if self.smbManagerServerEventsButton then
        self.smbManagerServerEventsButton.enable = capabilities.systemMessage == true and type(smbManagerServerEventPanelOpen) == "function"
    end
    if self.smbManagerServerActionsButton then
        self.smbManagerServerActionsButton.enable = capabilities.playerHistoryRead == true and type(smbManagerServerActionsPanelOpen) == "function"
    end
    if self.smbManagerServerLiveButton then
        self.smbManagerServerLiveButton:setVisible(capabilities.auditRead == true)
        self.smbManagerServerLiveButton.enable = capabilities.auditRead == true and type(smbManagerServerLivePanelOpen) == "function"
    end
    if self.smbManagerServerErrorsButton then
        self.smbManagerServerErrorsButton:setVisible(capabilities.auditRead == true)
        self.smbManagerServerErrorsButton.enable = capabilities.auditRead == true and type(smbManagerServerErrorsPanelOpen) == "function"
    end
    if self.smbManagerServerRadarButton then
        self.smbManagerServerRadarButton.enable = capabilities.playerHistoryRead == true and type(smbManagerServerWorldRadarToggle) == "function"
        self.smbManagerServerRadarButton:setTitle(smbManagerServerPanelText(type(smbManagerServerWorldRadarIsEnabled) == "function" and smbManagerServerWorldRadarIsEnabled()
            and "UI_SMB_ManagerServer_ShellRadarOn" or "UI_SMB_ManagerServer_ShellRadar"))
    end
    if self.smbManagerServerStaffButton then
        local bootstrap = type(snapshot) == "table" and snapshot.ok == false and snapshot.reason == "authority_bootstrap_required"
        self.smbManagerServerStaffButton.enable = bootstrap and SMBManagerServer.smbCanBootstrapStaff()
            or (capabilities.staffManage == true and type(smbManagerServerStaffPanelOpen) == "function")
        self.smbManagerServerStaffButton:setTitle(bootstrap
            and smbManagerServerPanelText("UI_SMB_ManagerServer_StaffBootstrapButton")
            or smbManagerServerPanelText("UI_SMB_ManagerServer_ShellStaff"))
        self.smbManagerServerStaffButton.tooltip = bootstrap
            and smbManagerServerPanelText("UI_SMB_ManagerServer_StaffBootstrapTooltip")
            or smbManagerServerPanelText("UI_SMB_ManagerServer_ShellStaffTooltip")
        self.smbManagerServerStaffButton.smbManagerServerOriginalTooltip = nil
    end
    if self.smbManagerServerClaimsButton then
        self.smbManagerServerClaimsButton.enable = type(smbManagerServerVehicleClaimsOpen) == "function"
    end
    if self.smbManagerServerModeButton and type(SMBManagerServerPlayerMode) == "table" then
        self.smbManagerServerModeButton.enable = SMBManagerServerPlayerMode.smbAvailable()
        self.smbManagerServerModeButton:setTitle(smbManagerServerPanelText(SMBManagerServerPlayerMode.smbLabelKey()))
        self.smbManagerServerModeButton.tooltip = smbManagerServerPanelText(SMBManagerServerPlayerMode.smbTooltipKey())
    end
    if type(SMBManagerServerCapabilityHints) == "table" and type(SMBManagerServerCapabilityHints.smbApply) == "function" then
        pcall(SMBManagerServerCapabilityHints.smbApply, self)
    end
end

function smbManagerServerAdminRefresh(self, territoryOnly)
    local snapshotRequested = false
    local territoryRequested = false
    if territoryOnly ~= true and type(SMBManagerServer.smbRequestSnapshot) == "function" then
        snapshotRequested = SMBManagerServer.smbRequestSnapshot() == true
    end
    if type(SMBManagerServer.smbRequestTerritory) == "function" then
        territoryRequested = SMBManagerServer.smbRequestTerritory() == true
    end
    if self then
        self.smbManagerServerSnapshotPending = snapshotRequested
        self.smbManagerServerTerritoryPending = territoryRequested
    end
    return territoryOnly == true and territoryRequested or (snapshotRequested and territoryRequested)
end

function smbManagerServerAdminAddButton(self, internal, textKey, tooltipKey, x, y, width, height)
    local button = ISButton:new(x, y, width, height, smbManagerServerPanelText(textKey), self, smbManagerServerAdminOnClick)
    button.internal = internal
    button:initialise()
    button:instantiate()
    button.borderColor = self.buttonBorderColor
    button.tooltip = smbManagerServerPanelText(tooltipKey)
    self:addChild(button)
    return button
end

function smbManagerServerAdminReadVanillaButtons(self)
    local buttons = {}
    local top = nil
    local bottom = 0
    local left = nil
    local children = self.getChildrenInOrder and self:getChildrenInOrder() or self:getChildren()
    for _, child in pairs(children or {}) do
        if child ~= self.cancel and (child.Type == "ISButton" or child.isButton == true) and child.internal ~= nil then
            table.insert(buttons, child)
            top = top and math.min(top, child:getY()) or child:getY()
            left = left and math.min(left, child:getX()) or child:getX()
            bottom = math.max(bottom, child:getBottom())
        end
    end
    return buttons, top or SMB_MANAGER_SERVER_ADMIN_MARGIN, left or SMB_MANAGER_SERVER_ADMIN_MARGIN, bottom
end

function smbManagerServerAdminStyleCloseButton(self)
    if not self or not self.cancel then
        return false
    end
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local closeSize = math.max(fontHeight + 8, 24)
    local margin = math.max(6, math.min(SMB_MANAGER_SERVER_ADMIN_MARGIN, math.floor(self:getWidth() * 0.04)))
    self.cancel:setTitle("X")
    self.cancel:setWidth(closeSize)
    self.cancel:setHeight(closeSize)
    self.cancel:setX(math.max(margin, self:getWidth() - margin - closeSize))
    self.cancel:setY(margin)
    self.cancel.tooltip = getText("UI_btn_close")
    self.smbManagerServerCloseButtonSize = closeSize
    if type(SMBManagerServerPlayerMode) == "table" and SMBManagerServerPlayerMode.smbAvailable() then
        local modeWidth = math.max(96, getTextManager():MeasureStringX(UIFont.Small, smbManagerServerPanelText("UI_SMB_ManagerServer_ModePlayer")) + 16)
        if not self.smbManagerServerModeButton then
            self.smbManagerServerModeButton = smbManagerServerAdminAddButton(self, "SMB_MODE",
                SMBManagerServerPlayerMode.smbLabelKey(), SMBManagerServerPlayerMode.smbTooltipKey(),
                0, margin, modeWidth, closeSize)
        end
        self.smbManagerServerModeButton:setWidth(modeWidth)
        self.smbManagerServerModeButton:setHeight(closeSize)
        self.smbManagerServerModeButton:setX(math.max(margin, self.cancel:getX() - margin - modeWidth))
        self.smbManagerServerModeButton:setY(margin)
    end
    return true
end

function smbManagerServerAdminPosition(self, buttons, top, left, originalWidth, originalHeight)
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local headerHeight = fontHeight + 8
    local buttonHeight = buttons[1] and buttons[1]:getHeight() or fontHeight + 6
    local buttonWidth = buttons[1] and buttons[1]:getWidth() or 200
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local wideShift = buttonWidth + SMB_MANAGER_SERVER_ADMIN_COLUMN_GAP
    local wideWidth = originalWidth + wideShift
    local wide = screenWidth >= wideWidth + SMB_MANAGER_SERVER_ADMIN_SCREEN_MARGIN * 2
    local offset = headerHeight
    local statusHeight = fontHeight * 3 + 8
    local compact = false
    if not wide then
        offset = headerHeight + buttonHeight * 6 + SMB_MANAGER_SERVER_ADMIN_GAP * 5 + statusHeight + SMB_MANAGER_SERVER_ADMIN_GAP + headerHeight
        compact = originalHeight + offset > screenHeight - SMB_MANAGER_SERVER_ADMIN_SCREEN_MARGIN * 2
        if compact then
            statusHeight = 0
            offset = headerHeight + buttonHeight * 6 + SMB_MANAGER_SERVER_ADMIN_GAP * 6 + headerHeight
        end
    end
    local extraHeight = 0
    if wide then
        local columnBottom = top + headerHeight + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 10 + buttonHeight
        local needed = columnBottom + SMB_MANAGER_SERVER_ADMIN_GAP * 2 + statusHeight + SMB_MANAGER_SERVER_ADMIN_MARGIN
        if needed > originalHeight + offset then
            extraHeight = needed - originalHeight - offset
        end
    end
    for index = 1, #buttons do
        local child = buttons[index]
        if wide then
            child:setX(child:getX() + wideShift)
        end
        child:setY(child:getY() + offset)
    end
    if wide then
        self:setWidth(wideWidth)
    end
    self:setHeight(originalHeight + offset + extraHeight)
    smbManagerServerAdminStyleCloseButton(self)
    local buttonY = top + headerHeight
    if wide then
        self.smbManagerServerDetailsButton = smbManagerServerAdminAddButton(self, "SMB_DETAILS", "UI_SMB_ManagerServer_ShellDetails", "UI_SMB_ManagerServer_ShellDetailsTooltip", left, buttonY, buttonWidth, buttonHeight)
        self.smbManagerServerHistoryButton = smbManagerServerAdminAddButton(self, "SMB_HISTORY", "UI_SMB_ManagerServer_ShellHistory", "UI_SMB_ManagerServer_ShellHistoryTooltip", left, buttonY + buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP, buttonWidth, buttonHeight)
        self.smbManagerServerClaimsButton = smbManagerServerAdminAddButton(self, "SMB_CLAIMS", "UI_SMB_ManagerServer_ShellClaims", "UI_SMB_ManagerServer_ShellClaimsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 2, buttonWidth, buttonHeight)
        self.smbManagerServerRefreshButton = smbManagerServerAdminAddButton(self, "SMB_REFRESH", "UI_SMB_ManagerServer_ShellRefresh", "UI_SMB_ManagerServer_ShellRefreshTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 3, buttonWidth, buttonHeight)
        self.smbManagerServerTerritoryButton = smbManagerServerAdminAddButton(self, "SMB_TERRITORY", "UI_SMB_ManagerServer_ShellTerritory", "UI_SMB_ManagerServer_ShellTerritoryTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 4, buttonWidth, buttonHeight)
        self.smbManagerServerStaffButton = smbManagerServerAdminAddButton(self, "SMB_STAFF", "UI_SMB_ManagerServer_ShellStaff", "UI_SMB_ManagerServer_ShellStaffTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 5, buttonWidth, buttonHeight)
        self.smbManagerServerRadarButton = smbManagerServerAdminAddButton(self, "SMB_RADAR", "UI_SMB_ManagerServer_ShellRadar", "UI_SMB_ManagerServer_ShellRadarTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 6, buttonWidth, buttonHeight)
        self.smbManagerServerActionsButton = smbManagerServerAdminAddButton(self, "SMB_ACTIONS", "UI_SMB_ManagerServer_ShellActions", "UI_SMB_ManagerServer_ShellActionsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 7, buttonWidth, buttonHeight)
        self.smbManagerServerEventsButton = smbManagerServerAdminAddButton(self, "SMB_EVENTS", "UI_SMB_ManagerServer_ShellEvents", "UI_SMB_ManagerServer_ShellEventsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 8, buttonWidth, buttonHeight)
        self.smbManagerServerLiveButton = smbManagerServerAdminAddButton(self, "SMB_LIVE", "UI_SMB_ManagerServer_ShellLive", "UI_SMB_ManagerServer_ShellLiveTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 9, buttonWidth, buttonHeight)
        self.smbManagerServerErrorsButton = smbManagerServerAdminAddButton(self, "SMB_ERRORS", "UI_SMB_ManagerServer_ShellErrors", "UI_SMB_ManagerServer_ShellErrorsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 10, buttonWidth, buttonHeight)
        self.smbManagerServerFooterY = self:getHeight() - SMB_MANAGER_SERVER_ADMIN_MARGIN - statusHeight - SMB_MANAGER_SERVER_ADMIN_GAP
        self.smbManagerServerFooterWidth = math.max(1, self:getWidth() - left * 2)
        self.smbManagerServerStatusX = left
        self.smbManagerServerStatusY = self.smbManagerServerFooterY + SMB_MANAGER_SERVER_ADMIN_GAP
        self.smbManagerServerVanillaHeaderX = left + wideShift
        self.smbManagerServerVanillaHeaderY = top
        self.smbManagerServerAreaWidth = buttonWidth
        self.smbManagerServerVanillaAreaWidth = originalWidth - SMB_MANAGER_SERVER_ADMIN_MARGIN * 2
    else
        local contentWidth = originalWidth - SMB_MANAGER_SERVER_ADMIN_MARGIN * 2
        local narrowButtonWidth = math.floor((contentWidth - SMB_MANAGER_SERVER_ADMIN_GAP) / 2)
        self.smbManagerServerDetailsButton = smbManagerServerAdminAddButton(self, "SMB_DETAILS", "UI_SMB_ManagerServer_ShellDetails", "UI_SMB_ManagerServer_ShellDetailsTooltip", left, buttonY, narrowButtonWidth, buttonHeight)
        self.smbManagerServerHistoryButton = smbManagerServerAdminAddButton(self, "SMB_HISTORY", "UI_SMB_ManagerServer_ShellHistory", "UI_SMB_ManagerServer_ShellHistoryTooltip", left + narrowButtonWidth + SMB_MANAGER_SERVER_ADMIN_GAP, buttonY, contentWidth - narrowButtonWidth - SMB_MANAGER_SERVER_ADMIN_GAP, buttonHeight)
        self.smbManagerServerClaimsButton = smbManagerServerAdminAddButton(self, "SMB_CLAIMS", "UI_SMB_ManagerServer_ShellClaims", "UI_SMB_ManagerServer_ShellClaimsTooltip", left, buttonY + buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP, narrowButtonWidth, buttonHeight)
        self.smbManagerServerRefreshButton = smbManagerServerAdminAddButton(self, "SMB_REFRESH", "UI_SMB_ManagerServer_ShellRefresh", "UI_SMB_ManagerServer_ShellRefreshTooltip", left + narrowButtonWidth + SMB_MANAGER_SERVER_ADMIN_GAP, buttonY + buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP, contentWidth - narrowButtonWidth - SMB_MANAGER_SERVER_ADMIN_GAP, buttonHeight)
        self.smbManagerServerTerritoryButton = smbManagerServerAdminAddButton(self, "SMB_TERRITORY", "UI_SMB_ManagerServer_ShellTerritory", "UI_SMB_ManagerServer_ShellTerritoryTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 2, narrowButtonWidth, buttonHeight)
        self.smbManagerServerStaffButton = smbManagerServerAdminAddButton(self, "SMB_STAFF", "UI_SMB_ManagerServer_ShellStaff", "UI_SMB_ManagerServer_ShellStaffTooltip", left + narrowButtonWidth + SMB_MANAGER_SERVER_ADMIN_GAP, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 2, contentWidth - narrowButtonWidth - SMB_MANAGER_SERVER_ADMIN_GAP, buttonHeight)
        self.smbManagerServerRadarButton = smbManagerServerAdminAddButton(self, "SMB_RADAR", "UI_SMB_ManagerServer_ShellRadar", "UI_SMB_ManagerServer_ShellRadarTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 3, narrowButtonWidth, buttonHeight)
        self.smbManagerServerActionsButton = smbManagerServerAdminAddButton(self, "SMB_ACTIONS", "UI_SMB_ManagerServer_ShellActions", "UI_SMB_ManagerServer_ShellActionsTooltip", left + narrowButtonWidth + SMB_MANAGER_SERVER_ADMIN_GAP, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 3, contentWidth - narrowButtonWidth - SMB_MANAGER_SERVER_ADMIN_GAP, buttonHeight)
        self.smbManagerServerEventsButton = smbManagerServerAdminAddButton(self, "SMB_EVENTS", "UI_SMB_ManagerServer_ShellEvents", "UI_SMB_ManagerServer_ShellEventsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 4, narrowButtonWidth, buttonHeight)
        self.smbManagerServerLiveButton = smbManagerServerAdminAddButton(self, "SMB_LIVE", "UI_SMB_ManagerServer_ShellLive", "UI_SMB_ManagerServer_ShellLiveTooltip", left + narrowButtonWidth + SMB_MANAGER_SERVER_ADMIN_GAP, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 4, contentWidth - narrowButtonWidth - SMB_MANAGER_SERVER_ADMIN_GAP, buttonHeight)
        self.smbManagerServerErrorsButton = smbManagerServerAdminAddButton(self, "SMB_ERRORS", "UI_SMB_ManagerServer_ShellErrors", "UI_SMB_ManagerServer_ShellErrorsTooltip", left, buttonY + (buttonHeight + SMB_MANAGER_SERVER_ADMIN_GAP) * 5, contentWidth, buttonHeight)
        self.smbManagerServerFooterY = nil
        self.smbManagerServerStatusX = left
        self.smbManagerServerStatusY = buttonY + buttonHeight * 6 + SMB_MANAGER_SERVER_ADMIN_GAP * 5 + 4
        self.smbManagerServerVanillaHeaderX = left
        self.smbManagerServerVanillaHeaderY = top + offset - headerHeight
        self.smbManagerServerAreaWidth = contentWidth
        self.smbManagerServerVanillaAreaWidth = contentWidth
    end
    self.smbManagerServerWide = wide
    self.smbManagerServerCompact = compact
    self.smbManagerServerHeaderX = left
    self.smbManagerServerHeaderY = top
    self.smbManagerServerContentTop = top
    local centeredX = math.floor((screenWidth - self:getWidth()) / 2)
    local centeredY = math.floor((screenHeight - self:getHeight()) / 2)
    self:setX(math.max(SMB_MANAGER_SERVER_ADMIN_SCREEN_MARGIN, centeredX))
    self:setY(math.max(SMB_MANAGER_SERVER_ADMIN_SCREEN_MARGIN, centeredY))
end

function smbManagerServerAdminTryBuild(self)
    if not self or self.smbManagerServerShellBuilt == true or not self.cancel then
        return false
    end
    local originalWidth = self.smbManagerServerOriginalWidth or self:getWidth()
    local originalHeight = self.smbManagerServerOriginalHeight or self:getHeight()
    local buttons, top, left = smbManagerServerAdminReadVanillaButtons(self)
    if #buttons == 0 then
        return false
    end
    self.smbManagerServerOriginalWidth = originalWidth
    self.smbManagerServerOriginalHeight = originalHeight
    self.smbManagerServerShellBuilt = true
    smbManagerServerAdminPosition(self, buttons, top, left, originalWidth, originalHeight)
    smbManagerServerAdminSync(self)
    smbManagerServerAdminRefresh(self, false)
    return true
end

function smbManagerServerAdminCreate(self)
    if self.smbManagerServerShellBuilt == true then
        return
    end
    SMB_MANAGER_SERVER_ADMIN_ORIGINAL_CREATE(self)
    smbManagerServerAdminTryBuild(self)
end

function smbManagerServerAdminRender(self)
    SMB_MANAGER_SERVER_ADMIN_ORIGINAL_RENDER(self)
    if self.smbManagerServerShellBuilt ~= true then
        smbManagerServerAdminTryBuild(self)
    end
    if self.smbManagerServerShellBuilt ~= true then
        return
    end
    smbManagerServerAdminStyleCloseButton(self)
    if self.smbManagerServerWide == true then
        local dividerX = self.smbManagerServerVanillaHeaderX - math.floor(SMB_MANAGER_SERVER_ADMIN_COLUMN_GAP / 2)
        local dividerBottom = self.smbManagerServerFooterY or (self:getHeight() - 12)
        self:drawRect(dividerX, self.smbManagerServerContentTop, 1, math.max(1, dividerBottom - self.smbManagerServerContentTop), 0.55, 0.42, 0.42, 0.42)
        if self.smbManagerServerFooterY then
            self:drawRect(self.smbManagerServerHeaderX, self.smbManagerServerFooterY, self.smbManagerServerFooterWidth or 1, 1, 0.55, 0.42, 0.42, 0.42)
        end
    else
        local dividerY = self.smbManagerServerVanillaHeaderY - math.floor(SMB_MANAGER_SERVER_ADMIN_GAP / 2)
        self:drawRect(self.smbManagerServerHeaderX, dividerY, self.smbManagerServerVanillaAreaWidth, 1, 0.55, 0.42, 0.42, 0.42)
    end
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_ShellSMBSection"), self.smbManagerServerHeaderX, self.smbManagerServerHeaderY, 1, 0.8, 0.35, 1, UIFont.Small)
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_ShellVanillaSection"), self.smbManagerServerVanillaHeaderX, self.smbManagerServerVanillaHeaderY, 0.8, 0.8, 0.8, 1, UIFont.Small)
    if self.smbManagerServerCompact == true then
        return
    end
    local snapshotText = getText("UI_SMB_ManagerServer_ShellStatus", smbManagerServerAdminSnapshotText(self))
    local territoryText, conflictText = smbManagerServerAdminTerritoryText()
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    if self.smbManagerServerFooterY then
        local parts = {snapshotText, territoryText}
        if conflictText ~= "" then
            parts[#parts + 1] = conflictText
        end
        local single = table.concat(parts, "     ")
        local room = self.smbManagerServerFooterWidth or 0
        if getTextManager():MeasureStringX(UIFont.Small, single) <= room then
            self:drawText(single, self.smbManagerServerStatusX, self.smbManagerServerStatusY, 0.74, 0.74, 0.74, 1, UIFont.Small)
            return
        end
    end
    self:drawText(snapshotText, self.smbManagerServerStatusX, self.smbManagerServerStatusY, 0.78, 0.78, 0.78, 1, UIFont.Small)
    self:drawText(territoryText, self.smbManagerServerStatusX, self.smbManagerServerStatusY + fontHeight, 0.68, 0.68, 0.68, 1, UIFont.Small)
    if conflictText ~= "" then
        self:drawText(conflictText, self.smbManagerServerStatusX, self.smbManagerServerStatusY + fontHeight * 2, 0.68, 0.68, 0.68, 1, UIFont.Small)
    end
end

function smbManagerServerAdminUpdateButtons(self)
    SMB_MANAGER_SERVER_ADMIN_ORIGINAL_UPDATE(self)
    smbManagerServerAdminSync(self)
end

function smbManagerServerAdminEnsureHooks()
    if type(ISAdminPanelUI) ~= "table" then
        return false
    end
    if SMB_MANAGER_SERVER_ADMIN_PATCHED_CLASS == ISAdminPanelUI then
        return true
    end
    local originalCreate = ISAdminPanelUI.create
    local originalRender = ISAdminPanelUI.render
    local originalUpdate = ISAdminPanelUI.updateButtons
    if originalCreate ~= smbManagerServerAdminCreate and type(originalCreate) == "function" then
        SMB_MANAGER_SERVER_ADMIN_ORIGINAL_CREATE = originalCreate
    end
    if originalRender ~= smbManagerServerAdminRender and type(originalRender) == "function" then
        SMB_MANAGER_SERVER_ADMIN_ORIGINAL_RENDER = originalRender
    end
    if originalUpdate ~= smbManagerServerAdminUpdateButtons and type(originalUpdate) == "function" then
        SMB_MANAGER_SERVER_ADMIN_ORIGINAL_UPDATE = originalUpdate
    end
    rawset(ISAdminPanelUI, "create", smbManagerServerAdminCreate)
    rawset(ISAdminPanelUI, "render", smbManagerServerAdminRender)
    rawset(ISAdminPanelUI, "updateButtons", smbManagerServerAdminUpdateButtons)
    rawset(ISAdminPanelUI, "smbManagerServerShellPatched", true)
    SMB_MANAGER_SERVER_ADMIN_PATCHED_CLASS = ISAdminPanelUI
    return true
end

function smbManagerServerAdminOnClick(self, button)
    if not button then
        return
    end
    if button.internal == "SMB_MODE" then
        if type(SMBManagerServerPlayerMode) == "table" then
            SMBManagerServerPlayerMode.smbToggle()
        end
        smbManagerServerAdminSync(self)
    elseif button.internal == "SMB_DETAILS" then
        if self.close then
            self:close()
        end
        smbManagerServerPanelOpen()
    elseif button.internal == "SMB_HISTORY" then
        if self.close then
            self:close()
        end
        smbManagerServerPlayerHistoryPanelOpen()
    elseif button.internal == "SMB_LIVE" then
        if type(smbManagerServerLivePanelOpen) ~= "function" then
            return
        end
        if self.close then
            self:close()
        end
        smbManagerServerLivePanelOpen()
    elseif button.internal == "SMB_ERRORS" then
        if type(smbManagerServerErrorsPanelOpen) ~= "function" then
            return
        end
        if self.close then
            self:close()
        end
        smbManagerServerErrorsPanelOpen()
    elseif button.internal == "SMB_CLAIMS" then
        if self.close then
            self:close()
        end
        smbManagerServerVehicleClaimsOpen(true)
    elseif button.internal == "SMB_EVENTS" then
        if type(smbManagerServerEventPanelOpen) ~= "function" then
            return
        end
        if self.close then
            self:close()
        end
        smbManagerServerEventPanelOpen()
    elseif button.internal == "SMB_ACTIONS" then
        if type(smbManagerServerActionsPanelOpen) ~= "function" then
            return
        end
        if self.close then
            self:close()
        end
        smbManagerServerActionsPanelOpen()
    elseif button.internal == "SMB_RADAR" then
        if type(smbManagerServerWorldRadarToggle) ~= "function" then
            return
        end
        smbManagerServerWorldRadarToggle()
        smbManagerServerAdminRefresh(self, false)
    elseif button.internal == "SMB_STAFF" then
        if type(SMBManagerServer.smbCanBootstrapStaff) == "function" and SMBManagerServer.smbCanBootstrapStaff() then
            smbManagerServerPanelBootstrap(self)
            return
        end
        if type(smbManagerServerStaffPanelOpen) ~= "function" then
            return
        end
        if self.close then
            self:close()
        end
        smbManagerServerStaffPanelOpen()
    elseif button.internal == "SMB_REFRESH" then
        smbManagerServerAdminRefresh(self, false)
    elseif button.internal == "SMB_TERRITORY" then
        smbManagerServerAdminRefresh(self, true)
    end
end

function smbManagerServerPanelDrawPlayers(self, snapshot, x, y, width)
    local players = type(snapshot) == "table" and snapshot.players or nil
    local lineHeight = getTextManager():getFontHeight(UIFont.Small) + 2
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_Players"), x, y, 1, 0.8, 0.35, 1, UIFont.Small)
    y = y + lineHeight + 8
    if type(players) ~= "table" or #players == 0 then
        self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_NoPlayers"), width, UIFont.Small), x, y, 0.75, 0.75, 0.75, 1, UIFont.Small)
        return y + lineHeight + SMB_MANAGER_SERVER_PANEL_GAP
    end
    local limit = math.min(#players, SMB_MANAGER_SERVER_PANEL_PLAYER_LIMIT)
    for index = 1, limit do
        local entry = players[index]
        local name = type(entry) == "table" and tostring(entry.username or "unknown") or "unknown"
        local access = type(entry) == "table" and entry.accessLevel or nil
        local permissions = type(entry) == "table" and entry.permissions or nil
        local permissionText = smbManagerServerPanelPermissionText(permissions)
        if type(access) == "string" and access ~= "" then
            name = name .. " (" .. access .. ")"
        end
        local rowY = y
        local stacked = width < 480
        local nameWidth = stacked and width or math.max(120, math.floor(width * 0.34))
        local permissionX = stacked and x or x + nameWidth + SMB_MANAGER_SERVER_PANEL_GAP
        local permissionWidth = stacked and width or math.max(0, width - nameWidth - SMB_MANAGER_SERVER_PANEL_GAP)
        local permissionY = stacked and rowY + lineHeight or rowY
        local permissionLines = smbManagerServerPanelWrapText(permissionText, permissionWidth, UIFont.Small, stacked and 2 or 2)
        local rowHeight = stacked and (lineHeight * (1 + #permissionLines) + SMB_MANAGER_SERVER_PANEL_GAP) or math.max(SMB_MANAGER_SERVER_PANEL_ROW_HEIGHT, #permissionLines * lineHeight + SMB_MANAGER_SERVER_PANEL_GAP)
        if index % 2 == 0 then
            self:drawRect(x - 4, rowY - 3, width + 4, rowHeight, 0.12, 0.12, 0.12, 0.35)
        end
        self:drawText(smbManagerServerPanelFitText(name, nameWidth, UIFont.Small), x, rowY, 0.92, 0.92, 0.92, 1, UIFont.Small)
        for lineIndex = 1, #permissionLines do
            self:drawText(permissionLines[lineIndex], permissionX, permissionY + (lineIndex - 1) * lineHeight, 0.65, 0.65, 0.65, 1, UIFont.Small)
        end
        y = y + rowHeight
    end
    if #players > limit then
        self:drawText("+" .. tostring(#players - limit), x, y, 0.7, 0.7, 0.7, 1, UIFont.Small)
        y = y + lineHeight
    end
    return y + SMB_MANAGER_SERVER_PANEL_GAP
end

function smbManagerServerPanelSyntheticMessageGetText(self)
    return self.text
end

function smbManagerServerPanelSyntheticMessageSetText(self, text)
    self.text = text
end

function smbManagerServerPanelSyntheticMessageGetAuthor(self)
    return self.author
end

function smbManagerServerPanelSyntheticMessageIsShowAuthor(self)
    return true
end

function smbManagerServerPanelSyntheticMessageGetTextWithPrefix(self)
    return self.author .. ": " .. self.text
end

function smbManagerServerPanelSyntheticMessage(message)
    message.getText = smbManagerServerPanelSyntheticMessageGetText
    message.setText = smbManagerServerPanelSyntheticMessageSetText
    message.getAuthor = smbManagerServerPanelSyntheticMessageGetAuthor
    message.isShowAuthor = smbManagerServerPanelSyntheticMessageIsShowAuthor
    message.getTextWithPrefix = smbManagerServerPanelSyntheticMessageGetTextWithPrefix
    return message
end

function smbManagerServerPanelFindChatTab()
    if type(ISChat) ~= "table" or type(ISChat.instance) ~= "table" or type(ISChat.instance.tabs) ~= "table" then
        return nil
    end
    for _, tab in ipairs(ISChat.instance.tabs) do
        local title = string.lower(tostring(tab.tabTitle or ""))
        if string.find(title, "server", 1, true) then
            return tab.tabID
        end
    end
    local active = ISChat.instance.chatText
    return active and active.tabID or nil
end

function smbManagerServerPanelInjectVanillaChat(payload)
    if type(payload) ~= "table" or payload.ok ~= true or type(payload.text) ~= "string" then
        return false
    end
    local message = smbManagerServerPanelSyntheticMessage({author = tostring(payload.author or "Server"), text = payload.text})
    local tabID = smbManagerServerPanelFindChatTab()
    local delivered = false
    if type(ISChat) == "table" and type(ISChat.addLineInChat) == "function" and tabID ~= nil then
        local ok = pcall(ISChat.addLineInChat, message, tabID)
        delivered = ok
    end
    if not delivered and type(ISAlert) == "table" and type(ISAlert.getAlert) == "function" then
        local ok = pcall(ISAlert.getAlert, message, tabID)
        delivered = delivered or ok
    end
    return delivered
end

function smbManagerServerPanelDrawSystemMessage(self, x, y, width)
    local lineHeight = getTextManager():getFontHeight(UIFont.Small) + 2
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_SystemMessages"), x, y, 1, 0.8, 0.35, 1, UIFont.Small)
    local payload = self.systemMessagePayload
    local state = self.systemMessageState or "idle"
    local status = smbManagerServerPanelText("UI_SMB_ManagerServer_SystemIdle")
    if state == "waiting" then
        status = smbManagerServerPanelText("UI_SMB_ManagerServer_SystemWaiting")
    elseif state == "sent" and payload and payload.text then
        status = tostring(payload.author or "Server") .. ": " .. smbManagerServerPanelDisplayMessage(payload.text)
    elseif state == "denied" then
        status = smbManagerServerPanelText("UI_SMB_ManagerServer_SystemDenied")
    elseif state == "unavailable" then
        status = smbManagerServerPanelText("UI_SMB_ManagerServer_SystemUnavailable")
    end
    local lines = smbManagerServerPanelWrapText(status, width - 8, UIFont.Small, 2)
    local cardY = y + lineHeight + 6
    local cardHeight = #lines * lineHeight + 12
    self:drawRect(x - 4, cardY, width + 4, cardHeight, 0.08, 0.08, 0.08, 0.45)
    for index = 1, #lines do
        self:drawText(lines[index], x, cardY + 6 + (index - 1) * lineHeight, 0.85, 0.85, 0.85, 1, UIFont.Small)
    end
    return cardY + cardHeight + SMB_MANAGER_SERVER_PANEL_GAP
end

function smbManagerServerPanelOperationText(payload)
    if type(payload) ~= "table" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationIdle")
    end
    local phase = payload.phase
    if phase == "confirm" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationConfirm")
    elseif phase == "requesting" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationWaiting")
    elseif phase == "scheduled" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationScheduled") .. " (" .. tostring(payload.remainingSeconds or payload.countdownSeconds or 0) .. "s)"
    elseif phase == "saving" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationSaving")
    elseif phase == "closing" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationClosing")
    elseif phase == "completed" then
        if payload.operation == SMBManagerServer.OPERATION_SAVE then
            return smbManagerServerPanelText("UI_SMB_ManagerServer_SaveConfirmed")
        end
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationCompleted")
    elseif phase == "cancelled" then
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationCancelled")
    elseif phase == "failed" or phase == "rejected" then
        if payload.reason == "save_completion_unavailable" then
            return smbManagerServerPanelText("UI_SMB_ManagerServer_SaveCompletionUnavailable")
        elseif payload.reason == "save_not_confirmed" then
            return smbManagerServerPanelText("UI_SMB_ManagerServer_SaveNotConfirmed")
        elseif payload.reason == "save_request_failed" then
            return smbManagerServerPanelText("UI_SMB_ManagerServer_SaveRequestFailed")
        end
        return smbManagerServerPanelText("UI_SMB_ManagerServer_OperationFailed") .. ": " .. tostring(payload.reason or "unknown")
    end
    return tostring(phase or smbManagerServerPanelText("UI_SMB_ManagerServer_OperationIdle"))
end

function smbManagerServerPanelDrawOperation(self, x, y, width)
    local lineHeight = getTextManager():getFontHeight(UIFont.Small) + 2
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_Operations"), x, y, 1, 0.8, 0.35, 1, UIFont.Small)
    local payload = self.operationPayload or SMBManagerServer.operationState
    local status = smbManagerServerPanelOperationText(payload)
    local cardY = y + lineHeight + 6
    local auditText = ""
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    local audit = type(snapshot) == "table" and snapshot.audit or nil
    if type(audit) == "table" then
        auditText = smbManagerServerPanelText("UI_SMB_ManagerServer_Audit") .. ": " .. tostring(audit.health or "unknown")
    end
    local stacked = width < 480
    local statusWidth = stacked and width - 8 or math.max(120, math.floor(width * 0.68))
    local statusLines = smbManagerServerPanelWrapText(status, statusWidth, UIFont.Small, 2)
    local auditLines = auditText ~= "" and smbManagerServerPanelWrapText(auditText, stacked and width - 8 or width - statusWidth - SMB_MANAGER_SERVER_PANEL_GAP, UIFont.Small, 1) or {}
    local cardLines = stacked and (#statusLines + #auditLines) or math.max(#statusLines, #auditLines)
    local cardHeight = math.max(lineHeight, cardLines * lineHeight) + 12
    self:drawRect(x - 4, cardY, width + 4, cardHeight, 0.08, 0.08, 0.08, 0.45)
    for index = 1, #statusLines do
        self:drawText(statusLines[index], x, cardY + 6 + (index - 1) * lineHeight, 0.85, 0.85, 0.85, 1, UIFont.Small)
    end
    local auditY = stacked and cardY + 6 + #statusLines * lineHeight or cardY + 6
    local auditX = stacked and x or x + statusWidth + SMB_MANAGER_SERVER_PANEL_GAP
    for index = 1, #auditLines do
        self:drawText(auditLines[index], auditX, auditY + (index - 1) * lineHeight, 0.65, 0.65, 0.65, 1, UIFont.Small)
    end
    return cardY + cardHeight + SMB_MANAGER_SERVER_PANEL_GAP
end

function smbManagerServerPanelDrawHealth(self, snapshot, x, y, width)
    local health = type(snapshot) == "table" and snapshot.health or nil
    local lineHeight = getTextManager():getFontHeight(UIFont.Small) + 2
    self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_Health"), x, y, 1, 0.8, 0.35, 1, UIFont.Small)
    if type(health) ~= "table" then
        self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_HealthUnavailable"), width, UIFont.Small), x, y + lineHeight + 6, 0.75, 0.75, 0.75, 1, UIFont.Small)
        return y + lineHeight * 2 + 12
    end
    local status = tostring(health.status or "unknown")
    local modset = type(health.modset) == "table" and health.modset or {}
    local workshop = type(health.workshop) == "table" and health.workshop or {}
    local compatibility = type(health.compatibility) == "table" and health.compatibility or {}
    local audit = type(health.audit) == "table" and health.audit or {}
    local rowY = y + lineHeight + 6
    local fields = {
        {smbManagerServerPanelText("UI_SMB_ManagerServer_HealthStatus"), status},
        {smbManagerServerPanelText("UI_SMB_ManagerServer_Modset"), tostring(modset.status or "unknown")},
        {smbManagerServerPanelText("UI_SMB_ManagerServer_Workshop"), tostring(workshop.status or "unknown")},
        {smbManagerServerPanelText("UI_SMB_ManagerServer_Compatibility"), tostring(compatibility.status or "unknown")},
        {smbManagerServerPanelText("UI_SMB_ManagerServer_Audit"), tostring(audit.health or "unknown")},
        {smbManagerServerPanelText("UI_SMB_ManagerServer_AuditEvents"), tostring(audit.sequence or 0)}
    }
    for index = 1, #fields do
        smbManagerServerPanelDrawField(self, fields[index][1], fields[index][2], x, rowY, width)
        rowY = rowY + lineHeight + 3
    end
    local auditPayload = self.auditPayload
    if type(auditPayload) == "table" and auditPayload.ok == true then
        local result = auditPayload.mode == "export" and (smbManagerServerPanelText("UI_SMB_ManagerServer_ExportReady") .. ": " .. tostring(auditPayload.exportFile or ""))
            or (smbManagerServerPanelText("UI_SMB_ManagerServer_AuditWindow") .. ": " .. tostring(auditPayload.count or 0) .. "/" .. tostring(auditPayload.contentHash or ""))
        rowY = smbManagerServerPanelDrawWrapped(self, result, x, rowY, width, 2, 0.62, 0.78, 0.62, 1, UIFont.Small)
    elseif type(auditPayload) == "table" and auditPayload.reason then
        rowY = smbManagerServerPanelDrawWrapped(self, smbManagerServerPanelText("UI_SMB_ManagerServer_AuditRequestFailed") .. ": " .. tostring(auditPayload.reason), x, rowY, width, 2, 0.75, 0.45, 0.35, 1, UIFont.Small)
    end
    return rowY + SMB_MANAGER_SERVER_PANEL_GAP
end

function smbManagerServerPanelSyncComposer(self)
    if not self.messageEntry or not self.sendButton then
        return
    end
    local visible = self.systemMessageCapability == true
    self.messageEntry:setVisible(visible)
    self.sendButton:setVisible(visible)
end

function smbManagerServerPanelSyncOperations(self)
    if not self then
        return
    end
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    local capabilities = type(snapshot) == "table" and snapshot.capabilities or {}
    if self.saveButton then
        self.saveButton:setVisible(capabilities.save == true)
    end
    if self.shutdownButton then
        self.shutdownButton:setVisible(capabilities.shutdown == true)
    end
    if self.restartButton then
        self.restartButton:setVisible(capabilities.restart == true)
    end
    local operation = SMBManagerServer.operationState
    if type(operation) == "table" and operation.pending == true then
        self.operationPayload = operation
    end
    if self.cancelButton then
        local cancellable = type(self.operationPayload) == "table"
            and self.operationPayload.phase == "scheduled"
            and self.operationPayload.operationId ~= nil
        self.cancelButton:setVisible(cancellable)
    end
end

function smbManagerServerPanelSyncAudit(self)
    if not self then
        return
    end
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    local capabilities = type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities or {}
    local canRead = capabilities.auditRead == true
    local canExport = capabilities.auditExport == true
    if self.auditWindowButton then
        self.auditWindowButton:setVisible(canRead)
    end
    if self.auditRetentionButton then
        self.auditRetentionButton:setVisible(canRead)
    end
    if self.auditExportButton then
        self.auditExportButton:setVisible(canExport)
    end
    if self.auditOlderButton then
        local payload = self.auditPayload
        self.auditOlderButton:setVisible(canRead and type(payload) == "table" and payload.hasMore == true and payload.nextCursor ~= nil)
    end
    local signature = tostring(canRead) .. ":" .. tostring(canExport)
    if self.smbManagerServerAuditVisibility ~= signature then
        self.smbManagerServerAuditVisibility = signature
    end
end

function smbManagerServerPanelSetControl(control, x, y, width, height)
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
end

function smbManagerServerPanelGridPosition(index, columns, x, y, width, height, gap)
    local column = math.fmod(index - 1, columns)
    local row = math.floor((index - 1) / columns)
    local cellWidth = math.floor((width - gap * (columns - 1)) / columns)
    return x + column * (cellWidth + gap), y + row * (height + gap), cellWidth
end

function smbManagerServerPanelGridColumns(width, gap, maximum, labels, additionalWidth)
    local required = SMB_MANAGER_SERVER_PANEL_MIN_BUTTON_WIDTH
    for index = 1, #labels do
        required = math.max(required, smbManagerServerPanelMeasure(smbManagerServerPanelText(labels[index]), UIFont.Small) + 20)
    end
    required = math.max(required, tonumber(additionalWidth) or 0)
    return math.min(maximum, math.max(1, math.floor((width + gap) / (required + gap))))
end

function smbManagerServerPanelLayout(self, force)
    local width = self:getWidth()
    local height = self:getHeight()
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local mediumHeight = getTextManager():getFontHeight(UIFont.Medium)
    local messageVisible = self.systemMessageCapability == true
    local auditVisible = self.smbManagerServerAuditVisibility == "true:true"
        or self.smbManagerServerAuditVisibility == "true:false"
        or self.smbManagerServerAuditVisibility == "false:true"
    local key = tostring(width) .. ":" .. tostring(height) .. ":" .. tostring(smallHeight) .. ":" .. tostring(mediumHeight) .. ":" .. tostring(messageVisible) .. ":" .. tostring(auditVisible)
    if force ~= true and self.smbManagerServerLayoutKey == key and type(self.smbManagerServerLayout) == "table" then
        return self.smbManagerServerLayout
    end
    local margin = math.min(SMB_MANAGER_SERVER_PANEL_INNER_MARGIN, math.max(8, math.floor(width * 0.04)))
    local gap = math.min(SMB_MANAGER_SERVER_PANEL_GAP, math.max(4, math.floor(width * 0.015)))
    local contentWidth = math.max(1, width - margin * 2)
    local buttonHeight = smallHeight + 8
    local labelHeight = smallHeight + 6
    local operationLabels = {"UI_SMB_ManagerServer_Save", "UI_SMB_ManagerServer_Shutdown", "UI_SMB_ManagerServer_Restart", "UI_SMB_ManagerServer_Cancel"}
    local auditLabels = {"UI_SMB_ManagerServer_AuditWindowButton", "UI_SMB_ManagerServer_AuditExportButton", "UI_SMB_ManagerServer_AuditRetentionButton", "UI_SMB_ManagerServer_AuditOlderButton"}
    local bottomLabels = {"UI_SMB_ManagerServer_Refresh", "UI_SMB_ManagerServer_SendMessage"}
    local countdownMinimum = smbManagerServerPanelMeasure(smbManagerServerPanelText("UI_SMB_ManagerServer_Countdown"), UIFont.Small) + gap + 48
    local operationColumns = smbManagerServerPanelGridColumns(contentWidth, gap, 5, operationLabels, countdownMinimum)
    local auditColumns = smbManagerServerPanelGridColumns(contentWidth, gap, 4, auditLabels, 0)
    local bottomColumns = smbManagerServerPanelGridColumns(contentWidth, gap, 2, bottomLabels, 0)
    local operationRows = math.ceil(5 / operationColumns)
    local auditRows = auditVisible and math.ceil(4 / auditColumns) or 0
    local bottomRows = math.ceil(2 / bottomColumns)
    local messageHeight = messageVisible and (labelHeight + buttonHeight + 4 + gap) or 0
    local auditHeight = auditVisible and (labelHeight + auditRows * buttonHeight + math.max(0, auditRows - 1) * gap + gap) or 0
    local footerHeight = labelHeight + operationRows * buttonHeight + math.max(0, operationRows - 1) * gap + gap
        + auditHeight + messageHeight + bottomRows * buttonHeight + math.max(0, bottomRows - 1) * gap
    local titleY = 12
    local statusY = titleY + mediumHeight + 10
    local dividerY = statusY + smallHeight + 8
    local bodyTop = dividerY + 10
    local footerTop = math.max(bodyTop + 30, height - margin - footerHeight)
    local bodyBottom = math.max(bodyTop + 1, footerTop - gap)
    local layout = {
        margin = margin,
        gap = gap,
        contentWidth = contentWidth,
        buttonHeight = buttonHeight,
        labelHeight = labelHeight,
        titleY = titleY,
        statusY = statusY,
        dividerY = dividerY,
        bodyTop = bodyTop,
        bodyBottom = bodyBottom,
        bodyHeight = math.max(1, bodyBottom - bodyTop),
        footerTop = footerTop
    }
    local closeSize = math.max(buttonHeight, smallHeight + 10)
    smbManagerServerPanelSetControl(self.closeButton, width - margin - closeSize, titleY, closeSize, closeSize)
    layout.titleWidth = math.max(1, contentWidth - closeSize - gap)
    local y = footerTop
    layout.operationControlsLabelY = y
    y = y + labelHeight
    local operationControls = {self.saveButton, self.shutdownButton, self.restartButton, self.cancelButton}
    for index = 1, #operationControls do
        local controlX, controlY, controlWidth = smbManagerServerPanelGridPosition(index, operationColumns, margin, y, contentWidth, buttonHeight, gap)
        smbManagerServerPanelSetControl(operationControls[index], controlX, controlY, controlWidth, buttonHeight)
    end
    local countdownX, countdownY, countdownWidth = smbManagerServerPanelGridPosition(5, operationColumns, margin, y, contentWidth, buttonHeight, gap)
    local countdownEntryWidth = math.min(62, math.max(44, math.floor(countdownWidth * 0.38)))
    smbManagerServerPanelSetControl(self.operationCountdownEntry, countdownX + countdownWidth - countdownEntryWidth, countdownY, countdownEntryWidth, buttonHeight)
    layout.countdownLabelX = countdownX
    layout.countdownLabelY = countdownY + math.floor((buttonHeight - smallHeight) / 2)
    layout.countdownLabelWidth = math.max(0, countdownWidth - countdownEntryWidth - gap)
    y = y + operationRows * buttonHeight + math.max(0, operationRows - 1) * gap + gap
    if auditVisible then
        layout.auditControlsLabelY = y
        y = y + labelHeight
        local auditControls = {self.auditWindowButton, self.auditExportButton, self.auditRetentionButton, self.auditOlderButton}
        for index = 1, #auditControls do
            local controlX, controlY, controlWidth = smbManagerServerPanelGridPosition(index, auditColumns, margin, y, contentWidth, buttonHeight, gap)
            smbManagerServerPanelSetControl(auditControls[index], controlX, controlY, controlWidth, buttonHeight)
        end
        y = y + auditRows * buttonHeight + math.max(0, auditRows - 1) * gap + gap
    else
        layout.auditControlsLabelY = nil
    end
    if messageVisible then
        layout.messageLabelY = y
        y = y + labelHeight
        smbManagerServerPanelSetControl(self.messageEntry, margin, y, contentWidth, buttonHeight + 4)
        y = y + buttonHeight + 4 + gap
    else
        layout.messageLabelY = nil
    end
    local bottomControls = {self.refreshButton, self.sendButton}
    for index = 1, #bottomControls do
        local controlX, controlY, controlWidth = smbManagerServerPanelGridPosition(index, bottomColumns, margin, y, contentWidth, buttonHeight, gap)
        smbManagerServerPanelSetControl(bottomControls[index], controlX, controlY, controlWidth, buttonHeight)
    end
    layout.footerBottom = y + bottomRows * buttonHeight + math.max(0, bottomRows - 1) * gap
    self.smbManagerServerLayoutKey = key
    self.smbManagerServerLayout = layout
    return layout
end

function smbManagerServerPanelOnMouseWheel(self, delta)
    local maximum = math.max(0, tonumber(self.smbManagerServerMaximumScroll) or 0)
    if maximum <= 0 then
        return false
    end
    local current = math.max(0, tonumber(self.smbManagerServerScroll) or 0)
    self.smbManagerServerScroll = math.max(0, math.min(maximum, current + delta * 40))
    return true
end

function smbManagerServerPanelDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_PANEL_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_PANEL_MARGIN * 2)
    local preferredWidth = math.max(SMB_MANAGER_SERVER_PANEL_MIN_SIZE, math.floor(screenWidth * 0.9))
    local preferredHeight = math.max(SMB_MANAGER_SERVER_PANEL_MIN_SIZE, math.floor(screenHeight * 0.86))
    return math.min(SMB_MANAGER_SERVER_PANEL_WIDTH, availableWidth, preferredWidth), math.min(SMB_MANAGER_SERVER_PANEL_HEIGHT, availableHeight, preferredHeight)
end

function smbManagerServerPanelFitViewport(self, force)
    if not self then
        return false
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbManagerServerViewportKey == key then
        return false
    end
    local width, height = smbManagerServerPanelDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(0, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(0, math.floor((screenHeight - height) / 2)))
    self.smbManagerServerViewportKey = key
    self.smbManagerServerLayoutKey = nil
    smbManagerServerPanelLayout(self, true)
    return true
end

function smbManagerServerPanelPrerender(self)
    ISPanel.prerender(self)
    local layout = smbManagerServerPanelLayout(self, false)
    local snapshot = smbManagerServerPanelSnapshot(self)
    local status, red, green, blue, alpha = smbManagerServerPanelStatus(self, snapshot)
    local x = layout.margin
    local width = layout.contentWidth
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local lineHeight = smallHeight + 2
    self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_Name"), layout.titleWidth, UIFont.Medium), x, layout.titleY, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(smbManagerServerPanelFitText(status, width, UIFont.Small), x, layout.statusY, red, green, blue, alpha, UIFont.Small)
    self:drawRect(x, layout.dividerY, width, 1, 0.45, 0.45, 0.45, 0.7)
    self:drawRect(x, layout.footerTop - math.max(2, math.floor(layout.gap / 2)), width, 1, 0.35, 0.35, 0.35, 0.55)
    local maximum = math.max(0, tonumber(self.smbManagerServerMaximumScroll) or 0)
    self.smbManagerServerScroll = math.max(0, math.min(maximum, tonumber(self.smbManagerServerScroll) or 0))
    local scroll = self.smbManagerServerScroll
    local y = layout.bodyTop - scroll
    if self.setStencilRect then
        self:setStencilRect(x, layout.bodyTop, width, layout.bodyHeight)
    end
    if type(snapshot) == "table" and snapshot.ok == true then
        local server = type(snapshot.server) == "table" and snapshot.server or {}
        local world = type(snapshot.world) == "table" and snapshot.world or {}
        local ready = server.ready == true and smbManagerServerPanelText("UI_SMB_ManagerServer_Ready") or smbManagerServerPanelText("UI_SMB_ManagerServer_NotReady")
        local build = server.build or smbManagerServerPanelText("UI_SMB_ManagerServer_Unknown")
        local worldTime = smbManagerServerPanelNumber(world.timeOfDay, smbManagerServerPanelText("UI_SMB_ManagerServer_Unknown"))
        local worldAge = smbManagerServerPanelNumber(world.worldAgeHours, smbManagerServerPanelText("UI_SMB_ManagerServer_Unknown"))
        local wide = width >= 680
        local columnGap = math.max(layout.gap * 2, 20)
        local overviewWidth = wide and math.floor((width - columnGap) * 0.42) or width
        local healthWidth = wide and width - overviewWidth - columnGap or width
        local overviewX = x
        local healthX = wide and x + overviewWidth + columnGap or x
        local overviewY = y
        self:drawText(smbManagerServerPanelText("UI_SMB_ManagerServer_Snapshot"), overviewX, overviewY, 1, 0.8, 0.35, 1, UIFont.Small)
        local fieldY = overviewY + lineHeight + 8
        smbManagerServerPanelDrawField(self, smbManagerServerPanelText("UI_SMB_ManagerServer_Status"), ready, overviewX, fieldY, overviewWidth)
        fieldY = fieldY + lineHeight + 5
        smbManagerServerPanelDrawField(self, smbManagerServerPanelText("UI_SMB_ManagerServer_Build"), build, overviewX, fieldY, overviewWidth)
        fieldY = fieldY + lineHeight + 5
        smbManagerServerPanelDrawField(self, smbManagerServerPanelText("UI_SMB_ManagerServer_WorldTime"), worldTime, overviewX, fieldY, overviewWidth)
        fieldY = fieldY + lineHeight + 5
        smbManagerServerPanelDrawField(self, smbManagerServerPanelText("UI_SMB_ManagerServer_WorldAge"), worldAge, overviewX, fieldY, overviewWidth)
        local overviewBottom = fieldY + lineHeight + layout.gap
        local healthY = wide and overviewY or overviewBottom
        local healthBottom = smbManagerServerPanelDrawHealth(self, snapshot, healthX, healthY, healthWidth)
        y = math.max(overviewBottom, healthBottom) + layout.gap
        y = smbManagerServerPanelDrawPlayers(self, snapshot, x, y, width)
        y = smbManagerServerPanelDrawOperation(self, x, y, width)
        y = smbManagerServerPanelDrawSystemMessage(self, x, y, width)
    elseif type(snapshot) == "table" and snapshot.reason then
        y = smbManagerServerPanelDrawWrapped(self, smbManagerServerPanelText("UI_SMB_ManagerServer_Reason") .. ": " .. tostring(snapshot.reason), x, y, width, 4, 0.75, 0.75, 0.75, 1, UIFont.Small)
    else
        y = smbManagerServerPanelDrawWrapped(self, smbManagerServerPanelText("UI_SMB_ManagerServer_Unavailable"), x, y, width, 4, 0.75, 0.75, 0.75, 1, UIFont.Small)
    end
    if self.clearStencilRect then
        self:clearStencilRect()
    end
    local contentHeight = math.max(0, y + scroll - layout.bodyTop + layout.gap)
    self.smbManagerServerContentHeight = contentHeight
    self.smbManagerServerMaximumScroll = math.max(0, contentHeight - layout.bodyHeight)
    if self.smbManagerServerMaximumScroll > 0 then
        local trackX = x + width - 4
        local thumbHeight = math.max(18, math.floor(layout.bodyHeight * layout.bodyHeight / contentHeight))
        local thumbTravel = math.max(0, layout.bodyHeight - thumbHeight)
        local thumbY = layout.bodyTop + math.floor(thumbTravel * self.smbManagerServerScroll / self.smbManagerServerMaximumScroll)
        self:drawRect(trackX, layout.bodyTop, 3, layout.bodyHeight, 0.16, 0.16, 0.16, 0.65)
        self:drawRect(trackX, thumbY, 3, thumbHeight, 0.62, 0.62, 0.62, 0.85)
    end
    if type(snapshot) == "table" and snapshot.ok == true then
        self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_Operations"), width, UIFont.Small), x, layout.operationControlsLabelY, 0.65, 0.65, 0.65, 1, UIFont.Small)
        self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_Countdown"), layout.countdownLabelWidth, UIFont.Small), layout.countdownLabelX, layout.countdownLabelY, 0.65, 0.65, 0.65, 1, UIFont.Small)
        if layout.auditControlsLabelY then
            self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_AuditControls"), width, UIFont.Small), x, layout.auditControlsLabelY, 0.65, 0.65, 0.65, 1, UIFont.Small)
        end
        if self.systemMessageCapability == true then
            self:drawText(smbManagerServerPanelFitText(smbManagerServerPanelText("UI_SMB_ManagerServer_MessageLabel"), width, UIFont.Small), x, layout.messageLabelY, 0.75, 0.75, 0.75, 1, UIFont.Small)
        end
    end
end

function smbManagerServerPanelRequest(self)
    self.pending = true
    self.pendingTicks = 0
    self.requestFailed = false
    self.timedOut = false
    if not SMBManagerServer.smbRequestSnapshot() then
        self.pending = false
        self.requestFailed = true
    end
    if type(SMBManagerServer.smbRequestTerritory) == "function" then
        SMBManagerServer.smbRequestTerritory()
    end
end

function smbManagerServerPanelOnClick(self, button)
    if not button then
        return
    end
    if button.internal == "REFRESH" then
        smbManagerServerPanelRequest(self)
    elseif button.internal == "SYSTEM_SEND" then
        smbManagerServerPanelSendSystemMessage(self)
    elseif button.internal == "SAVE" or button.internal == "SHUTDOWN" or button.internal == "RESTART" then
        smbManagerServerPanelRequestDestructive(self, string.lower(button.internal))
    elseif button.internal == "CANCEL_OPERATION" then
        smbManagerServerPanelCancelOperation(self)
    elseif button.internal == "AUDIT_WINDOW" then
        smbManagerServerPanelRequestAudit(self, "window")
    elseif button.internal == "AUDIT_EXPORT" then
        smbManagerServerPanelRequestAudit(self, "export")
    elseif button.internal == "AUDIT_RETENTION" then
        smbManagerServerPanelRequestAudit(self, "retention_dry_run")
    elseif button.internal == "AUDIT_OLDER" then
        local payload = self.auditPayload
        if type(payload) == "table" and payload.hasMore == true and payload.nextCursor then
            smbManagerServerPanelRequestAudit(self, "window", {
                cursor = payload.nextCursor,
                sessionId = payload.sessionId,
                limit = 16
            })
        end
    elseif button.internal == "CLOSE" then
        self:close()
    end
end

function smbManagerServerPanelRequestAudit(self, mode, options)
    local values = type(options) == "table" and options or {limit = mode == "export" and 64 or 16}
    local ok = SMBManagerServer.smbRequestAudit(mode, values)
    if ok then
        self.auditPayload = {pending = true, mode = mode}
    else
        self.auditPayload = {ok = false, mode = mode, reason = "capability_denied"}
    end
    return ok
end

function smbManagerServerPanelCountdown(self, operation)
    local value = self.operationCountdownEntry and tonumber(self.operationCountdownEntry:getText()) or nil
    if value == nil or value < 0 then
        value = operation == SMBManagerServer.OPERATION_SAVE and 0 or 30
    end
    return math.floor(value)
end

function smbManagerServerPanelRequestDestructive(self, operation)
    if self.confirmOperation ~= operation then
        self.confirmOperation = operation
        self.confirmTicks = 0
        self.operationState = "confirm"
        self.operationPayload = {phase = "confirm", operation = operation}
        return false
    end
    local ok = SMBManagerServer.smbRequestOperation(operation, {
        confirm = true,
        countdownSeconds = smbManagerServerPanelCountdown(self, operation),
        correlationId = "panel-" .. tostring(operation)
    })
    self.confirmOperation = nil
    self.confirmTicks = 0
    if not ok then
        self.operationPayload = {phase = "failed", reason = "request_unavailable"}
    end
    return ok
end

function smbManagerServerPanelCancelOperation(self)
    local payload = self.operationPayload or SMBManagerServer.operationState
    if type(payload) ~= "table" or not payload.operationId or not payload.operation then
        return false
    end
    local ok = SMBManagerServer.smbRequestOperation(payload.operation, {
        action = SMBManagerServer.OPERATION_ACTION_CANCEL,
        operationId = payload.operationId,
        correlationId = "panel-cancel"
    })
    return ok
end

function smbManagerServerPanelMessageCommand()
    if SMBManagerServerPanel.instance then
        smbManagerServerPanelSendSystemMessage(SMBManagerServerPanel.instance)
    end
end

function smbManagerServerPanelSendSystemMessage(self)
    if not self.messageEntry or self.systemMessageCapability ~= true then
        self.systemMessageState = "unavailable"
        return false
    end
    local text = self.messageEntry:getText()
    if not SMBManagerServer.smbRequestSystemMessage(text) then
        self.systemMessageState = "unavailable"
        return false
    end
    self.systemMessageState = "waiting"
    return true
end

function smbManagerServerPanelClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerPanel.instance = nil
end

function smbManagerServerPanelInitialise(self)
    ISPanel.initialise(self)
    local buttonHeight = getTextManager():getFontHeight(UIFont.Small) + 8
    local buttonWidth = 110
    local operationY = self:getHeight() - buttonHeight - 92
    local operationButtons = {
        {field = "saveButton", internal = "SAVE", text = "UI_SMB_ManagerServer_Save", x = 20, width = 82},
        {field = "shutdownButton", internal = "SHUTDOWN", text = "UI_SMB_ManagerServer_Shutdown", x = 108, width = 108},
        {field = "restartButton", internal = "RESTART", text = "UI_SMB_ManagerServer_Restart", x = 222, width = 98},
        {field = "cancelButton", internal = "CANCEL_OPERATION", text = "UI_SMB_ManagerServer_Cancel", x = 326, width = 82}
    }
    for _, spec in ipairs(operationButtons) do
        local button = ISButton:new(spec.x, operationY, spec.width, buttonHeight, smbManagerServerPanelText(spec.text), self, smbManagerServerPanelOnClick)
        button.internal = spec.internal
        button.anchorTop = false
        button.anchorBottom = true
        button:initialise()
        button:instantiate()
        button.borderColor = self.buttonBorderColor
        self:addChild(button)
        self[spec.field] = button
    end
    local auditY = self:getHeight() - buttonHeight - 126
    local auditButtons = {
        {field = "auditWindowButton", internal = "AUDIT_WINDOW", text = "UI_SMB_ManagerServer_AuditWindowButton", x = 20, width = 118},
        {field = "auditExportButton", internal = "AUDIT_EXPORT", text = "UI_SMB_ManagerServer_AuditExportButton", x = 144, width = 118},
        {field = "auditRetentionButton", internal = "AUDIT_RETENTION", text = "UI_SMB_ManagerServer_AuditRetentionButton", x = 268, width = 142},
        {field = "auditOlderButton", internal = "AUDIT_OLDER", text = "UI_SMB_ManagerServer_AuditOlderButton", x = 416, width = 94}
    }
    for _, spec in ipairs(auditButtons) do
        local button = ISButton:new(spec.x, auditY, spec.width, buttonHeight, smbManagerServerPanelText(spec.text), self, smbManagerServerPanelOnClick)
        button.internal = spec.internal
        button.anchorTop = false
        button.anchorBottom = true
        button:initialise()
        button:instantiate()
        button.borderColor = self.buttonBorderColor
        self:addChild(button)
        self[spec.field] = button
    end
    self.operationCountdownEntry = ISTextEntryBox:new("30", 500, operationY, 62, buttonHeight)
    self.operationCountdownEntry:setAnchorTop(false)
    self.operationCountdownEntry:setAnchorBottom(true)
    self.operationCountdownEntry:setAnchorRight(true)
    self.operationCountdownEntry:initialise()
    self.operationCountdownEntry:instantiate()
    self.operationCountdownEntry:setMaxLines(1)
    self.operationCountdownEntry:setMaxTextLength(3)
    self.operationCountdownEntry:setHasFrame(true)
    self.operationCountdownEntry:setPlaceholderText("30")
    self:addChild(self.operationCountdownEntry)
    local composerY = self:getHeight() - buttonHeight - 62
    self.messageEntry = ISTextEntryBox:new("", 20, composerY, self:getWidth() - 40, buttonHeight + 4)
    self.messageEntry.onCommandEntered = smbManagerServerPanelMessageCommand
    self.messageEntry:setAnchorTop(false)
    self.messageEntry:setAnchorBottom(true)
    self.messageEntry:setAnchorRight(true)
    self.messageEntry:initialise()
    self.messageEntry:instantiate()
    self.messageEntry:setMaxLines(1)
    self.messageEntry:setMaxTextLength(SMBManagerServer.MAX_SYSTEM_MESSAGE)
    self.messageEntry:setHasFrame(true)
    self.messageEntry:setPlaceholderText(smbManagerServerPanelText("UI_SMB_ManagerServer_MessagePlaceholder"))
    self:addChild(self.messageEntry)
    self.sendButton = ISButton:new(140, self:getHeight() - buttonHeight - 14, 145, buttonHeight, smbManagerServerPanelText("UI_SMB_ManagerServer_SendMessage"), self, smbManagerServerPanelOnClick)
    self.sendButton.internal = "SYSTEM_SEND"
    self.sendButton.anchorTop = false
    self.sendButton.anchorBottom = true
    self.sendButton:initialise()
    self.sendButton:instantiate()
    self.sendButton.borderColor = self.buttonBorderColor
    self:addChild(self.sendButton)
    self.refreshButton = ISButton:new(20, self:getHeight() - buttonHeight - 14, buttonWidth, buttonHeight, smbManagerServerPanelText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerPanelOnClick)
    self.refreshButton.internal = "REFRESH"
    self.refreshButton.anchorTop = false
    self.refreshButton.anchorBottom = true
    self.refreshButton:initialise()
    self.refreshButton:instantiate()
    self.refreshButton.borderColor = self.buttonBorderColor
    self:addChild(self.refreshButton)
    self.closeButton = ISButton:new(self:getWidth() - buttonWidth - 20, self:getHeight() - buttonHeight - 14, buttonWidth, buttonHeight, smbManagerServerPanelText("UI_SMB_ManagerServer_Close"), self, smbManagerServerPanelOnClick)
    self.closeButton.internal = "CLOSE"
    self.closeButton.anchorTop = false
    self.closeButton.anchorBottom = true
    self.closeButton:initialise()
    self.closeButton:instantiate()
    self.closeButton.borderColor = self.buttonBorderColor
    self.closeButton:setTitle("X")
    self.closeButton.tooltip = smbManagerServerPanelText("UI_SMB_ManagerServer_Close")
    self:addChild(self.closeButton)
    local canSend = self.systemMessageCapability == true
    self.messageEntry:setVisible(canSend)
    self.sendButton:setVisible(canSend)
    smbManagerServerPanelSyncOperations(self)
    smbManagerServerPanelSyncAudit(self)
    smbManagerServerPanelLayout(self, true)
end

function smbManagerServerPanelOnSnapshot()
    if ISAdminPanelUI and ISAdminPanelUI.instance and ISAdminPanelUI.instance.smbManagerServerShellBuilt == true then
        ISAdminPanelUI.instance.smbManagerServerSnapshotPending = false
        smbManagerServerAdminSync(ISAdminPanelUI.instance)
    end
    if SMBManagerServerPanel.instance then
        SMBManagerServerPanel.instance.pending = false
        SMBManagerServerPanel.instance.pendingTicks = 0
        SMBManagerServerPanel.instance.requestFailed = false
        SMBManagerServerPanel.instance.timedOut = false
        local snapshot = SMBManagerServer.smbGetSnapshot()
        SMBManagerServerPanel.instance.systemMessageCapability = type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.systemMessage == true
        smbManagerServerPanelSyncOperations(SMBManagerServerPanel.instance)
        smbManagerServerPanelSyncAudit(SMBManagerServerPanel.instance)
    end
end

function smbManagerServerPanelOnTerritory(payload)
    if type(payload) ~= "table" then
        return
    end
    local panel = ISAdminPanelUI and ISAdminPanelUI.instance or nil
    if panel and panel.smbManagerServerShellBuilt == true then
        panel.smbManagerServerTerritoryPending = payload.pending == true
        smbManagerServerAdminSync(panel)
    end
end

function smbManagerServerPanelOnOperation(payload)
    local panel = SMBManagerServerPanel.instance
    if type(payload) ~= "table" then
        return
    end
    if panel then
        panel.operationPayload = payload
        panel.operationState = payload.phase or "unknown"
        if payload.phase ~= "scheduled" then
            panel.confirmOperation = nil
            panel.confirmTicks = 0
        end
        smbManagerServerPanelSyncOperations(panel)
    end
end

function smbManagerServerPanelOnAudit(payload)
    if type(payload) ~= "table" then
        return
    end
    if payload.mode == "subject" or payload.mode == "subject_export" then
        if type(smbManagerServerPlayerHistoryPanelOnAudit) == "function" then
            smbManagerServerPlayerHistoryPanelOnAudit(payload)
        end
        return
    end
    local panel = SMBManagerServerPanel.instance
    if panel then
        panel.auditPayload = payload
        smbManagerServerPanelSyncAudit(panel)
    end
end

function smbManagerServerPanelOnSystemMessage(payload)
    local panel = SMBManagerServerPanel.instance
    if type(payload) ~= "table" then
        return
    end
    if payload.ok == true then
        SMBManagerServer.systemMessageChatDelivered = smbManagerServerPanelInjectVanillaChat(payload)
        if panel then
            panel.systemMessagePayload = payload
            panel.systemMessageState = "sent"
            panel.systemChatDelivered = SMBManagerServer.systemMessageChatDelivered
        end
        if panel and panel.messageEntry then
            panel.messageEntry:setText("")
        end
    elseif payload.reason == "capability_denied" then
        if panel then
            panel.systemMessagePayload = payload
            panel.systemMessageState = "denied"
        end
    else
        if panel then
            panel.systemMessagePayload = payload
            panel.systemMessageState = "unavailable"
        end
    end
end

function smbManagerServerPanelOnTick()
    smbManagerServerAdminEnsureHooks()
    if ISAdminPanelUI and ISAdminPanelUI.instance and ISAdminPanelUI.instance.smbManagerServerShellBuilt ~= true then
        smbManagerServerAdminTryBuild(ISAdminPanelUI.instance)
    end
    if SMBManagerServerPanel.instance then
        local panel = SMBManagerServerPanel.instance
        smbManagerServerPanelFitViewport(panel, false)
        if panel.pending then
            panel.pendingTicks = panel.pendingTicks + 1
            if panel.pendingTicks > SMB_MANAGER_SERVER_PANEL_TIMEOUT_TICKS then
                panel.pending = false
                panel.timedOut = true
            end
        end
        if panel.confirmOperation then
            panel.confirmTicks = (panel.confirmTicks or 0) + 1
            if panel.confirmTicks > 180 then
                panel.confirmOperation = nil
                panel.confirmTicks = 0
                if type(panel.operationPayload) == "table" and panel.operationPayload.phase == "confirm" then
                    panel.operationPayload = nil
                    panel.operationState = "idle"
                end
            end
        end
        smbManagerServerPanelSyncComposer(panel)
        smbManagerServerPanelSyncOperations(panel)
        smbManagerServerPanelSyncAudit(panel)
    end
    if ISEquippedItem.instance then
        smbManagerServerPanelAttachSidebar(ISEquippedItem.instance)
        smbManagerServerPanelSyncSidebar(ISEquippedItem.instance)
    end
end

function smbManagerServerPanelOpen()
    if not SMBManagerServer.smbCanOpenPanel() then
        return nil
    end
    if SMBManagerServerPanel.instance then
        SMBManagerServerPanel.instance:bringToTop()
        smbManagerServerPanelRequest(SMBManagerServerPanel.instance)
        return SMBManagerServerPanel.instance
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerPanelDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerPanel:new((screenWidth - width) / 2, (screenHeight - height) / 2, width, height)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerPanelRequest(panel)
    return panel
end

function smbManagerServerPanelNew(self, x, y, width, height)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.86}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.buttonBorderColor = {r=0.7, g=0.7, b=0.7, a=0.5}
    panel.moveWithMouse = true
    panel.pending = false
    panel.pendingTicks = 0
    panel.requestFailed = false
    panel.timedOut = false
    panel.systemMessageState = "idle"
    panel.systemMessagePayload = nil
    panel.systemChatDelivered = false
    panel.operationPayload = nil
    panel.operationState = "idle"
    panel.auditPayload = nil
    panel.confirmOperation = nil
    panel.confirmTicks = 0
    panel.smbManagerServerScroll = 0
    panel.smbManagerServerMaximumScroll = 0
    panel.smbManagerServerContentHeight = 0
    panel.smbManagerServerLayoutKey = nil
    panel.smbManagerServerLayout = nil
    panel.smbManagerServerAuditVisibility = nil
    panel.smbManagerServerViewportKey = nil
    local snapshot = SMBManagerServer.smbGetSnapshot()
    panel.systemMessageCapability = type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.systemMessage == true
    SMBManagerServerPanel.instance = panel
    return panel
end

function smbManagerServerPanelSidebarClick(self, button)
    if button and button.internal == "SMB_SERVER" then
        smbManagerServerPanelOpen()
    end
end

function smbManagerServerPanelAttachSidebar(self)
    if not self or not self.chr or self.chr:getPlayerNum() ~= 0 or self.smbServerBtn then
        return
    end
    local anchor = self.warManagerBtn or self.adminBtn or self.clientBtn
    if not anchor then
        return
    end
    local y = anchor:getBottom() + 10
    self.smbServerBtn = ISButton:new(0, y, anchor:getWidth(), anchor:getHeight(), "", self, smbManagerServerPanelSidebarClick)
    self.smbServerBtn.internal = "SMB_SERVER"
    self.smbServerBtn:setImage(self.adminIconOff)
    self.smbServerBtn:setDisplayBackground(false)
    self.smbServerBtn.borderColor = {r=1, g=1, b=1, a=0.1}
    self.smbServerBtn:ignoreWidthChange()
    self.smbServerBtn:ignoreHeightChange()
    self.smbServerBtn:initialise()
    self.smbServerBtn:instantiate()
    self.smbServerBtn.tooltip = smbManagerServerPanelText("UI_SMB_ManagerServer_Open")
    self:addChild(self.smbServerBtn)
    if self.addMouseOverToolTipItem then
        self:addMouseOverToolTipItem(self.smbServerBtn, smbManagerServerPanelText("UI_SMB_ManagerServer_Open"))
    end
end

function smbManagerServerPanelResizeSidebar(self)
    local bottom = 0
    for _, child in pairs(self:getChildren()) do
        if child.Type == "ISButton" and child ~= self.smbServerBtn and child:getIsVisible() then
            bottom = math.max(bottom, child:getBottom())
        end
    end
    if self.smbServerBtn and self.smbServerBtn:getIsVisible() then
        bottom = math.max(bottom, self.smbServerBtn:getBottom())
    end
    self:setHeight(bottom)
end

function smbManagerServerPanelSyncSidebar(self)
    if not self or not self.smbServerBtn then
        return
    end
    local anchor = self.warManagerBtn or self.adminBtn or self.clientBtn
    if anchor then
        self.smbServerBtn:setY(anchor:getBottom() + 10)
    end
    local vanillaAdminVisible = self.adminBtn and self.adminBtn.getIsVisible and self.adminBtn:getIsVisible() or false
    local visible = SMBManagerServer.smbCanOpenPanel() and not vanillaAdminVisible
    self.smbServerBtn:setVisible(visible)
    if visible then
        if SMBManagerServerPanel.instance then
            self.smbServerBtn:setImage(self.adminIconOn)
        else
            self.smbServerBtn:setImage(self.adminIconOff)
        end
    end
    smbManagerServerPanelResizeSidebar(self)
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerPanel, "prerender", smbManagerServerPanelPrerender)
rawset(SMBManagerServerPanel, "initialise", smbManagerServerPanelInitialise)
rawset(SMBManagerServerPanel, "onMouseWheel", smbManagerServerPanelOnMouseWheel)
rawset(SMBManagerServerPanel, "close", smbManagerServerPanelClose)
rawset(SMBManagerServerPanel, "new", smbManagerServerPanelNew)
smbManagerServerAdminEnsureHooks()
rawset(SMBManagerServerPanel, "smbManagerServerPanelLoaded", true)

Events.OnTick.Add(smbManagerServerPanelOnTick)
