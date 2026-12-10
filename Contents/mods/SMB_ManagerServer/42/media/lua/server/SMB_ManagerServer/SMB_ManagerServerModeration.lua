--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerModeration = SMBManagerServerModeration or {} -- Server moderation observer bridge.
SMBManagerServerModeration.SCHEMA = 1 -- Moderation event schema.
SMBManagerServerModeration.state = SMBManagerServerModeration.state or {registered = false, available = false, ticks = 0, processed = 0, pendingReceipt = nil, recoveryLoaded = false, recoverySafe = false, recoveryRows = {}, recoveryIndex = 1, recoveryDone = false} -- Bounded polling, recovery and durable ack state.

local SMB_MANAGER_SERVER_MODERATION_MAX_PER_TICK = 16 -- Maximum observer events drained per tick.
local SMB_MANAGER_SERVER_MODERATION_ACTIONS = {ban_user = true, unban_user = true, ban_ip = true, unban_ip = true, ban_steamid = true, unban_steamid = true, kick_user = true, set_access_level = true, moderation_sensor_gap = true, admin_command = true} -- Allowed moderation observer actions.
local SMB_MANAGER_SERVER_MODERATION_PHASES = {requested = true, returned = true, observed = true, completed = true, terminal = true} -- Allowed observer and terminal phases.
local SMB_MANAGER_SERVER_MODERATION_OUTCOMES = {unknown = true, completed = true, return_observed = true, null_return = true, void_observed = true, incomplete = true} -- Allowed observer and readback outcomes.
local SMB_MANAGER_SERVER_MODERATION_SOURCES = {command = true, packet = true, observer = true} -- Allowed observer sources.

local function smbModerationParse(line)
    local values = {}
    local text = tostring(line or "")
    local offset = 1
    while offset <= #text do
        local separator = string.find(text, "|", offset, true)
        local part = separator and string.sub(text, offset, separator - 1) or string.sub(text, offset)
        local equals = string.find(part, "=", 1, true)
        if equals and equals > 1 then
            values[string.sub(part, 1, equals - 1)] = string.sub(part, equals + 1)
        end
        if not separator then
            break
        end
        offset = separator + 1
    end
    return values
end

local function smbModerationPlayerByName(username)
    local requested = tostring(username or "")
    if requested == "" or string.sub(requested, 1, 9) == "redacted_" then
        return nil
    end
    local players = type(getOnlinePlayers) == "function" and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return nil
    end
    local okSize, size = pcall(players.size, players)
    size = tonumber(okSize and size or nil) or 0
    size = math.min(size, 128)
    for index = 0, size - 1 do
        local okPlayer, player = pcall(players.get, players, index)
        if okPlayer and player and player.getUsername then
            local okName, name = pcall(player.getUsername, player)
            if okName and tostring(name or "") == requested then
                return player
            end
        end
    end
    return nil
end

local function smbModerationValidate(values)
    if type(values) ~= "table" or values.schema ~= "1"
        or not SMB_MANAGER_SERVER_MODERATION_ACTIONS[values.action]
        or not SMB_MANAGER_SERVER_MODERATION_PHASES[values.phase]
        or not SMB_MANAGER_SERVER_MODERATION_OUTCOMES[values.outcome]
        or not SMB_MANAGER_SERVER_MODERATION_SOURCES[values.source] then
        return false
    end
    local correlation = tostring(values.correlation or "")
    local actor = tostring(values.actor or "")
    local target = tostring(values.target or "")
    local detail = tostring(values.detail or "")
    local sequence = tonumber(values.sequence)
    if #correlation < 2 or #correlation > 96 or string.match(correlation, "^[a-z0-9_%-]+$") == nil
        or #actor > 128 or #target > 128 or #detail > 128
        or string.find(actor, "[%c]", 1) or string.find(target, "[%c]", 1) or string.find(detail, "[%c]", 1)
        or not sequence or sequence ~= math.floor(sequence) or sequence < 0 then
        return false
    end
    return true
end

local function smbModerationSubject(player)
    if not player or type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil
    end
    local okRecord, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if not okRecord or type(record) ~= "table" then
        return nil
    end
    local okSubject, subject = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
    if not okSubject or type(subject) ~= "table" then
        return nil
    end
    return subject
end

local function smbModerationCandidateLogin(username)
    local requested = tostring(username or "")
    if requested == "" or string.sub(requested, 1, 9) == "redacted_" then
        return nil
    end
    if type(SMBManagerServerPlayerHistory) ~= "table"
        or type(SMBManagerServerPlayerHistory.smbModerationLoginRef) ~= "function" then
        return nil
    end
    local okRef, reference = pcall(SMBManagerServerPlayerHistory.smbModerationLoginRef, requested)
    return okRef and reference or nil
end

local function smbModerationQuality(actor, target)
    if actor and target and actor.accountStrength == "steam" and target.accountStrength == "steam" then
        return "strong"
    end
    if actor or target then
        return "partial"
    end
    return "unresolved"
end

local function smbModerationSplitDetail(detail)
    local text = tostring(detail or "")
    local spaceIndex = string.find(text, " ", 1, true)
    if not spaceIndex then
        return text, ""
    end
    return string.sub(text, 1, spaceIndex - 1), string.sub(text, spaceIndex + 1)
end

local function smbModerationPayload(values)
    local actorIsConsole = values.actor == "server:console_rcon"
    local actorPlayer = actorIsConsole and nil or smbModerationPlayerByName(values.actor)
    local targetPlayer = smbModerationPlayerByName(values.target)
    local actor = smbModerationSubject(actorPlayer)
    local target = smbModerationSubject(targetPlayer)
    local targetLogin = target and target.loginRef or smbModerationCandidateLogin(values.target)
    local action = tostring(values.action or "moderation_observed")
    local isAdminCommand = action == "admin_command"
    local targetKind
    if isAdminCommand then
        targetKind = (values.target ~= nil and values.target ~= "") and "user" or ""
    else
        targetKind = string.find(action, "steam", 1, true) and "steamid" or (string.find(action, "ip", 1, true) and "ip" or "user")
    end
    local command, commandArgs
    if isAdminCommand then
        command, commandArgs = smbModerationSplitDetail(values.detail)
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        moderationSchema = SMBManagerServerModeration.SCHEMA,
        eventKind = "moderation." .. action,
        phase = tostring(values.phase or "observed"),
        authority = "vanilla.server.observer",
        authorityQuality = smbModerationQuality(actor, target),
        actorSource = actorIsConsole and "console_or_rcon" or "player",
        actorAccountRef = actor and actor.accountRef or nil,
        actorLoginRef = actor and actor.loginRef or nil,
        actorCharacterRef = actor and actor.characterRef or nil,
        actorSlotRef = actor and actor.slotRef or nil,
        actorAccountStrength = actor and actor.accountStrength or nil,
        actorGeneration = actor and actor.generation or nil,
        targetAccountRef = target and target.accountRef or nil,
        targetLoginRef = targetLogin,
        targetCharacterRef = target and target.characterRef or nil,
        targetSlotRef = target and target.slotRef or nil,
        targetAccountStrength = target and target.accountStrength or nil,
        targetGeneration = target and target.generation or nil,
        targetResolution = target and "online" or (targetLogin and "login_candidate" or "unresolved"),
        targetKind = targetKind,
        command = command,
        commandArgs = commandArgs,
        detail = tostring(values.detail or ""),
        outcome = tostring(values.outcome or "unknown"),
        outcomeQuality = values.outcome == "completed" and "readback_transition" or (values.outcome == "unknown" and "readback_unknown" or "observer_only"),
        source = tostring(values.source or "unknown"),
        observerSequence = tonumber(values.sequence) or 0,
        sensorId = "moderation.command"
    }
    return payload, actor and actor.characterRef or nil, target and target.characterRef or nil
end

local function smbModerationEmit(values)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    if values.action == "moderation_sensor_gap" then
        local payload = {
            adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
            moderationSchema = SMBManagerServerModeration.SCHEMA,
            eventKind = "moderation.sensor_gap",
            phase = "observed",
            authority = "server.moderation_observer",
            authorityQuality = "incomplete",
            droppedCount = tonumber(values.detail) or 0,
            observerSequence = tonumber(values.sequence) or 0,
            sensorId = "moderation.command"
        }
        local accepted = SMBManagerServerAudit.smbEmit("moderation", "moderation_sensor_gap", nil, payload, {
            correlationId = values.correlation or "moderation-gap",
            result = "degraded",
            reason = "observer_queue_overflow",
            sensitivity = "internal",
            retentionClass = "operational_30d"
        })
        if accepted == true then
            SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", false, "observer_gap")
        end
        return accepted == true
    end
    local payload, actorRef, targetRef = smbModerationPayload(values)
    local result = values.outcome == "completed" and "success" or (values.outcome == "unknown" and "unknown" or "observed")
    local accepted = SMBManagerServerAudit.smbEmit("moderation", values.action or "moderation_observed", actorRef, payload, {
        target = targetRef,
        correlationId = values.correlation or "moderation-observed",
        result = result,
        reason = values.outcome or "unknown",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", accepted == true, accepted and nil or "audit_rejected")
    return accepted == true
end

local function smbModerationEmitRecovery(row)
    if type(row) ~= "table" or type(SMBManagerServerAudit) ~= "table"
        or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        moderationSchema = SMBManagerServerModeration.SCHEMA,
        eventKind = "moderation." .. tostring(row.action or "unknown"),
        phase = "terminal",
        authority = "server.audit_recovery",
        authorityQuality = tostring(row.authorityQuality or "unresolved"),
        actorAccountRef = row.actorAccountRef,
        actorLoginRef = row.actorLoginRef,
        actorCharacterRef = row.actorCharacterRef,
        actorSlotRef = row.actorSlotRef,
        actorAccountStrength = row.actorAccountStrength,
        actorGeneration = row.actorGeneration,
        targetAccountRef = row.targetAccountRef,
        targetLoginRef = row.targetLoginRef,
        targetCharacterRef = row.targetCharacterRef,
        targetSlotRef = row.targetSlotRef,
        targetAccountStrength = row.targetAccountStrength,
        targetGeneration = row.targetGeneration,
        targetResolution = row.targetResolution,
        targetKind = row.targetKind,
        detail = row.detail,
        outcome = "unknown",
        outcomeQuality = "restart_recovery_unknown",
        source = "recovery",
        sourceSessionId = row.sourceSessionId,
        sensorId = "moderation.command"
    }
    local accepted = SMBManagerServerAudit.smbEmit("moderation", row.action, row.actorCharacterRef, payload, {
        target = row.targetCharacterRef,
        correlationId = row.correlation,
        result = "unknown",
        reason = "server_restart_before_terminal",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", accepted == true, accepted and nil or "recovery_audit_rejected")
    return accepted == true
end

local function smbModerationAuditDurable()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbFlush) ~= "function"
        or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return false
    end
    for _ = 1, 16 do
        local okFlush = pcall(SMBManagerServerAudit.smbFlush)
        if not okFlush then
            return false
        end
        local okStatus, status = pcall(SMBManagerServerAudit.smbStatus)
        if okStatus and type(status) == "table" and tonumber(status.queued) == 0 then
            return status.health == "healthy" and status.bridgeHealth == "healthy"
        end
    end
    return false
end

local function smbModerationCommitPending()
    local pending = SMBManagerServerModeration.state.pendingReceipt
    if type(pending) ~= "table" then
        return true
    end
    if not smbModerationAuditDurable() then
        SMBManagerServerAdminEvents.smbSetSensorState("moderation.command", true, false, "audit_flush_pending", "partial", false)
        return false
    end
    if pending.acknowledge ~= false then
        if type(smbManagerServerModerationAck) ~= "function" then
            SMBManagerServerAdminEvents.smbSetSensorState("moderation.command", true, false, "observer_ack_unavailable", "partial", false)
            return false
        end
        local okAck, acked = pcall(smbManagerServerModerationAck, pending.correlation)
        if not okAck or acked ~= true then
            SMBManagerServerAdminEvents.smbSetSensorState("moderation.command", true, false, "observer_ack_failed", "partial", false)
            return false
        end
    end
    SMBManagerServerModeration.state.pendingReceipt = nil
    if pending.recovery == true then
        SMBManagerServerModeration.state.recoveryIndex = SMBManagerServerModeration.state.recoveryIndex + 1
    end
    SMBManagerServerModeration.state.processed = SMBManagerServerModeration.state.processed + 1
    return true
end

local function smbModerationLoadRecovery()
    local state = SMBManagerServerModeration.state
    if state.recoveryLoaded then
        return state.recoverySafe
    end
    state.recoveryLoaded = true
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbRecoverModerationPending) ~= "function" then
        state.recoverySafe = false
        state.recoveryDone = true
        SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", false, "recovery_unavailable")
        return false
    end
    local okRecovery, recovery = pcall(SMBManagerServerAudit.smbRecoverModerationPending)
    if not okRecovery or type(recovery) ~= "table" or recovery.safe ~= true then
        state.recoverySafe = false
        state.recoveryDone = true
        SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", false, "recovery_incomplete")
        return false
    end
    state.recoverySafe = true
    state.recoveryRows = recovery.pending or {}
    state.recoveryIndex = 1
    state.recoveryDone = #state.recoveryRows == 0
    return true
end

local function smbModerationProcessRecovery()
    local state = SMBManagerServerModeration.state
    if not state.recoveryLoaded then
        smbModerationLoadRecovery()
    end
    if not state.recoverySafe or state.recoveryDone then
        return true
    end
    if state.pendingReceipt then
        return false
    end
    local row = state.recoveryRows[state.recoveryIndex]
    if not row then
        state.recoveryDone = true
        return true
    end
    if not smbModerationEmitRecovery(row) then
        return false
    end
    state.pendingReceipt = {correlation = row.correlation, acknowledge = false, recovery = true}
    if not smbModerationCommitPending() then
        return false
    end
    if state.recoveryIndex > #state.recoveryRows then
        state.recoveryDone = true
    end
    return true
end

local function smbModerationPollOne()
    if type(smbManagerServerModerationPoll) ~= "function" then
        return false, "observer_unavailable"
    end
    local okPoll, line = pcall(smbManagerServerModerationPoll)
    if not okPoll or type(line) ~= "string" then
        return false, "observer_poll_failed"
    end
    if line == "" then
        return false, "empty"
    end
    if string.sub(line, 1, 6) == "error:" then
        return false, "observer_inactive"
    end
    local values = smbModerationParse(line)
    if not smbModerationValidate(values) then
        SMBManagerServerAdminEvents.smbTouchSensor("moderation.command", false, "observer_event_invalid")
        return false, "observer_event_invalid"
    end
    local accepted = smbModerationEmit(values)
    if not accepted then
        return false, "audit_rejected"
    end
    SMBManagerServerModeration.state.pendingReceipt = {correlation = values.correlation}
    return smbModerationCommitPending(), "receipt_pending"
end

function SMBManagerServerModeration.smbTick()
    SMBManagerServerModeration.state.ticks = SMBManagerServerModeration.state.ticks + 1
    if type(smbManagerServerModerationPoll) ~= "function" then
        if type(SMBManagerServerAdminEvents) == "table" and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
            SMBManagerServerAdminEvents.smbSetSensorState("moderation.command", false, false, "observer_unavailable", "none", false)
        end
        return
    end
    if SMBManagerServerModeration.state.pendingReceipt and not smbModerationCommitPending() then
        return
    end
    if not SMBManagerServerModeration.state.available then
        SMBManagerServerModeration.state.available = true
        SMBManagerServerAdminEvents.smbSetSensorState("moderation.command", true, true, nil, "partial", false)
    end
    if not smbModerationProcessRecovery() then
        return
    end
    for _ = 1, SMB_MANAGER_SERVER_MODERATION_MAX_PER_TICK do
        local processed, reason = smbModerationPollOne()
        if not processed then
            if reason == "audit_rejected" or reason == "observer_ack_failed" then
                return
            end
            return
        end
    end
end

function SMBManagerServerModeration.smbOnServerStarted()
    SMBManagerServerModeration.state.recoveryLoaded = false
    SMBManagerServerModeration.state.recoverySafe = false
    SMBManagerServerModeration.state.recoveryRows = {}
    SMBManagerServerModeration.state.recoveryIndex = 1
    SMBManagerServerModeration.state.recoveryDone = false
    smbModerationLoadRecovery()
    return SMBManagerServerModeration.smbRegister()
end

function SMBManagerServerModeration.smbRegister()
    if type(isServer) ~= "function" or isServer() ~= true then
        return false
    end
    if SMBManagerServerModeration.state.registered then
        return true
    end
    if not Events or not Events.OnTick or not Events.OnTick.Add then
        return false
    end
    Events.OnTick.Add(SMBManagerServerModeration.smbTick)
    SMBManagerServerModeration.state.registered = true
    return true
end

SMBManagerServerModeration.smbRegister()
