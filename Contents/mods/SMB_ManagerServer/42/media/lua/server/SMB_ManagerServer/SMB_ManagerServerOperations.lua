--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"

SMBManagerServer = SMBManagerServer or {} -- Shared namespace owned by the sibling server module.
SMBManagerServer.operationCounter = SMBManagerServer.operationCounter or 0 -- Monotonic operation identifier counter.
SMBManagerServer.operationEventSequence = SMBManagerServer.operationEventSequence or 0 -- Monotonic operation event sequence.
SMBManagerServer.operationState = SMBManagerServer.operationState or nil -- Current server-authoritative operation.
SMBManagerServer.lastOperation = SMBManagerServer.lastOperation or nil -- Most recently completed operation.
SMBManagerServer.operationResponseCache = SMBManagerServer.operationResponseCache or {} -- Bounded idempotent response cache.
SMBManagerServer.operationResponseOrder = SMBManagerServer.operationResponseOrder or {} -- Eviction order for response cache.
SMBManagerServer.saveLifecycleSequence = SMBManagerServer.saveLifecycleSequence or 0 -- Diagnostic lifecycle counter without persistence authority.

local SMB_MANAGER_OPERATION_SAVE_TIMEOUT_MS = 60000 -- Maximum wait for vanilla save readback.
local SMB_MANAGER_OPERATION_DISPATCH_TIMEOUT_MS = 15000 -- Maximum wait for client command acknowledgement.
local SMB_MANAGER_OPERATION_CLOSING_TIMEOUT_MS = 30000 -- Maximum wait for a delegated quit to terminate the server.
local SMB_MANAGER_OPERATION_RESPONSE_CACHE = 64 -- Maximum cached operation responses.

local function smbOperationReadUsername(player)
    return player:getUsername()
end

local function smbOperationReadServerMapInstance(serverMapClass)
    return serverMapClass.instance
end

local function smbOperationQueueQuit(serverMap)
    return serverMap:QueueQuit()
end

local function smbOperationNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value then
            return math.floor(value)
        end
    end
    SMBManagerServer.operationFallbackClock = (SMBManagerServer.operationFallbackClock or 0) + 33
    return SMBManagerServer.operationFallbackClock
end

local function smbOperationActor(player)
    if not player or not player.getUsername then
        return "unknown"
    end
    local ok, username = pcall(smbOperationReadUsername, player)
    if not ok or type(username) ~= "string" or username == "" then
        return "unknown"
    end
    return username
end

local function smbOperationCharacterRef(player)
    if not player then return nil end
    if type(SMBManagerServerAdminEvents) ~= "table" or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil
    end
    local ok, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if not ok or type(record) ~= "table" then
        return nil
    end
    return record.characterRef
end

local function smbOperationAuditIsHealthy()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return false
    end
    local ok, status = pcall(SMBManagerServerAudit.smbStatus)
    return ok and type(status) == "table" and status.health == "healthy" and status.bridgeHealth == "healthy"
end

local function smbOperationAudit(category, action, state, result, reason, payload)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    if not smbOperationAuditIsHealthy() then
        return false
    end
    local options = {
        source = "SMB_ManagerServer",
        requestId = state and state.requestId or "unknown",
        correlationId = state and state.correlationId or "unknown",
        result = result or "recorded",
        reason = reason
    }
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, category, action, state and state.actor or nil, payload or {}, options)
    return ok and accepted == true
end

local function smbOperationAuditStatus()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return {
            schema = 1,
            health = "unavailable",
            sequence = 0,
            queued = 0,
            droppedEvents = 0,
            writeFailures = 0,
            hashAlgorithm = "unavailable"
        }
    end
    local ok, status = pcall(SMBManagerServerAudit.smbStatus)
    if not ok or type(status) ~= "table" then
        return {schema = 1, health = "unavailable", sequence = 0, queued = 0}
    end
    return status
end

local function smbOperationFlushCritical()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbFlush) ~= "function" then
        return false
    end
    for _ = 1, 16 do
        local flushOk = pcall(SMBManagerServerAudit.smbFlush)
        if not flushOk then
            return false
        end
        local status = smbOperationAuditStatus()
        if tonumber(status.queued) == 0 then
            return status.health == "healthy" and status.bridgeHealth == "healthy"
        end
    end
    return false
end

local function smbOperationNextId()
    SMBManagerServer.operationCounter = SMBManagerServer.operationCounter + 1
    return "op-" .. tostring(SMBManagerServer.operationCounter)
end

local function smbOperationNextSequence()
    SMBManagerServer.operationEventSequence = SMBManagerServer.operationEventSequence + 1
    return SMBManagerServer.operationEventSequence
end

local function smbOperationNewLifecycleToken()
    if type(getRandomUUID) ~= "function" then
        return nil
    end
    local ok, uuid = pcall(getRandomUUID)
    if not ok or type(uuid) ~= "string" or uuid == "" then
        return nil
    end
    local token = uuid .. "-" .. tostring(SMBManagerServer.operationCounter) .. "-" .. tostring(smbOperationNowMs())
    local valid = type(SMBManagerServer.smbValidProtocolIdentifier) == "function"
        and SMBManagerServer.smbValidProtocolIdentifier(token, SMBManagerServer.MAX_LIFECYCLE_TOKEN, true)
    if not valid then
        return nil
    end
    return token
end

local function smbOperationExtra(state)
    local audit = smbOperationAuditStatus()
    return {
        correlationId = state and state.correlationId or nil,
        countdownSeconds = state and state.countdownSeconds or nil,
        remainingSeconds = state and state.remainingSeconds or nil,
        committed = state and state.committed == true,
        externalIntent = state and state.externalIntent == true,
        auditSequence = audit.sequence,
        auditHealth = audit.health,
        lifecycleToken = state and state.lifecycleToken or nil
    }
end

local function smbOperationPayload(state, requestId, ok, reason)
    local payload = SMBManagerServer.smbOperationPayload(
        requestId or (state and state.requestId),
        state and state.operationId,
        state and state.operation,
        state and state.phase,
        state and state.sequence or SMBManagerServer.operationEventSequence,
        ok == true,
        reason,
        smbOperationExtra(state))
    if state and state.lifecycleToken then
        payload.lifecycleToken = state.lifecycleToken
    end
    return payload
end

local function smbOperationCacheKey(player, requestId)
    if type(requestId) ~= "string" or requestId == "" or requestId == "unknown" then
        return nil
    end
    local identity = tostring(player or "unknown")
    local actor = smbOperationActor(player)
    return identity .. "\0" .. actor .. "\0" .. requestId
end

local function smbOperationRemember(player, requestId, payload)
    if type(requestId) ~= "string" or requestId == "" or type(payload) ~= "table" then
        return
    end
    local key = smbOperationCacheKey(player, requestId)
    if not key then
        return
    end
    if SMBManagerServer.operationResponseCache[key] == nil then
        table.insert(SMBManagerServer.operationResponseOrder, key)
    end
    SMBManagerServer.operationResponseCache[key] = payload
    while #SMBManagerServer.operationResponseOrder > SMB_MANAGER_OPERATION_RESPONSE_CACHE do
        local oldest = table.remove(SMBManagerServer.operationResponseOrder, 1)
        SMBManagerServer.operationResponseCache[oldest] = nil
    end
end

local function smbOperationSend(target, command, payload)
    if not target or type(sendServerCommand) ~= "function" then
        return false
    end
    local ok = pcall(sendServerCommand, target, SMBManagerServer.MODULE, command, payload)
    return ok
end

local function smbOperationBroadcast(payload, skipPlayer)
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return false
    end
    local delivered = 0
    for index = 0, players:size() - 1 do
        local target = players:get(index)
        if target and target ~= skipPlayer and smbOperationSend(target, SMBManagerServer.OPERATION_EVENT, payload) then
            delivered = delivered + 1
        end
    end
    return delivered > 0 or (skipPlayer ~= nil and players:size() == 1)
end

local function smbOperationPublicPayload(payload)
    local public = {}
    local fields = {
        "schema", "requestId", "operationId", "operation", "phase", "sequence", "ok", "reason",
        "correlationId", "countdownSeconds", "remainingSeconds", "committed", "externalIntent",
        "auditSequence", "auditHealth"
    }
    for index = 1, #fields do
        local key = fields[index]
        if payload and payload[key] ~= nil then
            public[key] = payload[key]
        end
    end
    return public
end

local function smbOperationNotify(state, ok, reason, requestId, requester, broadcast)
    local target = requester or (state and state.requester)
    local effectiveRequestId = requestId or (state and state.requestId)
    local payload = smbOperationPayload(state, effectiveRequestId, ok, reason)
    if broadcast ~= false then
        smbOperationBroadcast(smbOperationPublicPayload(payload), target)
    end
    if target then
        smbOperationSend(target, SMBManagerServer.OPERATION_RESPONSE, payload)
    end
    smbOperationRemember(target, effectiveRequestId, payload)
    return payload
end

local function smbOperationLocalized(key, fallback, value)
    if type(getText) == "function" then
        local ok, text = pcall(getText, key, tostring(value or ""))
        if ok and type(text) == "string" and text ~= "" and text ~= key then
            return text
        end
    end
    return string.gsub(fallback, "%%1", tostring(value or ""))
end

local function smbOperationAnnouncementText(operation, remaining)
    if operation == SMBManagerServer.OPERATION_SAVE then
        return smbOperationLocalized("UI_SMB_ManagerServer_SaveCountdown", "World save in %1 second(s).", remaining)
    end
    if operation == SMBManagerServer.OPERATION_RESTART then
        return smbOperationLocalized("UI_SMB_ManagerServer_RestartCountdown", "Server restart in %1 second(s).", remaining)
    end
    return smbOperationLocalized("UI_SMB_ManagerServer_ShutdownCountdown", "Server shutdown in %1 second(s).", remaining)
end

local function smbOperationShouldAnnounce(remaining)
    return remaining <= 10 or remaining == 15 or remaining == 30 or remaining == 60
        or remaining == 120 or remaining == 300 or remaining == 600
end

local function smbOperationCapability(operation)
    if operation == SMBManagerServer.OPERATION_ANNOUNCE then
        return Capability and Capability.DisplayServerMessage or nil
    end
    if operation == SMBManagerServer.OPERATION_SAVE then
        return Capability and Capability.SaveWorld or nil
    end
    if operation == SMBManagerServer.OPERATION_SHUTDOWN or operation == SMBManagerServer.OPERATION_RESTART then
        return Capability and Capability.QuitWorld or nil
    end
    return nil
end

function SMBManagerServer.smbCanRunOperation(player, payload, operation)
    if type(SMBManagerServerStaffServer) == "table" then
        local cap = operation == SMBManagerServer.OPERATION_ANNOUNCE and "announce"
            or operation == SMBManagerServer.OPERATION_SAVE and "save_world"
            or (operation == SMBManagerServer.OPERATION_SHUTDOWN or operation == SMBManagerServer.OPERATION_RESTART) and "quit_world" or nil
        local allowed = SMBManagerServerStaffServer.smbAuthorize(player, cap, payload, nil, false)
        return allowed == true
    end
    local capability = smbOperationCapability(operation)
    local byRole = type(SMBManagerServer.smbReadCapability) == "function" and SMBManagerServer.smbReadCapability(player, capability) == true
    local byHost = type(SMBManagerServer.smbHostCapabilityAllows) == "function" and SMBManagerServer.smbHostCapabilityAllows(payload) == true
    return byHost
end

function SMBManagerServer.smbOperationCapabilities(player, payload)
    return {
        announce = SMBManagerServer.smbCanRunOperation(player, payload, SMBManagerServer.OPERATION_ANNOUNCE),
        save = SMBManagerServer.smbCanRunOperation(player, payload, SMBManagerServer.OPERATION_SAVE),
        shutdown = SMBManagerServer.smbCanRunOperation(player, payload, SMBManagerServer.OPERATION_SHUTDOWN),
        restart = SMBManagerServer.smbCanRunOperation(player, payload, SMBManagerServer.OPERATION_RESTART)
    }
end

function SMBManagerServer.smbOperationSnapshot()
    local state = SMBManagerServer.operationState or SMBManagerServer.lastOperation
    if type(state) ~= "table" then
        return nil
    end
    return {
        operationId = state.operationId,
        operation = state.operation,
        phase = state.phase,
        sequence = state.sequence,
        countdownSeconds = state.countdownSeconds,
        remainingSeconds = state.remainingSeconds,
        committed = state.committed == true,
        externalIntent = state.externalIntent == true
    }
end

function SMBManagerServer.smbAuditSnapshot()
    local status = smbOperationAuditStatus()
    return {
        schema = status.schema,
        health = status.health,
        sequence = status.sequence,
        queued = status.queued,
        droppedEvents = status.droppedEvents,
        writeFailures = status.writeFailures,
        bridgeHealth = status.bridgeHealth,
        hashAlgorithm = status.hashAlgorithm,
        modsetHash = status.modsetHash,
        sessionId = status.sessionId
    }
end

local function smbOperationRecordTransition(state, phase, result, reason, payload)
    state.phase = phase
    state.phaseStartedAtMs = smbOperationNowMs()
    state.sequence = smbOperationNextSequence()
    local accepted = smbOperationAudit("world", state.operation .. "_" .. phase, state, result, reason, payload)
    state.auditAccepted = state.auditAccepted ~= false and accepted
    return accepted
end

local function smbOperationArchive(state)
    SMBManagerServer.lastOperation = {
        operationId = state.operationId,
        operation = state.operation,
        phase = state.phase,
        sequence = state.sequence,
        countdownSeconds = state.countdownSeconds,
        remainingSeconds = state.remainingSeconds,
        committed = state.committed == true,
        externalIntent = state.externalIntent == true
    }
    if SMBManagerServer.operationState == state then
        SMBManagerServer.operationState = nil
    end
end

local function smbOperationFinish(state, phase, ok, reason, resultPayload)
    if type(state) ~= "table" then
        return nil
    end
    if state.operation == SMBManagerServer.OPERATION_SAVE and phase == "completed" and state.saveConfirmedBy ~= "server_save_stamp" then
        phase = "failed"
        ok = false
        reason = "save_completion_unavailable"
    end
    local transitionAccepted = smbOperationRecordTransition(state, phase, ok and "success" or "failed", reason, resultPayload)
    local flushed = transitionAccepted and smbOperationFlushCritical()
    local finalOk = ok == true and transitionAccepted == true and flushed == true and state.auditAccepted ~= false
    local finalReason = reason
    if (not transitionAccepted or not flushed or state.auditAccepted == false) and finalReason == nil then
        finalReason = not flushed and "audit_flush_failed" or "audit_unavailable"
    end
    local payload = smbOperationNotify(state, finalOk, finalReason)
    smbOperationArchive(state)
    return payload
end

local function smbOperationServerMap()
    if type(smbManagerServerRequestQuit) == "function" then
        return {QueueQuit = function()
            local result = smbManagerServerRequestQuit()
            return result == "ok:quit_requested" or result == "ok:already_requested"
        end}, nil
    end
    local serverMap = ServerMap and ServerMap.instance or nil
    if not serverMap and (type(luajava) == "table" or type(luajava) == "userdata") and type(luajava.bindClass) == "function" then
        local okClass, serverMapClass = pcall(luajava.bindClass, "zombie.network.ServerMap")
        if okClass and serverMapClass then
            local okInstance, instance = pcall(smbOperationReadServerMapInstance, serverMapClass)
            if okInstance then
                serverMap = instance
            end
        end
    end
    if not serverMap then
        return nil, "server_map_unavailable"
    end
    return serverMap, nil
end

local function smbOperationDispatchVanilla(state, targetPhase)
    if not state or not state.requester then
        smbOperationFinish(state, "failed", false, "requester_unavailable")
        return false
    end
    if not state.lifecycleToken then
        smbOperationFinish(state, "failed", false, "lifecycle_token_unavailable")
        return false
    end
    state.dispatchTargetPhase = targetPhase or "saving"
    state.phase = "dispatching"
    state.phaseStartedAtMs = smbOperationNowMs()
    state.sequence = smbOperationNextSequence()
    local accepted = smbOperationAudit("world", state.operation .. "_vanilla_dispatch", state, "started", nil, {
        command = state.operation == SMBManagerServer.OPERATION_SAVE and "/save" or "/quit",
        authority = "server_validated_vanilla_command"
    })
    state.auditAccepted = state.auditAccepted ~= false and accepted
    if not accepted then
        smbOperationFinish(state, "failed", false, "audit_unavailable")
        return false
    end
    if not smbOperationFlushCritical() then
        smbOperationFinish(state, "failed", false, "audit_flush_failed")
        return false
    end
    local payload = smbOperationPayload(state, state.requestId, true, nil)
    local sent = smbOperationSend(state.requester, SMBManagerServer.OPERATION_EXECUTE, payload)
    if not sent then
        smbOperationFinish(state, "failed", false, "vanilla_dispatch_failed")
        return false
    end
    smbOperationNotify(state, true, nil)
    return true
end

local function smbOperationSaveStamp()
    if type(smbManagerServerSaveStamp) ~= "function" then
        return nil
    end
    local okCall, result = pcall(smbManagerServerSaveStamp)
    if not okCall or type(result) ~= "string" then
        return nil
    end
    return string.match(result, "^ok:(%-?%d+)$")
end

local function smbOperationStartSave(state)
    if SMBManagerServerStaffServer and not SMBManagerServerStaffServer.smbOperationDecision(state) then
        smbOperationFinish(state,"failed",false,"staff_authority_changed");return false
    end
    if not SMBManagerServer.smbCanRunOperation(state.requester, SMBManagerServer.smbOperationAuthorizationPayload(state), SMBManagerServer.OPERATION_SAVE) then
        smbOperationFinish(state, "failed", false, "capability_revoked")
        return false
    end
    local before = smbOperationSaveStamp()
    if not before or type(smbManagerServerRequestSave) ~= "function" then
        smbOperationFinish(state, "failed", false, "save_completion_unavailable", {
            enqueue = "not_attempted",
            authority = "unavailable"
        })
        return false
    end
    state.saveAdapter = "server-save-stamp"
    state.saveStampBefore = before
    state.committed = true
    state.startedAtMs = smbOperationNowMs()
    local queuedAccepted = smbOperationRecordTransition(state, "saving", "started", nil, {
        adapter = "SMB_ManagerServer.ServerMap.QueueSaveAll",
        saveCompletion = "server_save_stamp"
    })
    if not queuedAccepted then
        smbOperationFinish(state, "failed", false, "audit_unavailable")
        return false
    end
    if not smbOperationFlushCritical() then
        smbOperationFinish(state, "failed", false, "audit_flush_failed")
        return false
    end
    local okCall, result = pcall(smbManagerServerRequestSave)
    if not okCall or result ~= "ok:save_queued" then
        smbOperationFinish(state, "failed", false, "save_request_failed", {detail = okCall and tostring(result) or "error"})
        return false
    end
    smbOperationNotify(state, true, nil)
    return true
end

function SMBManagerServer.smbFlushAuditCritical()
    return smbOperationFlushCritical()
end

local function smbOperationCommitQuit(state)
    if not state.serverAuthority and SMBManagerServerStaffServer and not SMBManagerServerStaffServer.smbOperationDecision(state) then
        smbOperationFinish(state,"failed",false,"staff_authority_changed");return false
    end
    if not state.serverAuthority and not SMBManagerServer.smbCanRunOperation(state.requester, SMBManagerServer.smbOperationAuthorizationPayload(state), state.operation) then
        smbOperationFinish(state, "failed", false, "capability_revoked")
        return false
    end
    local serverMap, reason = smbOperationServerMap()
    state.committed = true
    state.externalIntent = state.operation == SMBManagerServer.OPERATION_RESTART
    if not serverMap or not serverMap.QueueQuit then
        state.saveAdapter = "client-vanilla-command"
        state.lifecycleToken = smbOperationNewLifecycleToken()
        state.dispatchTargetPhase = "closing"
        state.phase = "closing"
        state.phaseStartedAtMs = smbOperationNowMs()
        state.sequence = smbOperationNextSequence()
        local commitAccepted = smbOperationAudit("world", state.operation .. "_commit", state, "started", nil, {
            adapter = "client-vanilla-command",
            saveCompletion = "unverified",
            restartIntent = state.externalIntent
        })
        state.auditAccepted = state.auditAccepted ~= false and commitAccepted
        if not commitAccepted then
            state.committed = false
            smbOperationFinish(state, "failed", false, "audit_unavailable")
            return false
        end
        if state.externalIntent then
            local intentAccepted = smbOperationAudit("integration", "restart_intent", state, "emitted", nil, {
                operationId = state.operationId,
                idempotencyKey = state.correlationId,
                authority = "external_supervisor_required"
            })
            state.auditAccepted = state.auditAccepted ~= false and intentAccepted
            if not intentAccepted then
                state.committed = false
                smbOperationFinish(state, "failed", false, "audit_unavailable")
                return false
            end
        end
        if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
            SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationLocalized("UI_SMB_ManagerServer_ServerClosing", "Vanilla shutdown requested. Save completion is not verified.", ""))
        end
        if not smbOperationFlushCritical() then
            state.committed = false
            smbOperationFinish(state, "failed", false, "audit_flush_failed")
            return false
        end
        return smbOperationDispatchVanilla(state, "closing")
    end
    local transitionAccepted = smbOperationRecordTransition(state, "closing", "started", nil, {
        adapter = type(smbManagerServerRequestQuit) == "function" and "SMB_ManagerServer.ServerMap.QueueQuit" or "ServerMap.QueueQuit",
        saveCompletion = "unverified",
        restartIntent = state.externalIntent
    })
    if not transitionAccepted then
        state.committed = false
        smbOperationFinish(state, "failed", false, "audit_unavailable")
        return false
    end
    if state.externalIntent then
        local intentAccepted = smbOperationAudit("integration", "restart_intent", state, "emitted", nil, {
            operationId = state.operationId,
            idempotencyKey = state.correlationId,
            authority = "external_supervisor_required"
        })
        state.auditAccepted = state.auditAccepted ~= false and intentAccepted
        if not intentAccepted then
            state.committed = false
            smbOperationFinish(state, "failed", false, "audit_unavailable")
            return false
        end
    end
    if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
        SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationLocalized("UI_SMB_ManagerServer_ServerClosing", "Vanilla shutdown requested. Save completion is not verified.", ""))
    end
    smbOperationNotify(state, true, nil)
    if not smbOperationFlushCritical() then
        state.committed = false
        smbOperationFinish(state, "failed", false, "audit_flush_failed")
        return false
    end
    local callOk, callResult = pcall(smbOperationQueueQuit, serverMap)
    local ok = callOk and callResult ~= false
    if not ok then
        state.committed = false
        smbOperationFinish(state, "failed", false, "quit_queue_failed")
        return false
    end
    return true
end

local function smbOperationCreate(player, payload)
    local countdown = tonumber(payload.countdownSeconds) or 0
    local state = {
        operationId = smbOperationNextId(),
        operation = payload.operation,
        phase = "requested",
        sequence = smbOperationNextSequence(),
        requestId = payload.requestId,
        correlationId = payload.correlationId or payload.requestId,
        requester = player,
        requesterCharacterRef = smbOperationCharacterRef(player),
        actor = smbOperationActor(player),
        countdownSeconds = countdown,
        remainingSeconds = countdown,
        requestedAtMs = smbOperationNowMs(),
        phaseStartedAtMs = smbOperationNowMs(),
        hostCapability = payload.hostCapability,
        staffTicket = player and SMBManagerServerStaffServer and SMBManagerServerStaffServer.smbTicket(player) or nil,
        committed = false,
        externalIntent = false,
        auditAccepted = true
    }
    return state
end

local function smbOperationSchedule(state)
    state.deadlineMs = smbOperationNowMs() + state.countdownSeconds * 1000
    state.lastAnnouncedSecond = state.countdownSeconds
    local transitionAccepted = smbOperationRecordTransition(state, "scheduled", "accepted", nil, {countdownSeconds = state.countdownSeconds})
    if not transitionAccepted then
        smbOperationFinish(state, "failed", false, "audit_unavailable")
        return
    end
    if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
        SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationAnnouncementText(state.operation, state.countdownSeconds))
    end
    smbOperationNotify(state, true, nil)
end

function SMBManagerServer.smbScheduleServerRestart(countdownSeconds, correlationId)
    if type(isServer) ~= "function" or not isServer() then return false, "server_only" end
    if type(smbManagerServerRequestQuit) ~= "function" then return false, "quit_seam_unavailable" end
    if SMBManagerServer.operationState then return false, "operation_busy" end
    if type(countdownSeconds) ~= "number" or countdownSeconds ~= math.floor(countdownSeconds)
        or countdownSeconds < 5 or countdownSeconds > 3600 then return false, "countdown_invalid" end
    if type(correlationId) ~= "string" or #correlationId < 1 or #correlationId > 64
        or not string.match(correlationId, "^[%w_%-]+$") then return false, "correlation_invalid" end
    local state = smbOperationCreate(nil, {operation = SMBManagerServer.OPERATION_RESTART,
        countdownSeconds = countdownSeconds, requestId = correlationId, correlationId = correlationId})
    state.serverAuthority = true
    state.actor = "server"
    if not smbOperationAudit("world", "restart_requested", state, "requested", nil,
        {countdownSeconds = countdownSeconds, authority = "server_local", saveCompletion = "unverified"}) then
        return false, "audit_unavailable"
    end
    SMBManagerServer.operationState = state
    smbOperationSchedule(state)
    return SMBManagerServer.operationState == state, state.operationId
end

function SMBManagerServer.smbCancelServerRestart(correlationId)
    if type(isServer) ~= "function" or not isServer() then return false end
    local state = SMBManagerServer.operationState
    if not state or not state.serverAuthority or state.correlationId ~= correlationId
        or state.phase ~= "scheduled" or state.committed then return false end
    if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
        SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationLocalized("UI_SMB_ManagerServer_MaintenanceCancelled", "Scheduled maintenance cancelled.", ""))
    end
    local result = smbOperationFinish(state, "cancelled", true, nil, {cancelledBeforeCommit = true})
    return result and result.ok == true
end

local function smbOperationReject(player, payload, reason, operationId, phase)
    local state = {
        operationId = operationId or "unknown",
        operation = type(payload) == "table" and payload.operation or "unknown",
        phase = phase or "rejected",
        sequence = smbOperationNextSequence(),
        requestId = type(payload) == "table" and payload.requestId or "unknown",
        correlationId = type(payload) == "table" and (payload.correlationId or payload.requestId) or "unknown",
        requester = player,
        actor = smbOperationActor(player),
        countdownSeconds = type(payload) == "table" and tonumber(payload.countdownSeconds) or nil,
        remainingSeconds = nil,
        committed = false,
        externalIntent = false
    }
    smbOperationAudit("permission", "operation_rejected", state, "denied", reason, {operation = state.operation})
    return smbOperationNotify(state, false, reason, state.requestId, player, false)
end

local function smbOperationHandleCancel(player, payload)
    local state = SMBManagerServer.operationState
    if not state or state.operationId ~= payload.operationId then
        smbOperationReject(player, payload, "operation_not_found", payload.operationId)
        return
    end
    if not SMBManagerServer.smbCanRunOperation(player, payload, state.operation) then
        smbOperationReject(player, payload, "capability_denied", state.operationId)
        return
    end
    if state.committed or state.phase ~= "scheduled" then
        smbOperationReject(player, payload, "operation_not_cancellable", state.operationId)
        return
    end
    state.requestId = payload.requestId
    state.correlationId = payload.correlationId or state.correlationId
    state.requester = player
    state.requesterCharacterRef = smbOperationCharacterRef(player)
    state.actor = smbOperationActor(player)
    state.lifecycleToken = nil
    if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
        SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationLocalized("UI_SMB_ManagerServer_MaintenanceCancelled", "Scheduled maintenance cancelled.", ""))
    end
    smbOperationFinish(state, "cancelled", true, nil, {cancelledBeforeCommit = true})
end

local function smbOperationHandleAnnouncement(player, payload)
    local state = smbOperationCreate(player, payload)
    local requested = smbOperationAudit("chat", "announcement_requested", state, "requested", nil, {messageBytes = #payload.text})
    if not requested then
        smbOperationReject(player, payload, "audit_unavailable", state.operationId)
        return
    end
    local delivered = type(SMBManagerServer.smbBroadcastSystemMessage) == "function" and SMBManagerServer.smbBroadcastSystemMessage(payload.requestId, payload.text)
    local phase = delivered and "completed" or "failed"
    state.phase = phase
    state.sequence = smbOperationNextSequence()
    local deliveryReason = nil
    if not delivered then
        deliveryReason = "delivery_failed"
    end
    local deliveryAccepted = smbOperationAudit("chat", "announcement_" .. phase, state, delivered and "success" or "failed", deliveryReason, {messageBytes = #payload.text})
    state.auditAccepted = state.auditAccepted ~= false and deliveryAccepted
    if not deliveryAccepted then
        delivered = false
        deliveryReason = "audit_unavailable"
    end
    smbOperationNotify(state, delivered == true, deliveryReason)
    smbOperationArchive(state)
end

function SMBManagerServer.smbOnOperationLifecycleCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidOperationLifecycle(payload)
    if not valid then
        smbOperationAudit("integrity", "operation_lifecycle_rejected", {
            requestId = payload and payload.requestId,
            correlationId = payload and payload.correlationId,
            actor = smbOperationActor(player)
        }, "denied", reason, {})
        return
    end
    local state = SMBManagerServer.operationState
    if not state or state.operationId ~= payload.operationId or state.operation ~= payload.operation then
        return
    end
    if player ~= state.requester then
        smbOperationAudit("integrity", "operation_lifecycle_actor_mismatch", state, "denied", "requester_mismatch", {phase = payload.phase})
        return
    end
    if payload.lifecycleToken ~= state.lifecycleToken then
        smbOperationAudit("integrity", "operation_lifecycle_token_mismatch", state, "denied", "token_mismatch", {phase = payload.phase})
        return
    end
    if state.saveAdapter ~= "client-vanilla-command" then
        smbOperationAudit("integrity", "operation_lifecycle_adapter_mismatch", state, "denied", "client_lifecycle_not_expected", {phase = payload.phase})
        return
    end
    if payload.phase == "command_sent" or payload.phase == "dispatch_failed" then
        if state.phase ~= "dispatching" then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "dispatch_phase_unexpected", {phase = payload.phase})
            return
        end
        if payload.phase == "dispatch_failed" then
            smbOperationFinish(state, "failed", false, "vanilla_dispatch_failed")
            return
        end
        if state.commandSentObserved == true then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "command_sent_duplicate", {phase = payload.phase})
            return
        end
        state.commandSentObserved = true
        state.phase = state.dispatchTargetPhase or "saving"
        state.phaseStartedAtMs = smbOperationNowMs()
        state.sequence = smbOperationNextSequence()
        local commandAccepted = smbOperationAudit("world", state.operation .. "_vanilla_command_sent", state, "accepted", nil, {source = "client_observed"})
        state.auditAccepted = state.auditAccepted ~= false and commandAccepted
        if not commandAccepted then
            smbOperationFinish(state, "failed", false, "audit_unavailable")
            return
        end
        smbOperationNotify(state, true, nil)
        if state.operation ~= SMBManagerServer.OPERATION_SAVE then
            if not smbOperationFlushCritical() then
                smbOperationFinish(state, "failed", false, "audit_flush_failed")
            end
            return
        end
        return
    end
    if payload.phase == "saving_started" then
        if state.operation ~= SMBManagerServer.OPERATION_SAVE then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "save_phase_for_non_save", {phase = payload.phase})
            return
        end
        if state.phase ~= "saving" then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "saving_not_started", {phase = payload.phase})
            return
        end
        if state.savingStartedObserved == true then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "saving_started_duplicate", {phase = payload.phase})
            return
        end
        state.savingStartedObserved = true
        state.phase = "saving"
        state.phaseStartedAtMs = smbOperationNowMs()
        state.sequence = smbOperationNextSequence()
        local startedAccepted = smbOperationAudit("world", "save_vanilla_started", state, "observed", nil, {source = "OnServerStartSaving"})
        state.auditAccepted = state.auditAccepted ~= false and startedAccepted
        if not startedAccepted then
            smbOperationFinish(state, "failed", false, "audit_unavailable")
            return
        end
        smbOperationNotify(state, true, nil)
        return
    end
    if payload.phase == "save_failed" then
        if state.operation ~= SMBManagerServer.OPERATION_SAVE or state.phase ~= "saving" then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "save_failure_unexpected", {phase = payload.phase})
            return
        end
        smbOperationFinish(state, "failed", false, "vanilla_save_failed")
        return
    end
    if payload.phase == "saving_finished" then
        if state.operation ~= SMBManagerServer.OPERATION_SAVE or state.phase ~= "saving" then
            smbOperationAudit("integrity", "operation_lifecycle_phase_mismatch", state, "denied", "save_completion_unexpected", {phase = payload.phase})
            return
        end
        local observed = smbOperationAudit("integrity", "save_completion_unverified", state, "denied", "server_save_evidence_missing", {source = "client_observed"})
        state.auditAccepted = state.auditAccepted ~= false and observed
    end
end

function SMBManagerServer.smbOnOperationCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidOperationRequest(payload)
    if not valid then
        smbOperationReject(player, payload, reason)
        return
    end
    if not SMBManagerServer.smbCanRunOperation(player, payload, payload.operation) then
        smbOperationReject(player, payload, "capability_denied")
        return
    end
    local cacheKey = smbOperationCacheKey(player, payload.requestId)
    local cached = cacheKey and SMBManagerServer.operationResponseCache[cacheKey] or nil
    if type(cached) == "table" then
        smbOperationSend(player, SMBManagerServer.OPERATION_RESPONSE, cached)
        return
    end
    if payload.action == SMBManagerServer.OPERATION_ACTION_CANCEL then
        smbOperationHandleCancel(player, payload)
        return
    end
    if payload.operation == SMBManagerServer.OPERATION_ANNOUNCE then
        smbOperationHandleAnnouncement(player, payload)
        return
    end
    if SMBManagerServer.operationState then
        smbOperationReject(player, payload, "operation_busy", SMBManagerServer.operationState.operationId)
        return
    end
    local state = smbOperationCreate(player, payload)
    local auditAccepted = smbOperationAudit("world", state.operation .. "_requested", state, "requested", nil, {
        countdownSeconds = state.countdownSeconds,
        confirmed = true
    })
    if not auditAccepted then
        smbOperationReject(player, payload, "audit_unavailable", state.operationId)
        return
    end
    SMBManagerServer.operationState = state
    if state.countdownSeconds > 0 then
        smbOperationSchedule(state)
    elseif state.operation == SMBManagerServer.OPERATION_SAVE then
        smbOperationStartSave(state)
    else
        smbOperationReject(player, payload, "countdown_required", state.operationId)
        SMBManagerServer.operationState = nil
    end
end

local function smbOperationTickScheduled(state)
    local remaining = math.max(0, math.ceil((state.deadlineMs - smbOperationNowMs()) / 1000))
    state.remainingSeconds = remaining
    if remaining > 0 then
        if remaining ~= state.lastAnnouncedSecond and smbOperationShouldAnnounce(remaining) then
            state.lastAnnouncedSecond = remaining
            state.sequence = smbOperationNextSequence()
            local countdownAccepted = smbOperationAudit("world", state.operation .. "_countdown", state, "announced", nil, {remainingSeconds = remaining})
            state.auditAccepted = state.auditAccepted ~= false and countdownAccepted
            if not countdownAccepted then
                smbOperationFinish(state, "failed", false, "audit_unavailable")
                return
            end
            if type(SMBManagerServer.smbBroadcastSystemMessage) == "function" then
                SMBManagerServer.smbBroadcastSystemMessage(state.requestId, smbOperationAnnouncementText(state.operation, remaining))
            end
            smbOperationNotify(state, true, nil)
        end
        return
    end
    if not state.serverAuthority and not SMBManagerServer.smbCanRunOperation(state.requester, SMBManagerServer.smbOperationAuthorizationPayload(state), state.operation) then
        smbOperationFinish(state, "failed", false, "capability_revoked")
        return
    end
    if state.operation == SMBManagerServer.OPERATION_SAVE then
        smbOperationStartSave(state)
    else
        smbOperationCommitQuit(state)
    end
end

local function smbOperationTickSaving(state)
    if state.saveAdapter == "server-save-stamp" then
        local stamp = smbOperationSaveStamp()
        if stamp and stamp ~= state.saveStampBefore then
            state.saveConfirmedBy = "server_save_stamp"
            smbOperationFinish(state, "completed", true, nil, {evidence = "server_save_stamp"})
        elseif smbOperationNowMs() - (state.startedAtMs or state.requestedAtMs) > SMB_MANAGER_OPERATION_SAVE_TIMEOUT_MS then
            smbOperationFinish(state, "failed", false, "save_not_confirmed")
        end
        return
    end
    if state.saveAdapter == "client-vanilla-command" then
        if smbOperationNowMs() - (state.startedAtMs or state.requestedAtMs) > SMB_MANAGER_OPERATION_SAVE_TIMEOUT_MS then
            smbOperationFinish(state, "failed", false, "vanilla_save_lifecycle_timeout")
        end
        return
    end
    if smbOperationNowMs() - (state.startedAtMs or state.requestedAtMs) > SMB_MANAGER_OPERATION_SAVE_TIMEOUT_MS then
        smbOperationFinish(state, "failed", false, "save_readback_timeout")
    end
end

function SMBManagerServer.smbOperationAuthorizationPayload(state)
    if not state or type(state.hostCapability) ~= "string" or state.hostCapability == "" then
        return {}
    end
    return {hostCapability = state.hostCapability}
end

function SMBManagerServer.smbOperationTick()
    local state = SMBManagerServer.operationState
    if not state then
        return
    end
    if state.phase == "scheduled" then
        smbOperationTickScheduled(state)
    elseif state.phase == "dispatching" then
        if smbOperationNowMs() - (state.phaseStartedAtMs or state.requestedAtMs) > SMB_MANAGER_OPERATION_DISPATCH_TIMEOUT_MS then
            smbOperationFinish(state, "failed", false, "vanilla_dispatch_timeout")
        end
    elseif state.phase == "saving" then
        smbOperationTickSaving(state)
    elseif state.phase == "closing" then
        if smbOperationNowMs() - (state.phaseStartedAtMs or state.requestedAtMs) > SMB_MANAGER_OPERATION_CLOSING_TIMEOUT_MS then
            smbOperationFinish(state, "failed", false, "vanilla_quit_timeout")
        end
    end
end

function SMBManagerServer.smbAbortOperationForRequester(player)
    local state = SMBManagerServer.operationState
    if not state or state.requester ~= player then
        return false
    end
    if state.saveAdapter == "server-save-stamp" then
        return false
    end
    if state.phase ~= "scheduled" and state.phase ~= "dispatching" and state.phase ~= "saving" then
        return false
    end
    state.lifecycleToken = nil
    smbOperationFinish(state, "failed", false, "requester_disconnected")
    return true
end

function SMBManagerServer.smbAbortOperationForCharacterRef(characterRef)
    local state = SMBManagerServer.operationState
    if not state or not state.requester then
        return false
    end
    local requested = tostring(characterRef or "")
    local current = state.requesterCharacterRef or smbOperationCharacterRef(state.requester)
    if current ~= requested then
        return false
    end
    if state.saveAdapter == "server-save-stamp" then
        return false
    end
    if state.phase ~= "scheduled" and state.phase ~= "dispatching" and state.phase ~= "saving" then
        return false
    end
    state.lifecycleToken = nil
    smbOperationFinish(state, "failed", false, "requester_disconnected")
    return true
end

function SMBManagerServer.smbOnServerOperationsStarted()
    local state = {
        requestId = "server-start",
        correlationId = "server-start",
        actor = "server"
    }
    smbOperationAudit("session", "server_ready", state, "success", nil, {
        operationSchema = SMBManagerServer.PROTOCOL_SCHEMA,
        auditSchema = SMBManagerServerAudit and SMBManagerServerAudit.SCHEMA or nil
    })
end

function SMBManagerServer.smbOnSaveLifecycle()
    SMBManagerServer.saveLifecycleSequence = SMBManagerServer.saveLifecycleSequence + 1
    local state = SMBManagerServer.operationState
    if state and state.operation == SMBManagerServer.OPERATION_SAVE and state.onSaveDiagnosticObserved ~= true then
        state.onSaveDiagnosticObserved = true
        local observed = smbOperationAudit("integrity", "save_lifecycle_observed", state, "observed", "server_save_evidence_missing", {source = "OnSave"})
        state.auditAccepted = state.auditAccepted ~= false and observed
    end
end

if type(isServer) == "function" and isServer() and Events and Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add then
    Events.OnTickEvenPaused.Add(SMBManagerServer.smbOperationTick)
end

if type(isServer) == "function" and isServer() and Events and Events.OnSave and Events.OnSave.Add then
    Events.OnSave.Add(SMBManagerServer.smbOnSaveLifecycle)
end
