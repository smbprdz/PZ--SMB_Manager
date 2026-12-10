--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerAdminEvents = SMBManagerServerAdminEvents or {} -- Server-only administrative event and sensor registry.
SMBManagerServerAdminEvents.ADMIN_SCHEMA = 1 -- Administrative subject envelope schema.
SMBManagerServerAdminEvents.SENSOR_SCHEMA = 1 -- Coverage sensor schema.
SMBManagerServerAdminEvents.MAX_DEDUP = 256 -- Maximum remembered material lifecycle receipts.
SMBManagerServerAdminEvents.state = SMBManagerServerAdminEvents.state or {initialized = false, sensors = {}, sensorOrder = {}, dedup = {}, dedupOrder = {}} -- In-memory coverage and dedup state.

local SMB_ADMIN_SENSOR_DEFINITIONS = { -- Administrative coverage sensors in implementation order.
    {id = "audit.ledger", authority = "server.audit", coverage = "ledger", registered = true, required = true, planned = false, quality = "complete", complete = true},
    {id = "identity.lifecycle", authority = "server.player_history", coverage = "identity_session", registered = true, required = true, planned = false, quality = "complete", complete = true},
    {id = "combat.material", authority = "vanilla_server", coverage = "pvp_damage_death", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "death.cause", authority = "vanilla_server", coverage = "death_cause_attacker_damage_type", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "access.object", authority = "vanilla_server", coverage = "doors_locks_barricades_windows_vehicles", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "guard.command", authority = "vanilla_server", coverage = "unauthorized_client_commands", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "inventory.transaction", authority = "vanilla_server", coverage = "items_moveable_drop", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "inventory.runtime", authority = "vanilla_server", coverage = "items_transfer_trade_finalization", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "moderation.command", authority = "vanilla_server", coverage = "admin_actions", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "world.build", authority = "vanilla_server", coverage = "build_target_square_sledgehammer", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "vehicle.usage", authority = "vanilla_server", coverage = "enter_exit_switch_seat", registered = false, required = false, planned = true, quality = "none", complete = false},
    {id = "territory.social", authority = "vanilla_server", coverage = "safehouse_faction_war", registered = false, required = false, planned = true, quality = "none", complete = false}
}

local function smbAdminNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value then
            return math.floor(value)
        end
    end
    SMBManagerServerAdminEvents.state.fallbackClock = (SMBManagerServerAdminEvents.state.fallbackClock or 0) + 33
    return SMBManagerServerAdminEvents.state.fallbackClock
end

local function smbAdminReason(value, fallback)
    local text = tostring(value or fallback or "unknown")
    if #text > 96 or string.match(text, "^[a-z0-9_.%-]+$") == nil then
        return fallback or "unknown"
    end
    return text
end

local function smbAdminSensorCopy(sensor)
    return {
        schema = SMBManagerServerAdminEvents.SENSOR_SCHEMA,
        sensorId = sensor.sensorId,
        authority = sensor.authority,
        coverage = sensor.coverage,
        required = sensor.required == true,
        planned = sensor.planned == true,
        quality = sensor.quality,
        complete = sensor.complete == true,
        registered = sensor.registered == true,
        healthy = sensor.healthy == true,
        gapOpen = sensor.gapOpen == true,
        lastEventAt = tonumber(sensor.lastEventAt) or 0,
        lastFailure = sensor.lastFailure,
        dropped = tonumber(sensor.dropped) or 0
    }
end

local function smbAdminValidSubject(record)
    return type(record) == "table"
        and SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct")
        and SMBManagerServerPlayerIdentity.smbValidRef(record.loginRef, "login")
        and SMBManagerServerPlayerIdentity.smbValidRef(record.worldRef, "world")
        and SMBManagerServerPlayerIdentity.smbValidRef(record.slotRef, "slot")
        and SMBManagerServerPlayerIdentity.smbValidCharacterRef(record.characterRef)
end

local function smbAdminRemember(key)
    local state = SMBManagerServerAdminEvents.state
    if state.dedup[key] then
        return false
    end
    state.dedup[key] = true
    table.insert(state.dedupOrder, key)
    while #state.dedupOrder > SMBManagerServerAdminEvents.MAX_DEDUP do
        local oldest = table.remove(state.dedupOrder, 1)
        state.dedup[oldest] = nil
    end
    return true
end

function SMBManagerServerAdminEvents.smbInitialize()
    local state = SMBManagerServerAdminEvents.state
    for index = 1, #SMB_ADMIN_SENSOR_DEFINITIONS do
        local definition = SMB_ADMIN_SENSOR_DEFINITIONS[index]
        local sensor = state.sensors[definition.id]
        if not sensor then
            sensor = {
                sensorId = definition.id,
                authority = definition.authority,
                coverage = definition.coverage,
                required = definition.required == true,
                planned = definition.planned == true,
                quality = definition.quality,
                complete = definition.complete == true,
                registered = definition.registered == true,
                healthy = false,
                gapOpen = false,
                lastEventAt = 0,
                lastFailure = definition.registered == true and "not_observed" or "not_implemented",
                dropped = 0
            }
            state.sensors[definition.id] = sensor
            table.insert(state.sensorOrder, definition.id)
        end
        sensor.authority = definition.authority
        sensor.coverage = definition.coverage
        sensor.required = definition.required == true
        sensor.planned = definition.planned == true
        if sensor.quality == nil then
            sensor.quality = definition.quality
        end
        if sensor.complete == nil then
            sensor.complete = definition.complete == true
        end
    end
    state.initialized = true
    return true
end

function SMBManagerServerAdminEvents.smbSetSensorState(sensorId, registered, healthy, reason, quality, complete)
    SMBManagerServerAdminEvents.smbInitialize()
    local sensor = SMBManagerServerAdminEvents.state.sensors[tostring(sensorId or "")]
    if not sensor then
        return false
    end
    local normalized = nil
    if quality ~= nil then
        normalized = tostring(quality)
        if normalized ~= "none" and normalized ~= "partial" and normalized ~= "complete" then
            return false
        end
    end
    sensor.registered = registered == true
    sensor.healthy = healthy == true
    if sensor.healthy then
        sensor.lastFailure = nil
    else
        sensor.lastFailure = smbAdminReason(reason, "sensor_unhealthy")
    end
    sensor.quality = normalized or sensor.quality
    if complete ~= nil then
        sensor.complete = complete == true
    end
    return true
end

function SMBManagerServerAdminEvents.smbTouchSensor(sensorId, accepted, reason)
    SMBManagerServerAdminEvents.smbInitialize()
    local sensor = SMBManagerServerAdminEvents.state.sensors[tostring(sensorId or "")]
    if not sensor then
        return false
    end
    sensor.registered = true
    if accepted == true then
        sensor.healthy = true
        sensor.lastEventAt = smbAdminNowMs()
        sensor.lastFailure = nil
        return true
    end
    sensor.healthy = false
    sensor.dropped = (tonumber(sensor.dropped) or 0) + 1
    sensor.lastFailure = smbAdminReason(reason, "event_rejected")
    return false
end

function SMBManagerServerAdminEvents.smbSetSensorGap(sensorId, open, reason)
    SMBManagerServerAdminEvents.smbInitialize()
    local sensor = SMBManagerServerAdminEvents.state.sensors[tostring(sensorId or "")]
    if not sensor then
        return false
    end
    sensor.gapOpen = open == true
    if sensor.gapOpen then
        sensor.healthy = false
        sensor.lastFailure = smbAdminReason(reason, "sensor_gap_open")
    end
    return true
end

function SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
    if not smbAdminValidSubject(record) then
        return nil, "subject_invalid"
    end
    return {
        accountRef = record.accountRef,
        loginRef = record.loginRef,
        characterRef = record.characterRef,
        slotRef = record.slotRef,
        worldRef = record.worldRef,
        accountStrength = record.accountStrength,
        generation = tonumber(record.generation) or 0
    }, nil
end

function SMBManagerServerAdminEvents.smbCurrentRecord(player)
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbCurrentRecord) ~= "function" then
        return nil, "history_unavailable"
    end
    local ok, record, reason = pcall(SMBManagerServerPlayerHistory.smbCurrentRecord, player)
    if not ok or type(record) ~= "table" then
        return nil, ok and (reason or "subject_unavailable") or "subject_read_failed"
    end
    return record, nil
end

function SMBManagerServerAdminEvents.smbObserveRecord(record, fallbackAction, fallbackReason)
    SMBManagerServerAdminEvents.smbInitialize()
    local subject, subjectReason = SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
    if not subject then
        SMBManagerServerAdminEvents.smbTouchSensor("identity.lifecycle", false, subjectReason)
        return false, subjectReason
    end
    local historyEvent = nil
    if type(SMBManagerServerPlayerHistory) == "table" and type(SMBManagerServerPlayerHistory.smbLatestEventForRecord) == "function" then
        local ok, value = pcall(SMBManagerServerPlayerHistory.smbLatestEventForRecord, record)
        if ok and type(value) == "table" then
            historyEvent = value
        end
    end
    local action = smbAdminReason(historyEvent and historyEvent.action, smbAdminReason(fallbackAction, "character_observed"))
    local reason = smbAdminReason(historyEvent and historyEvent.reason, smbAdminReason(fallbackReason, "observed"))
    local historySequence = tonumber(historyEvent and historyEvent.sequence) or tonumber(record.lastSequence) or 0
    local dedupKey = action .. "|" .. subject.characterRef .. "|" .. tostring(historySequence)
    if SMBManagerServerAdminEvents.state.dedup[dedupKey] then
        return true, "duplicate_suppressed"
    end
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("audit.ledger", false, "audit_unavailable")
        return false, "audit_unavailable"
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        eventKind = "identity.lifecycle",
        phase = "observed",
        authority = "server.player_history",
        authorityQuality = "authoritative",
        targetAccountRef = subject.accountRef,
        targetLoginRef = subject.loginRef,
        targetCharacterRef = subject.characterRef,
        targetSlotRef = subject.slotRef,
        worldRef = subject.worldRef,
        accountStrength = subject.accountStrength,
        generation = subject.generation,
        historySequence = historySequence,
        sensorId = "identity.lifecycle"
    }
    local accepted = SMBManagerServerAudit.smbEmit("administration", "admin_" .. action, nil, payload, {
        target = subject.characterRef,
        result = "observed",
        reason = reason,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    if accepted == true then
        smbAdminRemember(dedupKey)
        SMBManagerServerAdminEvents.smbTouchSensor("identity.lifecycle", true, nil)
        return true, nil
    end
    SMBManagerServerAdminEvents.smbTouchSensor("identity.lifecycle", false, "audit_rejected")
    return false, "audit_rejected"
end

function SMBManagerServerAdminEvents.smbCoverageSnapshot()
    SMBManagerServerAdminEvents.smbInitialize()
    local state = SMBManagerServerAdminEvents.state
    local auditSensor = state.sensors["audit.ledger"]
    if type(SMBManagerServerAudit) == "table" and type(SMBManagerServerAudit.smbStatus) == "function" then
        local ok, status = pcall(SMBManagerServerAudit.smbStatus)
        local healthy = ok and type(status) == "table" and status.health == "healthy" and status.bridgeHealth == "healthy"
        auditSensor.registered = true
        auditSensor.healthy = healthy
        auditSensor.lastFailure = healthy and nil or "audit_unhealthy"
    else
        auditSensor.registered = false
        auditSensor.healthy = false
        auditSensor.lastFailure = "audit_unavailable"
    end
    local sensors = {}
    local missing = 0
    local failed = 0
    local requiredCount = 0
    local plannedCount = 0
    local plannedMissing = 0
    for index = 1, #state.sensorOrder do
        local sensor = state.sensors[state.sensorOrder[index]]
        table.insert(sensors, smbAdminSensorCopy(sensor))
        if sensor.required then
            requiredCount = requiredCount + 1
        end
        if sensor.planned then
            plannedCount = plannedCount + 1
        end
        if sensor.required and not sensor.registered then
            missing = missing + 1
        elseif sensor.required and not sensor.healthy then
            failed = failed + 1
        elseif sensor.planned and sensor.complete ~= true then
            plannedMissing = plannedMissing + 1
        end
    end
    local complete = missing == 0 and failed == 0 and plannedMissing == 0
    local criticalFailed = not auditSensor.registered or not auditSensor.healthy
    local identitySensor = state.sensors["identity.lifecycle"]
    criticalFailed = criticalFailed or not identitySensor.registered or not identitySensor.healthy
    return {
        schema = SMBManagerServerAdminEvents.SENSOR_SCHEMA,
        status = criticalFailed and "failed" or (complete and "healthy" or "degraded"),
        complete = complete,
        scope = complete and "material" or "foundation",
        requiredCount = requiredCount,
        missingCount = missing,
        failedCount = failed,
        plannedCount = plannedCount,
        plannedMissingCount = plannedMissing,
        sensors = sensors
    }
end

SMBManagerServerAdminEvents.smbInitialize()
