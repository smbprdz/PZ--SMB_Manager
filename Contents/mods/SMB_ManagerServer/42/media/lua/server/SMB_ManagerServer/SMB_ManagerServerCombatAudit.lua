--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerCombatAudit = SMBManagerServerCombatAudit or {} -- Server-only observed PVP event collector.
SMBManagerServerCombatAudit.SCHEMA = 1 -- Combat event schema.
SMBManagerServerCombatAudit.CORRELATION_WINDOW_MS = 15000 -- Maximum gap for a death causal candidate.
SMBManagerServerCombatAudit.MAX_CORRELATIONS = 256 -- Maximum bounded target correlation rows.
SMBManagerServerCombatAudit.MAX_RATE_ACTORS = 256 -- Maximum bounded actor rate rows.
SMBManagerServerCombatAudit.MAX_HITS_PER_SECOND = 64 -- Maximum observed hit events accepted per second.
SMBManagerServerCombatAudit.MAX_WEAPON = 128 -- Maximum stored weapon identifier bytes.
SMBManagerServerCombatAudit.state = SMBManagerServerCombatAudit.state or {counter = 0, correlations = {}, order = {}, rates = {}, rateOrder = {}, registered = false} -- In-memory correlation and per-actor rate state.

local function smbCombatNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value and value == value and value >= 0 then
            return math.floor(value)
        end
    end
    SMBManagerServerCombatAudit.state.fallbackClock = (SMBManagerServerCombatAudit.state.fallbackClock or 0) + 33
    return SMBManagerServerCombatAudit.state.fallbackClock
end

local function smbCombatIsPlayer(value)
    if value == nil then
        return false
    end
    if type(instanceof) == "function" then
        local ok, player = pcall(instanceof, value, "IsoPlayer")
        if ok then
            return player == true
        end
    end
    return value.getUsername ~= nil and value.getModData ~= nil and value.getPlayerNum ~= nil
end

local function smbCombatReadCoordinate(value, method)
    if not value or type(method) ~= "function" then
        return nil
    end
    local ok, number = pcall(method, value)
    number = tonumber(ok and number or nil)
    if not number or number ~= number or number == math.huge or number == -math.huge then
        return nil
    end
    return math.floor(number * 100 + 0.5) / 100
end

local function smbCombatPosition(value)
    local x = smbCombatReadCoordinate(value, value and value.getX)
    local y = smbCombatReadCoordinate(value, value and value.getY)
    local z = smbCombatReadCoordinate(value, value and value.getZ)
    if x == nil or y == nil or z == nil then
        return nil
    end
    return {x = x, y = y, z = z}
end

local function smbCombatWeapon(value)
    if value == nil then
        return "unknown"
    end
    local text = nil
    if type(value.getFullType) == "function" then
        local ok, result = pcall(value.getFullType, value)
        if ok and result ~= nil then
            text = tostring(result)
        end
    end
    if (not text or text == "") and type(value.getType) == "function" then
        local ok, result = pcall(value.getType, value)
        if ok and result ~= nil then
            text = tostring(result)
        end
    end
    text = text or "unknown"
    text = string.gsub(text, "[%c]", "")
    if #text > SMBManagerServerCombatAudit.MAX_WEAPON then
        text = string.sub(text, 1, SMBManagerServerCombatAudit.MAX_WEAPON)
    end
    return text ~= "" and text or "unknown"
end

local function smbCombatDamage(value)
    local number = tonumber(value)
    if not number or number ~= number or number < 0 then
        return 0
    end
    number = math.min(number, 100000)
    return math.floor(number * 1000 + 0.5) / 1000
end

local function smbCombatSubject(player)
    if type(SMBManagerServerAdminEvents) ~= "table" or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil, "admin_identity_unavailable"
    end
    local record, recordReason = SMBManagerServerAdminEvents.smbCurrentRecord(player)
    if not record then
        return nil, recordReason or "subject_unavailable"
    end
    return SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
end

local function smbCombatIdentityQuality(attacker, target)
    if attacker and target and attacker.accountStrength == "steam" and target.accountStrength == "steam" then
        return "strong"
    end
    return "weak"
end

local function smbCombatStoreCorrelation(row)
    local state = SMBManagerServerCombatAudit.state
    local key = row.target.characterRef
    if state.correlations[key] == nil then
        table.insert(state.order, key)
    end
    state.correlations[key] = row
    while #state.order > SMBManagerServerCombatAudit.MAX_CORRELATIONS do
        local oldest = table.remove(state.order, 1)
        state.correlations[oldest] = nil
    end
end

local function smbCombatRemoveCorrelation(characterRef)
    local state = SMBManagerServerCombatAudit.state
    state.correlations[characterRef] = nil
    for index = #state.order, 1, -1 do
        if state.order[index] == characterRef then
            table.remove(state.order, index)
        end
    end
end

local function smbCombatRateNotice(rate, now, final)
    return {
        rate = rate,
        attacker = rate.attacker,
        droppedCount = rate.dropped,
        windowStartedAt = rate.startedAt,
        windowEndedAt = now,
        final = final == true
    }
end

local function smbCombatRemoveRate(characterRef)
    local state = SMBManagerServerCombatAudit.state
    state.rates[characterRef] = nil
    for index = #state.rateOrder, 1, -1 do
        if state.rateOrder[index] == characterRef then
            table.remove(state.rateOrder, index)
        end
    end
end

local function smbCombatNextCorrelation(kind)
    SMBManagerServerCombatAudit.state.counter = SMBManagerServerCombatAudit.state.counter + 1
    local auditSession = "session"
    if type(SMBManagerServerAudit) == "table" and type(SMBManagerServerAudit.smbStatus) == "function" then
        local ok, status = pcall(SMBManagerServerAudit.smbStatus)
        if ok and type(status) == "table" and status.sessionId ~= nil then
            auditSession = tostring(status.sessionId)
        end
    end
    return auditSession .. "-" .. tostring(kind or "combat") .. "-" .. tostring(SMBManagerServerCombatAudit.state.counter)
end

local function smbCombatHasOpenGap()
    local state = SMBManagerServerCombatAudit.state
    for index = 1, #state.rateOrder do
        local rate = state.rates[state.rateOrder[index]]
        if rate and (tonumber(rate.dropped) or 0) > 0 then
            return true
        end
    end
    return false
end

local function smbCombatRefreshSensor()
    if smbCombatHasOpenGap() then
        SMBManagerServerAdminEvents.smbSetSensorState("combat.material", true, false, "combat_rate_gap_open", "partial", false)
        return false
    end
    SMBManagerServerAdminEvents.smbSetSensorState("combat.material", true, true, nil, "partial", false)
    return true
end

local function smbCombatEmit(action, attacker, target, weapon, damage, authorityQuality, extra)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "audit_unavailable")
        return false, "audit_unavailable"
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        combatSchema = SMBManagerServerCombatAudit.SCHEMA,
        eventKind = action == "pvp_hit_observed" and "combat.pvp_hit" or "combat.pvp_death_candidate",
        phase = "observed",
        authority = "vanilla.server.callback",
        authorityQuality = authorityQuality,
        actorAccountRef = attacker.accountRef,
        actorLoginRef = attacker.loginRef,
        actorCharacterRef = attacker.characterRef,
        actorSlotRef = attacker.slotRef,
        actorAccountStrength = attacker.accountStrength,
        actorGeneration = attacker.generation,
        targetAccountRef = target.accountRef,
        targetLoginRef = target.loginRef,
        targetCharacterRef = target.characterRef,
        targetSlotRef = target.slotRef,
        targetAccountStrength = target.accountStrength,
        targetGeneration = target.generation,
        identityQuality = smbCombatIdentityQuality(attacker, target),
        worldRef = target.worldRef,
        weapon = weapon,
        observedDamage = damage,
        sensorId = "combat.material"
    }
    if type(extra) == "table" then
        payload.actorPosition = extra.actorPosition
        payload.targetPosition = extra.targetPosition
        payload.sourceAuditSequence = extra.sourceAuditSequence
        payload.correlationDeltaMs = extra.correlationDeltaMs
    end
    local correlationId = type(extra) == "table" and tostring(extra.correlationId or "") or ""
    if correlationId == "" then
        correlationId = smbCombatNextCorrelation("combat")
    end
    local accepted = SMBManagerServerAudit.smbEmit("combat", action, attacker.characterRef, payload, {
        target = target.characterRef,
        correlationId = correlationId,
        result = "observed",
        reason = authorityQuality,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    if accepted == true then
        if smbCombatHasOpenGap() then
            SMBManagerServerAdminEvents.smbSetSensorState("combat.material", true, false, "combat_rate_gap_open", "partial", false)
        else
            SMBManagerServerAdminEvents.smbTouchSensor("combat.material", true, nil)
        end
    else
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "audit_rejected")
    end
    return accepted == true, accepted and correlationId or "audit_rejected"
end

local function smbCombatEmitRateNotice(notice)
    if type(notice) ~= "table" or type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local attacker = notice.attacker
    local rate = notice.rate
    local correlationId = rate and rate.gapCorrelationId or nil
    if not correlationId then
        correlationId = smbCombatNextCorrelation("gap")
        if rate then
            rate.gapCorrelationId = correlationId
        end
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        combatSchema = SMBManagerServerCombatAudit.SCHEMA,
        eventKind = "combat.sensor_gap",
        phase = "observed",
        authority = "server.combat_sensor",
        authorityQuality = "incomplete",
        actorAccountRef = attacker and attacker.accountRef or nil,
        actorLoginRef = attacker and attacker.loginRef or nil,
        actorCharacterRef = attacker and attacker.characterRef or nil,
        actorSlotRef = attacker and attacker.slotRef or nil,
        actorAccountStrength = attacker and attacker.accountStrength or nil,
        actorGeneration = attacker and attacker.generation or nil,
        identityQuality = attacker and attacker.accountStrength == "steam" and "strong" or "weak",
        worldRef = attacker and attacker.worldRef or nil,
        droppedCount = tonumber(notice.droppedCount) or 0,
        windowStartedAt = tonumber(notice.windowStartedAt) or 0,
        windowEndedAt = tonumber(notice.windowEndedAt) or 0,
        final = notice.final == true,
        sensorId = "combat.material"
    }
    return SMBManagerServerAudit.smbEmit("combat", "combat_sensor_gap", attacker and attacker.characterRef or nil, payload, {
        correlationId = correlationId,
        result = "degraded",
        reason = "combat_rate_limited",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    }) == true
end

local function smbCombatFinalizeRate(rate, now)
    if not rate or (tonumber(rate.dropped) or 0) <= 0 then
        return true
    end
    return smbCombatEmitRateNotice(smbCombatRateNotice(rate, now, true))
end

local function smbCombatAllowHit(attacker, now)
    local state = SMBManagerServerCombatAudit.state
    local key = attacker.characterRef
    local rate = state.rates[key]
    if not rate then
        if #state.rateOrder >= SMBManagerServerCombatAudit.MAX_RATE_ACTORS then
            local oldest = state.rateOrder[1]
            local evicted = state.rates[oldest]
            if not smbCombatFinalizeRate(evicted, now) then
                SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "combat_rate_registry_full")
                return false, "combat_rate_registry_full"
            end
            smbCombatRemoveRate(oldest)
        end
        rate = {startedAt = now, count = 0, dropped = 0, gapReported = false, attacker = attacker}
        state.rates[key] = rate
        table.insert(state.rateOrder, key)
    end
    if now - (tonumber(rate.startedAt) or 0) >= 1000 or now < (tonumber(rate.startedAt) or 0) then
        if not smbCombatFinalizeRate(rate, now) then
            rate.dropped = (tonumber(rate.dropped) or 0) + 1
            SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "combat_gap_audit_rejected")
            return false, "combat_gap_audit_rejected"
        end
        rate.startedAt = now
        rate.count = 0
        rate.dropped = 0
        rate.gapReported = false
        rate.gapCorrelationId = nil
    end
    rate.attacker = attacker
    rate.count = (tonumber(rate.count) or 0) + 1
    if rate.count <= SMBManagerServerCombatAudit.MAX_HITS_PER_SECOND then
        return true, nil
    end
    rate.dropped = (tonumber(rate.dropped) or 0) + 1
    if not rate.gapReported then
        if smbCombatEmitRateNotice(smbCombatRateNotice(rate, now, false)) then
            rate.gapReported = true
        else
            SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "combat_gap_audit_rejected")
            return false, "combat_gap_audit_rejected"
        end
    end
    SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "combat_rate_limited")
    return false, "combat_rate_limited"
end

function SMBManagerServerCombatAudit.smbOnWeaponHitCharacter(attackerPlayer, targetPlayer, weaponObject, observedDamage)
    if not smbCombatIsPlayer(attackerPlayer) or not smbCombatIsPlayer(targetPlayer) or attackerPlayer == targetPlayer then
        return false, "not_pvp"
    end
    local attacker, attackerReason = smbCombatSubject(attackerPlayer)
    if not attacker then
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, attackerReason)
        return false, attackerReason
    end
    local target, targetReason = smbCombatSubject(targetPlayer)
    if not target then
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, targetReason)
        return false, targetReason
    end
    local now = smbCombatNowMs()
    local weapon = smbCombatWeapon(weaponObject)
    local damage = smbCombatDamage(observedDamage)
    local allowed, allowReason = smbCombatAllowHit(attacker, now)
    if not allowed then
        return false, allowReason
    end
    local emitted, correlation = smbCombatEmit("pvp_hit_observed", attacker, target, weapon, damage, "pre_damage", {
        actorPosition = smbCombatPosition(attackerPlayer),
        targetPosition = smbCombatPosition(targetPlayer)
    })
    if not emitted then
        return false, correlation
    end
    local auditSequence = nil
    if type(SMBManagerServerAudit.smbStatus) == "function" then
        local ok, status = pcall(SMBManagerServerAudit.smbStatus)
        auditSequence = ok and type(status) == "table" and tonumber(status.sequence) or nil
    end
    smbCombatStoreCorrelation({
        timestampMs = now,
        attacker = attacker,
        target = target,
        weapon = weapon,
        observedDamage = damage,
        auditSequence = auditSequence,
        correlationId = correlation
    })
    return true, correlation
end

function SMBManagerServerCombatAudit.smbOnPlayerDeath(player)
    if not smbCombatIsPlayer(player) then
        return false, "not_player"
    end
    local target, targetReason = smbCombatSubject(player)
    if not target then
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, targetReason)
        return false, targetReason
    end
    local row = SMBManagerServerCombatAudit.state.correlations[target.characterRef]
    if not row then
        return false, "no_recent_pvp"
    end
    local delta = smbCombatNowMs() - row.timestampMs
    if delta < 0 or delta > SMBManagerServerCombatAudit.CORRELATION_WINDOW_MS then
        smbCombatRemoveCorrelation(target.characterRef)
        return false, "pvp_window_expired"
    end
    local emitted, correlation = smbCombatEmit("pvp_death_candidate", row.attacker, target, row.weapon, row.observedDamage, "causal_candidate", {
        actorPosition = nil,
        targetPosition = smbCombatPosition(player),
        sourceAuditSequence = row.auditSequence,
        correlationDeltaMs = delta,
        correlationId = row.correlationId
    })
    if emitted then
        smbCombatRemoveCorrelation(target.characterRef)
    end
    return emitted, correlation
end

function SMBManagerServerCombatAudit.smbOnPlayerDisconnect(player)
    local subject = smbCombatSubject(player)
    if not subject then
        return false
    end
    return SMBManagerServerCombatAudit.smbOnCharacterLeft(subject.characterRef)
end

function SMBManagerServerCombatAudit.smbOnCharacterDied(characterRef)
    local ref = tostring(characterRef or "")
    if type(SMBManagerServerPlayerIdentity) ~= "table" or not SMBManagerServerPlayerIdentity.smbValidCharacterRef(ref) then
        return false, "character_ref_invalid"
    end
    local rate = SMBManagerServerCombatAudit.state.rates[ref]
    if not smbCombatFinalizeRate(rate, smbCombatNowMs()) then
        SMBManagerServerAdminEvents.smbTouchSensor("combat.material", false, "combat_gap_audit_rejected")
        return false, "combat_gap_audit_rejected"
    end
    smbCombatRemoveRate(ref)
    smbCombatRefreshSensor()
    return true, nil
end

function SMBManagerServerCombatAudit.smbOnCharacterLeft(characterRef)
    local ref = tostring(characterRef or "")
    if type(SMBManagerServerPlayerIdentity) ~= "table" or not SMBManagerServerPlayerIdentity.smbValidCharacterRef(ref) then
        return false, "character_ref_invalid"
    end
    smbCombatRemoveCorrelation(ref)
    return SMBManagerServerCombatAudit.smbOnCharacterDied(ref)
end

function SMBManagerServerCombatAudit.smbRegister()
    if SMBManagerServerCombatAudit.state.registered then
        return true
    end
    if type(isServer) ~= "function" or isServer() ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("combat.material", false, false, "server_authority_required", "none", false)
        return false
    end
    if not Events or not Events.OnWeaponHitCharacter or not Events.OnWeaponHitCharacter.Add then
        SMBManagerServerAdminEvents.smbSetSensorState("combat.material", false, false, "event_unavailable", "none", false)
        return false
    end
    Events.OnWeaponHitCharacter.Add(SMBManagerServerCombatAudit.smbOnWeaponHitCharacter)
    SMBManagerServerCombatAudit.state.registered = true
    SMBManagerServerAdminEvents.smbSetSensorState("combat.material", true, true, nil, "partial", false)
    return true
end

SMBManagerServerCombatAudit.smbRegister()
