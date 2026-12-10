--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerPlayerHistory"
require "SMB_ManagerServer/SMB_ManagerServerAudit"
require "SMB_ManagerServer/SMB_ManagerServerItemGrant"

SMBManagerServerPlayerActions = {} -- Server authority for per-player operator actions.

local A = SMBManagerServerPlayerActions -- Server-only namespace.
A.SCHEMA = 1 -- Wire schema for the action request and lifecycle.
local SMB_MANAGER_ACTION_TOKEN_TTL_MS = 20000 -- One-shot dispatch token lifetime.
local SMB_MANAGER_ACTION_MAX_PENDING = 32 -- Bound on outstanding dispatch tokens.
local SMB_MANAGER_ACTION_MAX_USERNAME = 64 -- Ceiling for a target username.
local SMB_MANAGER_ACTION_MAX_TEXT = 240 -- Ceiling for an operator note or warning reason.
local SMB_MANAGER_ACTION_MAX_POINTS = 100 -- Ceiling for warning points added at once.
local ACTIONS = { -- Every action names the vanilla capability that governs it and the vanilla routine that performs it.
    go_to = {vanilla = "TeleportToPlayer", dispatch = "teleport_user", presence = "required"},
    bring = {vanilla = "TeleportPlayerToAnotherPlayer", dispatch = "teleport_to_him", presence = "required"},
    kick = {vanilla = "KickUser", dispatch = "kick_user", presence = "required"},
    ban = {vanilla = "BanUnbanUser", dispatch = "ban_user", presence = "optional"},
    unban = {vanilla = "BanUnbanUser", dispatch = "unban_user", presence = "absent"},
    inspect_inventory = {vanilla = "InspectPlayerInventory", dispatch = "manage_inventory", presence = "required"},
    see_user_log = {vanilla = "ReadUserLog", dispatch = "see_user_log", presence = "optional", smb = "player_history"},
    drop_powers = {vanilla = "ToggleGodModHimself", dispatch = "drop_powers", presence = "self"},
    return_item = {vanilla = "AddItem", presence = "required", origin = true, grant = true},
    spawn_item = {vanilla = "AddItem", presence = "required", grant = true, itemType = true},
    warn = {vanilla = "AddUserlog", dispatch = "add_warning_point", presence = "optional", text = true, points = true},
    note = {vanilla = "AddUserlog", presence = "optional", text = true, record = true}
}
local REFUSED = { -- Actions with no vanilla administrative equivalent on this build; refused instead of improvised.
    heal = "no_vanilla_admin_equivalent",
    basic_needs = "no_vanilla_admin_equivalent",
    mute = "vanilla_mute_is_local_only"
}
local SMB_MANAGER_ACTION_ORIGIN_WINDOW = 8 -- Events read to recheck one origin event; bounded and only on an explicit return.
local SMB_MANAGER_ACTION_ORIGIN_PAGES = 6 -- Pages walked back looking for that event; bounded on purpose.
local pending, pendingCount, sequence = {}, 0, 0 -- Ephemeral dispatch tokens; never serialized.
local settled = {} -- Origin events reserved or settled by a return, so one loss is never repaid twice.

local function hash(value)
    if type(smbManagerServerAuditSha256) ~= "function" then
        return nil
    end
    local ok, digest = pcall(smbManagerServerAuditSha256, value)
    return ok and type(digest) == "string" and #digest == 64 and digest or nil
end

local function clock()
    local ok, value = pcall(getTimestampMs)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

local function username(value)
    if type(value) ~= "string" or #value < 1 or #value > SMB_MANAGER_ACTION_MAX_USERNAME then
        return nil
    end
    if string.find(value, '"', 1, true) or string.find(value, "\n", 1, true) or string.find(value, "|", 1, true) then
        return nil
    end
    return value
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

local function onlinePlayer(name)
    local ok, found = pcall(function()
        local players = getOnlinePlayers()
        for index = 0, players:size() - 1 do
            local candidate = players:get(index)
            if candidate:getUsername() == name then
                return candidate
            end
        end
        return nil
    end)
    return ok and found or nil
end


local function originKey(subjectRef, sessionId, sequence)
    return tostring(subjectRef) .. ":" .. tostring(sessionId) .. ":" .. tostring(sequence)
end

local function originEvent(subjectRef, sessionId, wanted)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbReadSubjectWindow) ~= "function" then
        return nil, "audit_unavailable"
    end
    local cursor = nil
    for _ = 1, SMB_MANAGER_ACTION_ORIGIN_PAGES do
        local ok, window = pcall(SMBManagerServerAudit.smbReadSubjectWindow, SMB_MANAGER_ACTION_ORIGIN_WINDOW,
            "character", subjectRef, "any", cursor)
        if not ok or type(window) ~= "table" or type(window.events) ~= "table" then
            return nil, "origin_unreadable"
        end
        for _, event in ipairs(window.events) do
            if tonumber(event.sequence) == wanted and tostring(event.sessionId) == sessionId then
                return event, nil
            end
        end
        if window.hasMore ~= true or type(window.nextCursor) ~= "string" then
            return nil, "origin_not_found"
        end
        cursor = window.nextCursor
    end
    return nil, "origin_not_found"
end

local function subjectHolder(subjectRef)
    local ok, found = pcall(function()
        local players = getOnlinePlayers()
        for index = 0, players:size() - 1 do
            local candidate = players:get(index)
            local resolved, record = pcall(SMBManagerServerPlayerHistory.smbResolvePlayer, candidate)
            if resolved and type(record) == "table" and record.characterRef == subjectRef then
                return candidate
            end
        end
        return nil
    end)
    return ok and found or nil
end

local function returnable(payload)
    local subjectRef = payload.originSubjectRef
    if type(subjectRef) ~= "string" or type(SMBManagerServerPlayerIdentity) ~= "table"
        or not SMBManagerServerPlayerIdentity.smbValidRef(subjectRef, "chr") then
        return nil, "origin_subject_invalid"
    end
    local wanted = tonumber(payload.originSequence)
    if not wanted or wanted < 1 or wanted ~= math.floor(wanted) then
        return nil, "origin_sequence_invalid"
    end
    local sessionId = payload.originSessionId
    if type(sessionId) ~= "string" or #sessionId < 1 or #sessionId > 20
        or string.match(sessionId, "^[%w]+$") == nil then
        return nil, "origin_session_invalid"
    end
    local key = originKey(subjectRef, sessionId, wanted)
    if settled[key] ~= nil then
        return nil, "origin_already_settled"
    end
    local event, reason = originEvent(subjectRef, sessionId, wanted)
    if not event then
        return nil, reason or "origin_not_found"
    end
    if event.itemTypeQuality ~= "full" or type(event.itemFullType) ~= "string" or event.itemFullType == "" then
        return nil, "item_type_not_exact"
    end
    local holder = subjectHolder(subjectRef)
    if holder == nil then
        return nil, "origin_subject_offline"
    end
    local named = username(holder:getUsername())
    if not named then
        return nil, "origin_subject_unnamed"
    end
    return {key = key, itemFullType = event.itemFullType, sequence = wanted, sessionId = sessionId,
        subjectRef = subjectRef, username = named}, nil
end

local function operatorText(value)
    if type(value) ~= "string" then
        return nil
    end
    local trimmed = string.gsub(value, "^%s*(.-)%s*$", "%1")
    if #trimmed < 1 or #trimmed > SMB_MANAGER_ACTION_MAX_TEXT then
        return nil
    end
    if string.find(trimmed, "\n", 1, true) or string.find(trimmed, "|", 1, true) or string.find(trimmed, '"', 1, true) then
        return nil
    end
    return trimmed
end

local function warningPoints(value)
    local points = tonumber(value)
    if not points or points < 1 or points > SMB_MANAGER_ACTION_MAX_POINTS or points ~= math.floor(points) then
        return nil
    end
    return points
end

local function characterSubject(target)
    local holder = onlinePlayer(target)
    if holder == nil or type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil
    end
    local okRecord, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, holder)
    if not okRecord or type(record) ~= "table" or type(record.characterRef) ~= "string" then
        return nil
    end
    return record.characterRef
end

local function audit(action, player, target, allowed, reason, payload, extra)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local requestHash = hash("request|" .. tostring(payload and payload.requestId or action))
    if not requestHash then
        return false
    end
    local row = {playerActionSchema = A.SCHEMA, action = action, target = target or "unknown",
        decision = allowed and "allow" or "deny", reason = reason,
        requestRef = "req_" .. string.sub(requestHash, 1, 32)}
    for key, value in pairs(extra or {}) do
        row[key] = value
    end
    local actor = nil
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbAuditPlayerName) == "function" then
        local ok, value = pcall(SMBManagerServer.smbAuditPlayerName, player)
        actor = ok and value or nil
    end
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "administration", "player_action_" .. tostring(action), actor, row,
        {requestId = row.requestRef, target = target, result = allowed and "allowed" or "denied", reason = reason, sensitivity = "internal"})
    if not ok or accepted ~= true then
        return false
    end
    local flushed, value = pcall(SMBManagerServer.smbFlushAuditCritical)
    return flushed and value == true
end

local function expire(now)
    if now == nil then
        return
    end
    for token, entry in pairs(pending) do
        if now >= entry.expires then
            pending[token] = nil
            pendingCount = pendingCount - 1
        end
    end
end

function A.smbCatalogue()
    local rows = {}
    for name, definition in pairs(ACTIONS) do
        rows[name] = {available = true, presence = definition.presence, vanillaCapability = definition.vanilla}
    end
    for name, reason in pairs(REFUSED) do
        rows[name] = {available = false, reason = reason}
    end
    return rows
end

function A.smbAuthorize(player, payload)
    if type(payload) ~= "table" or payload.schema ~= A.SCHEMA then
        return nil, "request_invalid"
    end
    if type(payload.requestId) ~= "string" or #payload.requestId < 1 or #payload.requestId > 96 then
        return nil, "request_invalid"
    end
    local valid = {schema = true, requestId = true, action = true, target = true, reason = true,
        originSubjectRef = true, originSequence = true, originSessionId = true,
        text = true, points = true, itemFullType = true, count = true}
    for key in pairs(payload) do
        if not valid[key] then
            return nil, "request_field_invalid"
        end
    end
    local action = type(payload.action) == "string" and payload.action or nil
    if not action then
        return nil, "action_invalid"
    end
    local refusal = REFUSED[action]
    if refusal then
        audit(action, player, payload.target, false, refusal, payload)
        return nil, refusal
    end
    local definition = ACTIONS[action]
    if not definition then
        audit(action, player, payload.target, false, "action_unknown", payload)
        return nil, "action_unknown"
    end
    local target = nil
    if not definition.origin then
        target = username(payload.target)
        if not target then
            audit(action, player, nil, false, "target_invalid", payload)
            return nil, "target_invalid"
        end
    end
    if definition.smb then
        if type(SMBManagerServerStaffServer) ~= "table" or type(SMBManagerServerStaffServer.smbAuthorize) ~= "function" then
            audit(action, player, target, false, "staff_unavailable", payload)
            return nil, "staff_unavailable"
        end
        local allowed, reason = SMBManagerServerStaffServer.smbAuthorize(player, definition.smb, payload, nil, true)
        if allowed ~= true then
            return nil, reason or "staff_capability_denied"
        end
    end
    if not vanillaAllows(player, definition.vanilla) then
        audit(action, player, target, false, "vanilla_capability_denied", payload, {vanillaCapability = definition.vanilla})
        return nil, "vanilla_capability_denied"
    end
    local present = definition.origin ~= nil or onlinePlayer(target) ~= nil
    if definition.presence == "required" and not present then
        audit(action, player, target, false, "target_offline", payload)
        return nil, "target_offline"
    end
    if definition.presence == "absent" and present then
        audit(action, player, target, false, "target_online", payload)
        return nil, "target_online"
    end
    local text, points = nil, nil
    if definition.text then
        text = operatorText(payload.text)
        if not text then
            audit(action, player, target, false, "text_invalid", payload)
            return nil, "text_invalid"
        end
    end
    if definition.points then
        points = warningPoints(payload.points)
        if not points then
            audit(action, player, target, false, "points_invalid", payload)
            return nil, "points_invalid"
        end
    end
    local grantType, grantCount = nil, nil
    if definition.itemType then
        grantType = SMBManagerServerItemGrant.smbType(payload.itemFullType)
        if not grantType then
            audit(action, player, target, false, "item_type_invalid", payload)
            return nil, "item_type_invalid"
        end
        grantCount = SMBManagerServerItemGrant.smbCount(payload.count)
        if not grantCount then
            audit(action, player, target, false, "count_invalid", payload)
            return nil, "count_invalid"
        end
    end
    local origin = nil
    if definition.origin then
        local resolved, originReason = returnable(payload)
        if not resolved then
            audit(action, player, nil, false, originReason, payload)
            return nil, originReason
        end
        origin = resolved
        target = origin.username
    end
    local now = clock()
    if now == nil then
        audit(action, player, target, false, "clock_unavailable", payload)
        return nil, "clock_unavailable"
    end
    expire(now)
    if pendingCount >= SMB_MANAGER_ACTION_MAX_PENDING then
        audit(action, player, target, false, "dispatch_saturated", payload)
        return nil, "dispatch_saturated"
    end
    sequence = sequence + 1
    local seed = type(getRandomUUID) == "function" and getRandomUUID() or nil
    if seed == nil then
        audit(action, player, target, false, "token_unavailable", payload)
        return nil, "token_unavailable"
    end
    local digest = hash(seed .. "|" .. action .. "|" .. target .. "|" .. tostring(sequence))
    if not digest then
        audit(action, player, target, false, "token_unavailable", payload)
        return nil, "token_unavailable"
    end
    local token = "smbact_" .. string.sub(digest, 1, 32)
    if definition.record then
        local recordExtra = {vanillaCapability = definition.vanilla, operatorRecord = action,
            text = text, visibleToPlayer = false, subjectKind = "character", subjectRef = characterSubject(target)}
        if not audit(action, player, target, true, "recorded", payload, recordExtra) then
            return nil, "audit_unavailable"
        end
        return {schema = A.SCHEMA, requestId = payload.requestId, action = action, target = target,
            dispatch = "none", recorded = true}, nil
    end
    if definition.grant then
        local fullType = grantType or (origin and origin.itemFullType) or nil
        local wanted = grantCount or 1
        local holder = onlinePlayer(target)
        if fullType == nil then
            audit(action, player, target, false, "item_type_invalid", payload)
            return nil, "item_type_invalid"
        end
        local requestExtra = {vanillaCapability = definition.vanilla, itemFullType = fullType,
            requestedCount = wanted, grantOrigin = origin and "player_history_event" or "operator_spawn",
            subjectKind = "character", subjectRef = characterSubject(target)}
        if origin then
            requestExtra.originSubjectRef = origin.subjectRef
            requestExtra.originSequence = origin.sequence
            requestExtra.originSessionId = origin.sessionId
        end
        if not audit(action, player, target, true, "authorized", payload, requestExtra) then
            return nil, "audit_unavailable"
        end
        if origin then
            settled[origin.key] = "reserved"
        end
        local executed, result = pcall(SMBManagerServerItemGrant.smbGrant, holder, fullType, wanted)
        if not executed or type(result) ~= "table" then
            result = {outcome = "failed", granted = 0, requested = wanted, reason = "grant_unavailable",
                itemFullType = fullType, authority = "server.vanilla_inventory_add"}
        end
        local outcomeExtra = {vanillaCapability = definition.vanilla, itemFullType = fullType,
            requestedCount = result.requested, grantedCount = result.granted, outcome = result.outcome,
            authority = result.authority, grantOrigin = requestExtra.grantOrigin,
            subjectKind = "character", subjectRef = requestExtra.subjectRef}
        if origin then
            outcomeExtra.originSubjectRef = origin.subjectRef
            outcomeExtra.originSequence = origin.sequence
            outcomeExtra.originSessionId = origin.sessionId
        end
        local recorded = audit(action, player, target, result.outcome == "completed", result.outcome, payload, outcomeExtra)
        if origin then
            settled[origin.key] = result.outcome == "completed" and "settled" or nil
        end
        return {schema = A.SCHEMA, requestId = payload.requestId, action = action, target = target,
            dispatch = "none", granted = result.granted, requested = result.requested,
            outcome = result.outcome, reason = recorded and result.reason or "outcome_unrecorded",
            itemFullType = fullType, originSequence = origin and origin.sequence or nil}, nil
    end
    local grantExtra = {dispatch = definition.dispatch, vanillaCapability = definition.vanilla}
    if text then
        grantExtra.text = text
        grantExtra.subjectKind = "character"
        grantExtra.subjectRef = characterSubject(target)
    end
    if points then
        grantExtra.points = points
        grantExtra.visibleToPlayer = true
    end
    if origin then
        grantExtra.originSubjectRef = origin.subjectRef
        grantExtra.originSequence = origin.sequence
        grantExtra.itemFullType = origin.itemFullType
    end
    if not audit(action, player, target, true, "authorized", payload, grantExtra) then
        return nil, "audit_unavailable"
    end
    if origin then
        settled[origin.key] = "reserved"
    end
    pending[token] = {action = action, target = target, dispatch = definition.dispatch, requester = player,
        requestId = payload.requestId, expires = now + SMB_MANAGER_ACTION_TOKEN_TTL_MS, origin = origin}
    pendingCount = pendingCount + 1
    local grant = {schema = A.SCHEMA, requestId = payload.requestId, action = action, target = target,
        dispatch = definition.dispatch, token = token, expiresInMs = SMB_MANAGER_ACTION_TOKEN_TTL_MS}
    if text then
        grant.text = text
    end
    if points then
        grant.points = points
    end
    if origin then
        grant.itemFullType = origin.itemFullType
        grant.originSequence = origin.sequence
    end
    return grant, nil
end

function A.smbLifecycle(player, payload)
    if type(payload) ~= "table" or payload.schema ~= A.SCHEMA or type(payload.token) ~= "string" then
        return false, "lifecycle_invalid"
    end
    local entry = pending[payload.token]
    if entry == nil then
        return false, "token_unknown"
    end
    local now = clock()
    if now ~= nil and now >= entry.expires then
        pending[payload.token] = nil
        pendingCount = pendingCount - 1
        if entry.origin then
            settled[entry.origin.key] = nil
        end
        audit(entry.action, player, entry.target, false, "token_expired", {requestId = entry.requestId})
        return false, "token_expired"
    end
    if player ~= entry.requester then
        audit(entry.action, player, entry.target, false, "dispatch_actor_mismatch", {requestId = entry.requestId})
        return false, "dispatch_actor_mismatch"
    end
    local phase = payload.phase
    if phase ~= "command_sent" and phase ~= "dispatch_failed" then
        return false, "phase_invalid"
    end
    pending[payload.token] = nil
    pendingCount = pendingCount - 1
    local lifecycleExtra = {dispatch = entry.dispatch, authority = "client.vanilla_dispatch"}
    if entry.origin then
        lifecycleExtra.originSubjectRef = entry.origin.subjectRef
        lifecycleExtra.originSequence = entry.origin.sequence
        lifecycleExtra.itemFullType = entry.origin.itemFullType
        if phase == "command_sent" then
            settled[entry.origin.key] = "settled"
        else
            settled[entry.origin.key] = nil
        end
    end
    audit(entry.action, player, entry.target, phase == "command_sent", phase, {requestId = entry.requestId}, lifecycleExtra)
    return true, phase
end

function A.smbPendingCount()
    return pendingCount
end

function A.smbOriginState(subjectRef, sessionId, sequence)
    return settled[originKey(subjectRef, sessionId, sequence)]
end
