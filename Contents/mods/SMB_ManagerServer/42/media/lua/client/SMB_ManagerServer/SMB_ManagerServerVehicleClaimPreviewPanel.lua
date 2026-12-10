--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "Vehicles/ISUI/ISVehicleMenu"

SMBManagerServerVehicleClaimPreviewPanel = ISPanel:derive("SMBManagerServerVehicleClaimPreviewPanel") -- Read-only vehicle eligibility preview.
local SMB_MANAGER_SERVER_PREVIEW_MAX_WIDTH = 620 -- Maximum preview width.
local SMB_MANAGER_SERVER_PREVIEW_MAX_HEIGHT = 360 -- Maximum preview height.
local SMB_MANAGER_SERVER_PREVIEW_MARGIN = 16 -- Viewport and content margin.
local SMB_MANAGER_SERVER_PREVIEW_GAP = 8 -- Gap between preview controls.
local SMB_MANAGER_SERVER_PREVIEW_TIMEOUT_TICKS = 600 -- Maximum wait for one correlated response.
local SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_CONTEXT = ISVehicleMenu.FillMenuOutsideVehicle -- Vanilla mouse vehicle-menu builder.
local SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_RADIAL = ISVehicleMenu.showRadialMenuOutside -- Vanilla exterior radial builder.
local SMB_MANAGER_SERVER_PREVIEW_PATCHED_CLASS = nil -- Current vehicle-menu class identity.

function smbManagerServerVehiclePreviewText(key)
    local value = getText(key)
    return type(value) == "string" and value ~= "" and value or key
end

function smbManagerServerVehiclePreviewFitText(text, width, font)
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

function smbManagerServerVehiclePreviewDesiredSize(screenWidth, screenHeight)
    local availableWidth = math.max(1, screenWidth - SMB_MANAGER_SERVER_PREVIEW_MARGIN * 2)
    local availableHeight = math.max(1, screenHeight - SMB_MANAGER_SERVER_PREVIEW_MARGIN * 2)
    local width = math.min(SMB_MANAGER_SERVER_PREVIEW_MAX_WIDTH, availableWidth, math.max(300, math.floor(screenWidth * 0.78)))
    local height = math.min(SMB_MANAGER_SERVER_PREVIEW_MAX_HEIGHT, availableHeight, math.max(240, math.floor(screenHeight * 0.48)))
    return width, height
end

function smbManagerServerVehiclePreviewSetControl(control, x, y, width, height)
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

function smbManagerServerVehiclePreviewLayout(self, force)
    local width = self:getWidth()
    local height = self:getHeight()
    local smallHeight = getTextManager():getFontHeight(UIFont.Small)
    local mediumHeight = getTextManager():getFontHeight(UIFont.Medium)
    local key = tostring(width) .. ":" .. tostring(height) .. ":" .. tostring(smallHeight) .. ":" .. tostring(mediumHeight)
    if force ~= true and self.smbLayoutKey == key and self.smbLayout then
        return self.smbLayout
    end
    local margin = math.min(SMB_MANAGER_SERVER_PREVIEW_MARGIN, math.max(8, math.floor(width * 0.03)))
    local buttonHeight = smallHeight + 10
    local closeSize = math.max(buttonHeight, smallHeight + 10)
    local titleY = 12
    local stateY = titleY + mediumHeight + 12
    local detailY = stateY + smallHeight + 12
    local footerY = height - margin - buttonHeight
    local contentWidth = math.max(1, width - margin * 2)
    local actionVisible = self.actionButton and self.actionButton:getIsVisible() == true
    local refreshWidth = actionVisible and math.floor((contentWidth - SMB_MANAGER_SERVER_PREVIEW_GAP) / 2) or contentWidth
    smbManagerServerVehiclePreviewSetControl(self.closeButton, width - margin - closeSize, titleY, closeSize, closeSize)
    smbManagerServerVehiclePreviewSetControl(self.refreshButton, margin, footerY, refreshWidth, buttonHeight)
    smbManagerServerVehiclePreviewSetControl(self.actionButton, margin + refreshWidth + SMB_MANAGER_SERVER_PREVIEW_GAP, footerY, contentWidth - refreshWidth - SMB_MANAGER_SERVER_PREVIEW_GAP, buttonHeight)
    self.smbLayout = {
        margin = margin,
        titleY = titleY,
        stateY = stateY,
        detailY = detailY,
        lineHeight = smallHeight + 5,
        contentWidth = contentWidth,
        titleWidth = math.max(1, contentWidth - closeSize - SMB_MANAGER_SERVER_PREVIEW_GAP)
    }
    self.smbLayoutKey = key
    return self.smbLayout
end

function smbManagerServerVehiclePreviewReadSqlId(vehicle)
    if not vehicle or type(vehicle.getSqlId) ~= "function" then
        return nil
    end
    local ok, value = pcall(vehicle.getSqlId, vehicle)
    local number = ok and tonumber(value) or nil
    if not number or number <= 0 or number ~= math.floor(number) then
        return nil
    end
    return tostring(math.floor(number))
end

function smbManagerServerVehiclePreviewReadRuntimeId(vehicle)
    if not vehicle or type(vehicle.getId) ~= "function" then
        return nil
    end
    local ok, value = pcall(vehicle.getId, vehicle)
    local number = ok and tonumber(value) or nil
    if not number or number < 0 or number > 32767 or number ~= math.floor(number) then
        return nil
    end
    return math.floor(number)
end

function smbManagerServerVehiclePreviewRequest(self)
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestVehicleClaimPreview) ~= "function" then
        self.state = "error"
        self.reason = "vehicle_preview_unavailable"
        return false
    end
    if type(SMBManagerServer.smbResetVehicleClaimFlow) == "function" then
        SMBManagerServer.smbResetVehicleClaimFlow(false)
    end
    self.flowState = "preview"
    self.flowReason = nil
    self.claimId = nil
    self.claimRevision = nil
    self.mutationPayload = nil
    self.previewTicks = 0
    self.flowTicks = 0
    local requested = SMBManagerServer.smbRequestVehicleClaimPreview(self.sqlId, self.vehicleId) == true
    self.state = requested and "loading" or "error"
    self.reason = requested and nil or "vehicle_preview_request_failed"
    smbManagerServerVehiclePreviewSyncActions(self)
    return requested
end

function smbManagerServerVehiclePreviewCanMutate()
    return type(SMBManagerServer) == "table"
        and type(SMBManagerServer.smbCanMutateVehicleClaims) == "function"
        and SMBManagerServer.smbCanMutateVehicleClaims() == true
end

function smbManagerServerVehiclePreviewFlowText(self)
    if self.flowState == "proposal_pending" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimPreparing")
    end
    if self.flowState == "proposal_ready" then
        return getText("UI_SMB_ManagerServer_VehicleClaimProposalReady", tostring(self.proposalExpiresInSeconds or 120))
    end
    if self.flowState == "commit_pending" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimCommitting")
    end
    if self.flowState == "committed" then
        local payload = type(self.mutationPayload) == "table" and self.mutationPayload or {}
        return getText("UI_SMB_ManagerServer_VehicleClaimCommitted", tostring(payload.revision or 0), tostring(payload.durability or "unknown"))
    end
    if self.flowState == "commit_unknown" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimCommitUnknown")
    end
    if self.flowState == "flow_error" then
        return getText("UI_SMB_ManagerServer_VehicleClaimFlowError", smbManagerServerVehiclePreviewReasonText(self.flowReason))
    end
    if self.state == "eligible" and not smbManagerServerVehiclePreviewCanMutate() then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimMutationDisabled")
    end
    return ""
end

function smbManagerServerVehiclePreviewClearPrepared(self, reason)
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbResetVehicleClaimFlow) == "function" then
        SMBManagerServer.smbResetVehicleClaimFlow(false)
    end
    self.claimId = nil
    self.claimRevision = nil
    self.flowReason = reason
    self.flowState = reason and "flow_error" or "preview"
end

function smbManagerServerVehiclePreviewSyncActions(self)
    if not self or not self.actionButton or not self.refreshButton then
        return
    end
    local canMutate = smbManagerServerVehiclePreviewCanMutate()
    local flow = self.flowState or "preview"
    if not canMutate and (flow == "eligible_prepare" or flow == "proposal_pending" or flow == "proposal_ready") then
        smbManagerServerVehiclePreviewClearPrepared(self, nil)
        flow = self.flowState
    end
    local visible = false
    local enabled = false
    local internal = "VEHICLE_CLAIM_PREPARE"
    local title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimPrepare")
    if flow == "committed" or flow == "commit_unknown" then
        visible = true
        enabled = true
        internal = "VEHICLE_CLAIM_VIEW"
        title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimView")
    elseif flow == "commit_pending" then
        visible = true
        internal = "VEHICLE_CLAIM_COMMIT"
        title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimCommittingShort")
    elseif canMutate and flow == "proposal_ready" then
        visible = true
        enabled = true
        internal = "VEHICLE_CLAIM_COMMIT"
        title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimConfirm")
    elseif canMutate and flow == "proposal_pending" then
        visible = true
        internal = "VEHICLE_CLAIM_PREPARE"
        title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimPreparingShort")
    elseif canMutate and (self.state == "eligible"
        or (self.state == "denied" and self.reason == "vehicle_proposal_quota_reached"))
        and (flow == "preview" or flow == "eligible_prepare") then
        visible = true
        enabled = true
        self.flowState = "eligible_prepare"
        if self.state == "denied" then
            title = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimResume")
        end
    end
    local refreshEnabled = self.state ~= "loading"
        and flow ~= "proposal_pending" and flow ~= "proposal_ready"
        and flow ~= "commit_pending"
    local actionKey = table.concat({
        tostring(canMutate), tostring(self.state), tostring(self.flowState),
        tostring(visible), tostring(enabled), tostring(internal), tostring(title),
        tostring(refreshEnabled)
    }, ":")
    if self.smbActionKey == actionKey then
        return
    end
    self.smbActionKey = actionKey
    self.actionButton.internal = internal
    self.actionButton:setTitle(title)
    self.actionButton.enable = enabled
    self.actionButton:setVisible(visible)
    self.refreshButton.enable = refreshEnabled
    self.closeButton.enable = flow ~= "proposal_pending" and flow ~= "commit_pending"
    self.smbLayoutKey = nil
    smbManagerServerVehiclePreviewLayout(self, true)
end

function smbManagerServerVehiclePreviewStateText(self)
    if self.state == "loading" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewLoading")
    end
    if self.state == "eligible" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewEligible")
    end
    if self.state == "denied" then
        return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewDenied")
    end
    return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewUnavailable")
end

function smbManagerServerVehiclePreviewReasonText(reason)
    local key = "UI_SMB_ManagerServer_VehiclePreviewReason_" .. tostring(reason or "unknown")
    local value = getText(key)
    if value == key then
        return tostring(reason or smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_Unknown"))
    end
    return value
end

function smbManagerServerVehiclePreviewPrerender(self)
    ISPanel.prerender(self)
    local layout = smbManagerServerVehiclePreviewLayout(self, false)
    local payload = type(self.payload) == "table" and self.payload or {}
    self:drawText(smbManagerServerVehiclePreviewFitText(smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewTitle"), layout.titleWidth, UIFont.Medium), layout.margin, layout.titleY, 1, 1, 1, 1, UIFont.Medium)
    local eligible = self.state == "eligible"
    self:drawText(smbManagerServerVehiclePreviewFitText(smbManagerServerVehiclePreviewStateText(self), layout.contentWidth, UIFont.Small), layout.margin, layout.stateY, eligible and 0.45 or 0.95, eligible and 0.9 or 0.65, eligible and 0.45 or 0.35, 1, UIFont.Small)
    local y = layout.detailY
    local lines = {
        getText("UI_SMB_ManagerServer_VehiclePreviewVehicle", tostring(payload.vehicleScript or self.vehicleName or "?"), tostring(payload.sqlId or self.sqlId or "?")),
        getText("UI_SMB_ManagerServer_VehiclePreviewRevision", tostring(payload.revision or 0)),
        getText("UI_SMB_ManagerServer_VehiclePreviewReason", smbManagerServerVehiclePreviewReasonText(payload.reason or self.reason))
    }
    if payload.activeClaims ~= nil and payload.activeLimit ~= nil
        and payload.pendingProposals ~= nil and payload.pendingLimit ~= nil then
        table.insert(lines, getText("UI_SMB_ManagerServer_VehiclePreviewQuota", tostring(payload.activeClaims), tostring(payload.activeLimit), tostring(payload.pendingProposals), tostring(payload.pendingLimit)))
    end
    for index = 1, #lines do
        self:drawText(smbManagerServerVehiclePreviewFitText(lines[index], layout.contentWidth, UIFont.Small), layout.margin, y, 0.78, 0.78, 0.78, 1, UIFont.Small)
        y = y + layout.lineHeight
    end
    local flowText = smbManagerServerVehiclePreviewFlowText(self)
    if flowText ~= "" then
        self:drawText(smbManagerServerVehiclePreviewFitText(flowText, layout.contentWidth, UIFont.Small), layout.margin, y + layout.lineHeight, 0.95, 0.8, 0.35, 1, UIFont.Small)
        y = y + layout.lineHeight
    end
    self:drawText(smbManagerServerVehiclePreviewFitText(smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewReadOnly"), layout.contentWidth, UIFont.Small), layout.margin, y + layout.lineHeight, 0.62, 0.62, 0.62, 1, UIFont.Small)
end

function smbManagerServerVehiclePreviewPrepare(self)
    local resumable = self.state == "denied" and self.reason == "vehicle_proposal_quota_reached"
    if (self.state ~= "eligible" and not resumable) or self.flowState ~= "eligible_prepare"
        or not smbManagerServerVehiclePreviewCanMutate()
        or type(SMBManagerServer.smbRequestVehicleProposal) ~= "function" then
        return false
    end
    self.flowState = "proposal_pending"
    self.flowReason = nil
    self.flowTicks = 0
    smbManagerServerVehiclePreviewSyncActions(self)
    if SMBManagerServer.smbRequestVehicleProposal(self.sqlId, self.vehicleId) ~= true then
        self.flowState = "flow_error"
        self.flowReason = "vehicle_proposal_request_failed"
        smbManagerServerVehiclePreviewSyncActions(self)
        return false
    end
    return true
end

function smbManagerServerVehiclePreviewCommit(self)
    if self.flowState ~= "proposal_ready" or not smbManagerServerVehiclePreviewCanMutate()
        or type(self.claimId) ~= "string" or type(self.claimRevision) ~= "number"
        or type(SMBManagerServer.smbRequestVehicleCommit) ~= "function" then
        if self.flowState == "proposal_ready" and not smbManagerServerVehiclePreviewCanMutate() then
            smbManagerServerVehiclePreviewClearPrepared(self, "claims_mutation_disabled")
            smbManagerServerVehiclePreviewSyncActions(self)
        end
        return false
    end
    self.flowState = "commit_pending"
    self.flowReason = nil
    self.flowTicks = 0
    smbManagerServerVehiclePreviewSyncActions(self)
    if SMBManagerServer.smbRequestVehicleCommit(self.claimId, self.claimRevision) ~= true then
        self.flowState = "flow_error"
        self.flowReason = "vehicle_commit_request_failed"
        smbManagerServerVehiclePreviewSyncActions(self)
        return false
    end
    return true
end

function smbManagerServerVehiclePreviewViewClaims(self)
    self:close()
    if type(smbManagerServerVehicleClaimsOpen) == "function" then
        smbManagerServerVehicleClaimsOpen(false)
        return true
    end
    return false
end

function smbManagerServerVehiclePreviewOnClick(self, button)
    if not button then
        return
    end
    if button.internal == "VEHICLE_PREVIEW_CLOSE" then
        self:close()
    elseif button.internal == "VEHICLE_PREVIEW_REFRESH" then
        if self.refreshButton.enable == true then
            smbManagerServerVehiclePreviewRequest(self)
        end
    elseif button.internal == "VEHICLE_CLAIM_PREPARE" then
        smbManagerServerVehiclePreviewPrepare(self)
    elseif button.internal == "VEHICLE_CLAIM_COMMIT" then
        smbManagerServerVehiclePreviewCommit(self)
    elseif button.internal == "VEHICLE_CLAIM_VIEW" then
        smbManagerServerVehiclePreviewViewClaims(self)
    end
end

function smbManagerServerVehiclePreviewInitialise(self)
    ISPanel.initialise(self)
    self.closeButton = ISButton:new(0, 0, 30, 30, "X", self, smbManagerServerVehiclePreviewOnClick)
    self.closeButton.internal = "VEHICLE_PREVIEW_CLOSE"
    self.closeButton:initialise()
    self.closeButton:instantiate()
    self.closeButton.tooltip = smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_Close")
    self:addChild(self.closeButton)
    self.refreshButton = ISButton:new(0, 0, 100, 30, smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_Refresh"), self, smbManagerServerVehiclePreviewOnClick)
    self.refreshButton.internal = "VEHICLE_PREVIEW_REFRESH"
    self.refreshButton:initialise()
    self.refreshButton:instantiate()
    self:addChild(self.refreshButton)
    self.actionButton = ISButton:new(0, 0, 100, 30, smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehicleClaimPrepare"), self, smbManagerServerVehiclePreviewOnClick)
    self.actionButton.internal = "VEHICLE_CLAIM_PREPARE"
    self.actionButton:initialise()
    self.actionButton:instantiate()
    self.actionButton:setVisible(false)
    self.actionButton.enable = false
    self:addChild(self.actionButton)
    smbManagerServerVehiclePreviewLayout(self, true)
    smbManagerServerVehiclePreviewSyncActions(self)
end

function smbManagerServerVehiclePreviewClose(self, force)
    if force ~= true and (self.flowState == "proposal_pending" or self.flowState == "commit_pending") then
        return false
    end
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbResetVehicleClaimFlow) == "function" then
        SMBManagerServer.smbResetVehicleClaimFlow(true)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManagerServerVehicleClaimPreviewPanel.instance = nil
    return true
end

function smbManagerServerVehiclePreviewNew(self, x, y, width, height, sqlId, vehicleId, vehicleName)
    local panel = ISPanel:new(x, y, width, height)
    setmetatable(panel, self)
    self.__index = self
    panel.backgroundColor = {r=0, g=0, b=0, a=0.9}
    panel.borderColor = {r=0.4, g=0.4, b=0.4, a=1}
    panel.moveWithMouse = true
    panel.sqlId = sqlId
    panel.vehicleId = vehicleId
    panel.vehicleName = vehicleName
    panel.state = "loading"
    panel.payload = {}
    panel.flowState = "preview"
    panel.flowReason = nil
    panel.claimId = nil
    panel.claimRevision = nil
    panel.mutationPayload = nil
    panel.proposalExpiresInSeconds = nil
    panel.previewTicks = 0
    panel.flowTicks = 0
    panel.smbActionKey = nil
    panel.smbLayoutKey = nil
    panel.smbViewportKey = nil
    SMBManagerServerVehicleClaimPreviewPanel.instance = panel
    return panel
end

function smbManagerServerVehiclePreviewVehicleName(vehicle)
    if type(ISVehicleMenu) == "table" and type(ISVehicleMenu.getVehicleDisplayName) == "function" then
        local ok, name = pcall(ISVehicleMenu.getVehicleDisplayName, vehicle)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewVehicleUnknown")
end

function smbManagerServerVehiclePreviewOpen(vehicle)
    local sqlId = smbManagerServerVehiclePreviewReadSqlId(vehicle)
    if not sqlId then
        return nil
    end
    if SMBManagerServerVehicleClaimPreviewPanel.instance then
        local current = SMBManagerServerVehicleClaimPreviewPanel.instance
        if current.flowState == "proposal_pending" or current.flowState == "commit_pending" then
            current:bringToTop()
            return current
        end
        if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbResetVehicleClaimFlow) == "function" then
            SMBManagerServer.smbResetVehicleClaimFlow(true)
        end
        current.sqlId = sqlId
        current.vehicleId = smbManagerServerVehiclePreviewReadRuntimeId(vehicle)
        current.vehicleName = smbManagerServerVehiclePreviewVehicleName(vehicle)
        current.payload = {}
        current.flowState = "preview"
        current.flowReason = nil
        current.claimId = nil
        current.claimRevision = nil
        current.mutationPayload = nil
        current.proposalExpiresInSeconds = nil
        current.previewTicks = 0
        current.flowTicks = 0
        current.smbActionKey = nil
        current:bringToTop()
        smbManagerServerVehiclePreviewRequest(current)
        return current
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local width, height = smbManagerServerVehiclePreviewDesiredSize(screenWidth, screenHeight)
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbResetVehicleClaimFlow) == "function" then
        SMBManagerServer.smbResetVehicleClaimFlow(true)
    end
    local panel = SMBManagerServerVehicleClaimPreviewPanel:new(math.floor((screenWidth - width) / 2), math.floor((screenHeight - height) / 2), width, height, sqlId, smbManagerServerVehiclePreviewReadRuntimeId(vehicle), smbManagerServerVehiclePreviewVehicleName(vehicle))
    panel:initialise()
    panel:addToUIManager()
    panel:setVisible(true)
    if panel.setAlwaysOnTop then
        panel:setAlwaysOnTop(true)
    end
    smbManagerServerVehiclePreviewRequest(panel)
    return panel
end

function smbManagerServerPanelOnVehicleClaimPreview(payload)
    local panel = SMBManagerServerVehicleClaimPreviewPanel.instance
    if not panel or type(payload) ~= "table" then
        return
    end
    panel.payload = payload
    panel.reason = payload.reason
    panel.previewTicks = 0
    if payload.ok ~= true then
        panel.state = "error"
    elseif payload.eligible == true then
        panel.state = "eligible"
    else
        panel.state = "denied"
    end
    if panel.flowState ~= "proposal_pending" and panel.flowState ~= "proposal_ready"
        and panel.flowState ~= "commit_pending" and panel.flowState ~= "committed" then
        panel.flowState = "preview"
    end
    smbManagerServerVehiclePreviewSyncActions(panel)
end

function smbManagerServerPanelOnVehicleProposal(payload)
    local panel = SMBManagerServerVehicleClaimPreviewPanel.instance
    if not panel or panel.flowState ~= "proposal_pending" or type(payload) ~= "table" then
        return
    end
    local revision = tonumber(payload.revision)
    local sqlId = tostring(payload.sqlId or "")
    if payload.ok == true and payload.readyToCommit == true
        and payload.requiresStabilityProof == false
        and type(payload.claimId) == "string" and payload.claimId ~= ""
        and revision and revision >= 0 and revision == math.floor(revision)
        and sqlId == tostring(panel.sqlId) then
        panel.claimId = payload.claimId
        panel.claimRevision = revision
        panel.proposalExpiresInSeconds = tonumber(payload.expiresInSeconds)
        panel.flowState = "proposal_ready"
        panel.flowReason = nil
    else
        panel.flowState = "flow_error"
        panel.flowReason = payload.reason or "vehicle_proposal_not_ready"
        panel.claimId = nil
        panel.claimRevision = nil
    end
    panel.flowTicks = 0
    smbManagerServerVehiclePreviewSyncActions(panel)
end

function smbManagerServerVehiclePreviewOnClaimMutation(payload)
    local panel = SMBManagerServerVehicleClaimPreviewPanel.instance
    if not panel or panel.flowState ~= "commit_pending" or type(payload) ~= "table"
        or payload.action ~= "commit" then
        return
    end
    if payload.ok == true and payload.status == "active"
        and payload.claimId == panel.claimId then
        panel.flowState = "committed"
        panel.flowReason = nil
        panel.mutationPayload = {
            action = "commit",
            claimId = payload.claimId,
            revision = payload.revision,
            status = payload.status,
            durability = payload.durability
        }
    else
        panel.flowState = "flow_error"
        panel.flowReason = payload.reason or "vehicle_commit_failed"
        panel.mutationPayload = nil
    end
    panel.flowTicks = 0
    smbManagerServerVehiclePreviewSyncActions(panel)
end

function smbManagerServerVehiclePreviewTickFlow(self)
    if self.state == "loading" then
        self.previewTicks = (self.previewTicks or 0) + 1
        if self.previewTicks > SMB_MANAGER_SERVER_PREVIEW_TIMEOUT_TICKS then
            if type(SMBManagerServer) == "table" then
                SMBManagerServer.pendingVehicleClaimPreviewRequestId = nil
                SMBManagerServer.vehicleClaimPreviewState = {}
            end
            self.state = "error"
            self.reason = "vehicle_preview_timeout"
            smbManagerServerVehiclePreviewSyncActions(self)
        end
        return
    end
    if self.flowState == "proposal_pending" then
        self.flowTicks = (self.flowTicks or 0) + 1
        if self.flowTicks > SMB_MANAGER_SERVER_PREVIEW_TIMEOUT_TICKS then
            if type(SMBManagerServer) == "table" then
                SMBManagerServer.pendingVehicleProposalRequestId = nil
                SMBManagerServer.vehicleProposalState = {}
            end
            self.flowState = "flow_error"
            self.flowReason = "vehicle_proposal_timeout"
            smbManagerServerVehiclePreviewSyncActions(self)
        end
        return
    end
    if self.flowState == "commit_pending" then
        self.flowTicks = (self.flowTicks or 0) + 1
        if self.flowTicks > SMB_MANAGER_SERVER_PREVIEW_TIMEOUT_TICKS then
            if type(SMBManagerServer) == "table" then
                SMBManagerServer.pendingClaimMutationRequestId = nil
                SMBManagerServer.claimMutationState = {}
            end
            self.flowState = "commit_unknown"
            self.flowReason = "vehicle_commit_timeout"
            smbManagerServerVehiclePreviewSyncActions(self)
        end
    end
end

function smbManagerServerVehiclePreviewFitViewport(self, force)
    if not self then
        return false
    end
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    local key = tostring(screenWidth) .. ":" .. tostring(screenHeight)
    if force ~= true and self.smbViewportKey == key then
        return false
    end
    local width, height = smbManagerServerVehiclePreviewDesiredSize(screenWidth, screenHeight)
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.max(SMB_MANAGER_SERVER_PREVIEW_MARGIN, math.floor((screenWidth - width) / 2)))
    self:setY(math.max(SMB_MANAGER_SERVER_PREVIEW_MARGIN, math.floor((screenHeight - height) / 2)))
    self.smbViewportKey = key
    self.smbLayoutKey = nil
    smbManagerServerVehiclePreviewLayout(self, true)
    return true
end

function smbManagerServerVehiclePreviewContextClick(playerObj, vehicle)
    smbManagerServerVehiclePreviewOpen(vehicle)
end

function smbManagerServerVehiclePreviewAddContext(player, context, vehicle, test)
    if not context or type(context.addOption) ~= "function" or not smbManagerServerVehiclePreviewReadSqlId(vehicle) then
        return nil
    end
    local playerObj = getSpecificPlayer(player)
    local option = context:addOption(smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewContext"), playerObj, smbManagerServerVehiclePreviewContextClick, vehicle)
    if option then
        option.toolTip = nil
    end
    return option
end

function smbManagerServerVehiclePreviewFillMenu(player, context, vehicle, test)
    local result = SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_CONTEXT(player, context, vehicle, test)
    smbManagerServerVehiclePreviewAddContext(player, context, vehicle, test)
    return result
end

function smbManagerServerVehiclePreviewRadialClick(playerObj, vehicle)
    smbManagerServerVehiclePreviewOpen(vehicle)
end

function smbManagerServerVehiclePreviewShowRadial(playerObj)
    local result = SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_RADIAL(playerObj)
    if not playerObj or type(ISVehicleMenu.getVehicleToInteractWith) ~= "function" then
        return result
    end
    local vehicle = ISVehicleMenu.getVehicleToInteractWith(playerObj)
    if not smbManagerServerVehiclePreviewReadSqlId(vehicle) then
        return result
    end
    local menu = getPlayerRadialMenu(playerObj:getPlayerNum())
    if menu and type(menu.isReallyVisible) == "function" and menu:isReallyVisible() ~= true then
        return result
    end
    if menu and type(menu.addSlice) == "function" then
        menu:addSlice(smbManagerServerVehiclePreviewText("UI_SMB_ManagerServer_VehiclePreviewContext"), getTexture("media/ui/vehicles/vehicle_repair.png"), smbManagerServerVehiclePreviewRadialClick, playerObj, vehicle)
    end
    return result
end

function smbManagerServerVehiclePreviewEnsureHooks()
    if type(ISVehicleMenu) ~= "table" then
        return false
    end
    if SMB_MANAGER_SERVER_PREVIEW_PATCHED_CLASS ~= ISVehicleMenu then
        local contextOriginal = ISVehicleMenu.FillMenuOutsideVehicle
        local radialOriginal = ISVehicleMenu.showRadialMenuOutside
        if contextOriginal ~= smbManagerServerVehiclePreviewFillMenu and type(contextOriginal) == "function" then
            SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_CONTEXT = contextOriginal
        end
        if radialOriginal ~= smbManagerServerVehiclePreviewShowRadial and type(radialOriginal) == "function" then
            SMB_MANAGER_SERVER_PREVIEW_ORIGINAL_RADIAL = radialOriginal
        end
        rawset(ISVehicleMenu, "FillMenuOutsideVehicle", smbManagerServerVehiclePreviewFillMenu)
        rawset(ISVehicleMenu, "showRadialMenuOutside", smbManagerServerVehiclePreviewShowRadial)
        SMB_MANAGER_SERVER_PREVIEW_PATCHED_CLASS = ISVehicleMenu
    end
    return true
end

function smbManagerServerVehiclePreviewOnTick()
    smbManagerServerVehiclePreviewEnsureHooks()
    if SMBManagerServerVehicleClaimPreviewPanel.instance then
        smbManagerServerVehiclePreviewFitViewport(SMBManagerServerVehicleClaimPreviewPanel.instance, false)
        smbManagerServerVehiclePreviewTickFlow(SMBManagerServerVehicleClaimPreviewPanel.instance)
        smbManagerServerVehiclePreviewSyncActions(SMBManagerServerVehicleClaimPreviewPanel.instance)
    end
end

if type(isServer) == "function" and isServer() then
    return
end

rawset(SMBManagerServerVehicleClaimPreviewPanel, "prerender", smbManagerServerVehiclePreviewPrerender)
rawset(SMBManagerServerVehicleClaimPreviewPanel, "initialise", smbManagerServerVehiclePreviewInitialise)
rawset(SMBManagerServerVehicleClaimPreviewPanel, "close", smbManagerServerVehiclePreviewClose)
rawset(SMBManagerServerVehicleClaimPreviewPanel, "new", smbManagerServerVehiclePreviewNew)
smbManagerServerVehiclePreviewEnsureHooks()
Events.OnTick.Add(smbManagerServerVehiclePreviewOnTick)
