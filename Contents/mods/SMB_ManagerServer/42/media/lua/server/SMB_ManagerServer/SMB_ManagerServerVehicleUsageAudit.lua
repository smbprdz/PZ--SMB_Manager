--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerVehicleUsageAudit = SMBManagerServerVehicleUsageAudit or {} -- Server bridge for material vehicle seat events.
SMBManagerServerVehicleUsageAudit.SCHEMA = 1 -- Vehicle usage observer wire schema.
SMBManagerServerVehicleUsageAudit.state = SMBManagerServerVehicleUsageAudit.state or {registered = false, available = false, ticks = 0, processed = 0, pendingReceipt = nil} -- Durable polling and ack state.

local SMB_MANAGER_VEHICLE_MAX_PER_TICK = 16 -- Maximum vehicle observer events drained per tick.
local SMB_MANAGER_VEHICLE_FIELD_COUNT = 24 -- Exact number of fields in the vehicle observer wire contract.
local SMB_MANAGER_VEHICLE_ACTIONS = {vehicle_enter = true, vehicle_exit = true, vehicle_switch_seat = true, vehicle_usage_gap = true} -- Allowed vehicle usage actions.
local SMB_MANAGER_VEHICLE_PHASES = {requested = true, completed = true, terminal = true, observed = true} -- Allowed vehicle usage phases.
local SMB_MANAGER_VEHICLE_BINDINGS = {connection_player = true, connection_transport = true, connection_multi_player = true, action_player_unbound = true, none = true} -- Allowed actor provenance.
local SMB_MANAGER_VEHICLE_OUTCOMES = {unknown = true, postcondition_true = true, not_applied = true, precondition_invalid = true, already_present = true, incomplete = true} -- Allowed vehicle usage outcomes.
local SMB_MANAGER_VEHICLE_QUALITIES = {server_packet = true, postcondition = true, postcondition_after_exception = true, precondition = true, incomplete = true} -- Allowed vehicle authority qualities.
local SMB_MANAGER_VEHICLE_SOURCES = {vehicle_enter_packet = true, vehicle_exit_packet = true, vehicle_switch_packet = true, observer = true} -- Allowed vehicle observer sources.
local SMB_MANAGER_VEHICLE_TARGET_STATES = {empty = true, actor = true, other = true, unresolved = true, not_observed = true} -- Allowed seat occupant observations.
local SMB_MANAGER_VEHICLE_FIELDS = {schema = true, source = true, action = true, phase = true, actor = true, actorEncoding = true, actorBinding = true, sqlId = true, vehicleId = true, scriptName = true, x = true, y = true, z = true, seatFrom = true, seatTo = true, beforeSeat = true, afterSeat = true, targetBefore = true, targetAfter = true, droppedCount = true, outcome = true, quality = true, correlation = true, sequence = true} -- Exact vehicle observer fields.

local function smbVehicleUsageParse(line)
    local values = {}
    local text = tostring(line or "")
    local offset = 1
    local count = 0
    while offset <= #text do
        local separator = string.find(text, "|", offset, true)
        local part = separator and string.sub(text, offset, separator - 1) or string.sub(text, offset)
        local equals = string.find(part, "=", 1, true)
        if equals and equals > 1 then
            local field = string.sub(part, 1, equals - 1)
            if not SMB_MANAGER_VEHICLE_FIELDS[field] or values[field] ~= nil then
                values.smbInvalid = true
            else
                values[field] = string.sub(part, equals + 1)
                count = count + 1
            end
        else
            values.smbInvalid = true
        end
        if not separator then
            break
        end
        offset = separator + 1
    end
    values.smbCount = count
    return values
end

local function smbVehicleUsageSafeText(value, maximum)
    local text = tostring(value or "")
    if #text > maximum or string.find(text, "[%c]", 1) then
        return nil
    end
    return text
end

local function smbVehicleUsageInteger(value, minimum, maximum)
    local number = tonumber(value)
    if not number or number ~= math.floor(number) or number < minimum or number > maximum then
        return nil
    end
    return number
end

local function smbVehicleUsageDecimal(value)
    if value == "" then
        return nil, true
    end
    local number = tonumber(value)
    if not number or number ~= number or number == math.huge or number == -math.huge
        or number < -10000000 or number > 10000000 then
        return nil, false
    end
    return number, true
end

local function smbVehicleUsageDecodeActor(value, encoding)
    local encoded = tostring(value or "")
    if encoding ~= "utf8_hex" or #encoded % 2 ~= 0 or #encoded > 384 then
        return nil
    end
    if encoded == "" then
        return ""
    end
    if string.match(encoded, "^[0-9A-Fa-f]+$") == nil then
        return nil
    end
    local bytes = {}
    for offset = 1, #encoded, 2 do
        table.insert(bytes, string.char(tonumber(string.sub(encoded, offset, offset + 1), 16)))
    end
    return table.concat(bytes)
end

local function smbVehicleUsageCompleted(values, seatFrom, seatTo, beforeSeat, afterSeat)
    if values.action == "vehicle_enter" then
        return seatTo >= 0 and beforeSeat ~= seatTo and afterSeat == seatTo
            and values.targetBefore == "empty" and values.targetAfter == "actor"
    end
    if values.action == "vehicle_exit" then
        return seatFrom >= 0 and beforeSeat == seatFrom and afterSeat == -1
            and values.targetBefore == "actor" and values.targetAfter ~= "actor"
    end
    return seatFrom >= 0 and seatTo >= 0 and seatFrom ~= seatTo
        and beforeSeat == seatFrom and afterSeat == seatTo
        and values.targetBefore == "empty" and values.targetAfter == "actor"
end

local function smbVehicleUsageTerminal(values, seatFrom, seatTo, beforeSeat, afterSeat)
    if values.outcome == "incomplete" then
        return values.quality == "incomplete"
    end
    if values.action == "vehicle_enter" then
        local already = seatTo >= 0 and beforeSeat == seatTo and values.targetBefore == "actor"
        if values.outcome == "already_present" then
            return already and values.quality == "precondition"
        end
        if values.outcome == "precondition_invalid" then
            return seatTo >= 0 and not already and values.targetBefore ~= "empty"
                and values.targetBefore ~= "unresolved" and values.quality == "precondition"
        end
        return values.outcome == "not_applied" and seatTo >= 0
            and values.targetBefore == "empty" and afterSeat >= -1
            and values.targetAfter ~= "unresolved" and values.quality == "postcondition"
    end
    if values.action == "vehicle_exit" then
        if values.outcome == "already_present" then
            return false
        end
        local valid = seatFrom >= 0 and beforeSeat == seatFrom and values.targetBefore == "actor"
        if values.outcome == "precondition_invalid" then
            return seatFrom >= 0 and beforeSeat >= -1 and afterSeat >= -1
                and values.targetBefore ~= "unresolved" and values.targetAfter ~= "unresolved"
                and not valid and values.quality == "precondition"
        end
        return values.outcome == "not_applied" and valid and afterSeat >= -1
            and values.targetAfter ~= "unresolved" and values.quality == "postcondition"
    end
    local already = seatFrom >= 0 and seatFrom == seatTo and beforeSeat == seatFrom
        and values.targetBefore == "actor" and values.targetAfter == "actor"
    if values.outcome == "already_present" then
        return already and values.quality == "precondition"
    end
    local valid = seatFrom >= 0 and seatTo >= 0 and beforeSeat == seatFrom
        and values.targetBefore == "empty"
    if values.outcome == "precondition_invalid" then
        return seatTo >= 0 and beforeSeat >= -1 and afterSeat >= -1
            and values.targetBefore ~= "unresolved" and values.targetAfter ~= "unresolved"
            and not already and not valid and values.quality == "precondition"
    end
    return values.outcome == "not_applied" and valid and afterSeat >= -1
        and values.targetAfter ~= "unresolved" and values.quality == "postcondition"
end

local function smbVehicleUsageSemantics(values, seatFrom, seatTo, beforeSeat, afterSeat, dropped)
    if values.action == "vehicle_usage_gap" then
        return values.source == "observer" and values.phase == "observed"
            and values.actor == "" and values.actorBinding == "none"
            and values.sqlId == "-1" and values.vehicleId == "-1" and values.scriptName == ""
            and values.x == "" and values.y == "" and values.z == ""
            and seatFrom == -2 and seatTo == -2 and beforeSeat == -2 and afterSeat == -2
            and values.targetBefore == "not_observed" and values.targetAfter == "not_observed"
            and dropped > 0 and values.outcome == "incomplete" and values.quality == "incomplete"
            and tonumber(values.sequence) == 0
    end
    if values.actor == "" or values.actorBinding == "none" or dropped ~= 0 then
        return false
    end
    local sourceMatches = values.action == "vehicle_enter" and values.source == "vehicle_enter_packet"
        or values.action == "vehicle_exit" and values.source == "vehicle_exit_packet"
        or values.action == "vehicle_switch_seat" and values.source == "vehicle_switch_packet"
    if not sourceMatches or values.scriptName == "" then
        return false
    end
    if values.action == "vehicle_enter" and seatFrom ~= beforeSeat
        or values.action == "vehicle_exit" and seatTo ~= -1 then
        return false
    end
    if values.phase == "requested" then
        return values.outcome == "unknown" and values.quality == "server_packet"
            and afterSeat == -2 and values.targetAfter == "not_observed"
    end
    local completed = smbVehicleUsageCompleted(values, seatFrom, seatTo, beforeSeat, afterSeat)
    if values.phase == "completed" then
        return completed and values.outcome == "postcondition_true"
            and (values.quality == "postcondition" or values.quality == "postcondition_after_exception")
    end
    if values.phase ~= "terminal" or completed then
        return false
    end
    return smbVehicleUsageTerminal(values, seatFrom, seatTo, beforeSeat, afterSeat)
end

local function smbVehicleUsageValidate(values)
    if type(values) ~= "table" or values.smbInvalid == true
        or values.smbCount ~= SMB_MANAGER_VEHICLE_FIELD_COUNT or values.schema ~= "1"
        or values.actorEncoding ~= "utf8_hex" or not SMB_MANAGER_VEHICLE_ACTIONS[values.action]
        or not SMB_MANAGER_VEHICLE_PHASES[values.phase] or not SMB_MANAGER_VEHICLE_BINDINGS[values.actorBinding]
        or not SMB_MANAGER_VEHICLE_OUTCOMES[values.outcome] or not SMB_MANAGER_VEHICLE_QUALITIES[values.quality]
        or not SMB_MANAGER_VEHICLE_SOURCES[values.source] or not SMB_MANAGER_VEHICLE_TARGET_STATES[values.targetBefore]
        or not SMB_MANAGER_VEHICLE_TARGET_STATES[values.targetAfter] then
        return false
    end
    local correlation = smbVehicleUsageSafeText(values.correlation, 96)
    local actorWire = smbVehicleUsageSafeText(values.actor, 384)
    local decodedActor = actorWire and smbVehicleUsageDecodeActor(actorWire, values.actorEncoding) or nil
    local actor = decodedActor ~= nil and smbVehicleUsageSafeText(decodedActor, 128) or nil
    local scriptName = smbVehicleUsageSafeText(values.scriptName, 192)
    local sqlId = smbVehicleUsageInteger(values.sqlId, -1, 2147483647)
    local vehicleId = smbVehicleUsageInteger(values.vehicleId, -1, 32767)
    local seatFrom = smbVehicleUsageInteger(values.seatFrom, -2, 63)
    local seatTo = smbVehicleUsageInteger(values.seatTo, -2, 63)
    local beforeSeat = smbVehicleUsageInteger(values.beforeSeat, -2, 63)
    local afterSeat = smbVehicleUsageInteger(values.afterSeat, -2, 63)
    local dropped = smbVehicleUsageInteger(values.droppedCount, 0, 1000000)
    local sequence = smbVehicleUsageInteger(values.sequence, 0, 9007199254740991)
    local x, xValid = smbVehicleUsageDecimal(values.x)
    local y, yValid = smbVehicleUsageDecimal(values.y)
    local z, zValid = smbVehicleUsageDecimal(values.z)
    if not correlation or string.match(correlation, "^[a-z0-9_%-]+$") == nil or not actor or not scriptName
        or not sqlId or not vehicleId or not seatFrom or not seatTo or not beforeSeat or not afterSeat
        or not dropped or not sequence or not xValid or not yValid or not zValid then
        return false
    end
    local semantic = (sequence > 0 or values.action == "vehicle_usage_gap")
        and smbVehicleUsageSemantics(values, seatFrom, seatTo, beforeSeat, afterSeat, dropped)
    if semantic then
        values.smbActor = actor
        values.smbX = x
        values.smbY = y
        values.smbZ = z
    end
    return semantic
end

local function smbVehicleUsageReadSize(players)
    return players:size()
end

local function smbVehicleUsageReadPlayer(players, index)
    return players:get(index)
end

local function smbVehicleUsageReadName(player)
    return player:getUsername()
end

local function smbVehicleUsagePlayerByName(username)
    local requested = tostring(username or "")
    if requested == "" or requested == "unknown_actor" then
        return nil
    end
    local players = type(getOnlinePlayers) == "function" and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return nil
    end
    local okSize, size = pcall(smbVehicleUsageReadSize, players)
    size = tonumber(okSize and size or nil) or 0
    size = math.min(128, size)
    for index = 0, size - 1 do
        local okPlayer, player = pcall(smbVehicleUsageReadPlayer, players, index)
        if okPlayer and player and player.getUsername then
            local okName, name = pcall(smbVehicleUsageReadName, player)
            if okName and tostring(name or "") == requested then
                return player
            end
        end
    end
    return nil
end

local function smbVehicleUsageSubject(player)
    if not player or type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function"
        or type(SMBManagerServerAdminEvents.smbSubjectFromRecord) ~= "function" then
        return nil
    end
    local okRecord, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if not okRecord or type(record) ~= "table" then
        return nil
    end
    local okSubject, subject = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
    return okSubject and type(subject) == "table" and subject or nil
end

local function smbVehicleUsageLoginRef(username)
    local requested = tostring(username or "")
    if requested == "" or requested == "unknown_actor" then
        return nil
    end
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbModerationLoginRef) ~= "function" then
        return nil
    end
    local ok, reference = pcall(SMBManagerServerPlayerHistory.smbModerationLoginRef, requested)
    return ok and reference or nil
end

local function smbVehicleUsageAsset(values)
    local sqlId = tonumber(values.sqlId)
    if not sqlId or sqlId <= 0 or type(SMBManagerServer) ~= "table"
        or type(SMBManagerServer.smbClaimsVehicleCandidate) ~= "function"
        or type(SMBManagerServerPlayerHistory) ~= "table"
        or type(SMBManagerServerPlayerHistory.smbAssetRef) ~= "function" then
        return nil, "runtime_only"
    end
    local worldName = "unknown"
    if type(getCurrentSaveName) == "function" then
        local okWorld, value = pcall(getCurrentSaveName)
        if okWorld and type(value) == "string" and value ~= "" then
            worldName = value
        end
    end
    local input = {worldName = worldName, sqlId = sqlId, script = values.scriptName, x = values.smbX, y = values.smbY, z = values.smbZ}
    local vehicleId = tonumber(values.vehicleId)
    if vehicleId and vehicleId >= 0 then
        input.vehicleId = vehicleId
    end
    local okCandidate, candidate = pcall(SMBManagerServer.smbClaimsVehicleCandidate, input)
    if not okCandidate or type(candidate) ~= "table" or candidate.ok ~= true or type(candidate.key) ~= "string" then
        return nil, "runtime_only"
    end
    local okReference, reference = pcall(SMBManagerServerPlayerHistory.smbAssetRef, "vehicle", candidate.key)
    if not okReference or not SMBManagerServerPlayerIdentity.smbValidRef(reference, "asset") then
        return nil, "runtime_only"
    end
    return reference, "persistent_sqlid_candidate"
end

local function smbVehicleUsagePayload(values)
    local actor = tostring(values.smbActor or "")
    local exact = values.actorBinding == "connection_player"
    local player = exact and smbVehicleUsagePlayerByName(actor) or nil
    local subject = smbVehicleUsageSubject(player)
    local loginRef = subject and subject.loginRef or smbVehicleUsageLoginRef(actor)
    local assetRef, assetIdentity = smbVehicleUsageAsset(values)
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        vehicleUsageSchema = SMBManagerServerVehicleUsageAudit.SCHEMA,
        eventKind = "vehicle.usage",
        phase = values.phase,
        authority = "vanilla.server.observer",
        authorityQuality = values.quality,
        actorAccountRef = subject and subject.accountRef or nil,
        actorLoginRef = loginRef,
        actorCharacterRef = subject and subject.characterRef or nil,
        actorSlotRef = subject and subject.slotRef or nil,
        actorAccountStrength = subject and subject.accountStrength or nil,
        actorGeneration = subject and subject.generation or nil,
        identityQuality = exact and subject and subject.accountStrength == "steam" and "strong" or (subject or loginRef) and "partial" or "unresolved",
        actorBinding = values.actorBinding,
        vehicleAction = values.action,
        assetKind = "vehicle",
        assetRef = assetRef,
        assetIdentity = assetIdentity,
        vehicleScript = values.scriptName ~= "" and values.scriptName or nil,
        position = values.smbX and values.smbY and values.smbZ and {x = values.smbX, y = values.smbY, z = values.smbZ} or nil,
        positionQuality = values.smbX and values.smbY and values.smbZ and "server_vehicle_snapshot" or "unavailable",
        seatFrom = tonumber(values.seatFrom),
        seatTo = tonumber(values.seatTo),
        beforeSeat = tonumber(values.beforeSeat),
        afterSeat = tonumber(values.afterSeat),
        targetBefore = values.targetBefore,
        targetAfter = values.targetAfter,
        outcome = values.outcome,
        outcomeQuality = values.quality,
        coverage = "enter_exit_switch_seat",
        source = values.source,
        observerSequence = tonumber(values.sequence) or 0,
        sensorId = "vehicle.usage"
    }
    return payload, subject and subject.characterRef or nil
end

local function smbVehicleUsageEmit(values)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    if values.action == "vehicle_usage_gap" then
        local payload = {adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA, vehicleUsageSchema = SMBManagerServerVehicleUsageAudit.SCHEMA, eventKind = "vehicle.sensor_gap", phase = "observed", authority = "server.vehicle_observer", authorityQuality = "incomplete", droppedCount = tonumber(values.droppedCount) or 0, sensorId = "vehicle.usage"}
        return SMBManagerServerAudit.smbEmit("vehicle", "vehicle_usage_gap", nil, payload, {correlationId = values.correlation, result = "degraded", reason = "observer_event_loss", sensitivity = "internal", retentionClass = "operational_30d"}) == true
    end
    local payload, actorRef = smbVehicleUsagePayload(values)
    local result = "observed"
    if values.phase == "completed" then
        result = "success"
    elseif values.outcome == "not_applied" or values.outcome == "precondition_invalid" then
        result = "failed"
    elseif values.outcome == "already_present" then
        result = "observed"
    elseif values.outcome == "incomplete" then
        result = "degraded"
    elseif values.phase == "terminal" then
        result = "unknown"
    end
    local accepted = SMBManagerServerAudit.smbEmit("vehicle", values.action .. "_" .. values.phase, actorRef, payload, {target = payload.assetRef, correlationId = values.correlation, result = result, reason = values.outcome, sensitivity = "internal", retentionClass = "operational_30d"})
    if accepted ~= true then
        SMBManagerServerAdminEvents.smbTouchSensor("vehicle.usage", false, "audit_rejected")
    end
    return accepted == true
end

local function smbVehicleUsageDurable()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbFlush) ~= "function" or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return false
    end
    for _ = 1, 16 do
        if not pcall(SMBManagerServerAudit.smbFlush) then
            return false
        end
        local ok, status = pcall(SMBManagerServerAudit.smbStatus)
        if ok and type(status) == "table" and tonumber(status.queued) == 0 then
            return status.health == "healthy" and status.bridgeHealth == "healthy"
        end
    end
    return false
end

local function smbVehicleUsageCommitPending()
    local pending = SMBManagerServerVehicleUsageAudit.state.pendingReceipt
    if type(pending) ~= "table" then
        return true
    end
    if not smbVehicleUsageDurable() then
        SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", true, false, "audit_flush_pending", "partial", false)
        return false
    end
    if type(smbManagerServerVehicleUsageAck) ~= "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", true, false, "observer_ack_unavailable", "partial", false)
        return false
    end
    local ok, acked = pcall(smbManagerServerVehicleUsageAck, pending.correlation)
    if not ok or acked ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", true, false, "observer_ack_failed", "partial", false)
        return false
    end
    if pending.gap == true then
        SMBManagerServerAdminEvents.smbSetSensorGap("vehicle.usage", true, "observer_gap")
    else
        SMBManagerServerAdminEvents.smbTouchSensor("vehicle.usage", true, nil)
        SMBManagerServerAdminEvents.smbSetSensorGap("vehicle.usage", false, nil)
    end
    SMBManagerServerVehicleUsageAudit.state.pendingReceipt = nil
    SMBManagerServerVehicleUsageAudit.state.processed = SMBManagerServerVehicleUsageAudit.state.processed + 1
    return true
end

local function smbVehicleUsagePollOne()
    if type(smbManagerServerVehicleUsagePoll) ~= "function" then
        return false, "observer_unavailable"
    end
    local ok, line = pcall(smbManagerServerVehicleUsagePoll)
    if not ok or type(line) ~= "string" then
        return false, "observer_poll_failed"
    end
    if line == "" then
        return false, "empty"
    end
    if string.sub(line, 1, 6) == "error:" then
        return false, "observer_inactive"
    end
    local values = smbVehicleUsageParse(line)
    if not smbVehicleUsageValidate(values) then
        SMBManagerServerAdminEvents.smbTouchSensor("vehicle.usage", false, "observer_event_invalid")
        return false, "observer_event_invalid"
    end
    if not smbVehicleUsageEmit(values) then
        return false, "audit_rejected"
    end
    SMBManagerServerVehicleUsageAudit.state.pendingReceipt = {correlation = values.correlation, gap = values.action == "vehicle_usage_gap"}
    return smbVehicleUsageCommitPending(), "receipt_pending"
end

local function smbVehicleUsageReady()
    if type(smbManagerServerVehicleUsageStatus) ~= "function" then
        return false
    end
    local ok, status = pcall(smbManagerServerVehicleUsageStatus)
    return ok and type(status) == "string" and string.sub(status, 1, 8) == "ready=1|"
end

function SMBManagerServerVehicleUsageAudit.smbTick()
    local state = SMBManagerServerVehicleUsageAudit.state
    state.ticks = state.ticks + 1
    if type(smbManagerServerVehicleUsagePoll) ~= "function" or not smbVehicleUsageReady() then
        state.available = false
        SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", false, false, "observer_unavailable", "none", false)
        return
    end
    if state.pendingReceipt and not smbVehicleUsageCommitPending() then
        return
    end
    if not state.available then
        state.available = true
        SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", true, true, nil, "partial", false)
    end
    for _ = 1, SMB_MANAGER_VEHICLE_MAX_PER_TICK do
        local processed, reason = smbVehicleUsagePollOne()
        if not processed then
            if reason ~= "empty" then
                state.available = false
                SMBManagerServerAdminEvents.smbSetSensorState("vehicle.usage", true, false, reason, "partial", false)
            end
            return
        end
    end
end

function SMBManagerServerVehicleUsageAudit.smbRegister()
    if type(isServer) ~= "function" or isServer() ~= true or SMBManagerServerVehicleUsageAudit.state.registered then
        return SMBManagerServerVehicleUsageAudit.state.registered == true
    end
    if not Events or not Events.OnTick or not Events.OnTick.Add then
        return false
    end
    Events.OnTick.Add(SMBManagerServerVehicleUsageAudit.smbTick)
    SMBManagerServerVehicleUsageAudit.state.registered = true
    return true
end

SMBManagerServerVehicleUsageAudit.smbRegister()
