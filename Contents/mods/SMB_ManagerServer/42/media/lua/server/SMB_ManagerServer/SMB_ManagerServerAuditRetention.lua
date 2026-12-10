--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerAuditRetention = SMBManagerServerAuditRetention or {} -- Audit retention cycle scheduler.
local SMB_RETENTION = SMBManagerServerAuditRetention -- Server-owned retention scheduler.
local SMB_RETENTION_START_DELAY_MS = 120000 -- Delay after server start before the first cycle.
local SMB_RETENTION_INTERVAL_MS = 21600000 -- Real time between cycles.
local SMB_RETENTION_POLL_MS = 5000 -- Status polling interval while a month archives.
local SMB_RETENTION_BUSY_RETRY_MS = 30000 -- Delay before retrying a busy start.
local SMB_RETENTION_CHAIN_MS = 1000 -- Delay before the next month starts inside one cycle.
local SMB_RETENTION_MAX_STARTS = 24 -- Months started in one cycle.
local SMB_RETENTION_MAX_BUSY = 24 -- Busy retries allowed in one cycle.
local SMB_RETENTION_MAX_NAMES = 4 -- Archive names carried by one event.
local SMB_RETENTION_MAX_SCAN = 64 -- Status entries inspected for archive names.
local SMB_RETENTION_NUMBER_KEYS = {"monthsRemaining", "filesArchived", "bytesArchived", "filesDeleted", "bytesDeleted", "archivesExpired", "exportsDeleted", "rotated", "skippedChanged"} -- Numeric status fields copied to the event.
local SMB_RETENTION_STATE = {phase = "idle", nextAt = nil, starts = 0, busy = 0} -- Cycle lifecycle.

local function smbRetentionNow()
    if type(getTimestampMs) ~= "function" then
        return nil
    end
    local ok, value = pcall(getTimestampMs)
    return tonumber(ok and value or nil)
end

local function smbRetentionSafeToken(value, fallback)
    if type(value) == "string" and #value > 0 and #value <= 96 and string.match(value, "^[%w_%.%-]+$") then
        return value
    end
    return fallback
end

local function smbRetentionEmit(action, result, reason, payload)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "audit", action, nil, payload or {}, {
        result = result,
        reason = reason,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    return ok and accepted == true
end

local function smbRetentionParse(text)
    if type(text) ~= "string" then
        return nil
    end
    local state = string.match(text, '"state":"(%a+)"')
    if not state then
        return nil
    end
    local report = {
        state = state,
        month = smbRetentionSafeToken(string.match(text, '"month":"([%d%-]*)"'), ""),
        error = smbRetentionSafeToken(string.match(text, '"error":"([^"]*)"'), ""),
        names = {},
        archiveCount = 0
    }
    for index = 1, #SMB_RETENTION_NUMBER_KEYS do
        local key = SMB_RETENTION_NUMBER_KEYS[index]
        report[key] = tonumber(string.match(text, '"' .. key .. '":(%-?%d+)')) or 0
    end
    local from = 1
    for _ = 1, SMB_RETENTION_MAX_SCAN do
        local first, last, name = string.find(text, '"name":"([^"]*)"', from)
        if not first then
            break
        end
        from = last + 1
        report.archiveCount = report.archiveCount + 1
        local safe = smbRetentionSafeToken(name, nil)
        if safe and #report.names < SMB_RETENTION_MAX_NAMES then
            table.insert(report.names, safe)
        end
    end
    return report
end

local function smbRetentionFinish(now)
    local state = SMB_RETENTION_STATE
    state.phase = "idle"
    state.starts = 0
    state.busy = 0
    state.nextAt = now + SMB_RETENTION_INTERVAL_MS
end

local function smbRetentionFail(now, reason, month)
    local state = SMB_RETENTION_STATE
    local safe = smbRetentionSafeToken(reason, "retention_failed")
    smbRetentionEmit("retention_failed", "failed", safe, {error = safe, month = month or "", monthsStarted = state.starts})
    smbRetentionFinish(now)
end

local function smbRetentionCompleted(report)
    return smbRetentionEmit("retention_completed", "success", nil, {
        month = report.month,
        monthsStarted = SMB_RETENTION_STATE.starts,
        monthsRemaining = report.monthsRemaining,
        archiveCount = report.archiveCount,
        archiveNames = table.concat(report.names, ","),
        filesArchived = report.filesArchived,
        bytesArchived = report.bytesArchived,
        filesDeleted = report.filesDeleted,
        bytesDeleted = report.bytesDeleted,
        archivesExpired = report.archivesExpired,
        exportsDeleted = report.exportsDeleted,
        rotated = report.rotated,
        skippedChanged = report.skippedChanged
    })
end

local function smbRetentionStartMonth(now)
    local state = SMB_RETENTION_STATE
    if type(smbManagerServerAuditRetentionStart) ~= "function" or type(smbManagerServerAuditRetentionStatus) ~= "function" then
        smbRetentionFinish(now)
        return
    end
    if state.starts >= SMB_RETENTION_MAX_STARTS then
        smbRetentionFinish(now)
        return
    end
    local ok, result = pcall(smbManagerServerAuditRetentionStart, false)
    if not ok or type(result) ~= "string" then
        smbRetentionFail(now, "retention_start_failed", "")
        return
    end
    if result == "started" then
        state.starts = state.starts + 1
        state.phase = "running"
        state.nextAt = now + SMB_RETENTION_POLL_MS
    elseif result == "busy" then
        state.busy = state.busy + 1
        if state.busy > SMB_RETENTION_MAX_BUSY then
            smbRetentionFinish(now)
            return
        end
        state.phase = "start"
        state.nextAt = now + SMB_RETENTION_BUSY_RETRY_MS
    elseif string.sub(result, 1, 6) == "error:" then
        smbRetentionFail(now, string.sub(result, 7), "")
    else
        smbRetentionFail(now, "retention_start_unexpected", "")
    end
end

local function smbRetentionPoll(now)
    local state = SMB_RETENTION_STATE
    if type(smbManagerServerAuditRetentionStatus) ~= "function" then
        smbRetentionFail(now, "retention_status_unavailable", "")
        return
    end
    local ok, text = pcall(smbManagerServerAuditRetentionStatus)
    local report = ok and smbRetentionParse(text) or nil
    if not report then
        smbRetentionFail(now, "retention_status_unavailable", "")
        return
    end
    if report.state == "running" then
        state.nextAt = now + SMB_RETENTION_POLL_MS
    elseif report.state == "done" then
        smbRetentionCompleted(report)
        if report.monthsRemaining > 0 and state.starts < SMB_RETENTION_MAX_STARTS then
            state.phase = "start"
            state.nextAt = now + SMB_RETENTION_CHAIN_MS
        else
            smbRetentionFinish(now)
        end
    elseif report.state == "failed" then
        smbRetentionFail(now, report.error, report.month)
    else
        smbRetentionFail(now, "retention_status_unexpected", report.month)
    end
end

function SMB_RETENTION.smbOnServerStarted()
    local now = smbRetentionNow()
    if not now then
        return
    end
    local state = SMB_RETENTION_STATE
    state.phase = "idle"
    state.starts = 0
    state.busy = 0
    state.nextAt = now + SMB_RETENTION_START_DELAY_MS
end

function SMB_RETENTION.smbTick()
    local state = SMB_RETENTION_STATE
    local nextAt = state.nextAt
    if not nextAt then
        return
    end
    local now = smbRetentionNow()
    if not now or now < nextAt then
        return
    end
    if state.phase == "running" then
        smbRetentionPoll(now)
        return
    end
    if state.phase == "idle" then
        state.starts = 0
        state.busy = 0
    end
    smbRetentionStartMonth(now)
end

if type(isServer) == "function" and isServer() and Events then
    if Events.OnServerStarted and Events.OnServerStarted.Add then
        Events.OnServerStarted.Add(SMB_RETENTION.smbOnServerStarted)
    end
    if Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add then
        Events.OnTickEvenPaused.Add(SMB_RETENTION.smbTick)
    end
end
