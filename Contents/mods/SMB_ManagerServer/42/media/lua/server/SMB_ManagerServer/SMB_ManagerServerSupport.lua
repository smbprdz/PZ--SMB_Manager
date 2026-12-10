--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerSupport = SMBManagerServerSupport or {} -- Bounded operational queries routed through the SMB server.
local SMB_SUPPORT = SMBManagerServerSupport -- Authoritative support service.
local SMB_SUPPORT_CACHE = {} -- Ephemeral idempotency cache per real player connection.
local SMB_SUPPORT_FIELDS = {schema = true, requestId = true, action = true, onlineId = true, hours = true} -- Client selectors never supply authority.

local function smbSupportOption(name, fallback)
    if type(getSandboxOptions) ~= "function" then return fallback end
    local okOptions, options = pcall(getSandboxOptions)
    if not okOptions or not options or type(options.getOptionByName) ~= "function" then return fallback end
    local okOption, option = pcall(options.getOptionByName, options, "SMB_ManagerServer." .. name)
    if not okOption or not option or type(option.getValue) ~= "function" then return fallback end
    local okValue, value = pcall(option.getValue, option)
    if okValue and value ~= nil then return value end
    return fallback
end

local function smbSupportReply(player, requestId, ok, reason, data)
    local reply = {schema = 1, requestId = requestId, ok = ok, reason = reason, data = data}
    SMBManagerServer.smbSafeSendServerCommand(player, "support_response", reply)
    return reply
end

local function smbSupportInteger(value, maximum)
    return type(value) == "number" and value == value and value >= 0 and value <= maximum and value == math.floor(value)
end

local function smbSupportTarget(id)
    if not smbSupportInteger(id, 32767) then return nil end
    local players = getOnlinePlayers()
    local found = nil
    for i = 0, players:size() - 1 do
        local candidate = players:get(i)
        if candidate:getOnlineID() == id then
            if found then return nil end
            found = candidate
        end
    end
    return found
end

local function smbSupportCeiling(player, capability)
    local value = Capability and Capability[capability]
    local role = player and player:getRole()
    return value and role and role:hasCapability(value) == true
end

local function smbSupportRoster()
    local result, current = {}, {}
    local players = getOnlinePlayers()
    for i = 0, math.min(players:size(), 128) - 1 do
        local player = players:get(i)
        local record = SMBManagerServerPlayerHistory.smbCurrentRecord(player)
        if record then
            current[record.characterRef] = true
            result[#result + 1] = {label = record.label, onlineId = player:getOnlineID(), online = true}
        end
    end
    local recentHours = smbSupportOption("PlayersOffline24", true) == true and 24 or 0
    if recentHours > 0 then
        local state = SMBManagerServerPlayerHistory.state
        local cutoff = getTimestampMs() - recentHours * 3600000
        for _, id in ipairs(state.characterIds or {}) do
            local record = state.characters[id]
            if #result >= 128 then break end
            if record and not current[id] and record.lastSeenMs >= cutoff then
                result[#result + 1] = {label = record.label, online = false, lastSeenMs = record.lastSeenMs}
            end
        end
    end
    return result
end

local function smbSupportAudit(player, request, target, action, before, after, result)
    local actorRecord = SMBManagerServerPlayerHistory.smbCurrentRecord(player)
    local targetRecord = target and SMBManagerServerPlayerHistory.smbCurrentRecord(target)
    return SMBManagerServerAudit.smbEmit("administration", action, actorRecord and actorRecord.accountRef, {
        actorAccountRef = actorRecord and actorRecord.accountRef,
        actorLoginRef = actorRecord and actorRecord.loginRef,
        actorCharacterRef = actorRecord and actorRecord.characterRef,
        targetAccountRef = targetRecord and targetRecord.accountRef,
        targetLoginRef = targetRecord and targetRecord.loginRef,
        targetCharacterRef = targetRecord and targetRecord.characterRef,
        previousHours = before, observedHours = after
    }, {requestId = SMBManagerServerAudit.smbHash(request.requestId), target = targetRecord and targetRecord.characterRef, result = result})
end

function SMB_SUPPORT.smbCommand(player, request)
    if not player or type(request) ~= "table" or request.schema ~= 1 or type(request.requestId) ~= "string"
        or #request.requestId < 1 or #request.requestId > 64 or not string.match(request.requestId, "^[%w_%-]+$") then return end
    for key in pairs(request) do
        if not SMB_SUPPORT_FIELDS[key] then return smbSupportReply(player, request.requestId, false, "request_field_invalid") end
    end
    local action = request.action
    if action ~= "roster" and action ~= "survival_read" and action ~= "survival_set" then
        return smbSupportReply(player, request.requestId, false, "action_invalid")
    end
    if action == "roster" then
        local access = smbSupportOption("PlayersCommand", 1)
        if access ~= 2 and access ~= 3 then return smbSupportReply(player, request.requestId, false, "presence_disabled") end
        if access == 2 and not SMBManagerServerStaffServer.smbAuthorize(player, "player_history", request, nil, true) then
            return smbSupportReply(player, request.requestId, false, "capability_denied")
        end
        if SMBManagerServerPlayerHistory.state.healthy ~= true then return smbSupportReply(player, request.requestId, false, "history_unavailable") end
        return smbSupportReply(player, request.requestId, true, "presence_observed", {players = smbSupportRoster()})
    end
    local writing = action == "survival_set"
    local enabled = writing and smbSupportOption("SetHours", false) == true or not writing and smbSupportOption("GetHours", false) == true
    if not enabled then return smbSupportReply(player, request.requestId, false, "support_disabled") end
    local cap = writing and "staff_manage" or "player_history"
    local allowed, reason = SMBManagerServerStaffServer.smbAuthorize(player, cap, request, nil, true)
    if not allowed or reason == "internal_host" then return smbSupportReply(player, request.requestId, false, reason) end
    if not smbSupportCeiling(player, writing and "CanModifyPlayerStatsInThePlayerStatsUI" or "CanSeePlayersStats") then
        smbSupportAudit(player, request, nil, "support_denied", nil, nil, "denied")
        return smbSupportReply(player, request.requestId, false, "vanilla_capability_denied")
    end
    local target = smbSupportTarget(request.onlineId)
    if not target then return smbSupportReply(player, request.requestId, false, "target_unresolved") end
    local beforeOk, before = pcall(target.getHoursSurvived, target)
    if not beforeOk or type(before) ~= "number" or before ~= before then
        return smbSupportReply(player, request.requestId, false, "target_read_failed")
    end
    if not writing then return smbSupportReply(player, request.requestId, true, "survival_observed", {hours = before}) end
    if type(request.hours) ~= "number" or request.hours ~= request.hours or request.hours < 0 or request.hours > 1000000 then
        return smbSupportReply(player, request.requestId, false, "hours_invalid")
    end
    local cached = SMB_SUPPORT_CACHE[player]
    local fingerprint = tostring(request.onlineId) .. ":" .. tostring(request.hours)
    if cached and cached[request.requestId] then
        local hit = cached[request.requestId]
        if hit.fingerprint ~= fingerprint then return smbSupportReply(player, request.requestId, false, "request_conflict") end
        return smbSupportReply(player, request.requestId, hit.ok, hit.reason, hit.data)
    end
    if not smbSupportAudit(player, request, target, "support_survival_requested", before, request.hours, "requested")
        or not SMBManagerServer.smbFlushAuditCritical() then return smbSupportReply(player, request.requestId, false, "audit_unavailable") end
    local valid = SMBManagerServerStaffServer.smbAuthorize(player, cap, request, nil, false)
    if not valid or not smbSupportCeiling(player, "CanModifyPlayerStatsInThePlayerStatsUI") then
        return smbSupportReply(player, request.requestId, false, "authority_changed")
    end
    local writeOk = pcall(target.setHoursSurvived, target, request.hours)
    local readOk, after = pcall(target.getHoursSurvived, target)
    if not writeOk or not readOk or type(after) ~= "number" or after ~= after then
        smbSupportAudit(player, request, target, "support_survival_observed", before, nil, "failed")
        SMBManagerServer.smbFlushAuditCritical()
        return smbSupportReply(player, request.requestId, false, writeOk and "readback_failed" or "write_failed")
    end
    local applied = math.abs(after - request.hours) < 0.001
    local audited = smbSupportAudit(player, request, target, "support_survival_observed", before, after, applied and "observed" or "failed")
    local confirmed = audited and SMBManagerServer.smbFlushAuditCritical()
    local why = not confirmed and "applied_audit_unconfirmed" or applied and "survival_corrected" or "readback_failed"
    cached = cached or {order = {}}
    SMB_SUPPORT_CACHE[player] = cached
    cached[request.requestId] = {fingerprint = fingerprint, ok = applied and confirmed, reason = why, data = {hours = after}}
    cached.order[#cached.order + 1] = request.requestId
    if #cached.order > 32 then cached[table.remove(cached.order, 1)] = nil end
    return smbSupportReply(player, request.requestId, applied and confirmed, why, {hours = after})
end

function SMB_SUPPORT.smbCleanup()
    local present = {}
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do present[players:get(i)] = true end
    for player in pairs(SMB_SUPPORT_CACHE) do if not present[player] then SMB_SUPPORT_CACHE[player] = nil end end
end

if isServer() and Events.EveryOneMinute then Events.EveryOneMinute.Add(SMB_SUPPORT.smbCleanup) end
