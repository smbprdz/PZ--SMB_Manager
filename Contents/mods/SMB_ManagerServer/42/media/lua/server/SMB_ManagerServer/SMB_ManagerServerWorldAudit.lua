--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerWorldAudit = SMBManagerServerWorldAudit or {} -- Server bridge for material construction and sledgehammer events.
SMBManagerServerWorldAudit.SCHEMA = 1 -- World observer wire schema.
SMBManagerServerWorldAudit.state = SMBManagerServerWorldAudit.state or {registered = false, available = false, ticks = 0, processed = 0, pendingReceipt = nil, outOfScope = 0, skippedRequested = 0, memberBuildSkipped = 0} -- Durable polling, ack and base-scope state.

local SMB_MANAGER_WORLD_MAX_PER_TICK = 16 -- Maximum world observer events drained per tick.
local SMB_MANAGER_WORLD_FIELD_COUNT = 21 -- Exact number of fields in the world observer wire contract.
local SMB_MANAGER_WORLD_ACTIONS = {build_action = true, build_object_added = true, sledgehammer_destroy = true, world_build_gap = true} -- Allowed world actions.
local SMB_MANAGER_WORLD_PHASES = {requested = true, accepted = true, completed = true, terminal = true, observed = true} -- Allowed world phases.
local SMB_MANAGER_WORLD_BINDINGS = {connection_player = true, connection_single_player = true, connection_transport = true, connection_multi_player = true, action_player_unbound = true, none = true} -- Allowed actor provenance.
local SMB_MANAGER_WORLD_BUILD_BINDINGS = {connection_player = true, connection_transport = true, connection_multi_player = true, action_player_unbound = true} -- Actor provenance emitted by build paths.
local SMB_MANAGER_WORLD_SLEDGE_BINDINGS = {connection_single_player = true, connection_transport = true, connection_multi_player = true} -- Actor provenance emitted by sledgehammer paths.
local SMB_MANAGER_WORLD_OUTCOMES = {unknown = true, queue_accepted = true, rejected = true, postcondition_true = true, not_applied = true, postcondition_ambiguous = true, incomplete = true} -- Allowed world outcomes.
local SMB_MANAGER_WORLD_QUALITIES = {server_packet = true, server_state = true, postcondition = true, postcondition_target_square = true, postcondition_ambiguous = true, incomplete = true} -- Allowed world authority qualities.
local SMB_MANAGER_WORLD_SOURCES = {build_packet = true, build_action = true, sledgehammer_packet = true, observer = true} -- Allowed world observer sources.
local SMB_MANAGER_WORLD_FIELDS = {schema = true, source = true, action = true, phase = true, actor = true, actorEncoding = true, actorBinding = true, x = true, y = true, z = true, objectType = true, spriteName = true, objectClass = true, actualSprite = true, objectIndex = true, addedCount = true, removedCount = true, outcome = true, quality = true, correlation = true, sequence = true} -- Exact world observer fields.
local SMB_MANAGER_WORLD_INDEX_MAX = 8192 -- Declared ceiling for the in-memory build index; oldest squares are evicted first.
local SMB_MANAGER_WORLD_INDEX_RADIUS = 32 -- Maximum radius one area read may cover.
local SMB_MANAGER_WORLD_INDEX_LIMIT = 96 -- Maximum records returned by one area read.
local SMB_WORLD_NO_BASE = {inSafehouse = false} -- Shared read-only result when a square resolves to no tracked base.
local worldIndex, worldIndexKeys, worldIndexHead, worldIndexTail, worldIndexCount, worldIndexEvicted, worldIndexSince = {}, {}, 1, 0, 0, 0, nil -- Session-scoped build index; never persisted, never read from disk.

local function smbWorldParse(line)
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
            if not SMB_MANAGER_WORLD_FIELDS[field] or values[field] ~= nil then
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

local function smbWorldSafeText(value, maximum)
    local text = tostring(value or "")
    if #text > maximum or string.find(text, "[%c]", 1) then
        return nil
    end
    return text
end

local function smbWorldDecodeActor(value, encoding)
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

local function smbWorldInteger(value, minimum, maximum)
    local number = tonumber(value)
    if not number or number ~= math.floor(number) or number < minimum or number > maximum then
        return nil
    end
    return number
end

local function smbWorldSemantics(values, objectIndex, added, removed)
    if values.action == "world_build_gap" then
        return values.source == "observer" and values.phase == "observed"
            and values.actor == "" and values.actorBinding == "none"
            and values.outcome == "incomplete" and values.quality == "incomplete"
            and values.x == "0" and values.y == "0" and values.z == "0"
            and values.objectType == "" and values.spriteName == ""
            and values.objectClass == ""
            and values.actualSprite == "" and objectIndex == -1
            and added == 0 and removed > 0 and tonumber(values.sequence) == 0
    end
    if values.actor == "" or values.actorBinding == "none" then
        return false
    end
    if values.source == "build_packet" and values.action == "build_action" then
        if not SMB_MANAGER_WORLD_BUILD_BINDINGS[values.actorBinding]
            or values.objectType == "" or values.spriteName == "" or objectIndex ~= -1
            or added ~= 0 or removed ~= 0 or values.objectClass ~= "" or values.actualSprite ~= "" then
            return false
        end
        if values.phase == "requested" then
            return values.outcome == "unknown" and values.quality == "server_packet"
        end
        if values.phase == "accepted" then
            return values.outcome == "queue_accepted" and values.quality == "server_state"
        end
        return values.phase == "terminal"
            and (values.outcome == "rejected" and values.quality == "server_state"
                or values.outcome == "incomplete" and values.quality == "incomplete")
    end
    if values.source == "build_action" then
        if not SMB_MANAGER_WORLD_BUILD_BINDINGS[values.actorBinding]
            or values.objectType == "" or values.spriteName == "" then
            return false
        end
        if values.action == "build_object_added" then
            return values.phase == "completed" and values.outcome == "postcondition_true"
                and values.quality == "postcondition_target_square" and added == 1 and removed == 0
                and values.objectClass ~= "" and values.actualSprite ~= ""
        end
        if values.action ~= "build_action" or objectIndex ~= -1
            or values.objectClass ~= "" or values.actualSprite ~= "" then
            return false
        end
        if values.phase == "completed" then
            return values.outcome == "postcondition_true" and values.quality == "postcondition_target_square" and added > 0
        end
        return values.phase == "terminal"
            and (values.outcome == "not_applied" and values.quality == "postcondition_target_square" and added == 0 and removed == 0
                or values.outcome == "postcondition_ambiguous" and values.quality == "postcondition_ambiguous" and added == 0 and removed > 0
                or values.outcome == "incomplete" and values.quality == "incomplete")
    end
    if values.source ~= "sledgehammer_packet" or values.action ~= "sledgehammer_destroy"
        or not SMB_MANAGER_WORLD_SLEDGE_BINDINGS[values.actorBinding]
        or values.objectType == "" or values.objectClass ~= values.objectType
        or values.spriteName == "" or values.actualSprite ~= values.spriteName or added ~= 0 then
        return false
    end
    if values.phase == "requested" then
        return values.outcome == "unknown" and values.quality == "server_packet" and removed == 0
    end
    if values.phase == "completed" then
        return values.outcome == "postcondition_true" and values.quality == "postcondition"
            and objectIndex >= 0 and removed == 1
    end
    return values.phase == "terminal"
        and (values.outcome == "not_applied" and values.quality == "postcondition"
                and objectIndex >= 0 and removed == 0
            or values.outcome == "incomplete" and values.quality == "incomplete")
end

local function smbWorldValidate(values)
    if type(values) ~= "table" or values.smbInvalid == true
        or values.smbCount ~= SMB_MANAGER_WORLD_FIELD_COUNT or values.schema ~= "1"
        or values.actorEncoding ~= "utf8_hex"
        or not SMB_MANAGER_WORLD_ACTIONS[values.action] or not SMB_MANAGER_WORLD_PHASES[values.phase]
        or not SMB_MANAGER_WORLD_BINDINGS[values.actorBinding] or not SMB_MANAGER_WORLD_OUTCOMES[values.outcome]
        or not SMB_MANAGER_WORLD_QUALITIES[values.quality] or not SMB_MANAGER_WORLD_SOURCES[values.source] then
        return false
    end
    local correlation = smbWorldSafeText(values.correlation, 96)
    local actorWire = smbWorldSafeText(values.actor, 384)
    local decodedActor = actorWire and smbWorldDecodeActor(actorWire, values.actorEncoding) or nil
    local actor = decodedActor ~= nil and smbWorldSafeText(decodedActor, 128) or nil
    local objectType = smbWorldSafeText(values.objectType, 192)
    local spriteName = smbWorldSafeText(values.spriteName, 192)
    local objectClass = smbWorldSafeText(values.objectClass, 96)
    local actualSprite = smbWorldSafeText(values.actualSprite, 192)
    local x = smbWorldInteger(values.x, -10000000, 10000000)
    local y = smbWorldInteger(values.y, -10000000, 10000000)
    local z = smbWorldInteger(values.z, -32, 64)
    local objectIndex = smbWorldInteger(values.objectIndex, -1, 32767)
    local added = smbWorldInteger(values.addedCount, 0, 1000000)
    local removed = smbWorldInteger(values.removedCount, 0, 1000000)
    local sequence = smbWorldInteger(values.sequence, 0, 9007199254740991)
    if not correlation or string.match(correlation, "^[a-z0-9_%-]+$") == nil or not actor
        or not objectType or not spriteName or not objectClass or not actualSprite
        or not x or not y or not z or not objectIndex or not added or not removed or not sequence then
        return false
    end
    local semantic = (sequence > 0 or values.action == "world_build_gap")
        and smbWorldSemantics(values, objectIndex, added, removed)
    if semantic then
        values.smbActor = actor
    end
    return semantic
end

local function smbWorldReadSize(players)
    return players:size()
end

local function smbWorldReadPlayer(players, index)
    return players:get(index)
end

local function smbWorldReadName(player)
    return player:getUsername()
end

local function smbWorldPlayerByName(username)
    local requested = tostring(username or "")
    if requested == "" or requested == "unknown_actor" then
        return nil
    end
    local players = type(getOnlinePlayers) == "function" and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return nil
    end
    local okSize, size = pcall(smbWorldReadSize, players)
    size = tonumber(okSize and size or nil) or 0
    size = math.min(128, size)
    for index = 0, size - 1 do
        local okPlayer, player = pcall(smbWorldReadPlayer, players, index)
        if okPlayer and player and player.getUsername then
            local okName, name = pcall(smbWorldReadName, player)
            if okName and tostring(name or "") == requested then
                return player
            end
        end
    end
    return nil
end

local function smbWorldResolvePlayer(values)
    local exact = values.actorBinding == "connection_player" or values.actorBinding == "connection_single_player"
    if not exact then
        return nil
    end
    return smbWorldPlayerByName(tostring(values.smbActor or ""))
end

local function smbWorldBaseAt(values, player)
    if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbBaseAt) ~= "function" then
        return SMB_WORLD_NO_BASE
    end
    local ok, base = pcall(SMBManagerServerAccessAudit.smbBaseAt, tonumber(values.x), tonumber(values.y), tonumber(values.z), player)
    if not ok or type(base) ~= "table" then
        return SMB_WORLD_NO_BASE
    end
    return base
end

local function smbWorldOwnerRef(base)
    if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbBaseOwnerRef) ~= "function" then
        return nil
    end
    local ok, reference = pcall(SMBManagerServerAccessAudit.smbBaseOwnerRef, base)
    return ok and reference or nil
end

local function smbWorldSubject(player)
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

local function smbWorldLoginRef(username)
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbModerationLoginRef) ~= "function" then
        return nil
    end
    local ok, reference = pcall(SMBManagerServerPlayerHistory.smbModerationLoginRef, tostring(username or ""))
    return ok and reference or nil
end

local function smbWorldPayload(values, player)
    local exact = values.actorBinding == "connection_player" or values.actorBinding == "connection_single_player"
    local actor = tostring(values.smbActor or "")
    local subject = smbWorldSubject(player)
    local loginRef = subject and subject.loginRef or smbWorldLoginRef(actor)
    local objectIndex = tonumber(values.objectIndex)
    if not objectIndex or objectIndex < 0 then
        objectIndex = nil
    end
    local objectTypeQuality = "requested_packet"
    local positionQuality = "requested_packet"
    if values.source == "build_action" then
        objectTypeQuality = "requested_build_action"
        positionQuality = values.quality == "incomplete" and "unresolved" or "server_target_square"
    elseif values.source == "sledgehammer_packet" then
        objectTypeQuality = "observed_precondition"
        positionQuality = values.phase == "requested" and "packet_locator"
            or values.quality == "incomplete" and "unresolved" or "server_target_square"
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        worldBuildSchema = SMBManagerServerWorldAudit.SCHEMA,
        eventKind = values.action == "sledgehammer_destroy" and "world.destroy" or "world.build",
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
        worldAction = values.action,
        objectType = values.objectType ~= "" and values.objectType or nil,
        objectTypeQuality = objectTypeQuality,
        requestedSprite = values.spriteName ~= "" and values.spriteName or nil,
        objectClass = values.objectClass ~= "" and values.objectClass or nil,
        actualSprite = values.actualSprite ~= "" and values.actualSprite or nil,
        runtimeObjectIndex = objectIndex,
        objectIdentity = "runtime_or_position_only",
        position = {x = tonumber(values.x), y = tonumber(values.y), z = tonumber(values.z)},
        positionQuality = positionQuality,
        addedCount = tonumber(values.addedCount) or 0,
        removedCount = tonumber(values.removedCount) or 0,
        coverage = values.source == "sledgehammer_packet" and "sledgehammer_packet" or "target_square_only",
        outcome = values.outcome,
        outcomeQuality = values.quality,
        source = values.source,
        observerSequence = tonumber(values.sequence) or 0,
        sensorId = "world.build"
    }
    return payload, subject and subject.characterRef or nil
end

local function smbWorldIndexKey(x, y, z)
    return tostring(tonumber(x)) .. ":" .. tostring(tonumber(y)) .. ":" .. tostring(tonumber(z))
end

local function smbWorldIndexRecord(values)
    if values.phase ~= "completed" then
        return
    end
    if values.action ~= "build_action" and values.action ~= "build_object_added" then
        return
    end
    if (tonumber(values.addedCount) or 0) <= 0 then
        return
    end
    local now = nil
    local ok, value = pcall(getTimestampMs)
    if ok and type(value) == "number" and value == value and value >= 0 then
        now = value
    end
    if worldIndexSince == nil then
        worldIndexSince = now
    end
    local key = smbWorldIndexKey(values.x, values.y, values.z)
    if worldIndex[key] == nil then
        worldIndexTail = worldIndexTail + 1
        worldIndexKeys[worldIndexTail] = key
        worldIndexCount = worldIndexCount + 1
    end
    worldIndex[key] = {x = tonumber(values.x), y = tonumber(values.y), z = tonumber(values.z), objectType = values.objectType,
        actor = values.smbActor, actorBinding = values.actorBinding, timestampMs = now, sequence = tonumber(values.sequence)}
    while worldIndexCount > SMB_MANAGER_WORLD_INDEX_MAX and worldIndexHead <= worldIndexTail do
        local oldest = worldIndexKeys[worldIndexHead]
        worldIndexKeys[worldIndexHead] = nil
        worldIndexHead = worldIndexHead + 1
        if oldest ~= nil and worldIndex[oldest] ~= nil then
            worldIndex[oldest] = nil
            worldIndexCount = worldIndexCount - 1
            worldIndexEvicted = worldIndexEvicted + 1
        end
    end
end

local function smbWorldAckDirect(correlation)
    if type(smbManagerServerWorldAck) ~= "function" then
        return false
    end
    local ok, acked = pcall(smbManagerServerWorldAck, correlation)
    return ok and acked == true
end

local function smbWorldDirectAck(correlation, counterName)
    local state = SMBManagerServerWorldAudit.state
    state[counterName] = (state[counterName] or 0) + 1
    if smbWorldAckDirect(correlation) then
        state.processed = state.processed + 1
        SMBManagerServerAdminEvents.smbTouchSensor("world.build", true, nil)
        SMBManagerServerAdminEvents.smbSetSensorGap("world.build", false, nil)
        return true, false
    end
    SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, false, "observer_ack_failed", "partial", false)
    return false, false
end

local function smbWorldEmit(values)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false, false
    end
    if values.action == "world_build_gap" then
        local payload = {adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA, worldBuildSchema = SMBManagerServerWorldAudit.SCHEMA, eventKind = "world.sensor_gap", phase = "observed", authority = "server.world_observer", authorityQuality = "incomplete", droppedCount = tonumber(values.removedCount) or 0, sensorId = "world.build"}
        local accepted = SMBManagerServerAudit.smbEmit("world", "world_build_gap", nil, payload, {correlationId = values.correlation, result = "degraded", reason = "observer_event_loss", sensitivity = "internal", retentionClass = "operational_30d"})
        if accepted == true then
            SMBManagerServerAdminEvents.smbSetSensorGap("world.build", true, "observer_gap")
        end
        return accepted == true, true
    end
    if values.phase == "requested" then
        return smbWorldDirectAck(values.correlation, "skippedRequested")
    end
    smbWorldIndexRecord(values)
    local player = smbWorldResolvePlayer(values)
    local base = smbWorldBaseAt(values, player)
    if base.inSafehouse ~= true then
        return smbWorldDirectAck(values.correlation, "outOfScope")
    end
    if values.action ~= "sledgehammer_destroy" and base.actorAllowed == true then
        return smbWorldDirectAck(values.correlation, "memberBuildSkipped")
    end
    local payload, actorRef = smbWorldPayload(values, player)
    payload.inSafehouse = true
    payload.actorAllowed = base.actorAllowed
    payload.targetAccountRef = smbWorldOwnerRef(base)
    local result = "observed"
    if values.phase == "completed" then
        result = "success"
    elseif values.outcome == "rejected" or values.outcome == "not_applied" then
        result = "failed"
    elseif values.outcome == "incomplete" then
        result = "degraded"
    elseif values.phase == "terminal" then
        result = "unknown"
    end
    local accepted = SMBManagerServerAudit.smbEmit("world", values.action .. "_" .. values.phase, actorRef, payload, {correlationId = values.correlation, result = result, reason = values.outcome, sensitivity = "internal", retentionClass = "operational_30d", target = payload.targetAccountRef})
    if accepted ~= true then
        SMBManagerServerAdminEvents.smbTouchSensor("world.build", false, "audit_rejected")
        return false, false
    end
    return true, true
end

local function smbWorldDurable()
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

local function smbWorldCommitPending()
    local pending = SMBManagerServerWorldAudit.state.pendingReceipt
    if type(pending) ~= "table" then
        return true
    end
    if not smbWorldDurable() then
        SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, false, "audit_flush_pending", "partial", false)
        return false
    end
    if type(smbManagerServerWorldAck) ~= "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, false, "observer_ack_unavailable", "partial", false)
        return false
    end
    local ok, acked = pcall(smbManagerServerWorldAck, pending.correlation)
    if not ok or acked ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, false, "observer_ack_failed", "partial", false)
        return false
    end
    if pending.gap == true then
        SMBManagerServerAdminEvents.smbSetSensorGap("world.build", true, "observer_gap")
    else
        SMBManagerServerAdminEvents.smbTouchSensor("world.build", true, nil)
        SMBManagerServerAdminEvents.smbSetSensorGap("world.build", false, nil)
    end
    SMBManagerServerWorldAudit.state.pendingReceipt = nil
    SMBManagerServerWorldAudit.state.processed = SMBManagerServerWorldAudit.state.processed + 1
    return true
end

local function smbWorldPollOne()
    if type(smbManagerServerWorldPoll) ~= "function" then
        return false, "observer_unavailable"
    end
    local ok, line = pcall(smbManagerServerWorldPoll)
    if not ok or type(line) ~= "string" then
        return false, "observer_poll_failed"
    end
    if line == "" then
        return false, "empty"
    end
    if string.sub(line, 1, 6) == "error:" then
        return false, "observer_inactive"
    end
    local values = smbWorldParse(line)
    if not smbWorldValidate(values) then
        SMBManagerServerAdminEvents.smbTouchSensor("world.build", false, "observer_event_invalid")
        return false, "observer_event_invalid"
    end
    local accepted, ledgerWritten = smbWorldEmit(values)
    if not accepted then
        return false, "audit_rejected"
    end
    if not ledgerWritten then
        return true, "direct_ack"
    end
    SMBManagerServerWorldAudit.state.pendingReceipt = {correlation = values.correlation, gap = values.action == "world_build_gap"}
    return smbWorldCommitPending(), "receipt_pending"
end

local function smbWorldReady()
    if type(smbManagerServerWorldStatus) ~= "function" then
        return false
    end
    local ok, status = pcall(smbManagerServerWorldStatus)
    return ok and type(status) == "string" and string.sub(status, 1, 8) == "ready=1|"
end


function SMBManagerServerWorldAudit.smbArea(x, y, z, radius)
    local centreX = smbWorldInteger(x, -10000000, 10000000)
    local centreY = smbWorldInteger(y, -10000000, 10000000)
    local level = smbWorldInteger(z, -32, 64)
    local span = smbWorldInteger(radius, 0, SMB_MANAGER_WORLD_INDEX_RADIUS)
    if not centreX or not centreY or not level or not span then
        return nil, "area_request_invalid"
    end
    local records, truncated = {}, false
    for dx = -span, span do
        for dy = -span, span do
            local record = worldIndex[smbWorldIndexKey(centreX + dx, centreY + dy, level)]
            if record ~= nil then
                if #records >= SMB_MANAGER_WORLD_INDEX_LIMIT then
                    truncated = true
                    break
                end
                records[#records + 1] = record
            end
        end
        if truncated then
            break
        end
    end
    return {records = records, truncated = truncated, coverage = "session", since = worldIndexSince,
        indexed = worldIndexCount, evicted = worldIndexEvicted, capacity = SMB_MANAGER_WORLD_INDEX_MAX,
        radius = span}, nil
end

function SMBManagerServerWorldAudit.smbIndexStatus()
    return {indexed = worldIndexCount, evicted = worldIndexEvicted, since = worldIndexSince, capacity = SMB_MANAGER_WORLD_INDEX_MAX}
end

function SMBManagerServerWorldAudit.smbTick()
    local state = SMBManagerServerWorldAudit.state
    state.ticks = state.ticks + 1
    if type(smbManagerServerWorldPoll) ~= "function" or not smbWorldReady() then
        state.available = false
        SMBManagerServerAdminEvents.smbSetSensorState("world.build", false, false, "observer_unavailable", "none", false)
        return
    end
    if state.pendingReceipt and not smbWorldCommitPending() then
        return
    end
    if not state.available then
        state.available = true
        SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, true, nil, "partial", false)
    end
    for _ = 1, SMB_MANAGER_WORLD_MAX_PER_TICK do
        local processed, reason = smbWorldPollOne()
        if not processed then
            if reason ~= "empty" then
                state.available = false
                SMBManagerServerAdminEvents.smbSetSensorState("world.build", true, false, reason, "partial", false)
            end
            return
        end
    end
end

function SMBManagerServerWorldAudit.smbRegister()
    if type(isServer) ~= "function" or isServer() ~= true or SMBManagerServerWorldAudit.state.registered then
        return SMBManagerServerWorldAudit.state.registered == true
    end
    if not Events or not Events.OnTick or not Events.OnTick.Add then
        return false
    end
    Events.OnTick.Add(SMBManagerServerWorldAudit.smbTick)
    SMBManagerServerWorldAudit.state.registered = true
    return true
end

function SMBManagerServerWorldAudit.smbDestroySnapshot(action, base)
    local object = action and action.item
    local square = object and object:getSquare()
    if not square or object:getObjectIndex() < 0 then return nil end
    local record = action.character and SMBManagerServerAdminEvents.smbCurrentRecord(action.character)
    local subject = record and SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
    local sprite = object:getSprite()
    local state = SMBManagerServerWorldAudit.state
    state.destroyCounter = (state.destroyCounter or 0) + 1
    local session = SMBManagerServerAudit.smbStatus().sessionId
    return {object = object, square = square, subject = subject, base = base,
        position = {x = square:getX(), y = square:getY(), z = square:getZ()},
        index = object:getObjectIndex(), sprite = sprite and sprite:getName() or nil,
        objectClass = tostring(object:getObjectName() or "IsoObject"),
        correlation = tostring(session) .. "-destroy-action-" .. tostring(state.destroyCounter)}
end

function SMBManagerServerWorldAudit.smbDestroyRecord(snapshot, phase, result, outcome, removed)
    if not snapshot then return false end
    local subject = snapshot.subject
    local targetAccountRef = smbWorldOwnerRef(snapshot.base)
    return SMBManagerServerAudit.smbEmit("world", "sledgehammer_destroy_" .. phase,
        subject and subject.characterRef, {
            adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
            worldBuildSchema = SMBManagerServerWorldAudit.SCHEMA,
            eventKind = "world.destroy", phase = phase,
            authority = "vanilla.server.timed_action", authorityQuality = "server_postcondition",
            actorAccountRef = subject and subject.accountRef,
            actorLoginRef = subject and subject.loginRef,
            actorCharacterRef = subject and subject.characterRef,
            actorSlotRef = subject and subject.slotRef,
            actorAccountStrength = subject and subject.accountStrength,
            actorGeneration = subject and subject.generation,
            identityQuality = subject and "resolved" or "unresolved",
            actorBinding = "server_action_character",
            worldAction = "sledgehammer_destroy", objectType = snapshot.objectClass,
            objectClass = snapshot.objectClass, actualSprite = snapshot.sprite,
            objectTypeQuality = "observed_precondition",
            objectIdentity = "runtime_or_position_only", runtimeObjectIndex = snapshot.index,
            position = snapshot.position, positionQuality = "server_target_square",
            removedCount = removed and 1 or 0, outcome = outcome,
            outcomeQuality = "server_postcondition", coverage = "timed_action_target_object",
            source = "ISDestroyStuffAction.complete", sensorId = "world.build",
            inSafehouse = true, actorAllowed = snapshot.base.actorAllowed,
            targetAccountRef = targetAccountRef
        }, {correlationId = snapshot.correlation, result = result, reason = outcome,
            sensitivity = "internal", retentionClass = "operational_30d", target = targetAccountRef})
end

function SMBManagerServerWorldAudit.smbDestroyFinish(snapshot, callOk, returned)
    if not snapshot then return false end
    local present = snapshot.square:getObjects():contains(snapshot.object)
    local removed = not present
    local outcome = removed and "postcondition_true" or "not_applied"
    if not callOk then outcome = removed and "removed_before_exception" or "action_exception" end
    return SMBManagerServerWorldAudit.smbDestroyRecord(snapshot,
        removed and callOk and "completed" or "terminal",
        removed and callOk and "success" or "failed", outcome, removed)
end

function SMBManagerServerWorldAudit.smbDestroyComplete(action)
    local state = SMBManagerServerWorldAudit.state
    local square = nil
    local item = action and action.item
    if item ~= nil and type(item.getSquare) == "function" then
        local okSquare, value = pcall(item.getSquare, item)
        square = okSquare and value or nil
    end
    local character = action and action.character
    local okBase, base = pcall(SMBManagerServerAccessAudit.smbBaseAtSquare, square, character)
    if not okBase or type(base) ~= "table" or base.inSafehouse ~= true then
        state.outOfScope = (state.outOfScope or 0) + 1
        return state.destroyOriginal(action)
    end
    local okSnapshot, snapshot = pcall(SMBManagerServerWorldAudit.smbDestroySnapshot, action, base)
    if not okSnapshot then snapshot = nil end
    local ok, result = pcall(state.destroyOriginal, action)
    local recorded, accepted = pcall(SMBManagerServerWorldAudit.smbDestroyFinish, snapshot, ok, result)
    if not recorded or accepted ~= true then
        SMBManagerServerAdminEvents.smbSetSensorGap("world.build", true, "destroy_action_audit_unavailable")
    end
    if not ok then error(result) end
    return result
end

function SMBManagerServerWorldAudit.smbRegisterDestroyAction()
    if not isServer() or type(ISDestroyStuffAction) ~= "table" or type(ISDestroyStuffAction.complete) ~= "function" then return false end
    if ISDestroyStuffAction.complete == SMBManagerServerWorldAudit.smbDestroyComplete then return true end
    SMBManagerServerWorldAudit.state.destroyOriginal = ISDestroyStuffAction.complete
    ISDestroyStuffAction.complete = SMBManagerServerWorldAudit.smbDestroyComplete
    return true
end

SMBManagerServerWorldAudit.smbRegister()
if isServer() and Events.OnServerStarted then Events.OnServerStarted.Add(SMBManagerServerWorldAudit.smbRegisterDestroyAction) end
