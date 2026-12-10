--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISScrollingListBox"
require "ISUI/UserPanel/ISUserPanelUI"

SMBManagerServerVehicleClaimsPanel = ISPanel:derive("SMBManagerServerVehicleClaimsPanel") -- Read-only vehicle claims browser.
local SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_WIDTH = 860 -- Maximum claims-panel width.
local SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_HEIGHT = 620 -- Maximum claims-panel height.
local SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN = 16 -- Minimum viewport and content margin.
local SMB_MANAGER_SERVER_CLAIMS_PANEL_GAP = 8 -- Gap between claims controls.
local SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_ROWS = 256 -- Client-side list bound.
local SMB_MANAGER_SERVER_CLAIMS_REVOKE_TIMEOUT_TICKS = 600 -- Maximum wait for revoke response.
local SMB_MANAGER_SERVER_CLAIMS_USER_ORIGINAL_CREATE = ISUserPanelUI and ISUserPanelUI.create or nil -- Vanilla user-panel builder.
local SMB_MANAGER_SERVER_CLAIMS_USER_PATCHED_CLASS = nil -- Current user-panel class identity.

function smbManagerServerVehicleClaimsText(key)
    local value = getText(key)
    return type(value) == "string" and value ~= "" and value or key
end

function smbManagerServerVehicleClaimsSuffix(value)
    local text = tostring(value or "")
    if #text <= 10 then
        return text
    end
    return string.sub(text, #text - 9)
end

function smbManagerServerVehicleClaimsReasonText(reason)
    local key = "UI_SMB_ManagerServer_VehiclePreviewReason_" .. tostring(reason or "unknown")
    local value = getText(key)
    return value ~= key and value or tostring(reason or "unknown")
end

function smbManagerServerVehicleClaimsFitText(text, width, font)
    local value = tostring(text or "")
    local available = math.max(0, math.floor(tonumber(width) or 0))
    local selectedFont = font or UIFont.Small
    if available <= 0 then
        return ""
    end
    if getTextManager():MeasureStringX(selectedFont, value) <= available then
        return value
    end
    local suffix = "..."
    local low = 0
    local high = #value
    while low < high do
        local middle = math.floor((low + high + 1) / 2)
        local candidate = string.sub(value, 1, middle) .. suffix
        if getTextManager():MeasureStringX(selectedFont, candidate) <= available then
            low = middle
        else
            high = middle - 1
        end
    end
    return string.sub(value, 1, low) .. suffix
end

function smbManagerServerVehicleClaimsDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN * 2)
    local width = math.min(SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_WIDTH, availableWidth, math.max(340, math.floor(screenWidth * 0.86)))
    local height = math.min(SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_HEIGHT, availableHeight, math.max(320, math.floor(screenHeight * 0.86)))
    return width, height
end

function smbManagerServerVehicleClaimsSetControl(control, x, y, width, height)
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

function smbManagerServerVehicleClaimsLayout(self, force)
    local width = self:getWidth()
    local height = self:getHeight()
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local mediumHeight = getTextManager():getFontHeight(UIFont.Medium)
    local key = tostring(width) .. ":" .. tostring(height) .. ":" .. tostring(smallHeight) .. ":" .. tostring(mediumHeight)
    if force ~= true and self.smbLayoutKey == key and self.smbLayout then
        return self.smbLayout
    end
    local margin = math.min(SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN, math.max(8, math.floor(width * 0.025)))
    local gap = SMB_MANAGER_SERVER_CLAIMS_PANEL_GAP
    local buttonHeight = smallHeight + 10
    local closeSize = math.max(buttonHeight, smallHeight + 10)
    local titleY = 12
    local stateY = titleY + mediumHeight + 7
    local tabsY = stateY + smallHeight + 8
    local footerY = height - margin - buttonHeight
    local listY = tabsY + buttonHeight + gap
    local listHeight = math.max(1, footerY - gap - listY)
    local contentWidth = math.max(1, width - margin * 2)
    local tabWidth = math.floor((contentWidth - gap) / 2)
    local revokeVisible = self.revokeButton and self.revokeButton:getIsVisible() == true
    local refreshWidth = revokeVisible and math.floor((contentWidth - gap) / 2) or contentWidth
    smbManagerServerVehicleClaimsSetControl(self.closeButton, width - margin - closeSize, titleY, closeSize, closeSize)
    smbManagerServerVehicleClaimsSetControl(self.activeTab, margin, tabsY, tabWidth, buttonHeight)
    smbManagerServerVehicleClaimsSetControl(self.historyTab, margin + tabWidth + gap, tabsY, contentWidth - tabWidth - gap, buttonHeight)
    smbManagerServerVehicleClaimsSetControl(self.activeList, margin, listY, contentWidth, listHeight)
    smbManagerServerVehicleClaimsSetControl(self.historyList, margin, listY, contentWidth, listHeight)
    smbManagerServerVehicleClaimsSetControl(self.refreshButton, margin, footerY, refreshWidth, buttonHeight)
    smbManagerServerVehicleClaimsSetControl(self.revokeButton, margin + refreshWidth + gap, footerY, contentWidth - refreshWidth - gap, buttonHeight)
    self.smbLayout = {
        margin = margin,
        titleY = titleY,
        stateY = stateY,
        titleWidth = math.max(1, contentWidth - closeSize - gap),
        listWidth = contentWidth
    }
    self.smbLayoutKey = key
    return self.smbLayout
end

function smbManagerServerVehicleClaimsSetTab(self, tab)
    self.selectedTab = tab == "history" and "history" or "active"
    self.activeList:setVisible(self.selectedTab == "active")
    self.historyList:setVisible(self.selectedTab == "history")
    self.activeTab.enable = self.selectedTab ~= "active"
    self.historyTab.enable = self.selectedTab ~= "history"
    if self.selectedTab ~= "active" and self.revokeState == "confirm" then
        self.revokeState = "idle"
        self.selectedClaim = nil
    end
    smbManagerServerVehicleClaimsSyncRevoke(self)
end

function smbManagerServerVehicleClaimsCanMutate()
    return type(SMBManagerServer) == "table"
        and type(SMBManagerServer.smbCanMutateVehicleClaims) == "function"
        and SMBManagerServer.smbCanMutateVehicleClaims() == true
end

function smbManagerServerVehicleClaimsRevokeStateText(self)
    if self.revokeState == "confirm" then
        return smbManagerServerVehicleClaimsText(self.adminView and "UI_SMB_ManagerServer_VehicleClaimsRevokeConfirmAdmin" or "UI_SMB_ManagerServer_VehicleClaimsRevokeConfirmOwner")
    end
    if self.revokeState == "pending" then
        return smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsRevokePending")
    end
    if self.revokeState == "success" then
        local receipt = type(self.revokeReceipt) == "table" and self.revokeReceipt or {}
        return getText("UI_SMB_ManagerServer_VehicleClaimsRevokeSuccess", tostring(receipt.revision or 0), tostring(receipt.durability or "unknown"))
    end
    if self.revokeState == "error" then
        return getText("UI_SMB_ManagerServer_VehicleClaimsRevokeError", smbManagerServerVehicleClaimsReasonText(self.revokeReason or "claim_revoke_failed"))
    end
    if self.revokeState == "unknown" then
        return smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsRevokeUnknown")
    end
    return ""
end

function smbManagerServerVehicleClaimsSyncRevoke(self)
    if not self or not self.revokeButton or not self.refreshButton or not self.closeButton then
        return
    end
    local canMutate = smbManagerServerVehicleClaimsCanMutate()
    if not canMutate and self.revokeState == "confirm" then
        self.revokeState = "idle"
    end
    local activeTab = self.selectedTab == "active"
    local pending = self.revokeState == "pending"
    local visible = canMutate and activeTab
    local enabled = visible and type(self.selectedClaim) == "table" and not pending
    local confirm = self.revokeState == "confirm"
    local titleKey = nil
    if pending then
        titleKey = "UI_SMB_ManagerServer_VehicleClaimsRevoking"
    elseif confirm then
        titleKey = self.adminView and "UI_SMB_ManagerServer_VehicleClaimsConfirmRevoke" or "UI_SMB_ManagerServer_VehicleClaimsConfirmAbandon"
    else
        titleKey = self.adminView and "UI_SMB_ManagerServer_VehicleClaimsRevoke" or "UI_SMB_ManagerServer_VehicleClaimsAbandon"
    end
    local key = table.concat({tostring(visible), tostring(enabled), tostring(titleKey), tostring(self.revokeState), tostring(self.selectedTab), tostring(self.selectedClaim and self.selectedClaim.claimId)}, ":")
    if self.smbRevokeKey == key then
        return
    end
    self.smbRevokeKey = key
    self.revokeButton:setVisible(visible)
    self.revokeButton.enable = enabled
    self.revokeButton:setTitle(smbManagerServerVehicleClaimsText(titleKey))
    self.refreshButton.enable = not pending and not confirm and self.state ~= "loading"
    self.closeButton.enable = not pending
    self.smbLayoutKey = nil
    smbManagerServerVehicleClaimsLayout(self, true)
end

function smbManagerServerVehicleClaimsSelectActive(self, record)
    if self.revokeState == "pending" or type(record) ~= "table" or type(record.claimId) ~= "string" then
        return
    end
    if not self.selectedClaim or self.selectedClaim.claimId ~= record.claimId then
        self.revokeState = "idle"
        self.revokeReason = nil
    end
    self.selectedClaim = record
    smbManagerServerVehicleClaimsSyncRevoke(self)
end

function smbManagerServerVehicleClaimsRequestRevoke(self)
    if not smbManagerServerVehicleClaimsCanMutate() or self.revokeState ~= "confirm"
        or type(self.selectedClaim) ~= "table" or type(self.selectedClaim.claimId) ~= "string"
        or type(self.revision) ~= "number" or self.revision < 0
        or type(SMBManagerServer.smbRequestVehicleRevoke) ~= "function" then
        self.revokeState = "error"
        self.revokeReason = "claims_mutation_disabled"
        smbManagerServerVehicleClaimsSyncRevoke(self)
        return false
    end
    local reason = self.adminView and "admin revoke" or "owner abandon"
    self.revokeState = "pending"
    self.revokeReason = nil
    self.revokeTicks = 0
    smbManagerServerVehicleClaimsSyncRevoke(self)
    if SMBManagerServer.smbRequestVehicleRevoke(self.selectedClaim.claimId, self.revision, reason) ~= true then
        self.revokeState = "error"
        self.revokeReason = "claim_revoke_request_failed"
        smbManagerServerVehicleClaimsSyncRevoke(self)
        return false
    end
    return true
end

function smbManagerServerVehicleClaimsRevokeClick(self)
    if self.revokeState == "pending" or not self.revokeButton.enable then
        return false
    end
    if self.revokeState ~= "confirm" then
        self.revokeState = "confirm"
        smbManagerServerVehicleClaimsSyncRevoke(self)
        return true
    end
    return smbManagerServerVehicleClaimsRequestRevoke(self)
end

function smbManagerServerVehicleClaimsDrawActive(self, y, item, alt)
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
    local sqlId = tostring(record.sqlId or "?")
    local title = getText("UI_SMB_ManagerServer_VehicleClaimsActiveRow", smbManagerServerVehicleClaimsSuffix(record.claimId), sqlId)
    local detail = nil
    if type(record.ownerRef) == "string" and record.ownerRef ~= "" then
        detail = getText("UI_SMB_ManagerServer_VehicleClaimsAdminDetail", smbManagerServerVehicleClaimsSuffix(record.ownerRef), tostring(record.createdRevision or 0))
    else
        detail = getText("UI_SMB_ManagerServer_VehicleClaimsPlayerDetail", tostring(record.createdRevision or 0))
    end
    local available = self:getWidth() - 16 - (self.vscroll and self.vscroll:getWidth() or 0)
    self:drawText(smbManagerServerVehicleClaimsFitText(title, available, UIFont.Small), 8, y + 4, 0.95, 0.8, 0.35, 1, UIFont.Small)
    self:drawText(smbManagerServerVehicleClaimsFitText(detail, available, UIFont.Small), 8, y + 6 + self.fontHgt, 0.75, 0.75, 0.75, 1, UIFont.Small)
    self:drawText(smbManagerServerVehicleClaimsFitText(tostring(record.assetKey or ""), available, UIFont.Small), 8, y + 8 + self.fontHgt * 2, 0.58, 0.58, 0.58, 1, UIFont.Small)
    return y + item.height
end

function smbManagerServerVehicleClaimsDrawHistory(self, y, item, alt)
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
    local title = getText("UI_SMB_ManagerServer_VehicleClaimsHistoryRow", smbManagerServerVehicleClaimsSuffix(record.claimId), tostring(record.revokedRevision or 0))
    local reason = getText("UI_SMB_ManagerServer_VehicleClaimsReason", tostring(record.reason or smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_Unknown")))
    local available = self:getWidth() - 16 - (self.vscroll and self.vscroll:getWidth() or 0)
    self:drawText(smbManagerServerVehicleClaimsFitText(title, available, UIFont.Small), 8, y + 4, 0.95, 0.8, 0.35, 1, UIFont.Small)
    self:drawText(smbManagerServerVehicleClaimsFitText(reason, available, UIFont.Small), 8, y + 6 + self.fontHgt, 0.75, 0.75, 0.75, 1, UIFont.Small)
    self:drawText(smbManagerServerVehicleClaimsFitText(tostring(record.assetKey or ""), available, UIFont.Small), 8, y + 8 + self.fontHgt * 2, 0.58, 0.58, 0.58, 1, UIFont.Small)
    return y + item.height
end

function smbManagerServerVehicleClaimsPopulate(self, payload)
    self.activeList:clear()
    self.historyList:clear()
    self.activeCount = 0
    self.historyCount = 0
    self.errorReason = nil
    self.truncated = false
    if self.revokeState ~= "success" then
        self.revokeState = self.revokeState == "pending" and "pending" or "idle"
    end
    self.selectedClaim = nil
    if type(payload) ~= "table" or payload.ok ~= true then
        self.state = "error"
        self.errorReason = type(payload) == "table" and payload.reason or "claims_unavailable"
        return false
    end
    self.revision = tonumber(payload.revision) or 0
    local claims = type(payload.claims) == "table" and payload.claims or {}
    local tombstones = type(payload.tombstones) == "table" and payload.tombstones or {}
    local claimLimit = math.min(#claims, SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_ROWS)
    local historyLimit = math.min(#tombstones, SMB_MANAGER_SERVER_CLAIMS_PANEL_MAX_ROWS)
    for index = 1, claimLimit do
        local record = claims[index]
        if type(record) == "table" then
            local row = self.activeList:addItem(tostring(record.claimId or ""), record)
            row.height = self.activeList.itemheight
            self.activeCount = self.activeCount + 1
        end
    end
    for index = 1, historyLimit do
        local record = tombstones[index]
        if type(record) == "table" then
            local row = self.historyList:addItem(tostring(record.claimId or ""), record)
            row.height = self.historyList.itemheight
            self.historyCount = self.historyCount + 1
        end
    end
    self.truncated = payload.truncated == true or payload.tombstonesTruncated == true or #claims > claimLimit or #tombstones > historyLimit
    self.state = "loaded"
    smbManagerServerVehicleClaimsSyncRevoke(self)
    return true
end

function smbManagerServerVehicleClaimsStateText(self)
    if self.state == "loading" then
        return smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsLoading")
    end
    if self.state == "error" then
        return getText("UI_SMB_ManagerServer_VehicleClaimsError", tostring(self.errorReason or "claims_unavailable"))
    end
    local state = getText("UI_SMB_ManagerServer_VehicleClaimsSummary", tostring(self.activeCount or 0), tostring(self.historyCount or 0), tostring(self.revision or 0))
    if self.truncated == true then
        state = state .. "  " .. smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsTruncated")
    end
    local revokeText = smbManagerServerVehicleClaimsRevokeStateText(self)
    if revokeText ~= "" then
        state = state .. "  " .. revokeText
    end
    return state
end

function smbManagerServerVehicleClaimsRequest(self)
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestClaims) ~= "function" then
        self.state = "error"
        self.errorReason = "claims_unavailable"
        return false
    end
    local requested = SMBManagerServer.smbRequestClaims() == true
    self.state = requested and "loading" or "error"
    self.errorReason = requested and nil or "claims_request_failed"
    smbManagerServerVehicleClaimsSyncRevoke(self)
    return requested
end

function smbManagerServerVehicleClaimsOnClick(self, button)
    if not button then
        return
    end
    if button.internal == "CLAIMS_CLOSE" then
        if self.revokeState ~= "pending" then
            self:close()
        end
    elseif button.internal == "CLAIMS_REFRESH" then
        smbManagerServerVehicleClaimsRequest(self)
    elseif button.internal == "CLAIMS_ACTIVE" then
        smbManagerServerVehicleClaimsSetTab(self, "active")
    elseif button.internal == "CLAIMS_HISTORY" then
        smbManagerServerVehicleClaimsSetTab(self, "history")
    elseif button.internal == "CLAIMS_REVOKE" then
        smbManagerServerVehicleClaimsRevokeClick(self)
    end
end

function smbManagerServerVehicleClaimsPrerender(self)
    ISPanel.prerender(self)
    local layout = smbManagerServerVehicleClaimsLayout(self, false)
    local titleKey = self.adminView == true and "UI_SMB_ManagerServer_VehicleClaimsAdminTitle" or "UI_SMB_ManagerServer_VehicleClaimsPlayerTitle"
    self:drawText(smbManagerServerVehicleClaimsFitText(smbManagerServerVehicleClaimsText(titleKey), layout.titleWidth, UIFont.Medium), layout.margin, layout.titleY, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(smbManagerServerVehicleClaimsFitText(smbManagerServerVehicleClaimsStateText(self), layout.listWidth, UIFont.Small), layout.margin, layout.stateY, 0.7, 0.9, 0.7, 1, UIFont.Small)
end

function smbManagerServerVehicleClaimsInitialise(self)
    ISPanel.initialise(self)
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    self.closeButton = ISButton:new(0, 0, 30, 30, "X", self, smbManagerServerVehicleClaimsOnClick)
    self.closeButton.internal = "CLAIMS_CLOSE"
    self.closeButton:initialise()
    self.closeButton:instantiate()
    self.closeButton.tooltip = smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_Close")
    self:addChild(self.closeButton)
    self.activeTab = ISButton:new(0, 0, 100, 30, smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsActive"), self, smbManagerServerVehicleClaimsOnClick)
    self.activeTab.internal = "CLAIMS_ACTIVE"
    self.activeTab:initialise()
    self.activeTab:instantiate()
    self:addChild(self.activeTab)
    self.historyTab = ISButton:new(0, 0, 100, 30, smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsHistory"), self, smbManagerServerVehicleClaimsOnClick)
    self.historyTab.internal = "CLAIMS_HISTORY"
    self.historyTab:initialise()
    self.historyTab:instantiate()
    self:addChild(self.historyTab)
    self.activeList = ISScrollingListBox:new(0, 0, 100, 100)
    self.activeList:initialise()
    self.activeList:instantiate()
    self.activeList.font = UIFont.Small
    self.activeList.fontHgt = smallHeight
    self.activeList.itemheight = smallHeight * 3 + 16
    self.activeList.doDrawItem = smbManagerServerVehicleClaimsDrawActive
    self.activeList:setOnMouseDownFunction(self, smbManagerServerVehicleClaimsSelectActive)
    self:addChild(self.activeList)
    self.historyList = ISScrollingListBox:new(0, 0, 100, 100)
    self.historyList:initialise()
    self.historyList:instantiate()
    self.historyList.font = UIFont.Small
    self.historyList.fontHgt = smallHeight
    self.historyList.itemheight = smallHeight * 3 + 16
    self.historyList.doDrawItem = smbManagerServerVehicleClaimsDrawHistory
    self:addChild(self.historyList)
    self.refreshButton = ISButton:new(0, 0, 100, 30, smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerVehicleClaimsOnClick)
    self.refreshButton.internal = "CLAIMS_REFRESH"
    self.refreshButton:initialise()
    self.refreshButton:instantiate()
    self:addChild(self.refreshButton)
    self.revokeButton = ISButton:new(0, 0, 100, 30, smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsAbandon"), self, smbManagerServerVehicleClaimsOnClick)
    self.revokeButton.internal = "CLAIMS_REVOKE"
    self.revokeButton:initialise()
    self.revokeButton:instantiate()
    self.revokeButton:setVisible(false)
    self.revokeButton.enable = false
    self:addChild(self.revokeButton)
    smbManagerServerVehicleClaimsSetTab(self, "active")
    smbManagerServerVehicleClaimsLayout(self, true)
end

function smbManagerServerVehicleClaimsClose(self)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerVehicleClaimsPanel.instance = nil
end

function smbManagerServerVehicleClaimsNew(self, x, y, width, height, adminView)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.adminView = adminView == true
    panel.selectedTab = "active"
    panel.state = "loading"
    panel.activeCount = 0
    panel.historyCount = 0
    panel.revision = 0
    panel.selectedClaim = nil
    panel.revokeState = "idle"
    panel.revokeReason = nil
    panel.revokeReceipt = nil
    panel.revokeTicks = 0
    panel.smbRevokeKey = nil
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerVehicleClaimsPanel.instance = panel
    return panel
end

function smbManagerServerVehicleClaimsIsAdmin()
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if not player or type(player.getAccessLevel) ~= "function" then
        return false
    end
    local ok, accessLevel = pcall(player.getAccessLevel, player)
    return ok and tostring(accessLevel or "") == "admin"
end

function smbManagerServerVehicleClaimsOpen(adminView)
    if type(isClient) ~= "function" or not isClient() then
        return nil
    end
    local requestedAdminView = adminView == nil and smbManagerServerVehicleClaimsIsAdmin() or adminView == true
    if SMBManagerServerVehicleClaimsPanel.instance then
        local current = SMBManagerServerVehicleClaimsPanel.instance
        current.adminView = requestedAdminView
        current.smbLayoutKey = nil
        current.smbRevokeKey = nil
        current:bringToTop()
        smbManagerServerVehicleClaimsSyncRevoke(current)
        smbManagerServerVehicleClaimsRequest(current)
        return current
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerVehicleClaimsDesiredSize(screenWidth, screenHeight)
    local panel = SMBManagerServerVehicleClaimsPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height, requestedAdminView)
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerVehicleClaimsRequest(panel)
    return panel
end

function smbManagerServerPanelOnClaims(payload)
    if SMBManagerServerVehicleClaimsPanel.instance then
        smbManagerServerVehicleClaimsPopulate(SMBManagerServerVehicleClaimsPanel.instance, payload)
    end
end

function smbManagerServerVehicleClaimsOnMutation(payload)
    local panel = SMBManagerServerVehicleClaimsPanel.instance
    if not panel or panel.revokeState ~= "pending" or type(payload) ~= "table"
        or payload.action ~= "revoke" or type(panel.selectedClaim) ~= "table"
        or payload.claimId ~= panel.selectedClaim.claimId then
        return
    end
    panel.revokeTicks = 0
    if payload.ok == true and payload.status == "revoked" then
        panel.revokeState = "success"
        panel.revokeReason = nil
        panel.revokeReceipt = {
            claimId = payload.claimId,
            revision = payload.revision,
            status = payload.status,
            durability = payload.durability
        }
        panel.selectedClaim = nil
        smbManagerServerVehicleClaimsSetTab(panel, "history")
        smbManagerServerVehicleClaimsRequest(panel)
    else
        panel.revokeState = "error"
        panel.revokeReason = payload.reason or "claim_revoke_failed"
        smbManagerServerVehicleClaimsSyncRevoke(panel)
    end
end

function smbManagerServerVehicleClaimsTickRevoke(self)
    if self.revokeState ~= "pending" then
        return
    end
    self.revokeTicks = (self.revokeTicks or 0) + 1
    if self.revokeTicks <= SMB_MANAGER_SERVER_CLAIMS_REVOKE_TIMEOUT_TICKS then
        return
    end
    if type(SMBManagerServer) == "table" then
        SMBManagerServer.pendingClaimMutationRequestId = nil
        SMBManagerServer.claimMutationState = {}
    end
    self.revokeState = "unknown"
    self.revokeReason = "claim_revoke_timeout"
    self.selectedClaim = nil
    smbManagerServerVehicleClaimsSyncRevoke(self)
end

function smbManagerServerVehicleClaimsFitViewport(self, force)
    if not self then
        return false
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerVehicleClaimsDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(SMB_MANAGER_SERVER_CLAIMS_PANEL_MARGIN, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerVehicleClaimsLayout(self, true)
    return true
end

function smbManagerServerVehicleClaimsUserOpen(self, button)
    smbManagerServerVehicleClaimsOpen(false)
end

function smbManagerServerVehicleClaimsUserAddButton(self)
    if not self or self.smbManagerServerVehicleClaimsButton or not self.cancel
        or type(isClient) ~= "function" or not isClient() then
        return false
    end
    local gap = 10
    local x = self.cancel:getX()
    local y = self.cancel:getY()
    local width = self.cancel:getWidth()
    local height = self.cancel:getHeight()
    local button = ISButton:new(x, y, width, height, smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsPlayerEntry"), self, smbManagerServerVehicleClaimsUserOpen)
    button.internal = "SMB_VEHICLE_CLAIMS"
    button:initialise()
    button:instantiate()
    button.borderColor = self.buttonBorderColor
    button.tooltip = smbManagerServerVehicleClaimsText("UI_SMB_ManagerServer_VehicleClaimsPlayerEntryTooltip")
    self:addChild(button)
    self.smbManagerServerVehicleClaimsButton = button
    self.cancel:setY(y + height + gap)
    self:setHeight(self.cancel:getBottom() + gap + 1)
    return true
end

function smbManagerServerVehicleClaimsUserCreate(self)
    SMB_MANAGER_SERVER_CLAIMS_USER_ORIGINAL_CREATE(self)
    smbManagerServerVehicleClaimsUserAddButton(self)
end

function smbManagerServerVehicleClaimsEnsureUserHook()
    if type(ISUserPanelUI) ~= "table" then
        return false
    end
    if SMB_MANAGER_SERVER_CLAIMS_USER_PATCHED_CLASS ~= ISUserPanelUI then
        local original = ISUserPanelUI.create
        if original ~= smbManagerServerVehicleClaimsUserCreate and type(original) == "function" then
            SMB_MANAGER_SERVER_CLAIMS_USER_ORIGINAL_CREATE = original
        end
        rawset(ISUserPanelUI, "create", smbManagerServerVehicleClaimsUserCreate)
        SMB_MANAGER_SERVER_CLAIMS_USER_PATCHED_CLASS = ISUserPanelUI
    end
    if ISUserPanelUI.instance then
        smbManagerServerVehicleClaimsUserAddButton(ISUserPanelUI.instance)
    end
    return true
end

function smbManagerServerVehicleClaimsOnTick()
    smbManagerServerVehicleClaimsEnsureUserHook()
    if SMBManagerServerVehicleClaimsPanel.instance then
        smbManagerServerVehicleClaimsFitViewport(SMBManagerServerVehicleClaimsPanel.instance, false)
        smbManagerServerVehicleClaimsTickRevoke(SMBManagerServerVehicleClaimsPanel.instance)
        smbManagerServerVehicleClaimsSyncRevoke(SMBManagerServerVehicleClaimsPanel.instance)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerVehicleClaimsPanel, "prerender", smbManagerServerVehicleClaimsPrerender)
rawset(SMBManagerServerVehicleClaimsPanel, "initialise", smbManagerServerVehicleClaimsInitialise)
rawset(SMBManagerServerVehicleClaimsPanel, "close", smbManagerServerVehicleClaimsClose)
rawset(SMBManagerServerVehicleClaimsPanel, "new", smbManagerServerVehicleClaimsNew)
smbManagerServerVehicleClaimsEnsureUserHook()
Events.OnTick.Add(smbManagerServerVehicleClaimsOnTick)
