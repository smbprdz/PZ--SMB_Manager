--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerDeathAudit = SMBManagerServerDeathAudit or {} -- Server-only death cause collector.
SMBManagerServerDeathAudit.SCHEMA = 1 -- Death cause event schema.
SMBManagerServerDeathAudit.IMPACT_WINDOW_MS = 10000 -- Damage this recent decides the cause.
SMBManagerServerDeathAudit.SUMMARY_WINDOW_MS = 30000 -- Damage types summarized in the event.
SMBManagerServerDeathAudit.WOUND_WINDOW_MS = 60000 -- Bleeding this recent confirms a zombie attacker.
SMBManagerServerDeathAudit.STALE_MS = 600000 -- Damage records older than this restart.
SMBManagerServerDeathAudit.MAX_PLAYERS = 128 -- Bounded tracked players.
SMBManagerServerDeathAudit.MAX_TYPES = 16 -- Bounded damage types per player.
SMBManagerServerDeathAudit.MAX_RECORDED = 256 -- Bounded remembered deaths.
SMBManagerServerDeathAudit.state = SMBManagerServerDeathAudit.state or {players = {}, playerCount = 0, recorded = {}, recordedOrder = {}, registered = false} -- In-memory damage and dedup state.

local SMB_DEATH_IMPACT_CAUSES = { -- Server damage types that decide a cause, in priority order.
    {type = "CARHITDAMAGE", cause = "vehicle_hit"},
    {type = "CARCRASHDAMAGE", cause = "vehicle_crash"},
    {type = "FALLDOWN", cause = "fall"},
    {type = "FIRE", cause = "fire"},
    {type = "POISON", cause = "poison"},
    {type = "INFECTION", cause = "infection"},
    {type = "THIRST", cause = "thirst"},
    {type = "LOWWEIGHT", cause = "starvation"},
    {type = "HUNGRY", cause = "starvation"}
}

local function smbDeathUsername(character)
    local ok, value = pcall(character.getUsername, character)
    if ok and type(value) == "string" and value ~= "" then
        return value
    end
    return nil
end

local function smbDeathSubject(player)
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbCurrentRecord) ~= "function" then
        return nil, "history_unavailable"
    end
    local ok, record, reason, source = pcall(SMBManagerServerPlayerHistory.smbCurrentRecord, player)
    if not ok or type(record) ~= "table" then
        return nil, ok and (reason or "subject_unavailable") or "subject_read_failed"
    end
    local subject, subjectReason = SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
    if not subject then
        return nil, subjectReason
    end
    return subject, source
end

local function smbDeathMarkRecorded(characterRef)
    local state = SMBManagerServerDeathAudit.state
    if state.recorded[characterRef] == nil then
        table.insert(state.recordedOrder, characterRef)
    end
    state.recorded[characterRef] = true
    while #state.recordedOrder > SMBManagerServerDeathAudit.MAX_RECORDED do
        local oldest = table.remove(state.recordedOrder, 1)
        state.recorded[oldest] = nil
    end
end

local function smbDeathBuildTypes(record, now)
    if not record then
        return {}, nil, nil
    end
    local types = {}
    local lastDamageType = nil
    local lastDamageAgoMs = nil
    for damageType, row in pairs(record.types) do
        local agoMs = now - row.lastMs
        if not lastDamageAgoMs or agoMs < lastDamageAgoMs then
            lastDamageAgoMs = agoMs
            lastDamageType = damageType
        end
        if agoMs <= SMBManagerServerDeathAudit.SUMMARY_WINDOW_MS then
            local insertAt = #types + 1
            for index = 1, #types do
                if agoMs < types[index].agoMs then
                    insertAt = index
                    break
                end
            end
            if insertAt <= 4 then
                table.insert(types, insertAt, {type = damageType, count = row.count, total = math.floor((tonumber(row.total) or 0) * 1000 + 0.5) / 1000, agoMs = agoMs})
                if #types > 4 then
                    table.remove(types, 5)
                end
            end
        end
    end
    return types, lastDamageType, lastDamageAgoMs
end

local function smbDeathImpactCause(record, now)
    if not record then
        return nil
    end
    for index = 1, #SMB_DEATH_IMPACT_CAUSES do
        local candidate = SMB_DEATH_IMPACT_CAUSES[index]
        local row = record.types[candidate.type]
        if row and now - row.lastMs <= SMBManagerServerDeathAudit.IMPACT_WINDOW_MS then
            return candidate.cause
        end
    end
    return nil
end

local function smbDeathAttackerKind(player)
    local ok, attacker = pcall(player.getAttackedBy, player)
    if not ok then
        attacker = nil
    end
    if attacker == nil then
        return "none", nil
    end
    if type(instanceof) == "function" and instanceof(attacker, "IsoZombie") then
        return "zombie", attacker
    end
    if type(instanceof) == "function" and instanceof(attacker, "IsoPlayer") then
        return "player", attacker
    end
    return "other", attacker
end

local function smbDeathPosition(player)
    local okX, x = pcall(player.getX, player)
    local okY, y = pcall(player.getY, player)
    local okZ, z = pcall(player.getZ, player)
    x = okX and tonumber(x) or nil
    y = okY and tonumber(y) or nil
    z = okZ and tonumber(z) or nil
    if not x or not y or not z then
        return nil
    end
    return {x = math.floor(x), y = math.floor(y), z = math.floor(z)}
end

local function smbDeathWorker(player, detectedBy)
    local subject, source = smbDeathSubject(player)
    if not subject then
        SMBManagerServerAdminEvents.smbTouchSensor("death.cause", false, source or "subject_unavailable")
        return
    end
    local state = SMBManagerServerDeathAudit.state
    if state.recorded[subject.characterRef] then
        return
    end
    smbDeathMarkRecorded(subject.characterRef)
    local now = getTimestampMs()
    local username = smbDeathUsername(player)
    local record = username and state.players[username] or nil
    local types, lastDamageType, lastDamageAgoMs = smbDeathBuildTypes(record, now)
    local attackerKind, attacker = smbDeathAttackerKind(player)
    local okInfected, infectedRaw = pcall(function() return player:getBodyDamage():IsInfected() end)
    local infected = okInfected and infectedRaw == true
    local combatRow = SMBManagerServerCombatAudit and SMBManagerServerCombatAudit.state and SMBManagerServerCombatAudit.state.correlations[subject.characterRef]
    local combatDeltaMs = combatRow and (now - combatRow.timestampMs) or nil
    local impactCause = smbDeathImpactCause(record, now)
    local bleedRow = record and record.types["BLEEDING"] or nil
    local bleedAgoMs = bleedRow and (now - bleedRow.lastMs) or nil
    local cause, causeQuality, killer, weapon, correlationId
    if combatRow and combatDeltaMs and combatDeltaMs >= 0 and combatDeltaMs <= SMBManagerServerCombatAudit.CORRELATION_WINDOW_MS then
        cause = "player"
        causeQuality = "pvp_correlation"
        killer = combatRow.attacker
        weapon = combatRow.weapon
        correlationId = combatRow.correlationId
    elseif impactCause then
        cause = impactCause
        causeQuality = "server_damage_type"
    elseif attackerKind == "player" then
        cause = "player"
        causeQuality = "server_attacker"
        killer = smbDeathSubject(attacker)
    elseif attackerKind == "zombie" then
        cause = "zombie"
        if bleedAgoMs and bleedAgoMs <= SMBManagerServerDeathAudit.WOUND_WINDOW_MS then
            causeQuality = "server_attacker_with_wounds"
        else
            causeQuality = "server_attacker_last_known"
        end
    elseif bleedAgoMs and bleedAgoMs <= SMBManagerServerDeathAudit.IMPACT_WINDOW_MS then
        cause = "bleeding"
        causeQuality = "server_damage_type"
    elseif infected then
        cause = "infection"
        causeQuality = "inferred_state"
    else
        cause = "unknown"
        causeQuality = "unknown"
    end
    local payload = {
        deathSchema = SMBManagerServerDeathAudit.SCHEMA,
        eventKind = "death.cause",
        sensorId = "death.cause",
        cause = cause,
        causeQuality = causeQuality,
        attackerKind = attackerKind,
        detectedBy = detectedBy,
        targetAccountRef = subject.accountRef,
        targetLoginRef = subject.loginRef,
        targetCharacterRef = subject.characterRef,
        targetSlotRef = subject.slotRef,
        lastDamageType = lastDamageType,
        lastDamageAgoMs = lastDamageAgoMs,
        damageTypes = types,
        infected = infected,
        identitySource = source
    }
    if cause == "player" and killer then
        payload.actorAccountRef = killer.accountRef
        payload.actorLoginRef = killer.loginRef
        payload.actorCharacterRef = killer.characterRef
    end
    if weapon then
        if #weapon > 128 then
            weapon = string.sub(weapon, 1, 128)
        end
        payload.weapon = weapon
    end
    local position = smbDeathPosition(player)
    if position then
        payload.position = position
    end
    local killerCharacterRef = killer and killer.characterRef or nil
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("death.cause", false, "audit_unavailable")
    else
        local accepted = SMBManagerServerAudit.smbEmit("death", "character_death", killerCharacterRef, payload, {
            target = subject.characterRef,
            result = "observed",
            reason = cause,
            correlationId = correlationId,
            sensitivity = "internal",
            retentionClass = "operational_30d"
        })
        SMBManagerServerAdminEvents.smbTouchSensor("death.cause", accepted == true, accepted and nil or "audit_rejected")
    end
    if username and state.players[username] then
        state.players[username] = nil
        state.playerCount = state.playerCount - 1
    end
end

function SMBManagerServerDeathAudit.smbOnDamage(character, damageType, damage)
    if character == nil or type(instanceof) ~= "function" or not instanceof(character, "IsoPlayer") or type(damageType) ~= "string" then
        return
    end
    local key = smbDeathUsername(character)
    if not key then
        return
    end
    local now = getTimestampMs()
    local state = SMBManagerServerDeathAudit.state
    local record = state.players[key]
    if not record then
        if state.playerCount >= SMBManagerServerDeathAudit.MAX_PLAYERS then
            return
        end
        record = {types = {}, typeCount = 0, touchedMs = now}
        state.players[key] = record
        state.playerCount = state.playerCount + 1
    elseif now - record.touchedMs > SMBManagerServerDeathAudit.STALE_MS then
        record.types = {}
        record.typeCount = 0
    end
    local row = record.types[damageType]
    if not row then
        if record.typeCount >= SMBManagerServerDeathAudit.MAX_TYPES then
            return
        end
        row = {count = 0, total = 0, firstMs = now, lastMs = now}
        record.types[damageType] = row
        record.typeCount = record.typeCount + 1
    end
    row.count = row.count + 1
    row.total = row.total + (tonumber(damage) or 0)
    row.lastMs = now
    record.touchedMs = now
end

function SMBManagerServerDeathAudit.smbOnPlayerDeath(player, detectedBy)
    if player == nil or type(instanceof) ~= "function" or not instanceof(player, "IsoPlayer") then
        return
    end
    local ok = pcall(smbDeathWorker, player, detectedBy)
    if not ok then
        SMBManagerServerAdminEvents.smbTouchSensor("death.cause", false, "death_audit_error")
    end
end

function SMBManagerServerDeathAudit.smbRegister()
    if SMBManagerServerDeathAudit.state.registered then
        return true
    end
    if type(isServer) ~= "function" or isServer() ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("death.cause", false, false, "server_authority_required", "none", false)
        return false
    end
    if not Events or not Events.OnPlayerGetDamage or not Events.OnPlayerGetDamage.Add then
        SMBManagerServerAdminEvents.smbSetSensorState("death.cause", false, false, "event_unavailable", "none", false)
        return false
    end
    Events.OnPlayerGetDamage.Add(SMBManagerServerDeathAudit.smbOnDamage)
    SMBManagerServerDeathAudit.state.registered = true
    SMBManagerServerAdminEvents.smbSetSensorState("death.cause", true, true, nil, "partial", false)
    return true
end

SMBManagerServerDeathAudit.smbRegister()
