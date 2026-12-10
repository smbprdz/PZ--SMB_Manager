--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerMaintenance = SMBManagerServerMaintenance or {} -- Asynchronous observation of the configured Workshop items.
local SMB_MAINTENANCE = SMBManagerServerMaintenance -- Server-owned update observation.
local SMB_MAINTENANCE_STATE = {health = "idle", pending = false, generation = 0, nextAt = 0, changes = 0, lastSuccess = 0, watchEnabled = false, localUnready = 0, needsUpdate = 0} -- Bounded query lifecycle.
local SMB_MAINTENANCE_BASELINE = {} -- First complete observation in this server process.
local SMB_MAINTENANCE_LAST_RESTART = nil -- Last observed update set scheduled in this process, including subsequent cancellation.

local function smbMaintenanceRead(name, fallback)
    if type(getSandboxOptions) ~= "function" then return fallback end
    local okOptions, options = pcall(getSandboxOptions)
    if not okOptions or not options or type(options.getOptionByName) ~= "function" then return fallback end
    local okOption, option = pcall(options.getOptionByName, options, "SMB_ManagerServer." .. name)
    if not okOption or not option or type(option.getValue) ~= "function" then return fallback end
    local okValue, value = pcall(option.getValue, option)
    if okValue and value ~= nil then return value end
    return fallback
end

local function smbMaintenanceConfiguredItems()
    if type(getServerOptions) ~= "function" or type(ArrayList) ~= "table" or type(ArrayList.new) ~= "function" then return nil end
    local okOptions, options = pcall(getServerOptions)
    if not okOptions or not options or type(options.getOption) ~= "function" then return nil end
    local okValue, value = pcall(options.getOption, options, "WorkshopItems")
    if not okValue or type(value) ~= "string" then return nil end
    local items, seen, count, cursor = ArrayList.new(), {}, 0, 1
    while cursor <= #value do
        local startAt, endAt = string.find(value, "[^;]+", cursor)
        if not startAt then break end
        local token = string.sub(value, startAt, endAt)
        local id = string.gsub(string.gsub(token, "^%s+", ""), "%s+$", "")
        if #id < 1 or #id > 20 or string.match(id, "^%d+$") == nil or seen[id] then return nil end
        count = count + 1
        if count > 512 then return nil end
        seen[id] = true
        items:add(id)
        cursor = endAt + 1
    end
    return items
end

local function smbMaintenanceAudit(result, reason, count)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then return false end
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "integration", "maintenance_observation", nil, {
        itemCount = count or 0, updateCount = SMB_MAINTENANCE_STATE.changes,
        observerGeneration = SMB_MAINTENANCE_STATE.generation,
        localUnreadyCount = SMB_MAINTENANCE_STATE.localUnready,
        needsUpdateCount = SMB_MAINTENANCE_STATE.needsUpdate
    }, {result = result, reason = reason})
    return ok and accepted == true
end

local function smbMaintenanceCollect(details, detailCount, context)
    local seen, observed, updates, count, unready, needsUpdate = {}, {}, 0, 0, 0, 0
    for i = 0, detailCount - 1 do
        local item = details:get(i)
        local id = item:getIDString()
        if not context.expected[id] or seen[id] then return nil, nil, nil, nil end
        seen[id] = true; count = count + 1
        local stamp = item:getTimeUpdated()
        local itemState = item:getState()
        if type(stamp) ~= "number" or stamp < 0 or type(itemState) ~= "string" then return nil, nil, nil, nil end
        observed[#observed + 1] = {id = id, stamp = stamp}
        if itemState == "NeedsUpdate" then needsUpdate = needsUpdate + 1 end
        if itemState == "NeedsUpdate" or (SMB_MAINTENANCE_BASELINE[id] and stamp > SMB_MAINTENANCE_BASELINE[id]) then updates = updates + 1 end
        if itemState ~= "Installed" and itemState ~= "NeedsUpdate" then unready = unready + 1 end
    end
    return observed, updates, count, unready, needsUpdate
end

function SMB_MAINTENANCE.smbSnapshot()
    local s = SMB_MAINTENANCE_STATE
    local operation = SMBManagerServer and SMBManagerServer.operationState
    return {health = s.health, pending = s.pending, updates = s.changes, lastSuccessMs = s.lastSuccess, watchEnabled = s.watchEnabled, nextAt = s.nextAt, generation = s.generation, localUnready = s.localUnready, needsUpdate = s.needsUpdate,
        restartAuthority = smbMaintenanceRead("WorkshopAutoRestart", false) == true and "server_policy" or "operator_required",
        restartPending = operation ~= nil and operation.correlationId == s.restartCorrelation, saveCompletion = "unverified"}
end

function SMB_MAINTENANCE.smbResult(context, status, details)
    local state = SMB_MAINTENANCE_STATE
    if not context or context.generation ~= state.generation or not state.pending then return false end
    state.pending = false
    local sizeOk, detailCount = false, nil
    if details and type(details.size) == "function" then
        sizeOk, detailCount = pcall(details.size, details)
    end
    if sizeOk ~= true or type(detailCount) ~= "number" or detailCount < 0 or detailCount > 512 then
        state.health = "unavailable"
        smbMaintenanceAudit("failed", "query_failed", 0)
        return false
    end
    if status ~= "Completed" then
        state.health = "unavailable"
        smbMaintenanceAudit("failed", "query_failed", 0)
        return false
    end
    if detailCount ~= context.count then
        state.health = "incomplete"
        smbMaintenanceAudit("failed", "query_incomplete", detailCount)
        return false
    end
    local ok, observed, updates, count, unready, needsUpdate = pcall(smbMaintenanceCollect, details, detailCount, context)
    if not ok or not observed then
        state.health = "unavailable"
        smbMaintenanceAudit("failed", "query_exception", 0)
        return false
    end
    if count ~= context.count then
        state.health = "incomplete"
        smbMaintenanceAudit("failed", "query_incomplete", count)
        return false
    end
    state.localUnready = unready
    state.needsUpdate = needsUpdate
    for i = 1, #observed do
        local item = observed[i]
        if not SMB_MAINTENANCE_BASELINE[item.id] then SMB_MAINTENANCE_BASELINE[item.id] = item.stamp end
    end
    state.health = "healthy"; state.changes = updates; state.lastSuccess = getTimestampMs()
    local reason = updates > 0 and "updates_pending_operator" or unready > 0 and "no_update_observed_local_state_unready" or "no_update_observed"
    local audited = smbMaintenanceAudit("observed", reason, count)
    if audited and updates > 0 and smbMaintenanceRead("WorkshopAutoRestart", false) == true then
        local stamps = {}
        for i = 1, #observed do stamps[#stamps + 1] = observed[i].id .. ":" .. tostring(observed[i].stamp) end
        table.sort(stamps)
        local signature = table.concat(stamps, ";")
        if signature ~= SMB_MAINTENANCE_LAST_RESTART and type(SMBManagerServer.smbScheduleServerRestart) == "function" then
            local delay = tonumber(smbMaintenanceRead("RestartDelayMinutes", 5)) or 5
            if delay ~= delay then delay = 5 end
            delay = math.max(1, math.min(60, math.floor(delay)))
            local correlation = "workshop-restart-" .. tostring(state.generation)
            local accepted = SMBManagerServer.smbScheduleServerRestart(delay * 60, correlation)
            if accepted then
                SMB_MAINTENANCE_LAST_RESTART = signature
                state.restartCorrelation = correlation
            end
        end
    end
    return true
end

function SMB_MAINTENANCE.smbTick()
    local state = SMB_MAINTENANCE_STATE
    if not SMBManagerServer or not SMBManagerServer.serverReady then return end
    local now = getTimestampMs()
    local watchEnabled = smbMaintenanceRead("EnableModWatch", false) == true
    state.watchEnabled = watchEnabled
    if not watchEnabled then
        state.pending = false
        if state.health ~= "disabled" then
            state.health = "disabled"
            smbMaintenanceAudit("observed", "policy_disabled", 0)
        end
        return
    end
    if state.pending then
        if now >= state.deadline then
            state.pending = false; state.health = "unavailable"
            smbMaintenanceAudit("failed", "query_timeout", 0)
        end
        return
    end
    if now < state.nextAt then return end
    local minutes = tonumber(smbMaintenanceRead("WorkshopPollingIntervalMinutes", 5)) or 5
    if minutes ~= minutes then minutes = 5 end
    if minutes < 1 then minutes = 1 elseif minutes > 120 then minutes = 120 end
    state.nextAt = now + minutes * 60000
    local ids = smbMaintenanceConfiguredItems()
    if not ids then state.health = "unavailable"; smbMaintenanceAudit("failed", "configured_items_invalid", 0); return end
    if ids:size() == 0 then
        if state.health ~= "not_applicable" then state.health = "not_applicable"; smbMaintenanceAudit("observed", "no_configured_items", 0) end
        return
    end
    if ids:size() > 512 or type(querySteamWorkshopItemDetails) ~= "function" then
        state.health = "unavailable"; smbMaintenanceAudit("failed", "query_unavailable", 0); return
    end
    state.generation = state.generation + 1
    local context = {generation = state.generation, expected = {}, count = 0}
    for i = 0, ids:size() - 1 do
        local id = ids:get(i)
        if not context.expected[id] then context.expected[id] = true; context.count = context.count + 1 end
    end
    state.pending = true; state.deadline = now + 30000; state.health = "checking"; state.localUnready = 0; state.needsUpdate = 0
    if not smbMaintenanceAudit("requested", "query_started", context.count) then
        state.pending = false; state.health = "unavailable"; return
    end
    if not pcall(querySteamWorkshopItemDetails, ids, SMB_MAINTENANCE.smbResult, context) then
        state.pending = false; state.health = "unavailable"; smbMaintenanceAudit("failed", "query_exception", 0)
    end
end

function SMB_MAINTENANCE.smbCheckNow()
    if not isServer() or SMB_MAINTENANCE_STATE.pending then return false end
    SMB_MAINTENANCE_STATE.nextAt = 0
    SMB_MAINTENANCE.smbTick()
    return SMB_MAINTENANCE_STATE.pending
end

if isServer() then Events.OnTickEvenPaused.Add(SMB_MAINTENANCE.smbTick) end
