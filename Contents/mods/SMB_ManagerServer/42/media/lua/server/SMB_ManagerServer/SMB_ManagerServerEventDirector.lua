--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerAudit"

SMBManagerServerEventDirector = {} -- Server authority for authored events built from vanilla blocks.

local D = SMBManagerServerEventDirector -- Server-only namespace.
D.SCHEMA = 1 -- Wire schema for an event definition and its trigger.
local SMB_MANAGER_EVENT_MAX_BLOCKS = 12 -- Blocks one event may carry.
local SMB_MANAGER_EVENT_MAX_NAME = 48 -- Ceiling for an event name.
local SMB_MANAGER_EVENT_MAX_TEXT = 200 -- Ceiling for an announcement.
local SMB_MANAGER_EVENT_MAX_PAUSE = 300 -- Longest pause between blocks, in seconds.
local SMB_MANAGER_EVENT_MAX_HORDE = 200 -- Largest horde one block may call.
local SMB_MANAGER_EVENT_MAX_SCHEDULE_MS = 3600000 -- Furthest ahead an event may be scheduled.
local SMB_MANAGER_EVENT_MAX_ACTIVE = 8 -- Scheduled or running events held at once.
local SMB_MANAGER_EVENT_ANNOUNCE_CAPABILITY = "DisplayServerMessage" -- Announcing is required whenever players are affected.
local BLOCKS = { -- Every block names the vanilla server command that performs it, the capability that governs it, and what it will not undo.
    announce = {command = "servermsg", capability = "DisplayServerMessage", text = true,
        affectsPlayers = true, undo = "nothing_to_undo"},
    pause = {seconds = true, affectsPlayers = false, undo = "nothing_to_undo"},
    rain_start = {command = "startrain", capability = "StartStopRain",
        affectsPlayers = true, undo = "rain_keeps_falling_until_stopped"},
    rain_stop = {command = "stoprain", capability = "StartStopRain",
        affectsPlayers = true, undo = "nothing_to_undo"},
    storm = {command = "startstorm", capability = "StartStopRain",
        affectsPlayers = true, undo = "storm_keeps_running_until_stopped"},
    weather_stop = {command = "stopweather", capability = "StartStopRain",
        affectsPlayers = true, undo = "nothing_to_undo"},
    thunder = {command = "thunder", capability = "StartStopRain",
        affectsPlayers = true, undo = "nothing_to_undo"},
    lightning = {command = "lightning", capability = "StartStopRain",
        affectsPlayers = true, undo = "nothing_to_undo"},
    alarm = {command = "alarm", capability = "MakeEventsAlarmGunshot",
        affectsPlayers = true, undo = "the_noise_already_drew_what_it_drew"},
    gunshot = {command = "gunshot", capability = "MakeEventsAlarmGunshot",
        affectsPlayers = true, undo = "the_noise_already_drew_what_it_drew"},
    chopper = {command = "chopper", capability = "MakeEventsAlarmGunshot",
        affectsPlayers = true, undo = "the_flight_runs_to_its_end"},
    horde = {command = "createhorde", capability = "CreateHorde", count = true,
        affectsPlayers = true, undo = "the_zombies_stay"}
}
local active, activeCount, sequence = {}, 0, 0 -- Scheduled and running events; never serialized.

local function text(value, maximum)
    if type(value) ~= "string" then
        return nil
    end
    local trimmed = string.gsub(value, "^%s*(.-)%s*$", "%1")
    if #trimmed < 1 or #trimmed > maximum then
        return nil
    end
    if string.find(trimmed, "\n", 1, true) or string.find(trimmed, "|", 1, true) or string.find(trimmed, '"', 1, true) then
        return nil
    end
    return trimmed
end

local function whole(value, minimum, maximum)
    local number = tonumber(value)
    if not number or number < minimum or number > maximum or number ~= math.floor(number) then
        return nil
    end
    return number
end

local function vanillaAllows(player, name)
    local capability = Capability and Capability[name] or nil
    if not capability or not player or not player.getRole then
        return false
    end
    local ok, allowed = pcall(function()
        local role = player:getRole()
        return role and role:hasCapability(capability) == true
    end)
    return ok and allowed == true
end

function D.smbVocabulary()
    local rows = {}
    for kind, definition in pairs(BLOCKS) do
        rows[kind] = {capability = definition.capability, affectsPlayers = definition.affectsPlayers == true,
            undo = definition.undo, needsText = definition.text == true,
            needsSeconds = definition.seconds == true, needsCount = definition.count == true}
    end
    return rows
end

function D.smbValidate(definition)
    if type(definition) ~= "table" then
        return nil, "event_invalid"
    end
    local name = text(definition.name, SMB_MANAGER_EVENT_MAX_NAME)
    if not name then
        return nil, "event_name_invalid"
    end
    local blocks = definition.blocks
    if type(blocks) ~= "table" then
        return nil, "event_blocks_invalid"
    end
    local out, count, affects = {}, 0, false
    for _, block in ipairs(blocks) do
        count = count + 1
        if count > SMB_MANAGER_EVENT_MAX_BLOCKS then
            return nil, "event_too_long"
        end
        if type(block) ~= "table" then
            return nil, "block_invalid"
        end
        local shape = BLOCKS[block.kind]
        if not shape then
            return nil, "block_unknown"
        end
        local entry = {kind = block.kind, command = shape.command, capability = shape.capability,
            undo = shape.undo, affectsPlayers = shape.affectsPlayers == true}
        if shape.text then
            entry.text = text(block.text, SMB_MANAGER_EVENT_MAX_TEXT)
            if not entry.text then
                return nil, "block_text_invalid"
            end
        end
        if shape.seconds then
            entry.seconds = whole(block.seconds, 1, SMB_MANAGER_EVENT_MAX_PAUSE)
            if not entry.seconds then
                return nil, "block_seconds_invalid"
            end
        end
        if shape.count then
            entry.count = whole(block.count, 1, SMB_MANAGER_EVENT_MAX_HORDE)
            if not entry.count then
                return nil, "block_count_invalid"
            end
        end
        if entry.affectsPlayers then
            affects = true
        end
        out[#out + 1] = entry
    end
    if count < 1 then
        return nil, "event_empty"
    end
    return {name = name, blocks = out, affectsPlayers = affects}, nil
end

function D.smbCapabilities(event)
    local needed, order = {}, {}
    for _, block in ipairs(event.blocks) do
        if block.capability ~= nil and needed[block.capability] == nil then
            needed[block.capability] = true
            order[#order + 1] = block.capability
        end
    end
    return order
end

function D.smbAuthorize(player, definition)
    local event, reason = D.smbValidate(definition)
    if not event then
        return nil, reason
    end
    for _, capability in ipairs(D.smbCapabilities(event)) do
        if not vanillaAllows(player, capability) then
            return nil, "vanilla_capability_denied:" .. capability
        end
    end
    return event, nil
end

function D.smbUndoDeclaration(event)
    local lines = {}
    for index, block in ipairs(event.blocks) do
        lines[#lines + 1] = tostring(index) .. ":" .. block.kind .. ":" .. block.undo
    end
    return table.concat(lines, ";")
end

local function clock()
    local ok, value = pcall(getTimestampMs)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

local function coordinate(value)
    return whole(value, -10000000, 10000000)
end

local function record(action, player, entry, allowed, reason, extra, result, marker)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local row = {eventSchema = D.SCHEMA, eventName = entry.event.name, decision = allowed and "allow" or "deny",
        reason = reason, position = entry.x .. "," .. entry.y .. "," .. entry.z,
        blocks = #entry.event.blocks, undoDeclaration = D.smbUndoDeclaration(entry.event),
        affectsPlayers = entry.event.affectsPlayers}
    for key, value in pairs(extra or {}) do
        row[key] = value
    end
    local actor = nil
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbAuditPlayerName) == "function" then
        local ok, value = pcall(SMBManagerServer.smbAuditPlayerName, player)
        actor = ok and value or nil
    end
    if not marker or not entry[marker] then
        local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "world", "event_" .. tostring(action), actor, row,
            {result = result or (allowed and "allowed" or "denied"), reason = reason, sensitivity = "internal"})
        if not ok or accepted ~= true then
            return false
        end
        if marker then entry[marker] = true end
    end
    local flushed, value = pcall(SMBManagerServer.smbFlushAuditCritical)
    return flushed and value == true
end

function D.smbTrigger(player, payload)
    if type(payload) ~= "table" or payload.schema ~= D.SCHEMA then
        return nil, "request_invalid"
    end
    local event, reason = D.smbAuthorize(player, payload.definition)
    if not event then
        return nil, reason
    end
    if event.affectsPlayers and not vanillaAllows(player, SMB_MANAGER_EVENT_ANNOUNCE_CAPABILITY) then
        return nil, "announce_required_for_players"
    end
    local x, y, z = coordinate(payload.x), coordinate(payload.y), whole(payload.z, -32, 64)
    if not x or not y or not z then
        return nil, "position_invalid"
    end
    local startInMs = payload.startInMs == nil and 0 or whole(payload.startInMs, 0, SMB_MANAGER_EVENT_MAX_SCHEDULE_MS)
    if startInMs == nil then
        return nil, "schedule_invalid"
    end
    local now = clock()
    if now == nil then
        return nil, "clock_unavailable"
    end
    if activeCount >= SMB_MANAGER_EVENT_MAX_ACTIVE then
        return nil, "director_saturated"
    end
    sequence = sequence + 1
    local seed = type(getRandomUUID) == "function" and getRandomUUID() or nil
    if seed == nil then
        return nil, "token_unavailable"
    end
    local token = "smbevt_" .. tostring(sequence) .. "_" .. string.sub(tostring(seed), 1, 16)
    local entry = {event = event, requester = player, x = x, y = y, z = z, token = token,
        dueAt = now + startInMs, executed = 0, phase = startInMs > 0 and "scheduled" or "running"}
    if not record(entry.phase == "scheduled" and "scheduled" or "started", player, entry, true, entry.phase,
        {startInMs = startInMs, token = token}) then
        return nil, "audit_unavailable"
    end
    active[token] = entry
    activeCount = activeCount + 1
    return {schema = D.SCHEMA, requestId = payload.requestId, token = token, name = event.name,
        blocks = event.blocks, x = x, y = y, z = z, startInMs = startInMs,
        announce = event.affectsPlayers == true, phase = entry.phase}, nil
end

function D.smbDue(now)
    local ready = {}
    if now == nil then
        return ready
    end
    for token, entry in pairs(active) do
        if entry.phase == "scheduled" and now >= entry.dueAt then
            entry.phase = "running"
            ready[#ready + 1] = {token = token, name = entry.event.name, blocks = entry.event.blocks,
                x = entry.x, y = entry.y, z = entry.z, requester = entry.requester,
                announce = entry.event.affectsPlayers == true, phase = "running"}
        end
    end
    return ready
end

function D.smbCancel(player, token)
    local entry = active[token]
    if entry == nil then
        return false, "event_unknown"
    end
    if player ~= entry.requester then
        record("cancel_denied", player, entry, false, "cancel_actor_mismatch", {token = token})
        return false, "cancel_actor_mismatch"
    end
    if entry.terminal then return false, "terminal_audit_pending" end
    active[token] = nil
    activeCount = activeCount - 1
    record("cancelled", player, entry, true, "cancelled", {token = token, executed = entry.executed,
        phaseAtCancel = entry.phase})
    return true, entry.phase
end

local function smbEventCommitTerminal(entry)
    local terminal = entry.terminal
    if not terminal then return false end
    local finished = terminal.phase == "finished"
    local phase = finished and "dispatch_reported" or "dispatch_failed_reported"
    if not record(phase, entry.requester, entry, true, "client_report_without_material_confirmation",
            {token = entry.token, executed = terminal.executed, failedBlock = terminal.failedBlock,
                reportedPhase = terminal.phase, countSource = "client_report",
                materialOutcome = "not_observed", authorityQuality = "client_reported"},
            "not_observed", "terminalAuditQueued") then
        return false
    end
    active[entry.token] = nil
    activeCount = activeCount - 1
    return true
end

function D.smbLifecycle(player, payload)
    if type(payload) ~= "table" or type(payload.token) ~= "string" then
        return false, "lifecycle_invalid"
    end
    local entry = active[payload.token]
    if entry == nil then
        return false, "event_unknown"
    end
    if player ~= entry.requester then
        return false, "lifecycle_actor_mismatch"
    end
    local executed = whole(payload.executed, 0, #entry.event.blocks)
    if executed == nil then
        return false, "executed_invalid"
    end
    local phase = payload.phase
    if phase ~= "finished" and phase ~= "failed" then
        return false, "phase_invalid"
    end
    if phase == "finished" and executed ~= #entry.event.blocks then
        return false, "executed_incomplete"
    end
    if entry.phase == "scheduled" then
        return false, "event_not_running"
    end
    if entry.terminal then
        return false, "terminal_audit_pending"
    end
    entry.executed = executed
    entry.terminal = {phase = phase, executed = executed, failedBlock = payload.failedBlock}
    if not smbEventCommitTerminal(entry) then
        return false, "audit_unavailable"
    end
    return true, phase
end

function D.smbActiveCount()
    return activeCount
end

function D.smbPhase(token)
    local entry = active[token]
    return entry and entry.phase or nil
end

function D.smbTick()
    local terminal = {}
    for _, entry in pairs(active) do
        if entry.terminal then terminal[#terminal + 1] = entry end
    end
    for _, entry in ipairs(terminal) do smbEventCommitTerminal(entry) end
    local now = clock()
    if now == nil then
        return
    end
    local ready = D.smbDue(now)
    if #ready == 0 then
        return
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbSafeSendServerCommand) ~= "function" then
        return
    end
    for _, entry in ipairs(ready) do
        pcall(SMBManagerServer.smbSafeSendServerCommand, entry.requester, SMBManagerServer.EVENT_TRIGGER_RESPONSE,
            {schema = D.SCHEMA, token = entry.token, name = entry.name, blocks = entry.blocks,
             x = entry.x, y = entry.y, z = entry.z, announce = entry.announce, phase = "running"})
    end
end

if type(isServer) == "function" and isServer() and Events and Events.OnTick and Events.OnTick.Add then
    Events.OnTick.Add(D.smbTick)
end
