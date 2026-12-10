--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"

SMBManagerServerPowerAudit = SMBManagerServerPowerAudit or {} -- Server observation of vanilla administrative powers.

local P = SMBManagerServerPowerAudit -- Server-only namespace.
P.SCHEMA = 1 -- Wire schema for the power observation payload.
local SMB_MANAGER_POWER_SCAN_INTERVAL_MS = 500 -- Real time between reconciliations; cost per scan is constant per player.
local SMB_MANAGER_POWER_MAX_EVENTS_PER_SCAN = 16 -- Bound on emissions from one reconciliation.
local SMB_MANAGER_POWER_MAX_TRACKED = 128 -- Bound on tracked connections.
local SMB_MANAGER_POWER_MAX_USERNAME = 64 -- Ceiling for a tracked username.
local POWERS = { -- Every power mirrors one boolean the vanilla ExtraInfoPacket synchronizes to the server.
    {name = "god_mode", getter = "isGodMod", vanilla = "ToggleGodModHimself"},
    {name = "invisible", getter = "isInvisible", vanilla = "ToggleInvisibleHimself"},
    {name = "no_clip", getter = "isNoClip", vanilla = "ToggleNoclipHimself"},
    {name = "fast_move", getter = "isFastMoveCheat", vanilla = "UseFastMoveCheat"},
    {name = "timed_action_instant", getter = "isTimedActionInstantCheat", vanilla = "UseTimedActionInstantCheat"},
    {name = "unlimited_carry", getter = "isUnlimitedCarry", vanilla = "ToggleUnlimitedCarry"},
    {name = "unlimited_endurance", getter = "isUnlimitedEndurance", vanilla = "ToggleUnlimitedEndurance"},
    {name = "unlimited_ammo", getter = "isUnlimitedAmmo", vanilla = "ToggleUnlimitedAmmo"},
    {name = "know_all_recipes", getter = "isKnowAllRecipes", vanilla = "ToggleKnowAllRecipes"},
    {name = "build_cheat", getter = "isBuildCheat", vanilla = "UseBuildCheat"},
    {name = "farming_cheat", getter = "isFarmingCheat", vanilla = "UseFarmingCheat"},
    {name = "fishing_cheat", getter = "isFishingCheat", vanilla = "UseFishingCheat"},
    {name = "health_cheat", getter = "isHealthCheat", vanilla = "UseHealthCheat"},
    {name = "mechanics_cheat", getter = "isMechanicsCheat", vanilla = "UseMechanicsCheat"},
    {name = "movables_cheat", getter = "isMovablesCheat", vanilla = "UseMovablesCheat"},
    {name = "see_all", getter = "canSeeAll", vanilla = "CanSeeAll"},
    {name = "hear_all", getter = "canHearAll", vanilla = "CanHearAll"},
    {name = "zombies_dont_attack", getter = "isZombiesDontAttack", vanilla = "ManipulateZombie"},
    {name = "brush_tool", getter = "isCanUseBrushTool", vanilla = "UseBrushToolManager"},
    {name = "loot_zed", getter = "canUseLootZed", vanilla = "UseLootZed"},
    {name = "loot_log", getter = "canUseLootLog", vanilla = "UseLootLog"},
    {name = "animal_cheat", getter = "isAnimalCheat", vanilla = "AnimalCheats"},
    {name = "animal_extra_values", getter = "isAnimalExtraValuesCheat", vanilla = "AnimalCheats"},
    {name = "always_day", getter = "isAlwaysDayCheat", vanilla = "ClimateManager"},
    {name = "debug_context_menu", getter = "canUseDebugContextMenu", vanilla = "UseDebugContextMenu"},
    {name = "admin_tag", getter = "isShowAdminTag", vanilla = "ToggleWriteRoleNameAbove"}
}
local tracked, trackedNames, trackedCount = {}, {}, 0 -- Last observed power set per online username; never serialized.
local nextScanAt = 0 -- Next reconciliation deadline in server milliseconds.
local observedTotal, missingGetters = 0, nil -- Reconciliations completed and the getters this build does not expose.

local function clock()
    local ok, value = pcall(getTimestampMs)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

local function username(value)
    if type(value) ~= "string" or #value < 1 or #value > SMB_MANAGER_POWER_MAX_USERNAME then
        return nil
    end
    if string.find(value, "\n", 1, true) or string.find(value, "|", 1, true) or string.find(value, '"', 1, true) then
        return nil
    end
    return value
end

local function readPowers(player)
    local ok, values, missing, observed = pcall(function()
        local snapshot, absent, seen = {}, nil, 0
        for index = 1, #POWERS do
            local power = POWERS[index]
            local getter = player[power.getter]
            if type(getter) == "function" then
                snapshot[power.name] = getter(player) == true
                seen = seen + 1
            else
                absent = absent or {}
                absent[#absent + 1] = power.name
            end
        end
        return snapshot, absent, seen
    end)
    if not ok or type(values) ~= "table" then
        return nil, nil, 0
    end
    return values, missing, observed
end

local function coverageLabel(missing)
    if missing == nil then
        return "complete"
    end
    return "partial"
end

local function characterOf(player)
    if type(SMBManagerServerAdminEvents) ~= "table" or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil
    end
    local ok, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if not ok or type(record) ~= "table" or type(record.characterRef) ~= "string" then
        return nil
    end
    return record.characterRef
end

local function actorOf(player)
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbAuditPlayerName) ~= "function" then
        return nil
    end
    local ok, value = pcall(SMBManagerServer.smbAuditPlayerName, player)
    return ok and value or nil
end

local function selfCapable(player, power)
    local ok, capable = pcall(function()
        local capability = Capability and Capability[power.vanilla] or nil
        local role = player.getRole and player:getRole() or nil
        if capability == nil or role == nil or role.hasCapability == nil then
            return nil
        end
        return role:hasCapability(capability) == true
    end)
    if not ok then
        return nil
    end
    return capable
end

local function emit(action, actor, payload, options)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "administration", action, actor, payload, options)
    return ok and accepted == true
end

local function emitChange(entry, power, from, to, actor, attribution)
    return emit("power_changed", actor, {
        powerSchema = P.SCHEMA,
        power = power.name,
        vanillaCapability = power.vanilla,
        previousValue = from,
        currentValue = to,
        coverage = entry.coverage,
        authority = "server.extra_info_reconcile",
        actorAttribution = attribution,
        damageAttribution = "not_observed",
        subjectKind = "character",
        subjectRef = entry.characterRef
    }, {
        target = entry.characterRef,
        requestId = "power-" .. tostring(entry.generation) .. "-" .. power.name,
        result = to and "enabled" or "disabled",
        reason = (attribution == "unexplained" and to) and "power_without_capability" or "observed",
        sensitivity = "internal"
    })
end

local function emitBaseline(entry, enabled, actor)
    return emit("power_baseline", actor, {
        powerSchema = P.SCHEMA,
        enabledPowers = enabled,
        enabledCount = #enabled,
        observedPowers = entry.observed,
        coverage = entry.coverage,
        authority = "server.extra_info_reconcile",
        actorAttribution = "connection_baseline",
        subjectKind = "character",
        subjectRef = entry.characterRef
    }, {
        target = entry.characterRef,
        requestId = "power-baseline-" .. tostring(entry.generation),
        result = "observed",
        reason = "connection_baseline",
        sensitivity = "internal"
    })
end

local function forget(name)
    if tracked[name] == nil then
        return
    end
    tracked[name] = nil
    trackedCount = trackedCount - 1
    for index = 1, #trackedNames do
        if trackedNames[index] == name then
            table.remove(trackedNames, index)
            return
        end
    end
end

local function reconcile(player, name, budget)
    local values, missing, observed = readPowers(player)
    if values == nil or observed < 1 then
        return budget
    end
    if missingGetters == nil and missing ~= nil then
        missingGetters = missing
    end
    local characterRef = characterOf(player)
    local entry = tracked[name]
    if entry ~= nil and entry.characterRef ~= characterRef then
        forget(name)
        entry = nil
    end
    if entry == nil then
        if trackedCount >= SMB_MANAGER_POWER_MAX_TRACKED then
            return budget
        end
        local candidate = {characterRef = characterRef, coverage = coverageLabel(missing), observed = observed,
            generation = observedTotal + 1, values = values}
        local enabled = {}
        for index = 1, #POWERS do
            local power = POWERS[index]
            if values[power.name] == true then
                enabled[#enabled + 1] = power.name
            end
        end
        if #enabled > 0 then
            if not emitBaseline(candidate, enabled, actorOf(player)) then
                return budget
            end
            budget = budget - 1
        end
        tracked[name] = candidate
        trackedNames[#trackedNames + 1] = name
        trackedCount = trackedCount + 1
        return budget
    end
    entry.coverage = coverageLabel(missing)
    entry.observed = observed
    local actor = nil
    for index = 1, #POWERS do
        if budget <= 0 then
            return 0
        end
        local power = POWERS[index]
        local current = values[power.name]
        local previous = entry.values[power.name]
        if current ~= nil and previous ~= nil and current ~= previous then
            local capable = selfCapable(player, power)
            local attribution = capable == true and "presumed_self" or (capable == false and "unexplained" or "presumed_self_unverified")
            actor = actor or actorOf(player)
            entry.generation = entry.generation + 1
            if emitChange(entry, power, previous, current, capable ~= false and actor or nil, attribution) then
                budget = budget - 1
                entry.values[power.name] = current
            end
        elseif current ~= nil and previous == nil then
            entry.values[power.name] = current
        end
    end
    return budget
end

function P.smbCoverage()
    local rows = {}
    for index = 1, #POWERS do
        local power = POWERS[index]
        rows[power.name] = {vanillaCapability = power.vanilla, getter = power.getter}
    end
    return {schema = P.SCHEMA, powers = rows, declared = #POWERS, missing = missingGetters,
        authority = "server.extra_info_reconcile", scanIntervalMs = SMB_MANAGER_POWER_SCAN_INTERVAL_MS}
end

function P.smbSnapshot(name)
    local entry = tracked[name]
    if entry == nil then
        return nil
    end
    local enabled = {}
    for index = 1, #POWERS do
        local power = POWERS[index]
        if entry.values[power.name] == true then
            enabled[#enabled + 1] = power.name
        end
    end
    return {schema = P.SCHEMA, characterRef = entry.characterRef, coverage = entry.coverage,
        enabledPowers = enabled, enabledCount = #enabled}
end

function P.smbTrackedCount()
    return trackedCount
end

function P.smbScan()
    local ok, players = pcall(getOnlinePlayers)
    if not ok or players == nil then
        return 0
    end
    local budget = SMB_MANAGER_POWER_MAX_EVENTS_PER_SCAN
    local present = {}
    local counted, size = 0, nil
    local okSize, value = pcall(function() return players:size() end)
    if not okSize or type(value) ~= "number" then
        return 0
    end
    size = value
    for index = 0, size - 1 do
        local okPlayer, player = pcall(function() return players:get(index) end)
        if okPlayer and player ~= nil then
            local okName, raw = pcall(function() return player:getUsername() end)
            local name = okName and username(raw) or nil
            if name ~= nil then
                present[name] = true
                counted = counted + 1
                budget = reconcile(player, name, budget)
            end
        end
    end
    for index = #trackedNames, 1, -1 do
        local name = trackedNames[index]
        if not present[name] then
            forget(name)
        end
    end
    observedTotal = observedTotal + 1
    return counted
end

function P.smbTick()
    local now = clock()
    if now == nil or now < nextScanAt then
        return
    end
    nextScanAt = now + SMB_MANAGER_POWER_SCAN_INTERVAL_MS
    P.smbScan()
end

function P.smbReset()
    tracked, trackedNames, trackedCount, nextScanAt, observedTotal, missingGetters = {}, {}, 0, 0, 0, nil
end

if type(isServer) == "function" and isServer() and Events and Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add then
    Events.OnTickEvenPaused.Add(P.smbTick)
end
