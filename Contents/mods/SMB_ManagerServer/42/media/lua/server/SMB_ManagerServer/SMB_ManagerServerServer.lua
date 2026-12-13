--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isClient)=="function" and isClient() then return end

SMBManagerServer = SMBManagerServer or {} -- Server live-operations namespace.
SMBManagerServer.serverRevision = SMBManagerServer.serverRevision or 0 -- Monotonic server snapshot revision.
SMBManagerServer.serverReady = SMBManagerServer.serverReady or false -- Server lifecycle state.
SMBManagerServer.hostCapability = SMBManagerServer.hostCapability or nil -- Ephemeral local co-op authority.
SMBManagerServer.systemMessageSequence = SMBManagerServer.systemMessageSequence or 0 -- Ephemeral system message sequence.
SMBManagerServer.commandRateState = SMBManagerServer.commandRateState or {} -- Bounded per-actor command rate windows.
SMBManagerServer.commandGlobalRateState = SMBManagerServer.commandGlobalRateState or {startedAtMs = 0, total = 0, limited = false} -- Bounded server-wide command window.
SMBManagerServer.historyObservationState = SMBManagerServer.historyObservationState or {} -- Deduplicated player-history observation failures.

require "SMB_ManagerServer/SMB_ManagerServerClaims"
require "SMB_ManagerServer/SMB_ManagerServerVehicleClaimPolicy"
require "SMB_ManagerServer/SMB_ManagerServerClaimsRegistry"
require "SMB_ManagerServer/SMB_ManagerServerStorage"
require "SMB_ManagerServer/SMB_ManagerServerVehicleClaimPreview"
require "SMB_ManagerServer/SMB_ManagerServerTerritory"
require "SMB_ManagerServer/SMB_ManagerServerTerritoryServer"
require "SMB_ManagerServer/SMB_ManagerServerPlayerHistory"
require "SMB_ManagerServer/SMB_ManagerServerAdminEvents"
require "SMB_ManagerServer/SMB_ManagerServerCombatAudit"
require "SMB_ManagerServer/SMB_ManagerServerInventoryAudit"
require "SMB_ManagerServer/SMB_ManagerServerInventoryRuntime"
require "SMB_ManagerServer/SMB_ManagerServerWorldAudit"
require "SMB_ManagerServer/SMB_ManagerServerVehicleUsageAudit"
require "SMB_ManagerServer/SMB_ManagerServerModeration"
require "SMB_ManagerServer/SMB_ManagerServerStaffServer"
require "SMB_ManagerServer/SMB_ManagerServerPresence"
require "SMB_ManagerServer/SMB_ManagerServerSupport"
require "SMB_ManagerServer/SMB_ManagerServerMaintenance"
require "SMB_ManagerServer/SMB_ManagerServerFireAudit"
require "SMB_ManagerServer/SMB_ManagerServerStatsServer"
require "SMB_ManagerServer/SMB_ManagerServerPlayerActions"
require "SMB_ManagerServer/SMB_ManagerServerEventDirector"
require "SMB_ManagerServer/SMB_ManagerServerLiveFeed"

local SMB_MANAGER_SERVER_RATE_WINDOW_MS = 10000 -- Rate-limit accounting window.
local SMB_MANAGER_SERVER_RATE_GLOBAL_LIMIT = 24 -- Maximum accepted commands per actor/window.
local SMB_MANAGER_SERVER_RATE_SERVER_LIMIT = 32 -- Maximum accepted commands across all actors/window.
local SMB_MANAGER_SERVER_RATE_MAX_ACTORS = 128 -- Bound rate-state memory across reconnects.
local SMB_MANAGER_SERVER_RATE_LIMITS = { -- Command-specific limits preserve normal panel bursts.
    snapshot_request = 10,
    staff_bootstrap_request = 2,
    territory_request = 8,
    player_history_request = 8,
    audit_request = 8,
    errors_request = 8,
    system_message_request = 6,
    operation_request = 8,
    operation_lifecycle = 12,
    claims_commit_request = 4,
    claims_revoke_request = 4,
    claims_list_request = 8,
    world_lookup_request = 6,
    player_action_request = 6,
    player_action_lifecycle = 8,
    event_trigger_request = 4,
    event_cancel_request = 6,
    event_lifecycle = 8,
    claims_propose_request = 4,
    claims_vehicle_preview_request = 6
}

function SMBManagerServer.smbSafeSendServerCommand(player, command, payload)
    if not player or type(sendServerCommand) ~= "function" then
        return false
    end
    local ok = pcall(sendServerCommand, player, SMBManagerServer.MODULE, command, payload)
    return ok
end

require "SMB_ManagerServer/SMB_ManagerServerOperations"
require "SMB_ManagerServer/SMB_ManagerServerHealth"
require "SMB_ManagerServer/SMB_ManagerServerAuditCommands"

function SMBManagerServer.smbRoleHasCapability(player, capability)
    if not player or not capability or not player.getRole then
        return false
    end
    local role = player:getRole()
    return role and role.hasCapability and role:hasCapability(capability) == true
end

function SMBManagerServer.smbRoleAllows(player)
    local capability = Capability and Capability.SeePlayersConnected or nil
    return SMBManagerServer.smbRoleHasCapability(player, capability)
end

function SMBManagerServer.smbCanReadAudit(player, payload)
    if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
        return SMBManagerServer.smbHostCapabilityAllows(payload)
    end
    local allowed = SMBManagerServerStaffServer.smbAuthorize(player, "audit_read", payload, nil, false)
    return allowed == true
end

function SMBManagerServer.smbCanExportAudit(player, payload)
    if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
        return SMBManagerServer.smbHostCapabilityAllows(payload)
    end
    local allowed = SMBManagerServerStaffServer.smbAuthorize(player, "audit_export", payload, nil, false)
    return allowed == true
end

function SMBManagerServer.smbStaffManageAllowed(player, payload)
    if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
        return false
    end
    local allowed = SMBManagerServerStaffServer.smbAuthorize(player, "staff_manage", payload, nil, false)
    return allowed == true
end

function SMBManagerServer.smbReadCapability(player, capability)
    local ok, value = pcall(SMBManagerServer.smbRoleHasCapability, player, capability)
    return ok and value == true
end

function SMBManagerServer.smbReadPlayerPermissions(player)
    return {
        seePlayersConnected = SMBManagerServer.smbReadCapability(player, Capability and Capability.SeePlayersConnected or nil),
        adminChat = SMBManagerServer.smbReadCapability(player, Capability and Capability.AdminChat or nil),
        displayServerMessage = SMBManagerServer.smbReadCapability(player, Capability and Capability.DisplayServerMessage or nil),
        saveWorld = SMBManagerServer.smbReadCapability(player, Capability and Capability.SaveWorld or nil),
        quitWorld = SMBManagerServer.smbReadCapability(player, Capability and Capability.QuitWorld or nil),
        auditRead = SMBManagerServer.smbCanReadAudit(player, nil),
        auditExport = SMBManagerServer.smbCanExportAudit(player, nil),
        playerHistoryRead = SMBManagerServer.smbCanReadAudit(player, nil)
    }
end

function SMBManagerServer.smbReadTimeOfDay(gameTime)
    return gameTime:getTimeOfDay()
end

function SMBManagerServer.smbReadWorldAgeHours(gameTime)
    return gameTime:getWorldAgeHours()
end

function SMBManagerServer.smbReadUsername(player)
    return player:getUsername()
end

function SMBManagerServer.smbReadAccessLevel(player)
    return player:getAccessLevel()
end

function SMBManagerServer.smbReadBuild()
    return getCore():getVersion()
end

function SMBManagerServer.smbAuthorized(player)
    if not player or not player.getRole then
        return false
    end
    local ok, allowed = pcall(SMBManagerServer.smbRoleAllows, player)
    if ok and allowed == true then
        return true
    end
    local readOk, readAllowed = pcall(SMBManagerServer.smbCanReadAudit, player, nil)
    local exportOk, exportAllowed = pcall(SMBManagerServer.smbCanExportAudit, player, nil)
    return (readOk and readAllowed == true) or (exportOk and exportAllowed == true)
end

function SMBManagerServer.smbWriteHostCapability(value)
    local writer = SMBManagerServerStorage.smbWriter(SMBManagerServer.HOST_CAPABILITY_FILE)
    if not writer then
        return false
    end
    writer:write(value .. "\r\n")
    writer:close()
    return true
end

function SMBManagerServer.smbRotateHostCapability()
    SMBManagerServer.hostCapability = nil
    if type(getRandomUUID) ~= "function" or not SMBManagerServerStorage.smbAvailable() then
        return false
    end
    local value = getRandomUUID()
    if type(value) ~= "string" or value == "" or #value > SMBManagerServer.MAX_HOST_CAPABILITY then
        return false
    end
    local ok, written = pcall(SMBManagerServer.smbWriteHostCapability, value)
    if not ok or written ~= true then
        return false
    end
    SMBManagerServer.hostCapability = value
    return true
end

function SMBManagerServer.smbHostCapabilityAllows(payload)
    return type(payload) == "table" and type(payload.hostCapability) == "string" and SMBManagerServer.hostCapability ~= nil and payload.hostCapability == SMBManagerServer.hostCapability
end

function SMBManagerServer.smbRequestAuthorized(player, payload)
    if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
        return SMBManagerServer.smbHostCapabilityAllows(payload)
    end
    local a = SMBManagerServerStaffServer.smbAuthorize(player, "player_history", payload, nil, false)
    local b = SMBManagerServerStaffServer.smbAuthorize(player, "audit_read", payload, nil, false)
    local c = SMBManagerServerStaffServer.smbAuthorize(player, "audit_export", payload, nil, false)
    return a == true or b == true or c == true
end

function SMBManagerServer.smbReadGameTime()
    local result = {}
    local gameTime = getGameTime and getGameTime() or nil
    if not gameTime then
        return result
    end
    local ok, value = pcall(SMBManagerServer.smbReadTimeOfDay, gameTime)
    if ok and type(value) == "number" then
        result.timeOfDay = value
    end
    ok, value = pcall(SMBManagerServer.smbReadWorldAgeHours, gameTime)
    if ok and type(value) == "number" then
        result.worldAgeHours = value
    end
    return result
end

function SMBManagerServer.smbReadPlayers(requester, payload)
    local result = {}
    if not SMBManagerServer.smbRoleAllows(requester) and not SMBManagerServer.smbHostCapabilityAllows(payload) then
        return result
    end
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return result
    end
    for index = 0, players:size() - 1 do
        local player = players:get(index)
        if player then
            local ok, username = pcall(SMBManagerServer.smbReadUsername, player)
            local entry = {
                username = SMBManagerServer.smbString(ok and username or nil, "unknown")
            }
            local accessOk, access = pcall(SMBManagerServer.smbReadAccessLevel, player)
            if accessOk and type(access) == "string" and access ~= "" then
                entry.accessLevel = access
            end
            entry.permissions = SMBManagerServer.smbReadPlayerPermissions(player)
            if player == requester and SMBManagerServer.smbHostCapabilityAllows(payload) then
                entry.permissions.seePlayersConnected = true
                entry.permissions.displayServerMessage = true
                entry.permissions.saveWorld = true
                entry.permissions.quitWorld = true
                entry.permissions.auditRead = true
                entry.permissions.auditExport = true
                entry.permissions.playerHistoryRead = true
            end
            table.insert(result, entry)
        end
    end
    return result
end

function SMBManagerServer.smbCanSendSystemMessage(player, payload)
    if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
        return SMBManagerServer.smbHostCapabilityAllows(payload)
    end
    local allowed = SMBManagerServerStaffServer.smbAuthorize(player, "announce", payload, nil, false)
    return allowed == true
end

function SMBManagerServer.smbEmitSystemMessageAudit(action, player, payload, result, reason)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local actor = SMBManagerServer.smbAuditPlayerName(player)
    local values = {messageBytes = type(payload) == "table" and #tostring(payload.text or "") or 0}
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "chat", action, actor, values, {
        requestId = type(payload) == "table" and payload.requestId or "unknown",
        result = result or "recorded",
        reason = reason
    })
    return ok and accepted == true
end

function SMBManagerServer.smbBroadcastSystemMessage(requestId, text)
    SMBManagerServer.systemMessageSequence = SMBManagerServer.systemMessageSequence + 1
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size or not players.get or type(sendServerCommand) ~= "function" then
        return false
    end
    for index = 0, players:size() - 1 do
        local target = players:get(index)
        if target then
            local sent = SMBManagerServer.smbSafeSendServerCommand(target, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(requestId, SMBManagerServer.systemMessageSequence, text))
            if not sent then
                return false
            end
        end
    end
    return true
end

function SMBManagerServer.smbOnSystemMessageCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidSystemMessageRequest(payload)
    if not valid then
        if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
            SMBManagerServerAudit.smbEmit("chat", "system_message_rejected", player and player.getUsername and player:getUsername() or nil, {}, {requestId = payload and payload.requestId, result = "denied", reason = reason})
        end
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(payload and payload.requestId, SMBManagerServer.systemMessageSequence, nil, reason))
        return
    end
    if not SMBManagerServer.smbCanSendSystemMessage(player, payload) then
        if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
            SMBManagerServerAudit.smbEmit("permission", "system_message_denied", player and player.getUsername and player:getUsername() or nil, {messageBytes = #payload.text}, {requestId = payload.requestId, result = "denied", reason = "capability_denied"})
        end
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(payload.requestId, SMBManagerServer.systemMessageSequence, nil, "capability_denied"))
        return
    end
    local requested = SMBManagerServer.smbEmitSystemMessageAudit("system_message_requested", player, payload, "requested", nil)
    if not requested then
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(payload.requestId, SMBManagerServer.systemMessageSequence, nil, "audit_unavailable"))
        return
    end
    if type(SMBManagerServer.smbFlushAuditCritical) == "function" and not SMBManagerServer.smbFlushAuditCritical() then
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(payload.requestId, SMBManagerServer.systemMessageSequence, nil, "audit_flush_failed"))
        return
    end
    local delivered = SMBManagerServer.smbBroadcastSystemMessage(payload.requestId, payload.text)
    local deliveryReason = delivered and nil or "server_unavailable"
    local completed = SMBManagerServer.smbEmitSystemMessageAudit(delivered and "system_message_delivered" or "system_message_failed", player, payload, delivered and "success" or "failed", deliveryReason)
    if completed and type(SMBManagerServer.smbFlushAuditCritical) == "function" then
        SMBManagerServer.smbFlushAuditCritical()
    end
    if not delivered then
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(payload.requestId, SMBManagerServer.systemMessageSequence, nil, deliveryReason))
    end
end

function SMBManagerServer.smbBuildSnapshot(player, requestId, payload)
    SMBManagerServer.serverRevision = SMBManagerServer.serverRevision + 1
    local buildOk, build = pcall(SMBManagerServer.smbReadBuild)
    if not buildOk or type(build) ~= "string" then
        build = "unknown"
    end
    local operationCapabilities = SMBManagerServer.smbOperationCapabilities(player, payload)
    local health = SMBManagerServerHealth.smbBuild()
    local auditRead = SMBManagerServer.smbCanReadAudit(player, payload)
    local auditExport = SMBManagerServer.smbCanExportAudit(player, payload)
    local claimsMutate = SMBManagerServer.smbClaimsMutationEnabled(player, payload) == true
    return {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = requestId,
        ok = true,
        authorized = true,
        serverRevision = SMBManagerServer.serverRevision,
        server = {
            ready = SMBManagerServer.serverReady,
            mode = isServer() and "server" or "unknown",
            build = build
        },
        capabilities = {
            snapshot = true,
            systemMessage = SMBManagerServer.smbCanSendSystemMessage(player, payload),
            announce = operationCapabilities.announce,
            save = operationCapabilities.save,
            shutdown = operationCapabilities.shutdown,
            restart = operationCapabilities.restart,
            auditRead = auditRead,
            auditExport = auditExport,
            playerHistoryRead = auditRead,
            staffManage = SMBManagerServer.smbStaffManageAllowed(player, payload),
            territoryRead = true,
            claims = claimsMutate,
            claimsRead = true,
            claimsMutate = claimsMutate,
            raids = false
        },
        eventVocabulary = type(SMBManagerServerEventDirector) == "table"
            and SMBManagerServerEventDirector.smbVocabulary() or nil,
        world = SMBManagerServer.smbReadGameTime(),
        players = SMBManagerServer.smbReadPlayers(player, payload),
        operation = SMBManagerServer.smbOperationSnapshot(),
        audit = SMBManagerServer.smbAuditSnapshot(),
        playerHistory = SMBManagerServer.smbPlayerHistorySnapshot(),
        health = health
    }
end

function SMBManagerServer.smbPlayerHistorySnapshot()
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbSnapshot) ~= "function" then
        return {health = "failed", reason = "history_unavailable"}
    end
    local ok, snapshot = pcall(SMBManagerServerPlayerHistory.smbSnapshot)
    if not ok or type(snapshot) ~= "table" then
        return {health = "failed", reason = "history_snapshot_failed"}
    end
    return snapshot
end

function SMBManagerServer.smbSendError(player, requestId, reason)
    SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.ERROR_RESPONSE, SMBManagerServer.smbErrorPayload(requestId, reason))
end

local function smbManagerServerReadUsername(player)
    return player:getUsername()
end

function SMBManagerServer.smbAuditPlayerName(player)
    if type(player) ~= "table" and type(player) ~= "userdata" then
        return nil
    end
    if not player.getUsername then
        return nil
    end
    local ok, username = pcall(smbManagerServerReadUsername, player)
    return ok and username or nil
end

local function smbManagerServerRateGlobalAllow(now)
    local state = SMBManagerServer.commandGlobalRateState
    if not state or now - (state.startedAtMs or 0) >= SMB_MANAGER_SERVER_RATE_WINDOW_MS then
        state = {startedAtMs = now, total = 0, limited = false}
        SMBManagerServer.commandGlobalRateState = state
    end
    state.total = state.total + 1
    if state.total > SMB_MANAGER_SERVER_RATE_SERVER_LIMIT then
        local first = state.limited ~= true
        state.limited = true
        return false, first
    end
    return true, false
end

local function smbManagerServerRateNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value then
            return math.floor(value)
        end
    end
    SMBManagerServer.rateFallbackClock = (SMBManagerServer.rateFallbackClock or 0) + 33
    return SMBManagerServer.rateFallbackClock
end

local function smbManagerServerRateKey(player)
    return tostring(player or "unknown") .. "|" .. tostring(SMBManagerServer.smbAuditPlayerName(player) or "unknown")
end

local function smbManagerServerRateAllow(player, command)
    local now = smbManagerServerRateNowMs()
    local globalAllowed, globalFirstLimited = smbManagerServerRateGlobalAllow(now)
    if not globalAllowed then
        return false, globalFirstLimited
    end
    local key = smbManagerServerRateKey(player)
    local state = SMBManagerServer.commandRateState[key]
    if not state or now - state.startedAtMs >= SMB_MANAGER_SERVER_RATE_WINDOW_MS then
        local actorCount = 0
        for _ in pairs(SMBManagerServer.commandRateState) do
            actorCount = actorCount + 1
        end
        if not state and actorCount >= SMB_MANAGER_SERVER_RATE_MAX_ACTORS then
            for oldestKey, _ in pairs(SMBManagerServer.commandRateState) do
                SMBManagerServer.commandRateState[oldestKey] = nil
                break
            end
        end
        state = {startedAtMs = now, total = 0, commands = {}, limited = {}}
        SMBManagerServer.commandRateState[key] = state
    end
    state.total = state.total + 1
    state.commands[command] = (state.commands[command] or 0) + 1
    local commandLimit = SMB_MANAGER_SERVER_RATE_LIMITS[command] or SMB_MANAGER_SERVER_RATE_GLOBAL_LIMIT
    local allowed = state.total <= SMB_MANAGER_SERVER_RATE_GLOBAL_LIMIT and state.commands[command] <= commandLimit
    if not allowed then
        local first = state.limited[command] ~= true
        state.limited[command] = true
        return false, first
    end
    return true, false
end

local function smbManagerServerRateResponse(player, command, payload)
    if not player or type(sendServerCommand) ~= "function" then
        return false
    end
    local requestId = type(payload) == "table" and payload.requestId or nil
    if command == SMBManagerServer.STAFF_BOOTSTRAP_REQUEST then
        return SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.STAFF_BOOTSTRAP_RESPONSE,
            {schema=SMBManagerServer.PROTOCOL_SCHEMA,requestId=requestId,ok=false,reason="rate_limited"})
    end
    if command == SMBManagerServer.SNAPSHOT_REQUEST then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.ERROR_RESPONSE, SMBManagerServer.smbErrorPayload(requestId, "rate_limited"))
    end
    if command == SMBManagerServer.AUDIT_REQUEST then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.AUDIT_RESPONSE, SMBManagerServer.smbAuditPayload(requestId, payload and payload.mode, false, "rate_limited"))
    end
    if command == SMBManagerServer.TERRITORY_REQUEST then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.TERRITORY_RESPONSE, SMBManagerServer.smbTerritoryPayload(requestId, nil, false, "rate_limited"))
    end
    if command == SMBManagerServer.PLAYER_HISTORY_REQUEST then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(requestId, payload and payload.mode, false, "rate_limited"))
    end
    if command == SMBManagerServer.ERRORS_REQUEST and type(SMBManagerServer.smbErrorsPayload) == "function" then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.ERRORS_RESPONSE, SMBManagerServer.smbErrorsPayload(requestId, payload and payload.mode, false, "rate_limited"))
    end
    if command == SMBManagerServer.SYSTEM_MESSAGE_REQUEST then
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.SYSTEM_MESSAGE_RESPONSE, SMBManagerServer.smbSystemMessagePayload(requestId, SMBManagerServer.systemMessageSequence, nil, "rate_limited"))
    end
    if command == SMBManagerServer.OPERATION_REQUEST then
        SMBManagerServer.operationEventSequence = (SMBManagerServer.operationEventSequence or 0) + 1
        local operation = type(payload) == "table" and payload.operation or "unknown"
        local operationId = type(payload) == "table" and payload.operationId or "unknown"
        local response = SMBManagerServer.smbOperationPayload(requestId, operationId, operation, "rejected", SMBManagerServer.operationEventSequence, false, "rate_limited", nil)
        return pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.OPERATION_RESPONSE, response)
    end
    return true
end

local function smbManagerServerRateAudit(player, command, payload)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return
    end
    local actor = SMBManagerServer.smbAuditPlayerName(player)
    pcall(SMBManagerServerAudit.smbEmit, "integrity", "client_command_rate_limited", actor, {
        command = tostring(command)
    }, {
        requestId = type(payload) == "table" and payload.requestId or "unknown",
        result = "denied",
        reason = "rate_limited"
    })
end

function SMBManagerServer.smbAuditClientCommand(player, command, payload, result, reason)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return
    end
    local requestId = type(payload) == "table" and payload.requestId or nil
    local keyCount = 0
    if type(payload) == "table" then
        for _ in pairs(payload) do
            keyCount = keyCount + 1
        end
    end
    local target = type(payload) == "table" and type(payload.target) == "string" and #payload.target <= 128 and payload.target or nil
    SMBManagerServerAudit.smbEmit("integrity", "client_command_" .. tostring(command), SMBManagerServer.smbAuditPlayerName(player), {
        payloadKeys = keyCount
    }, {
        requestId = requestId,
        target = target,
        result = result or "received",
        reason = reason
    })
end

function SMBManagerServer.smbAuditPlayerHistoryExport(action, player, payload, result, reason, extra)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local values = type(extra) == "table" and extra or {}
    local characterRef = type(payload) == "table" and payload.characterRef or nil
    if SMBManagerServerPlayerIdentity.smbValidCharacterRef(characterRef) then
        values.characterRef = characterRef
    end
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "audit", action, SMBManagerServer.smbAuditPlayerName(player), values, {
        requestId = type(payload) == "table" and payload.requestId or "unknown",
        result = result,
        reason = reason
    })
    return ok and accepted == true
end

function SMBManagerServer.smbFlushPlayerHistoryAudit()
    if type(SMBManagerServer.smbFlushAuditCritical) ~= "function" then
        return true
    end
    local ok, flushed = pcall(SMBManagerServer.smbFlushAuditCritical)
    return ok and flushed == true
end

function SMBManagerServer.smbPlayerHistoryReceiptSequence()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return nil
    end
    local ok, status = pcall(SMBManagerServerAudit.smbStatus)
    return ok and type(status) == "table" and tonumber(status.sequence) or nil
end

function SMBManagerServer.smbOnPlayerHistoryCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidPlayerHistoryRequest(payload)
    if not valid then
        if type(payload) == "table" and payload.mode == "export" then
            SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_denied", player, payload, "denied", reason, {})
        end
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", reason)
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload and payload.requestId, payload and payload.mode, false, reason))
        return
    end
    local exportMode = payload.mode == "export"
    local authorized = nil
    if exportMode then
        authorized = SMBManagerServer.smbCanExportAudit(player, payload)
    else
        authorized = SMBManagerServer.smbHostCapabilityAllows(payload)
            or (type(SMBManagerServerStaffServer) == "table" and SMBManagerServerStaffServer.smbAuthorize(player, "player_history", payload, nil, false))
    end
    if not authorized then
        if exportMode then
            SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_denied", player, payload, "denied", "capability_denied", {})
        end
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", "capability_denied")
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, false, "capability_denied"))
        return
    end
    local request = {
        mode = payload.mode,
        limit = tonumber(payload.limit) or (exportMode and SMBManagerServer.MAX_PLAYER_HISTORY_EXPORT_LIMIT or 32),
        accountRef = payload.accountRef,
        loginRef = payload.loginRef,
        characterRef = payload.characterRef
    }
    if payload.mode == "characters" and payload.cursor then
        request.offset = tonumber(string.match(payload.cursor, "^offset:(%d+)$")) or 0
    elseif payload.mode == "timeline" and payload.cursor then
        request.beforeSequence = tonumber(string.match(payload.cursor, "^before:(%d+)$"))
    end
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbQuery) ~= "function" then
        if exportMode then
            SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_failed", player, payload, "failed", "history_unavailable", {})
            SMBManagerServer.smbFlushPlayerHistoryAudit()
        end
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", "history_unavailable")
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, false, "history_unavailable"))
        return
    end
    if exportMode then
        local requested = SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_requested", player, payload, "requested", nil, {limit = request.limit})
        if not requested or not SMBManagerServer.smbFlushPlayerHistoryAudit() then
            SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", "audit_unavailable")
            SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
            return
        end
    end
    local queryOk, result = pcall(SMBManagerServerPlayerHistory.smbQuery, request)
    if not queryOk or type(result) ~= "table" or result.ok ~= true then
        reason = queryOk and type(result) == "table" and result.reason or "history_query_failed"
        if exportMode then
            SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_failed", player, payload, "failed", reason, {})
            SMBManagerServer.smbFlushPlayerHistoryAudit()
        end
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", reason)
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, false, reason))
        return
    end
    if payload.mode == "timeline" then
        result.characterRef = request.characterRef
    end
    if exportMode then
        local audited = SMBManagerServer.smbAuditPlayerHistoryExport("player_history_export_completed", player, payload, "success", nil, {
            count = result.count,
            firstSequence = result.firstSequence,
            lastSequence = result.lastSequence,
            contentHash = result.contentHash,
            exportFile = result.exportFile,
            truncated = result.truncated == true
        })
        if not audited or not SMBManagerServer.smbFlushPlayerHistoryAudit() then
            SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "denied", "audit_unavailable")
            SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
            return
        end
        result.receiptSequence = SMBManagerServer.smbPlayerHistoryReceiptSequence()
    end
    SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.PLAYER_HISTORY_REQUEST, payload, "accepted", nil)
    if type(SMBManagerServerAudit) == "table" and type(SMBManagerServerAudit.smbEmit) == "function"
        and payload.mode ~= "export" then
        SMBManagerServerAudit.smbEmit("audit", "player_history_query_completed", SMBManagerServer.smbAuditPlayerName(player), {
            mode = payload.mode,
            count = tonumber(result.count) or 0,
            recoveredFromStorage = result.recoveredFromStorage == true
        }, {requestId = payload.requestId, result = "success"})
    end
    SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_HISTORY_RESPONSE, SMBManagerServer.smbPlayerHistoryPayload(payload.requestId, payload.mode, true, nil, result))
end

function SMBManagerServer.smbObservePlayerHistory(player)
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbResolvePlayer) ~= "function" then
        return false, "history_unavailable"
    end
    local ok, record, reason = pcall(SMBManagerServerPlayerHistory.smbResolvePlayer, player)
    if not ok then
        return false, "history_observation_failed"
    end
    if record then
        SMBManagerServer.historyObservationState[tostring(player)] = nil
    end
    return record ~= nil, reason
end

function SMBManagerServer.smbReportPlayerHistoryObservation(player, reason)
    local key = tostring(player)
    local value = tostring(reason or "identity_unavailable")
    if SMBManagerServer.historyObservationState[key] == value then
        return
    end
    SMBManagerServer.historyObservationState[key] = value
    print("SMB Manager Server: player history observation failed reason=" .. value .. ".")
    if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
        SMBManagerServerAudit.smbEmit("integrity", "player_identity_failed", nil, {}, {result = "failed", reason = value})
    end
end

function SMBManagerServer.smbClaimsMutationEnabled(player, payload)
    return false
end

function SMBManagerServer.smbOnClaimsMutationCommand(player, command, payload)
    local commit = command == SMBManagerServer.CLAIMS_COMMIT_REQUEST
    local valid, reason = nil, nil
    if commit then
        valid, reason = SMBManagerServer.smbValidClaimsCommitRequest(payload)
    else
        valid, reason = SMBManagerServer.smbValidClaimsRevokeRequest(payload)
    end
    if not valid then
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
        SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
        return
    end
    if SMBManagerServer.smbClaimsMutationEnabled(player, payload) ~= true then
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "claims_mutation_disabled")
        SMBManagerServer.smbSendError(player, payload.requestId, "claims_mutation_disabled")
        return
    end
    local registry = SMBManagerServerClaimsRegistry
    local method = commit and registry and registry.smbCommitVehicleAuthorized or registry and registry.smbRevokeVehicleAuthorized
    if type(method) ~= "function" then
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "registry_unavailable")
        SMBManagerServer.smbSendError(player, payload.requestId, "registry_unavailable")
        return
    end
    local callOk, result, callReason = nil, nil, nil
    if commit then
        callOk, result, callReason = pcall(method, player, payload.claimId, payload.mutationToken, payload.expectedRevision)
    else
        callOk, result, callReason = pcall(method, player, payload.claimId, payload.mutationToken, payload.expectedRevision, payload.reason)
    end
    if not callOk or type(result) ~= "table" then
        reason = callOk and (callReason or "claim_mutation_failed") or "claim_mutation_failed"
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
        SMBManagerServer.smbSendError(player, payload.requestId, reason)
        return
    end
    local response = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        registrySchema = result.schema,
        requestId = payload.requestId,
        ok = true,
        claimId = result.claimId,
        revision = result.revision,
        action = commit and "commit" or "revoke",
        status = result.status,
        durability = result.durability
    }
    SMBManagerServer.smbAuditClientCommand(player, command, payload, "accepted", nil)
    SMBManagerServer.smbSafeSendServerCommand(player, commit and SMBManagerServer.CLAIMS_COMMIT_RESPONSE or SMBManagerServer.CLAIMS_REVOKE_RESPONSE, response)
end

function SMBManagerServer.smbOnClaimsVehiclePreviewCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidClaimsVehiclePreviewRequest(payload)
    if not valid then
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST, payload, "denied", reason)
        SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
        return
    end
    local service = SMBManagerServerVehicleClaimPreview
    if type(service) ~= "table" or type(service.smbEvaluate) ~= "function" then
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST, payload, "denied", "vehicle_preview_unavailable")
        SMBManagerServer.smbSendError(player, payload.requestId, "vehicle_preview_unavailable")
        return
    end
    local ok, response, previewReason = pcall(service.smbEvaluate, player, payload)
    if not ok or type(response) ~= "table" then
        reason = ok and (previewReason or "vehicle_preview_failed") or "vehicle_preview_failed"
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST, payload, "denied", reason)
        SMBManagerServer.smbSendError(player, payload.requestId, reason)
        return
    end
    SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST, payload, "accepted", response.reason)
    SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_RESPONSE, response)
end

function SMBManagerServer.smbOnClientCommand(module, command, player, payload)
    if module ~= SMBManagerServer.MODULE then
        return
    end
    if (command == SMBManagerServer.LIVE_SUBSCRIBE or command == SMBManagerServer.LIVE_UNSUBSCRIBE)
        and type(SMBManagerServerLiveFeed) == "table" and type(SMBManagerServerLiveFeed.smbOnCommand) == "function" then
        pcall(SMBManagerServerLiveFeed.smbOnCommand, player, command, payload)
        return
    end
    local observed, observationReason = SMBManagerServer.smbObservePlayerHistory(player)
    if not observed then
        SMBManagerServer.smbReportPlayerHistoryObservation(player, observationReason)
    end
    local allowed, firstLimited = smbManagerServerRateAllow(player, command)
    if not allowed then
        if firstLimited then
            smbManagerServerRateAudit(player, command, payload)
        end
        smbManagerServerRateResponse(player, command, payload)
        return
    end
    SMBManagerServer.smbAuditClientCommand(player, command, payload)
    if command == "support_request" then
        SMBManagerServerSupport.smbCommand(player, payload)
        return
    end
    if command == SMBManagerServer.EVENT_TRIGGER_REQUEST then
        if type(SMBManagerServerEventDirector) ~= "table" then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, "event_director_unavailable")
            return
        end
        local grant, reason = SMBManagerServerEventDirector.smbTrigger(player, payload)
        if not grant then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason or "event_denied")
            return
        end
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.EVENT_TRIGGER_RESPONSE, grant)
        return
    end
    if command == SMBManagerServer.EVENT_CANCEL_REQUEST then
        if type(SMBManagerServerEventDirector) == "table" and type(payload) == "table" then
            SMBManagerServerEventDirector.smbCancel(player, payload.token)
        end
        return
    end
    if command == SMBManagerServer.EVENT_LIFECYCLE then
        if type(SMBManagerServerEventDirector) == "table" then
            SMBManagerServerEventDirector.smbLifecycle(player, payload)
        end
        return
    end
    if command == SMBManagerServer.PLAYER_ACTION_REQUEST then
        if type(SMBManagerServerPlayerActions) ~= "table" then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, "player_actions_unavailable")
            return
        end
        local grant, reason = SMBManagerServerPlayerActions.smbAuthorize(player, payload)
        if not grant then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason or "player_action_denied")
            return
        end
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.PLAYER_ACTION_RESPONSE, grant)
        return
    end
    if command == SMBManagerServer.PLAYER_ACTION_LIFECYCLE then
        if type(SMBManagerServerPlayerActions) == "table" then
            SMBManagerServerPlayerActions.smbLifecycle(player, payload)
        end
        return
    end
    if command == SMBManagerServer.STAFF_BOOTSTRAP_REQUEST then
        local ok, reason = false, "staff_unavailable"
        if type(SMBManagerServerStaffServer) == "table" and type(SMBManagerServerStaffServer.smbBootstrap) == "function" then
            ok, reason = SMBManagerServerStaffServer.smbBootstrap(player, payload)
        end
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.STAFF_BOOTSTRAP_RESPONSE,
            {schema=SMBManagerServer.PROTOCOL_SCHEMA,requestId=type(payload)=="table" and payload.requestId or nil,ok=ok==true,reason=reason})
        return
    end
    if command == SMBManagerServer.STAFF_DIRECTORY_REQUEST then
        if type(SMBManagerServerStaffServer) ~= "table" then SMBManagerServer.smbSendError(player,payload and payload.requestId,"staff_unavailable");return end
        local view, reason = SMBManagerServerStaffServer.smbDirectory(player)
        if not view then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason or "staff_directory_unavailable")
            return
        end
        view.requestId = payload and payload.requestId
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.STAFF_DIRECTORY_RESPONSE, view)
        return
    end
    if command == "staff_manage" then
        if type(SMBManagerServerStaffServer) ~= "table" then SMBManagerServer.smbSendError(player,payload and payload.requestId,"staff_unavailable");return end
        local ok, reason = SMBManagerServerStaffServer.smbManage(player, payload)
        SMBManagerServer.smbSafeSendServerCommand(player, "staff_manage_response", {schema=1,requestId=payload and payload.requestId,ok=ok,reason=reason})
        return
    end
    local staffCapability = type(SMBManagerServerStaffServer) == "table"
        and type(SMBManagerServerStaffServer.smbCapability) == "function"
        and SMBManagerServerStaffServer.smbCapability(command, payload) or nil
    if staffCapability then
        local allowed, reason = SMBManagerServerStaffServer.smbAuthorize(player, staffCapability, payload, nil, true)
        if not allowed then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
            return
        end
    end
    if command == SMBManagerServer.SYSTEM_MESSAGE_REQUEST then
        SMBManagerServer.smbOnSystemMessageCommand(player, payload)
        return
    end
    if command == SMBManagerServer.OPERATION_REQUEST then
        SMBManagerServer.smbOnOperationCommand(player, payload)
        return
    end
    if command == SMBManagerServer.OPERATION_LIFECYCLE then
        SMBManagerServer.smbOnOperationLifecycleCommand(player, payload)
        return
    end
    if command == SMBManagerServer.AUDIT_REQUEST then
        SMBManagerServer.smbOnAuditCommand(player, payload)
        return
    end
    if command == SMBManagerServer.PLAYER_HISTORY_REQUEST then
        SMBManagerServer.smbOnPlayerHistoryCommand(player, payload)
        return
    end
    if command == SMBManagerServer.ERRORS_REQUEST then
        if type(SMBManagerServerErrors) ~= "table" or type(SMBManagerServerErrors.smbOnRequest) ~= "function" then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, "errors_unavailable")
            return
        end
        SMBManagerServerErrors.smbOnRequest(player, payload)
        return
    end
    if command == SMBManagerServer.WORLD_LOOKUP_REQUEST then
        if type(SMBManagerServerWorldAudit) ~= "table" or type(SMBManagerServerWorldAudit.smbArea) ~= "function" then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, "world_index_unavailable")
            return
        end
        local view, reason = SMBManagerServerWorldAudit.smbArea(payload and payload.x, payload and payload.y, payload and payload.z, payload and payload.radius)
        if not view then
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason or "world_index_unavailable")
            return
        end
        view.schema = SMBManagerServer.PROTOCOL_SCHEMA
        view.requestId = payload and payload.requestId
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.WORLD_LOOKUP_RESPONSE, view)
        return
    end
    if command == SMBManagerServer.CLAIMS_COMMIT_REQUEST or command == SMBManagerServer.CLAIMS_REVOKE_REQUEST then
        SMBManagerServer.smbOnClaimsMutationCommand(player, command, payload)
        return
    end
    if command == SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST then
        SMBManagerServer.smbOnClaimsVehiclePreviewCommand(player, payload)
        return
    end
    if command == SMBManagerServer.CLAIMS_LIST_REQUEST then
        local valid, reason = SMBManagerServer.smbValidClaimsListRequest(payload)
        if not valid then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
            return
        end
        local registry = SMBManagerServerClaimsRegistry
        if type(registry) ~= "table" or type(registry.smbReadForPlayer) ~= "function" then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "registry_unavailable")
            SMBManagerServer.smbSendError(player, payload.requestId, "registry_unavailable")
            return
        end
        local ok, view = pcall(registry.smbReadForPlayer, player)
        if not ok or type(view) ~= "table" or view.ok == false then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "registry_read_failed")
            SMBManagerServer.smbSendError(player, payload.requestId, (ok and type(view) == "table" and view.reason) or "registry_read_failed")
            return
        end
        if type(view.claims) == "table" and #view.claims > SMBManagerServer.MAX_CLAIMS_VIEW then
            while #view.claims > SMBManagerServer.MAX_CLAIMS_VIEW do
                table.remove(view.claims)
            end
            view.truncated = true
        end
        if type(view.tombstones) == "table" and #view.tombstones > SMBManagerServer.MAX_CLAIMS_VIEW then
            while #view.tombstones > SMBManagerServer.MAX_CLAIMS_VIEW do
                table.remove(view.tombstones)
            end
            view.tombstonesTruncated = true
        end
        view.registrySchema = view.schema
        view.schema = SMBManagerServer.PROTOCOL_SCHEMA
        view.requestId = payload.requestId
        view.ok = true
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "accepted", nil)
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.CLAIMS_LIST_RESPONSE, view)
        return
    end
    if command == SMBManagerServer.CLAIMS_PROPOSE_REQUEST then
        local valid, reason = SMBManagerServer.smbValidClaimsProposeRequest(payload)
        local registry = SMBManagerServerClaimsRegistry
        if not valid then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
            return
        end
        if SMBManagerServer.smbClaimsMutationEnabled(player, payload) ~= true then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "claims_mutation_disabled")
            SMBManagerServer.smbSendError(player, payload.requestId, "claims_mutation_disabled")
            return
        end
        if type(registry) ~= "table" or type(registry.smbResolveLoadedVehicle) ~= "function" or type(registry.smbProposeVehicle) ~= "function" then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", "registry_unavailable")
            SMBManagerServer.smbSendError(player, payload.requestId, "registry_unavailable")
            return
        end
        local resolveOk, resolved, resolveReason = pcall(registry.smbResolveLoadedVehicle, payload.locator)
        if not resolveOk or not resolved then
            reason = resolveOk and (resolveReason or "vehicle_unavailable") or "vehicle_resolve_failed"
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSendError(player, payload.requestId, reason)
            return
        end
        local proposeOk, proposal, proposeReason = pcall(registry.smbProposeVehicle, player, resolved.candidate, resolved.fingerprint, resolved.vehicle)
        if not proposeOk or not proposal then
            reason = proposeOk and (proposeReason or "proposal_failed") or "proposal_failed"
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSendError(player, payload.requestId, reason)
            return
        end
        local response = {
            schema = SMBManagerServer.PROTOCOL_SCHEMA,
            registrySchema = proposal.schema,
            requestId = payload.requestId,
            ok = true,
            claimId = proposal.claimId,
            sqlId = proposal.sqlId,
            status = proposal.status,
            requiresStabilityProof = proposal.requiresStabilityProof,
            readyToCommit = proposal.requiresStabilityProof == false,
            qualificationVersion = proposal.qualificationVersion,
            revision = proposal.qualificationRevision,
            expiresInSeconds = math.floor((registry.MAX_PROPOSAL_AGE_MS or 120000) / 1000)
        }
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "accepted", nil)
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.CLAIMS_PROPOSE_RESPONSE, response)
        return
    end
    if command == SMBManagerServer.TERRITORY_REQUEST then
        local valid, reason = SMBManagerServer.smbValidTerritoryRequest(payload)
        if not valid then
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.TERRITORY_RESPONSE, SMBManagerServer.smbTerritoryPayload(payload and payload.requestId, nil, false, reason))
            return
        end
        local snapshotOk, snapshot, snapshotReason = pcall(SMBManagerServer.smbBuildTerritorySnapshot, player, payload)
        if not snapshotOk or type(snapshot) ~= "table" then
            reason = snapshotOk and (snapshotReason or "territory_unavailable") or "territory_snapshot_failed"
            SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
            SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.TERRITORY_RESPONSE, SMBManagerServer.smbTerritoryPayload(payload.requestId, nil, false, reason))
            return
        end
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "accepted", nil)
        SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.TERRITORY_RESPONSE, SMBManagerServer.smbTerritoryPayload(payload.requestId, snapshot, true, nil))
        return
    end
    if command ~= SMBManagerServer.SNAPSHOT_REQUEST then
        return
    end
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", reason)
        SMBManagerServer.smbSendError(player, payload and payload.requestId, reason)
        return
    end
    if not SMBManagerServer.smbRequestAuthorized(player, payload) then
        local denialReason = "capability_denied"
        if type(SMBManagerServerStaffServer) == "table" and type(SMBManagerServerStaffServer.smbBootstrapReady) == "function"
            and SMBManagerServerStaffServer.smbBootstrapReady(player) then
            denialReason = "authority_bootstrap_required"
        end
        SMBManagerServer.smbAuditClientCommand(player, command, payload, "denied", denialReason)
        if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
            SMBManagerServerAudit.smbEmit("permission", "snapshot_denied", SMBManagerServer.smbAuditPlayerName(player), {}, {requestId = payload.requestId, result = "denied", reason = denialReason})
        end
        SMBManagerServer.smbSendError(player, payload.requestId, denialReason)
        return
    end
    local allowed = SMBManagerServer.smbHostCapabilityAllows(payload)
    if not allowed then
        for _,cap in ipairs({"player_history","audit_read","audit_export"}) do
            local current = SMBManagerServerStaffServer.smbAuthorize(player,cap,payload,nil,false)
            if current then allowed = SMBManagerServerStaffServer.smbAuthorize(player,cap,payload,nil,true);break end
        end
    end
    if not allowed then SMBManagerServer.smbSendError(player,payload.requestId,"audit_unavailable");return end
    SMBManagerServer.smbAuditClientCommand(player, command, payload, "accepted", nil)
    SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.SNAPSHOT_RESPONSE, SMBManagerServer.smbBuildSnapshot(player, payload.requestId, payload))
end

function SMBManagerServer.smbOnServerStarted()
    SMBManagerServer.smbRotateHostCapability()
    SMBManagerServer.serverReady = true
    SMBManagerServer.smbOnServerOperationsStarted()
    local loaded = false
    local reason = "history_unavailable"
    if type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbLoad) == "function" then
        loaded, reason = SMBManagerServerPlayerHistory.smbLoad()
    end
    if type(SMBManagerServerAdminEvents) == "table" and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("identity.lifecycle", true, loaded == true, loaded and nil or reason)
    end
    if type(SMBManagerServerModeration) == "table" and type(SMBManagerServerModeration.smbOnServerStarted) == "function" then
        SMBManagerServerModeration.smbOnServerStarted()
    end
    if type(SMBManagerServerInventoryAudit) == "table" and type(SMBManagerServerInventoryAudit.smbRegister) == "function" then
        SMBManagerServerInventoryAudit.smbRegister()
    end
    if not loaded and SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
        SMBManagerServerAudit.smbEmit("integrity", "player_history_load_failed", nil, {}, {result = "failed", reason = reason or "history_unavailable"})
    end
    if type(SMBManagerServerMaintenance) == "table" and type(SMBManagerServerMaintenance.smbTick) == "function" then
        local maintenanceOk = pcall(SMBManagerServerMaintenance.smbTick)
        if not maintenanceOk and SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
            SMBManagerServerAudit.smbEmit("integration", "maintenance_observation", nil, {itemCount = 0}, {result = "failed", reason = "startup_exception"})
        end
    end
end

function SMBManagerServer.smbOnCreatePlayer(index, character)
    local player = character or index
    local record = nil
    local reason = "history_unavailable"
    if type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbResolvePlayer) == "function" then
        record, reason = SMBManagerServerPlayerHistory.smbResolvePlayer(player)
    end
    if not record and SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
        SMBManagerServerAudit.smbEmit("integrity", "player_identity_failed", nil, {}, {result = "failed", reason = reason or "identity_unavailable"})
    end
end

function SMBManagerServer.smbOnPlayerDeath(player)
    if player == nil or type(instanceof) ~= "function" or not instanceof(player, "IsoPlayer") then
        return
    end
    if type(SMBManagerServerDeathAudit) == "table" and type(SMBManagerServerDeathAudit.smbOnPlayerDeath) == "function" then
        SMBManagerServerDeathAudit.smbOnPlayerDeath(player, "event")
    end
    if type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnPlayerDeath) == "function" then
        SMBManagerServerCombatAudit.smbOnPlayerDeath(player)
    end
    if type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbMarkDeath) == "function" then
        SMBManagerServerPlayerHistory.smbMarkDeath(player)
    end
end

function SMBManagerServer.smbOnPlayerDisconnect(player)
    if type(SMBManagerServerStaffServer) == "table" then SMBManagerServerStaffServer.smbDisconnect(player) end
    if type(SMBManagerServerLiveFeed) == "table" and type(SMBManagerServerLiveFeed.smbDisconnect) == "function" then
        pcall(SMBManagerServerLiveFeed.smbDisconnect, player)
    end
    if type(SMBManagerServer.smbAbortOperationForRequester) == "function" then
        SMBManagerServer.smbAbortOperationForRequester(player)
    end
    local marked = false
    if type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbMarkLeft) == "function" then
        marked = SMBManagerServerPlayerHistory.smbMarkLeft(player) == true
    end
    if not marked and type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnPlayerDisconnect) == "function" then
        SMBManagerServerCombatAudit.smbOnPlayerDisconnect(player)
    end
    SMBManagerServer.historyObservationState[tostring(player)] = nil
end

function SMBManagerServer.smbOnCharacterLeft(characterRef)
    if type(SMBManagerServer.smbAbortOperationForCharacterRef) == "function" then
        SMBManagerServer.smbAbortOperationForCharacterRef(characterRef)
    end
    if type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnCharacterLeft) == "function" then
        return SMBManagerServerCombatAudit.smbOnCharacterLeft(characterRef)
    end
    return false
end

if isServer() then
    Events.OnClientCommand.Add(SMBManagerServer.smbOnClientCommand)
    Events.OnServerStarted.Add(SMBManagerServer.smbOnServerStarted)
    if Events.OnInitGlobalModData and Events.OnInitGlobalModData.Add and type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbOnInitGlobalModData) == "function" then
        Events.OnInitGlobalModData.Add(SMBManagerServerPlayerHistory.smbOnInitGlobalModData)
    end
    if Events.OnCreatePlayer and Events.OnCreatePlayer.Add then
        Events.OnCreatePlayer.Add(SMBManagerServer.smbOnCreatePlayer)
    end
    if Events.OnPlayerDeath and Events.OnPlayerDeath.Add then
        Events.OnPlayerDeath.Add(SMBManagerServer.smbOnPlayerDeath)
    end
    if Events.OnCharacterDeath and Events.OnCharacterDeath.Add then
        Events.OnCharacterDeath.Add(SMBManagerServer.smbOnPlayerDeath)
    end
if Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add and type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbTick) == "function" then
        Events.OnTickEvenPaused.Add(SMBManagerServerPlayerHistory.smbTick)
    end
end
