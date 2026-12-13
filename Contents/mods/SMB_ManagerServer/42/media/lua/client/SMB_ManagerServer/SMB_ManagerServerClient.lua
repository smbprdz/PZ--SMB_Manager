--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Client live-server namespace.
SMBManagerServer.clientState = SMBManagerServer.clientState or {} -- Client snapshot state.
SMBManagerServer.errorState = SMBManagerServer.errorState or {} -- Latest unmatched or correlated server error.
SMBManagerServer.latestServerRevision = SMBManagerServer.latestServerRevision or 0 -- Last accepted revision.
SMBManagerServer.pendingSnapshotRequestId = SMBManagerServer.pendingSnapshotRequestId or nil -- Latest snapshot request correlation.
SMBManagerServer.staffBootstrapState = SMBManagerServer.staffBootstrapState or {} -- Explicit first-admin request result.
SMBManagerServer.pendingStaffBootstrapRequestId = SMBManagerServer.pendingStaffBootstrapRequestId or nil -- First-admin response correlation.
SMBManagerServer.systemMessageState = SMBManagerServer.systemMessageState or {} -- Latest ephemeral system message state.
SMBManagerServer.latestSystemMessageSequence = SMBManagerServer.latestSystemMessageSequence or 0 -- Last accepted system message sequence.
SMBManagerServer.operationState = SMBManagerServer.operationState or {} -- Latest authoritative operation state.
SMBManagerServer.latestOperationSequence = SMBManagerServer.latestOperationSequence or 0 -- Last accepted operation sequence.
SMBManagerServer.pendingOperationRequestId = SMBManagerServer.pendingOperationRequestId or nil -- Correlation guard for requester responses.
SMBManagerServer.lifecycleOperation = SMBManagerServer.lifecycleOperation or nil -- Private requester-only vanilla callback context.
SMBManagerServer.auditState = SMBManagerServer.auditState or {} -- Latest read-only audit response.
SMBManagerServer.claimsState = SMBManagerServer.claimsState or {} -- Latest ACL-filtered claims response.
SMBManagerServer.pendingClaimsRequestId = SMBManagerServer.pendingClaimsRequestId or nil -- Claims request correlation guard.
SMBManagerServer.vehicleProposalState = SMBManagerServer.vehicleProposalState or {} -- Latest server-resolved vehicle proposal.
SMBManagerServer.pendingVehicleProposalRequestId = SMBManagerServer.pendingVehicleProposalRequestId or nil -- Vehicle proposal correlation guard.
SMBManagerServer.vehicleClaimPreviewState = SMBManagerServer.vehicleClaimPreviewState or {} -- Latest read-only vehicle eligibility preview.
SMBManagerServer.pendingVehicleClaimPreviewRequestId = SMBManagerServer.pendingVehicleClaimPreviewRequestId or nil -- Preview correlation guard.
SMBManagerServer.claimMutationState = SMBManagerServer.claimMutationState or {} -- Latest gated commit or revoke result.
SMBManagerServer.pendingClaimMutationRequestId = SMBManagerServer.pendingClaimMutationRequestId or nil -- Mutation correlation guard.
SMBManagerServer.territoryState = SMBManagerServer.territoryState or {} -- Latest read-only territory response.
SMBManagerServer.pendingTerritoryRequestId = SMBManagerServer.pendingTerritoryRequestId or nil -- Territory request correlation guard.
SMBManagerServer.playerHistoryState = SMBManagerServer.playerHistoryState or {} -- Latest read-only player history response.
SMBManagerServer.clientEventsRegistered = SMBManagerServer.clientEventsRegistered or false -- Whether client lifecycle listeners are attached.
SMBManagerServer.snapshotHandshakeActive = SMBManagerServer.snapshotHandshakeActive or false -- Whether the initial snapshot handshake is pending.
SMBManagerServer.snapshotHandshakeTicks = SMBManagerServer.snapshotHandshakeTicks or 0 -- Ticks elapsed in the current handshake.
SMBManagerServer.snapshotHandshakeAttempts = SMBManagerServer.snapshotHandshakeAttempts or 0 -- Snapshot requests sent in the current handshake.
SMBManagerServer.snapshotHandshakeSentTick = SMBManagerServer.snapshotHandshakeSentTick or 0 -- Handshake tick of the latest snapshot request.
SMBManagerServer.hostCapabilityCached = SMBManagerServer.hostCapabilityCached or false -- Latest host capability line, false when absent.
SMBManagerServer.hostCapabilityReadAt = SMBManagerServer.hostCapabilityReadAt or 0 -- Millisecond time of the latest host capability read.

local SMB_MANAGER_SERVER_HANDSHAKE_INTERVAL = 30 -- Client ticks between initial snapshot attempts.
local SMB_MANAGER_SERVER_HANDSHAKE_TIMEOUT = 600 -- Maximum ticks spent waiting for a usable client role.
local SMB_MANAGER_SERVER_HANDSHAKE_ATTEMPTS = 8 -- Maximum snapshot requests per connection.
local SMB_MANAGER_SERVER_HANDSHAKE_REPLY_TICKS = 150 -- Client ticks to wait for a snapshot reply before retrying.
local SMB_MANAGER_SERVER_HOST_CAPABILITY_TTL_MS = 5000 -- Milliseconds one host capability read serves visibility checks.

require "SMB_ManagerServer/SMB_ManagerServerClaims"
require "SMB_ManagerServer/SMB_ManagerServerSandboxGroups"
require "SMB_ManagerServer/SMB_ManagerServerStorage"

if type(isServer) == "function" and isServer() then
    return
end

function SMBManagerServer.smbValidVehicleClaimPreviewResponse(payload, pending)
    if type(payload) ~= "table" or type(pending) ~= "table" or pending.pending ~= true
        or payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
        or payload.requestId ~= pending.requestId or payload.ok ~= true
        or type(payload.eligible) ~= "boolean"
        or tostring(payload.sqlId or "") ~= tostring(pending.sqlId or "") then
        return false
    end
    local revision = tonumber(payload.revision)
    if not revision or revision < 0 or revision ~= math.floor(revision) then
        return false
    end
    if payload.eligible ~= true and (type(payload.reason) ~= "string" or payload.reason == "") then
        return false
    end
    return payload.claimId == nil and payload.ownerRef == nil and payload.marker == nil
        and payload.fingerprint == nil and payload.assetKey == nil
        and payload.runtimeId == nil and payload.mutationToken == nil
        and payload.qualificationSeal == nil and payload.stabilitySeal == nil
end

function SMBManagerServer.smbValidVehicleProposalResponse(payload, pending)
    if type(payload) ~= "table" or type(pending) ~= "table" or pending.pending ~= true
        or payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
        or payload.requestId ~= pending.requestId or payload.ok ~= true
        or payload.status ~= "proposed"
        or tostring(payload.sqlId or "") ~= tostring(pending.sqlId or "")
        or type(payload.readyToCommit) ~= "boolean"
        or type(payload.requiresStabilityProof) ~= "boolean"
        or (payload.readyToCommit == true and payload.requiresStabilityProof ~= false) then
        return false
    end
    local revision = tonumber(payload.revision)
    local version = tonumber(payload.qualificationVersion)
    local expires = tonumber(payload.expiresInSeconds)
    if type(payload.claimId) ~= "string" or #payload.claimId < 20
        or #payload.claimId > SMBManagerServer.MAX_CLAIM_ID
        or string.match(payload.claimId, "^smb%-claim%-[0-9a-f]+$") == nil
        or not revision or revision < 0 or revision ~= math.floor(revision)
        or not version or version <= 0 or version ~= math.floor(version)
        or not expires or expires <= 0 or expires > 600 or expires ~= math.floor(expires) then
        return false
    end
    return payload.ownerRef == nil and payload.marker == nil
        and payload.fingerprint == nil and payload.assetKey == nil
        and payload.runtimeId == nil and payload.qualificationSeal == nil
        and payload.stabilitySeal == nil
end

function SMBManagerServer.smbValidClaimMutationResponse(command, payload, pending)
    if type(payload) ~= "table" or type(pending) ~= "table" or pending.pending ~= true
        or payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
        or payload.requestId ~= pending.requestId or payload.ok ~= true
        or payload.action ~= pending.action or payload.claimId ~= pending.claimId then
        return false
    end
    local expectedCommand = pending.action == "commit" and SMBManagerServer.CLAIMS_COMMIT_RESPONSE or SMBManagerServer.CLAIMS_REVOKE_RESPONSE
    local expectedStatus = pending.action == "commit" and "active" or "revoked"
    local revision = tonumber(payload.revision)
    return command == expectedCommand and payload.status == expectedStatus
        and revision and revision >= 0 and revision == math.floor(revision)
        and type(payload.durability) == "string" and payload.durability ~= ""
        and payload.ownerRef == nil and payload.marker == nil
        and payload.fingerprint == nil and payload.assetKey == nil
        and payload.mutationToken == nil and payload.qualificationSeal == nil
        and payload.stabilitySeal == nil
end

function SMBManagerServer.smbValidErrorResponse(payload)
    return type(payload) == "table"
        and payload.schema == SMBManagerServer.PROTOCOL_SCHEMA
        and payload.ok == false
        and type(payload.requestId) == "string" and payload.requestId ~= ""
        and #payload.requestId <= SMBManagerServer.MAX_REQUEST_ID
        and string.find(payload.requestId, "[%c]", 1) == nil
        and type(payload.reason) == "string" and payload.reason ~= ""
        and #payload.reason <= 128 and string.find(payload.reason, "[%c]", 1) == nil
end

function SMBManagerServer.smbDispatchClaimMutation(payload)
    if type(smbManagerServerVehiclePreviewOnClaimMutation) == "function" then
        smbManagerServerVehiclePreviewOnClaimMutation(payload)
    end
    if type(smbManagerServerVehicleClaimsOnMutation) == "function" then
        smbManagerServerVehicleClaimsOnMutation(payload)
    end
end

function SMBManagerServer.smbAcceptSnapshot(payload)
    if type(payload) ~= "table" or payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA then
        return false
    end
    local revision = tonumber(payload.serverRevision)
    if not revision or revision <= SMBManagerServer.latestServerRevision then
        return false
    end
    SMBManagerServer.latestServerRevision = revision
    SMBManagerServer.clientState = payload
    SMBManagerServer.snapshotHandshakeActive = false
    return true
end

function SMBManagerServer.smbOnServerCommand(module, command, payload)
    if module ~= SMBManagerServer.MODULE then
        return
    end
    if command == SMBManagerServer.SNAPSHOT_RESPONSE then
        if type(payload) ~= "table" or SMBManagerServer.pendingSnapshotRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingSnapshotRequestId then
            return
        end
        if SMBManagerServer.smbAcceptSnapshot(payload) then
            SMBManagerServer.pendingSnapshotRequestId = nil
            if type(smbManagerServerPanelOnSnapshot) == "function" then
                smbManagerServerPanelOnSnapshot()
            end
        end
        return
    elseif command == SMBManagerServer.AUDIT_RESPONSE and type(payload) == "table" then
        local pending = SMBManagerServer.auditState
        if payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
            or type(pending) ~= "table"
            or pending.requestId == nil
            or payload.requestId ~= pending.requestId
            or (pending.mode ~= nil and payload.mode ~= pending.mode) then
            return
        end
        SMBManagerServer.auditState = payload
        if (payload.mode == "subject" or payload.mode == "subject_export")
            and type(smbManagerServerPlayerHistoryPanelOnAudit) == "function" then
            smbManagerServerPlayerHistoryPanelOnAudit(payload)
        elseif type(smbManagerServerPanelOnAudit) == "function" then
            smbManagerServerPanelOnAudit(payload)
        end
        return
    elseif command == SMBManagerServer.EVENT_TRIGGER_RESPONSE and type(payload) == "table" then
        SMBManagerServer.pendingEventRequestId = nil
        SMBManagerServer.eventState = payload
        if payload.phase == "running" and type(smbManagerServerEventRunnerOnGrant) == "function" then
            smbManagerServerEventRunnerOnGrant(payload)
        end
        if type(smbManagerServerEventPanelOnGrant) == "function" then
            smbManagerServerEventPanelOnGrant(payload)
        end
        return
    elseif command == SMBManagerServer.PLAYER_ACTION_RESPONSE and type(payload) == "table" then
        if SMBManagerServer.pendingPlayerActionRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingPlayerActionRequestId then
            return
        end
        SMBManagerServer.pendingPlayerActionRequestId = nil
        if type(smbManagerServerActionsPanelOnGrant) == "function" then
            smbManagerServerActionsPanelOnGrant(payload)
        end
        if type(smbManagerServerPlayerHistoryPanelOnActionGrant) == "function" then
            smbManagerServerPlayerHistoryPanelOnActionGrant(payload)
        end
        if type(smbManagerServerItemSpawnOnGrant) == "function" then
            smbManagerServerItemSpawnOnGrant(payload)
        end
        return
    elseif command == SMBManagerServer.WORLD_LOOKUP_RESPONSE and type(payload) == "table" then
        if SMBManagerServer.pendingWorldLookupRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingWorldLookupRequestId then
            return
        end
        SMBManagerServer.pendingWorldLookupRequestId = nil
        if type(smbManagerServerWorldRadarOnResponse) == "function" then
            smbManagerServerWorldRadarOnResponse(payload)
        end
        return
    elseif command == SMBManagerServer.STAFF_BOOTSTRAP_RESPONSE and type(payload) == "table" then
        if SMBManagerServer.pendingStaffBootstrapRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingStaffBootstrapRequestId
            or payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
            or (payload.ok ~= true and not SMBManagerServer.smbValidErrorResponse(payload))
            or (payload.ok == true and payload.reason ~= "authority_committed") then
            return
        end
        SMBManagerServer.pendingStaffBootstrapRequestId = nil
        SMBManagerServer.staffBootstrapState = payload
        if payload.ok == true then
            SMBManagerServer.clientState = {}
            pcall(SMBManagerServer.smbRequestSnapshot)
        end
        if type(smbManagerServerPanelOnSnapshot) == "function" then
            smbManagerServerPanelOnSnapshot()
        end
        return
    elseif command == SMBManagerServer.STAFF_DIRECTORY_RESPONSE and type(payload) == "table" then
        if SMBManagerServer.pendingStaffDirectoryRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingStaffDirectoryRequestId then
            return
        end
        SMBManagerServer.staffDirectoryState = payload
        SMBManagerServer.pendingStaffDirectoryRequestId = nil
        if type(smbManagerServerStaffPanelOnDirectory) == "function" then
            smbManagerServerStaffPanelOnDirectory(payload)
        end
        return
    elseif command == SMBManagerServer.STAFF_MANAGE_RESPONSE and type(payload) == "table" then
        if SMBManagerServer.pendingStaffManageRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingStaffManageRequestId then
            return
        end
        SMBManagerServer.pendingStaffManageRequestId = nil
        if type(smbManagerServerStaffPanelOnManage) == "function" then
            smbManagerServerStaffPanelOnManage(payload)
        end
        if payload.ok == true and type(SMBManagerServer.smbRequestSnapshot) == "function" then
            pcall(SMBManagerServer.smbRequestSnapshot)
        end
        return
    elseif command == SMBManagerServer.CLAIMS_LIST_RESPONSE and type(payload) == "table" then
        if payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
            or SMBManagerServer.pendingClaimsRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingClaimsRequestId then
            return
        end
        SMBManagerServer.claimsState = payload
        SMBManagerServer.pendingClaimsRequestId = nil
        if type(smbManagerServerPanelOnClaims) == "function" then
            smbManagerServerPanelOnClaims(payload)
        end
        return
    elseif command == SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_RESPONSE and type(payload) == "table" then
        local pending = SMBManagerServer.vehicleClaimPreviewState
        if SMBManagerServer.pendingVehicleClaimPreviewRequestId == nil
            or not SMBManagerServer.smbValidVehicleClaimPreviewResponse(payload, pending) then
            return
        end
        SMBManagerServer.vehicleClaimPreviewState = payload
        SMBManagerServer.pendingVehicleClaimPreviewRequestId = nil
        if type(smbManagerServerPanelOnVehicleClaimPreview) == "function" then
            smbManagerServerPanelOnVehicleClaimPreview(payload)
        end
        return
    elseif command == SMBManagerServer.CLAIMS_PROPOSE_RESPONSE and type(payload) == "table" then
        local pending = SMBManagerServer.vehicleProposalState
        if SMBManagerServer.pendingVehicleProposalRequestId == nil
            or not SMBManagerServer.smbValidVehicleProposalResponse(payload, pending) then
            return
        end
        SMBManagerServer.vehicleProposalState = payload
        SMBManagerServer.pendingVehicleProposalRequestId = nil
        if type(smbManagerServerPanelOnVehicleProposal) == "function" then
            smbManagerServerPanelOnVehicleProposal(payload)
        end
        return
    elseif (command == SMBManagerServer.CLAIMS_COMMIT_RESPONSE or command == SMBManagerServer.CLAIMS_REVOKE_RESPONSE) and type(payload) == "table" then
        local pending = SMBManagerServer.claimMutationState
        if SMBManagerServer.pendingClaimMutationRequestId == nil
            or not SMBManagerServer.smbValidClaimMutationResponse(command, payload, pending) then
            return
        end
        SMBManagerServer.claimMutationState = payload
        SMBManagerServer.pendingClaimMutationRequestId = nil
        SMBManagerServer.smbDispatchClaimMutation(payload)
        return
    elseif command == SMBManagerServer.TERRITORY_RESPONSE and type(payload) == "table" then
        if payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
            or SMBManagerServer.pendingTerritoryRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingTerritoryRequestId then
            return
        end
        SMBManagerServer.territoryState = payload
        SMBManagerServer.pendingTerritoryRequestId = nil
        if type(smbManagerServerPanelOnTerritory) == "function" then
            smbManagerServerPanelOnTerritory(payload)
        end
        return
    elseif command == SMBManagerServer.LIVE_EVENTS and type(payload) == "table" then
        if type(smbManagerServerLivePanelOnEvents) == "function" then
            smbManagerServerLivePanelOnEvents(payload)
        end
        return
    elseif command == SMBManagerServer.LIVE_DENIED and type(payload) == "table" then
        if type(smbManagerServerLivePanelOnDenied) == "function" then
            smbManagerServerLivePanelOnDenied(payload)
        end
        return
    elseif command == SMBManagerServer.PLAYER_HISTORY_RESPONSE and type(payload) == "table" then
        local pending = SMBManagerServer.playerHistoryState
        if payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA
            or type(pending) ~= "table"
            or pending.requestId == nil
            or payload.requestId ~= pending.requestId
            or (pending.mode ~= nil and payload.mode ~= pending.mode) then
            return
        end
        SMBManagerServer.playerHistoryState = payload
        if type(smbManagerServerPanelOnPlayerHistory) == "function" then
            smbManagerServerPanelOnPlayerHistory(payload)
        end
        return
    elseif command == SMBManagerServer.ERROR_RESPONSE and type(payload) == "table" then
        if not SMBManagerServer.smbValidErrorResponse(payload) then
            return
        end
        SMBManagerServer.errorState = payload
        if payload.requestId == SMBManagerServer.pendingStaffBootstrapRequestId then
            SMBManagerServer.pendingStaffBootstrapRequestId = nil
            SMBManagerServer.staffBootstrapState = payload
            if type(smbManagerServerPanelOnSnapshot) == "function" then
                smbManagerServerPanelOnSnapshot()
            end
        end
        if payload.requestId == SMBManagerServer.pendingEventRequestId then
            SMBManagerServer.pendingEventRequestId = nil
            if type(smbManagerServerEventPanelOnRefused) == "function" then
                smbManagerServerEventPanelOnRefused(payload.reason)
            end
        end
        if payload.requestId == SMBManagerServer.pendingPlayerActionRequestId then
            SMBManagerServer.pendingPlayerActionRequestId = nil
            if type(smbManagerServerActionsPanelOnRefused) == "function" then
                smbManagerServerActionsPanelOnRefused(payload.reason)
            end
            if type(smbManagerServerPlayerHistoryPanelOnActionRefused) == "function" then
                smbManagerServerPlayerHistoryPanelOnActionRefused(payload.requestId, payload.reason)
            end
            if type(smbManagerServerItemSpawnOnRefused) == "function" then
                smbManagerServerItemSpawnOnRefused(payload.reason)
            end
        end
        if payload.requestId == SMBManagerServer.pendingStaffDirectoryRequestId then
            SMBManagerServer.pendingStaffDirectoryRequestId = nil
            if type(smbManagerServerStaffPanelOnManage) == "function" then
                smbManagerServerStaffPanelOnManage({requestId = payload.requestId, ok = false, reason = payload.reason})
            end
        end
        if payload.requestId == SMBManagerServer.pendingClaimsRequestId then
            SMBManagerServer.claimsState = payload
            SMBManagerServer.pendingClaimsRequestId = nil
            if type(smbManagerServerPanelOnClaims) == "function" then
                smbManagerServerPanelOnClaims(payload)
            end
        end
        if payload.requestId == SMBManagerServer.pendingVehicleProposalRequestId then
            SMBManagerServer.vehicleProposalState = payload
            SMBManagerServer.pendingVehicleProposalRequestId = nil
            if type(smbManagerServerPanelOnVehicleProposal) == "function" then
                smbManagerServerPanelOnVehicleProposal(payload)
            end
        end
        if payload.requestId == SMBManagerServer.pendingVehicleClaimPreviewRequestId then
            SMBManagerServer.vehicleClaimPreviewState = payload
            SMBManagerServer.pendingVehicleClaimPreviewRequestId = nil
            if type(smbManagerServerPanelOnVehicleClaimPreview) == "function" then
                smbManagerServerPanelOnVehicleClaimPreview(payload)
            end
        end
        if payload.requestId == SMBManagerServer.pendingClaimMutationRequestId then
            local pendingAction = type(SMBManagerServer.claimMutationState) == "table" and SMBManagerServer.claimMutationState.action or nil
            payload.action = payload.action or pendingAction
            SMBManagerServer.claimMutationState = payload
            SMBManagerServer.pendingClaimMutationRequestId = nil
            SMBManagerServer.smbDispatchClaimMutation(payload)
        end
        if payload.requestId == SMBManagerServer.pendingTerritoryRequestId then
            SMBManagerServer.territoryState = payload
            SMBManagerServer.pendingTerritoryRequestId = nil
            if type(smbManagerServerPanelOnTerritory) == "function" then
                smbManagerServerPanelOnTerritory(payload)
            end
        end
        if type(SMBManagerServer.playerHistoryState) == "table" and payload.requestId == SMBManagerServer.playerHistoryState.requestId then
            SMBManagerServer.playerHistoryState = payload
            if type(smbManagerServerPanelOnPlayerHistory) == "function" then
                smbManagerServerPanelOnPlayerHistory(payload)
            end
        end
        if payload.requestId == SMBManagerServer.pendingSnapshotRequestId then
            SMBManagerServer.pendingSnapshotRequestId = nil
            SMBManagerServer.clientState = payload
            if payload.reason == "authority_bootstrap_required" then
                SMBManagerServer.snapshotHandshakeActive = false
            end
            if type(smbManagerServerPanelOnSnapshot) == "function" then
                smbManagerServerPanelOnSnapshot()
            end
        end
    elseif command == SMBManagerServer.SYSTEM_MESSAGE_RESPONSE and type(payload) == "table" then
        local sequence = tonumber(payload.sequence) or 0
        if sequence > 0 and sequence <= SMBManagerServer.latestSystemMessageSequence then
            return
        end
        SMBManagerServer.latestSystemMessageSequence = sequence
        SMBManagerServer.systemMessageState = payload
        if type(smbManagerServerPanelOnSystemMessage) == "function" then
            smbManagerServerPanelOnSystemMessage(payload)
        end
        return
    elseif command == SMBManagerServer.OPERATION_EXECUTE and type(payload) == "table" then
        if SMBManagerServer.pendingOperationRequestId == nil
            or payload.requestId ~= SMBManagerServer.pendingOperationRequestId then
            return
        end
        SMBManagerServer.smbExecuteAuthorizedOperation(payload)
        return
    elseif (command == SMBManagerServer.OPERATION_RESPONSE or command == SMBManagerServer.OPERATION_EVENT) and type(payload) == "table" then
        if command == SMBManagerServer.OPERATION_RESPONSE
            and (SMBManagerServer.pendingOperationRequestId == nil
                or payload.requestId ~= SMBManagerServer.pendingOperationRequestId) then
            return
        end
        local sequence = tonumber(payload.sequence) or 0
        if sequence <= SMBManagerServer.latestOperationSequence then
            return
        end
        SMBManagerServer.latestOperationSequence = sequence
        SMBManagerServer.operationState = payload
        if payload.phase == "scheduled" and (payload.operation == "restart" or payload.operation == "shutdown")
            and type(getSoundManager) == "function" then
            local sound = getSoundManager()
            if sound then sound:playUISound("UIActivateButton") end
        end
        if command == SMBManagerServer.OPERATION_RESPONSE
            and (payload.phase == "completed" or payload.phase == "failed" or payload.phase == "cancelled" or payload.phase == "rejected") then
            SMBManagerServer.pendingOperationRequestId = nil
            if type(SMBManagerServer.lifecycleOperation) == "table"
                and SMBManagerServer.lifecycleOperation.operationId == payload.operationId then
                SMBManagerServer.lifecycleOperation = nil
            end
        end
        if type(smbManagerServerPanelOnOperation) == "function" then
            smbManagerServerPanelOnOperation(payload)
        end
        return
    end
end

local function smbManagerServerReadMessageText(message)
    return message:getText()
end

local function smbManagerServerReadMessageAuthor(message)
    return message:getAuthor()
end

local function smbManagerServerReadClientPaused()
    if type(isGamePaused) ~= "function" then
        return nil
    end
    local okPaused, paused = pcall(isGamePaused)
    if not okPaused then
        return nil
    end
    return paused == true
end

function SMBManagerServer.smbSendOperationLifecycle(operation, operationId, phase, lifecycleToken)
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local tokenValid = SMBManagerServer.smbValidProtocolIdentifier(lifecycleToken, SMBManagerServer.MAX_LIFECYCLE_TOKEN, true)
    if not tokenValid then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.operation = operation
    payload.operationId = operationId
    payload.phase = phase
    payload.lifecycleToken = lifecycleToken
    local ok = pcall(sendClientCommand, player, SMBManagerServer.MODULE, SMBManagerServer.OPERATION_LIFECYCLE, payload)
    return ok
end

function SMBManagerServer.smbExecuteAuthorizedOperation(payload)
    if type(payload) ~= "table" or type(payload.operationId) ~= "string" or type(payload.operation) ~= "string" then
        return false
    end
    local lifecycleToken = payload.lifecycleToken
    if not SMBManagerServer.smbValidProtocolIdentifier(lifecycleToken, SMBManagerServer.MAX_LIFECYCLE_TOKEN, true) then
        return false
    end
    SMBManagerServer.lifecycleOperation = {
        requestId = payload.requestId,
        operation = payload.operation,
        operationId = payload.operationId,
        lifecycleToken = lifecycleToken
    }
    local command = nil
    if payload.operation == SMBManagerServer.OPERATION_SAVE then
        command = "/save"
    elseif payload.operation == SMBManagerServer.OPERATION_SHUTDOWN or payload.operation == SMBManagerServer.OPERATION_RESTART then
        command = "/quit"
    end
    if not command or type(SendCommandToServer) ~= "function" then
        SMBManagerServer.smbSendOperationLifecycle(payload.operation, payload.operationId, "dispatch_failed", lifecycleToken)
        return false
    end
    local callOk, commandResult = pcall(SendCommandToServer, command)
    local dispatched = callOk and commandResult ~= false
    SMBManagerServer.smbSendOperationLifecycle(payload.operation, payload.operationId, dispatched and "command_sent" or "dispatch_failed", lifecycleToken)
    return dispatched
end

function SMBManagerServer.smbOnServerStartSaving()
    local state = SMBManagerServer.lifecycleOperation
    local paused = smbManagerServerReadClientPaused()
    if type(state) == "table" and state.operation == SMBManagerServer.OPERATION_SAVE and state.operationId and state.lifecycleToken and paused == true then
        state.lifecycleStartObserved = true
        SMBManagerServer.smbSendOperationLifecycle(state.operation, state.operationId, "saving_started", state.lifecycleToken)
    end
end

function SMBManagerServer.smbOnServerFinishSaving()
    local state = SMBManagerServer.lifecycleOperation
    local paused = smbManagerServerReadClientPaused()
    if type(state) == "table" and state.operation == SMBManagerServer.OPERATION_SAVE and state.operationId and state.lifecycleToken and state.lifecycleStartObserved == true and paused == false then
        SMBManagerServer.smbSendOperationLifecycle(state.operation, state.operationId, "saving_finished", state.lifecycleToken)
    end
end

function SMBManagerServer.smbOnAddMessage(message)
    local state = SMBManagerServer.lifecycleOperation
    if type(state) ~= "table" or state.operation ~= SMBManagerServer.OPERATION_SAVE or not state.operationId or not state.lifecycleToken then
        return
    end
    if message == nil then
        return
    end
    local okText, text = pcall(smbManagerServerReadMessageText, message)
    local okAuthor, author = pcall(smbManagerServerReadMessageAuthor, message)
    if not okText or type(text) ~= "string" or not okAuthor or tostring(author or "") ~= "Server" then
        return
    end
    local normalized = string.lower(text)
    if (text == "World saved" or text == "World saved." or string.find(normalized, "world saved", 1, true))
        and state.lifecycleStartObserved == true and smbManagerServerReadClientPaused() == false then
        SMBManagerServer.smbSendOperationLifecycle(state.operation, state.operationId, "saving_finished", state.lifecycleToken)
    end
end

function SMBManagerServer.smbReadHostCapabilityFile()
    local reader = SMBManagerServerStorage.smbReader(SMBManagerServer.HOST_CAPABILITY_FILE)
    if not reader then
        return nil
    end
    local value = reader:readLine()
    reader:close()
    return value
end

function SMBManagerServer.smbReadHostCapability(fresh)
    if not SMBManagerServerStorage.smbAvailable() then
        return nil
    end
    local now = type(getTimestampMs) == "function" and getTimestampMs() or 0
    local age = now - SMBManagerServer.hostCapabilityReadAt
    if fresh ~= true and now > 0 and SMBManagerServer.hostCapabilityReadAt > 0
        and age >= 0 and age < SMB_MANAGER_SERVER_HOST_CAPABILITY_TTL_MS then
        return SMBManagerServer.hostCapabilityCached or nil
    end
    local ok, value = pcall(SMBManagerServer.smbReadHostCapabilityFile)
    if not ok or type(value) ~= "string" or value == "" or #value > SMBManagerServer.MAX_HOST_CAPABILITY then
        value = nil
    end
    SMBManagerServer.hostCapabilityCached = value or false
    SMBManagerServer.hostCapabilityReadAt = now
    return value
end

function SMBManagerServer.smbNewRequestPayload(requestId)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = requestId,
        clientRevision = SMBManagerServer.latestServerRevision
    }
    local hostCapability = SMBManagerServer.smbReadHostCapability(true)
    if hostCapability then
        payload.hostCapability = hostCapability
    end
    return payload
end

function SMBManagerServer.smbCanOpenPanel()
    if type(isClient) ~= "function" or not isClient() or type(getPlayer) ~= "function" then
        return false
    end
    local player = getPlayer()
    if not player then
        return false
    end
    local role = player.getRole and player:getRole() or nil
    local capability = Capability and Capability.SeePlayersConnected or nil
    if role and capability and role.hasCapability and role:hasCapability(capability) then
        return true
    end
    local auditCapability = Capability and Capability.ReadUserLog or nil
    if role and auditCapability and role.hasCapability and role:hasCapability(auditCapability) then
        return true
    end
    local exportCapability = Capability and Capability.WorkWithUserlog or nil
    if role and exportCapability and role.hasCapability and role:hasCapability(exportCapability) then
        return true
    end
    return SMBManagerServer.smbReadHostCapability() ~= nil
end

function SMBManagerServer.smbCanSendSystemMessage()
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.systemMessage == true
end

function SMBManagerServer.smbRequestSnapshot()
    if not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    SMBManagerServer.pendingSnapshotRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.SNAPSHOT_REQUEST, payload)
    return true
end

function SMBManagerServer.smbRequestSystemMessage(text)
    if type(isClient) ~= "function" or not isClient()
        or type(text) ~= "string" or text == "" or string.match(text, "^%s*$")
        or #text > SMBManagerServer.MAX_SYSTEM_MESSAGE or string.find(text, "[\r\n]", 1) then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.text = text
    SMBManagerServer.systemMessageState = {pending = true, requestId = payload.requestId}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.SYSTEM_MESSAGE_REQUEST, payload)
    return true
end

local function smbManagerServerClientCanRunOperation(operation)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local snapshot = SMBManagerServer.smbGetSnapshot()
    if type(snapshot) ~= "table" or snapshot.ok ~= true or type(snapshot.capabilities) ~= "table" then
        return false
    end
    if operation == SMBManagerServer.OPERATION_ANNOUNCE then
        return snapshot.capabilities.announce == true
    end
    if operation == SMBManagerServer.OPERATION_SAVE then
        return snapshot.capabilities.save == true
    end
    if operation == SMBManagerServer.OPERATION_SHUTDOWN then
        return snapshot.capabilities.shutdown == true
    end
    if operation == SMBManagerServer.OPERATION_RESTART then
        return snapshot.capabilities.restart == true
    end
    return false
end

local function smbManagerServerClientCanReadAudit()
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.auditRead == true
end
SMBManagerServer.smbCanReadAudit = smbManagerServerClientCanReadAudit

function SMBManagerServer.smbCanExportAudit()
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.auditExport == true
end

function SMBManagerServer.smbCanReadPlayerHistory()
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.playerHistoryRead == true
end

function SMBManagerServer.smbCanExportPlayerHistory()
    return SMBManagerServer.smbCanExportAudit()
end

function SMBManagerServer.smbRequestStaffDirectory()
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    SMBManagerServer.pendingStaffDirectoryRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.STAFF_DIRECTORY_REQUEST, payload)
    return payload.requestId
end

function SMBManagerServer.smbGetStaffDirectory()
    return SMBManagerServer.staffDirectoryState
end

function SMBManagerServer.smbRequestStaffManage(action, target, role, capabilities, expectedEpoch)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    if action ~= "grant" and action ~= "update" and action ~= "revoke" then
        return false
    end
    if type(target) ~= "string" or type(expectedEpoch) ~= "number" then
        return false
    end
    local payload = {schema = 1, requestId = SMBManagerServer.smbNewRequestId(), action = action, target = target, expectedEpoch = expectedEpoch}
    if action ~= "revoke" then
        if type(role) ~= "string" or type(capabilities) ~= "table" then
            return false
        end
        payload.role = role
        payload.capabilities = capabilities
    end
    SMBManagerServer.pendingStaffManageRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.STAFF_MANAGE_REQUEST, payload)
    return payload.requestId
end

function SMBManagerServer.smbRequestEventTrigger(definition, x, y, z, startInMs)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" or type(definition) ~= "table" then
        return false
    end
    local payload = {schema = 1, requestId = SMBManagerServer.smbNewRequestId(), definition = definition,
        x = x, y = y, z = z, startInMs = startInMs}
    SMBManagerServer.pendingEventRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.EVENT_TRIGGER_REQUEST, payload)
    return payload.requestId
end

function SMBManagerServer.smbRequestEventCancel(token)
    if type(isClient) ~= "function" or not isClient() or type(token) ~= "string" then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.EVENT_CANCEL_REQUEST, {schema = 1, token = token})
    return true
end

function SMBManagerServer.smbSendEventLifecycle(token, phase, executed, failedBlock)
    if type(isClient) ~= "function" or not isClient() or type(token) ~= "string" then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.EVENT_LIFECYCLE,
        {schema = 1, token = token, phase = phase, executed = executed, failedBlock = failedBlock})
    return true
end

function SMBManagerServer.smbRequestPlayerAction(action, target, origin)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    if type(action) ~= "string" then
        return false
    end
    if type(origin) ~= "table" and type(target) ~= "string" then
        return false
    end
    local payload = {schema = 1, requestId = SMBManagerServer.smbNewRequestId(), action = action, target = target}
    if type(origin) == "table" then
        payload.originSubjectRef = origin.originSubjectRef
        payload.originSequence = origin.originSequence
        payload.originSessionId = origin.originSessionId
        payload.text = origin.text
        payload.points = origin.points
        payload.itemFullType = origin.itemFullType
        payload.count = origin.count
    end
    SMBManagerServer.pendingPlayerActionRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.PLAYER_ACTION_REQUEST, payload)
    return payload.requestId
end

function SMBManagerServer.smbSendPlayerActionLifecycle(token, phase)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" or type(token) ~= "string" then
        return false
    end
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.PLAYER_ACTION_LIFECYCLE, {schema = 1, token = token, phase = phase})
    return true
end

function SMBManagerServer.smbRequestWorldLookup(x, y, z, radius)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" or type(radius) ~= "number" then
        return false
    end
    local payload = {schema = SMBManagerServer.PROTOCOL_SCHEMA, requestId = SMBManagerServer.smbNewRequestId(), x = x, y = y, z = z, radius = radius}
    SMBManagerServer.pendingWorldLookupRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.WORLD_LOOKUP_REQUEST, payload)
    return payload.requestId
end

function SMBManagerServer.smbCanManageStaff()
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(snapshot) == "table" and snapshot.ok == true and type(snapshot.capabilities) == "table" and snapshot.capabilities.staffManage == true
end

function SMBManagerServer.smbCanBootstrapStaff()
    local snapshot = SMBManagerServer.smbGetSnapshot()
    return type(isClient) == "function" and isClient() == true
        and type(snapshot) == "table" and snapshot.ok == false
        and snapshot.reason == "authority_bootstrap_required"
        and SMBManagerServer.pendingStaffBootstrapRequestId == nil
end

function SMBManagerServer.smbRequestStaffBootstrap(confirm)
    if confirm ~= true or not SMBManagerServer.smbCanBootstrapStaff() then return false end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then return false end
    local payload = {schema=SMBManagerServer.PROTOCOL_SCHEMA,requestId=SMBManagerServer.smbNewRequestId(),confirm=true}
    if not SMBManagerServer.smbValidStaffBootstrapRequest(payload) then return false end
    SMBManagerServer.pendingStaffBootstrapRequestId = payload.requestId
    SMBManagerServer.staffBootstrapState = {pending=true,requestId=payload.requestId}
    local sent = pcall(sendClientCommand,player,SMBManagerServer.MODULE,SMBManagerServer.STAFF_BOOTSTRAP_REQUEST,payload)
    if not sent then
        SMBManagerServer.pendingStaffBootstrapRequestId = nil
        SMBManagerServer.staffBootstrapState = {ok=false,reason="request_send_failed"}
        return false
    end
    return payload.requestId
end

function SMBManagerServer.smbRequestPlayerHistory(mode, options)
    local values = type(options) == "table" and options or {}
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local allowed = nil
    if mode == "export" then
        allowed = SMBManagerServer.smbCanExportPlayerHistory()
    else
        allowed = SMBManagerServer.smbCanReadPlayerHistory()
    end
    if not allowed then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.mode = mode
    payload.limit = values.limit
    payload.cursor = values.cursor
    payload.accountRef = values.accountRef
    payload.loginRef = values.loginRef
    payload.characterRef = values.characterRef
    local valid = SMBManagerServer.smbValidPlayerHistoryRequest(payload)
    if not valid then
        return false
    end
    SMBManagerServer.playerHistoryState = {pending = true, requestId = payload.requestId, mode = mode}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload)
    return true
end

function SMBManagerServer.smbRequestLive(subscribe, filter, afterSequence)
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    if subscribe == true and not SMBManagerServer.smbCanReadAudit() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    local command = SMBManagerServer.LIVE_UNSUBSCRIBE
    if subscribe == true then
        command = SMBManagerServer.LIVE_SUBSCRIBE
        payload.filter = filter
        payload.afterSequence = afterSequence
    end
    sendClientCommand(player, SMBManagerServer.MODULE, command, payload)
    return payload.requestId
end

function SMBManagerServer.smbGetPlayerHistory()
    return SMBManagerServer.playerHistoryState
end

function SMBManagerServer.smbRequestAudit(mode, options)
    local values = type(options) == "table" and options or {}
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local subjectMode = mode == "subject" or mode == "subject_export"
    if mode ~= "status" and mode ~= "window" and mode ~= "export" and mode ~= "retention_dry_run" and not subjectMode then
        return false
    end
    if values.limit ~= nil then
        local limit = tonumber(values.limit)
        local limitCeiling = mode == "subject_export" and SMBManagerServer.MAX_AUDIT_SUBJECT_EXPORT_LIMIT or SMBManagerServer.MAX_AUDIT_EXPORT_LIMIT
        if not limit or limit ~= math.floor(limit) or limit < 1 or limit > limitCeiling then
            return false
        end
    end
    if values.cursor ~= nil then
        if type(values.cursor) ~= "string" or #values.cursor > SMBManagerServer.MAX_AUDIT_CURSOR then
            return false
        end
        if subjectMode and not string.match(values.cursor, "^before:%d+:[%w]+:%d+$") then
            return false
        end
        if not subjectMode and not string.match(values.cursor, "^before:%d+$") then
            return false
        end
    end
    if values.sessionId ~= nil and (type(values.sessionId) ~= "string" or values.sessionId == "" or #values.sessionId > SMBManagerServer.MAX_AUDIT_SESSION_ID or string.find(values.sessionId, "[^%w]", 1)) then
        return false
    end
    if mode == "status" and (values.cursor ~= nil or values.sessionId ~= nil or values.subjectKind ~= nil or values.subjectRef ~= nil or values.subjectRelation ~= nil) then
        return false
    end
    if mode == "status" and values.limit ~= nil then
        return false
    end
    if mode == "retention_dry_run" and (values.limit ~= nil or values.cursor ~= nil or values.sessionId ~= nil or values.subjectKind ~= nil or values.subjectRef ~= nil or values.subjectRelation ~= nil) then
        return false
    end
    if (mode == "export" or mode == "subject_export") and not SMBManagerServer.smbCanExportAudit() then
        return false
    end
    if mode ~= "export" and mode ~= "subject_export"
        and not smbManagerServerClientCanReadAudit() then
        return false, "capability_denied"
    end
    local player = getPlayer and getPlayer() or nil
    if not player then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.mode = mode
    payload.limit = tonumber(values.limit)
    payload.cursor = values.cursor
    payload.sessionId = values.sessionId
    payload.subjectKind = values.subjectKind
    payload.subjectRef = values.subjectRef
    payload.subjectRelation = values.subjectRelation
    payload.fromUtcMs = values.fromUtcMs
    payload.toUtcMs = values.toUtcMs
    local valid, reason = SMBManagerServer.smbValidAuditRequest(payload)
    if not valid then
        return false, reason
    end
    SMBManagerServer.auditState = {pending = true, requestId = payload.requestId, mode = mode}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.AUDIT_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetAudit()
    return SMBManagerServer.auditState
end

function SMBManagerServer.smbRequestClaims()
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or type(sendClientCommand) ~= "function" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    SMBManagerServer.pendingClaimsRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.CLAIMS_LIST_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetClaims()
    return SMBManagerServer.claimsState
end

function SMBManagerServer.smbRequestVehicleProposal(sqlId, vehicleId)
    if type(isClient) ~= "function" or not isClient() or type(sendClientCommand) ~= "function" then
        return false
    end
    if not SMBManagerServer.smbCanMutateVehicleClaims()
        or SMBManagerServer.pendingVehicleProposalRequestId ~= nil then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    local text = tostring(sqlId or "")
    if not player or text == "" or #text > 20 or string.match(text, "^%d+$") == nil or text == "0" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.locator = {sqlId = text}
    local runtimeId = tonumber(vehicleId)
    if runtimeId and runtimeId == math.floor(runtimeId) and runtimeId >= 0 and runtimeId <= 32767 then
        payload.locator.vehicleId = runtimeId
    end
    SMBManagerServer.pendingVehicleProposalRequestId = payload.requestId
    SMBManagerServer.vehicleProposalState = {pending = true, requestId = payload.requestId, sqlId = text}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.CLAIMS_PROPOSE_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetVehicleProposal()
    return SMBManagerServer.vehicleProposalState
end

function SMBManagerServer.smbCanMutateVehicleClaims()
    if type(isClient) ~= "function" or not isClient() then
        return false
    end
    local snapshot = SMBManagerServer.smbGetSnapshot and SMBManagerServer.smbGetSnapshot() or nil
    return type(snapshot) == "table" and snapshot.ok == true
        and type(snapshot.capabilities) == "table"
        and snapshot.capabilities.claimsMutate == true
end

function SMBManagerServer.smbResetVehicleClaimFlow(includePreview)
    SMBManagerServer.pendingVehicleProposalRequestId = nil
    SMBManagerServer.pendingClaimMutationRequestId = nil
    SMBManagerServer.vehicleProposalState = {}
    SMBManagerServer.claimMutationState = {}
    if includePreview == true then
        SMBManagerServer.pendingVehicleClaimPreviewRequestId = nil
        SMBManagerServer.vehicleClaimPreviewState = {}
    end
    return true
end

function SMBManagerServer.smbRequestVehicleClaimPreview(sqlId, vehicleId)
    if type(isClient) ~= "function" or not isClient() or type(sendClientCommand) ~= "function" then
        return false
    end
    if SMBManagerServer.pendingVehicleClaimPreviewRequestId ~= nil then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    local text = tostring(sqlId or "")
    if not player or text == "" or #text > 20 or string.match(text, "^%d+$") == nil or text == "0" then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.locator = {sqlId = text}
    local runtimeId = tonumber(vehicleId)
    if runtimeId and runtimeId == math.floor(runtimeId) and runtimeId >= 0 and runtimeId <= 32767 then
        payload.locator.vehicleId = runtimeId
    end
    local valid = SMBManagerServer.smbValidClaimsVehiclePreviewRequest(payload)
    if not valid then
        return false
    end
    SMBManagerServer.pendingVehicleClaimPreviewRequestId = payload.requestId
    SMBManagerServer.vehicleClaimPreviewState = {pending = true, requestId = payload.requestId, sqlId = text}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetVehicleClaimPreview()
    return SMBManagerServer.vehicleClaimPreviewState
end

function SMBManagerServer.smbNewClaimMutationToken()
    if type(getRandomUUID) ~= "function" then
        return nil
    end
    local ok, uuid = pcall(getRandomUUID)
    if not ok or type(uuid) ~= "string" or uuid == "" then
        return nil
    end
    local token = "claim." .. uuid
    local valid = SMBManagerServer.smbValidProtocolIdentifier(token, SMBManagerServer.MAX_CLAIM_MUTATION_TOKEN, true)
    return valid and token or nil
end

function SMBManagerServer.smbRequestVehicleCommit(claimId, expectedRevision)
    if type(isClient) ~= "function" or not isClient() or type(sendClientCommand) ~= "function" then
        return false
    end
    if not SMBManagerServer.smbCanMutateVehicleClaims()
        or SMBManagerServer.pendingClaimMutationRequestId ~= nil then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.claimId = claimId
    payload.expectedRevision = expectedRevision
    payload.mutationToken = SMBManagerServer.smbNewClaimMutationToken()
    local valid = SMBManagerServer.smbValidClaimsCommitRequest(payload)
    if not player or not valid then
        return false
    end
    SMBManagerServer.pendingClaimMutationRequestId = payload.requestId
    SMBManagerServer.claimMutationState = {pending = true, requestId = payload.requestId, action = "commit", claimId = claimId, expectedRevision = expectedRevision}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.CLAIMS_COMMIT_REQUEST, payload)
    return true
end

function SMBManagerServer.smbRequestVehicleRevoke(claimId, expectedRevision, reason)
    if type(isClient) ~= "function" or not isClient() or type(sendClientCommand) ~= "function" then
        return false
    end
    if not SMBManagerServer.smbCanMutateVehicleClaims()
        or SMBManagerServer.pendingClaimMutationRequestId ~= nil then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.claimId = claimId
    payload.expectedRevision = expectedRevision
    payload.reason = reason
    payload.mutationToken = SMBManagerServer.smbNewClaimMutationToken()
    local valid = SMBManagerServer.smbValidClaimsRevokeRequest(payload)
    if not player or not valid then
        return false
    end
    SMBManagerServer.pendingClaimMutationRequestId = payload.requestId
    SMBManagerServer.claimMutationState = {pending = true, requestId = payload.requestId, action = "revoke", claimId = claimId, expectedRevision = expectedRevision}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.CLAIMS_REVOKE_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetClaimMutation()
    return SMBManagerServer.claimMutationState
end

function SMBManagerServer.smbRequestTerritory()
    if type(isClient) ~= "function" or not isClient() or type(sendClientCommand) ~= "function" then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player then
        return false
    end
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    SMBManagerServer.pendingTerritoryRequestId = payload.requestId
    SMBManagerServer.territoryState = {pending = true, requestId = payload.requestId}
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.TERRITORY_REQUEST, payload)
    return true
end

function SMBManagerServer.smbGetTerritory()
    return SMBManagerServer.territoryState
end

function SMBManagerServer.smbRequestOperation(operation, options)
    local values = type(options) == "table" and options or {}
    if not smbManagerServerClientCanRunOperation(operation) then
        return false
    end
    local player = getPlayer and getPlayer() or nil
    if not player or not SMBManagerServer.smbOperationSupported(operation) then
        return false
    end
    local action = values.action or SMBManagerServer.OPERATION_ACTION_REQUEST
    local payload = SMBManagerServer.smbNewRequestPayload(SMBManagerServer.smbNewRequestId())
    payload.operation = operation
    payload.action = action
    if action == SMBManagerServer.OPERATION_ACTION_CANCEL then
        local current = SMBManagerServer.operationState
        local operationId = values.operationId or (current and current.operationId)
        if type(operationId) ~= "string" or operationId == "" then
            return false
        end
        payload.operationId = operationId
        if values.correlationId then
            payload.correlationId = values.correlationId
        end
    else
        payload.confirm = values.confirm == true
        payload.countdownSeconds = tonumber(values.countdownSeconds) or 0
        if values.correlationId then
            payload.correlationId = values.correlationId
        end
        if operation == SMBManagerServer.OPERATION_ANNOUNCE then
            payload.text = values.text
        end
    end
    SMBManagerServer.operationState = {pending = true, requestId = payload.requestId, operation = operation, phase = "requesting"}
    SMBManagerServer.pendingOperationRequestId = payload.requestId
    sendClientCommand(player, SMBManagerServer.MODULE, SMBManagerServer.OPERATION_REQUEST, payload)
    return true
end

function SMBManagerServer.smbStartSnapshotHandshake()
    SMBManagerServer.snapshotHandshakeActive = true
    SMBManagerServer.snapshotHandshakeTicks = SMB_MANAGER_SERVER_HANDSHAKE_INTERVAL - 1
    SMBManagerServer.snapshotHandshakeAttempts = 0
    SMBManagerServer.snapshotHandshakeSentTick = 0
end

function SMBManagerServer.smbResetClientConnectionState()
    SMBManagerServer.clientState = {}
    SMBManagerServer.errorState = {}
    SMBManagerServer.latestServerRevision = 0
    SMBManagerServer.latestSystemMessageSequence = 0
    SMBManagerServer.latestOperationSequence = 0
    SMBManagerServer.systemMessageState = {}
    SMBManagerServer.operationState = {}
    SMBManagerServer.lifecycleOperation = nil
    SMBManagerServer.auditState = {}
    SMBManagerServer.claimsState = {}
    SMBManagerServer.vehicleProposalState = {}
    SMBManagerServer.vehicleClaimPreviewState = {}
    SMBManagerServer.claimMutationState = {}
    SMBManagerServer.territoryState = {}
    SMBManagerServer.playerHistoryState = {}
    SMBManagerServer.staffBootstrapState = {}
    SMBManagerServer.pendingStaffBootstrapRequestId = nil
    SMBManagerServer.pendingSnapshotRequestId = nil
    SMBManagerServer.pendingOperationRequestId = nil
    SMBManagerServer.pendingClaimsRequestId = nil
    SMBManagerServer.pendingVehicleProposalRequestId = nil
    SMBManagerServer.pendingVehicleClaimPreviewRequestId = nil
    SMBManagerServer.pendingClaimMutationRequestId = nil
    SMBManagerServer.pendingTerritoryRequestId = nil
    SMBManagerServer.snapshotHandshakeActive = false
    SMBManagerServer.snapshotHandshakeTicks = 0
    SMBManagerServer.snapshotHandshakeAttempts = 0
    SMBManagerServer.snapshotHandshakeSentTick = 0
    SMBManagerServer.hostCapabilityCached = false
    SMBManagerServer.hostCapabilityReadAt = 0
    return true
end

function SMBManagerServer.smbOnDisconnect()
    local preview = type(SMBManagerServerVehicleClaimPreviewPanel) == "table" and SMBManagerServerVehicleClaimPreviewPanel.instance or nil
    if preview and type(preview.close) == "function" then
        pcall(preview.close, preview, true)
    end
    local claims = type(SMBManagerServerVehicleClaimsPanel) == "table" and SMBManagerServerVehicleClaimsPanel.instance or nil
    if claims and type(claims.close) == "function" then
        pcall(claims.close, claims)
    end
    SMBManagerServer.smbResetClientConnectionState()
end

function SMBManagerServer.smbOnConnected()
    SMBManagerServer.smbResetClientConnectionState()
    SMBManagerServer.smbStartSnapshotHandshake()
    SMBManagerServer.smbSnapshotHandshakeTick()
end

function SMBManagerServer.smbSnapshotHandshakeTick()
    if SMBManagerServer.snapshotHandshakeActive ~= true then
        return
    end
    SMBManagerServer.snapshotHandshakeTicks = SMBManagerServer.snapshotHandshakeTicks + 1
    if SMBManagerServer.snapshotHandshakeTicks > SMB_MANAGER_SERVER_HANDSHAKE_TIMEOUT
        or SMBManagerServer.snapshotHandshakeAttempts >= SMB_MANAGER_SERVER_HANDSHAKE_ATTEMPTS then
        SMBManagerServer.snapshotHandshakeActive = false
        return
    end
    if SMBManagerServer.snapshotHandshakeTicks % SMB_MANAGER_SERVER_HANDSHAKE_INTERVAL ~= 0
        or (SMBManagerServer.pendingSnapshotRequestId ~= nil and SMBManagerServer.snapshotHandshakeAttempts > 0
            and SMBManagerServer.snapshotHandshakeTicks - SMBManagerServer.snapshotHandshakeSentTick < SMB_MANAGER_SERVER_HANDSHAKE_REPLY_TICKS)
        or type(isClient) ~= "function" or not isClient()
        or type(getPlayer) ~= "function" or not getPlayer()
        or not SMBManagerServer.smbCanOpenPanel() then
        return
    end
    if SMBManagerServer.smbRequestSnapshot() then
        SMBManagerServer.snapshotHandshakeAttempts = SMBManagerServer.snapshotHandshakeAttempts + 1
        SMBManagerServer.snapshotHandshakeSentTick = SMBManagerServer.snapshotHandshakeTicks
    end
end

function SMBManagerServer.smbOnGameTimeLoaded()
    SMBManagerServer.smbStartSnapshotHandshake()
    SMBManagerServer.smbSnapshotHandshakeTick()
end

function SMBManagerServer.smbOnCreatePlayer(index)
    local playerIndex = tonumber(index)
    if playerIndex ~= nil and playerIndex ~= 0 then
        return
    end
    SMBManagerServer.smbStartSnapshotHandshake()
    SMBManagerServer.smbSnapshotHandshakeTick()
end

function SMBManagerServer.smbGetSnapshot()
    return SMBManagerServer.clientState
end

function SMBManagerServer.smbRegisterClientEvents()
    if SMBManagerServer.clientEventsRegistered == true or type(Events) ~= "table"
        or not Events.OnServerCommand or not Events.OnServerCommand.Add
        or not Events.OnGameTimeLoaded or not Events.OnGameTimeLoaded.Add then
        return SMBManagerServer.clientEventsRegistered == true
    end
    Events.OnServerCommand.Add(SMBManagerServer.smbOnServerCommand)
    Events.OnGameTimeLoaded.Add(SMBManagerServer.smbOnGameTimeLoaded)
    if Events.OnCreatePlayer and Events.OnCreatePlayer.Add then
        Events.OnCreatePlayer.Add(SMBManagerServer.smbOnCreatePlayer)
    end
    if Events.OnTick and Events.OnTick.Add then
        Events.OnTick.Add(SMBManagerServer.smbSnapshotHandshakeTick)
    end
    if Events.OnDisconnect and Events.OnDisconnect.Add then
        Events.OnDisconnect.Add(SMBManagerServer.smbOnDisconnect)
    end
    if Events.OnConnected and Events.OnConnected.Add then
        Events.OnConnected.Add(SMBManagerServer.smbOnConnected)
    end
    if Events.OnServerStartSaving and Events.OnServerStartSaving.Add then
        Events.OnServerStartSaving.Add(SMBManagerServer.smbOnServerStartSaving)
    end
    if Events.OnServerFinishSaving and Events.OnServerFinishSaving.Add then
        Events.OnServerFinishSaving.Add(SMBManagerServer.smbOnServerFinishSaving)
    end
    if Events.OnAddMessage and Events.OnAddMessage.Add then
        Events.OnAddMessage.Add(SMBManagerServer.smbOnAddMessage)
    end
    SMBManagerServer.clientEventsRegistered = true
    return true
end

SMBManagerServer.smbRegisterClientEvents()
require "SMB_ManagerServer/SMB_ManagerServerPanel"
require "SMB_ManagerServer/SMB_ManagerServerSupportClient"
