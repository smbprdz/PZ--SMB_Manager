--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerErrorsProtocol"

SMBManagerServerErrors = SMBManagerServerErrors or {} -- The dedicated server's own error log, read by staff.
local SMB_ERRORS = SMBManagerServerErrors -- Module table.
SMB_ERRORS.state = SMB_ERRORS.state or {session = nil, dirty = true, lastRefreshAt = 0, lastScanAt = 0, busy = false, rows = nil, reason = "not_started", registered = false} -- Live state of the server error log.

local SMB_ERRORS_REFRESH_MS = 5000 -- Real time between incremental reads of the server console.
local SMB_ERRORS_SCAN_MIN_MS = 15000 -- Shortest time between two full scans, only on a staff request.
local SMB_ERRORS_TEXT_MAX = 11000 -- Largest report text sent in one reply, under the page budget.

local function smbErrorsCall(name, ...)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return false, "java_unavailable"
    end
    local reached, result = pcall(fn, ...)
    if not reached or type(result) ~= "string" then
        return false, "java_call_failed"
    end
    if string.sub(result, 1, 3) == "ok:" then
        return true, string.sub(result, 4)
    end
    if string.sub(result, 1, 6) == "empty:" then
        return true, ""
    end
    return false, string.sub(result, 1, 6) == "error:" and string.sub(result, 7) or result
end

local function smbErrorsField(payload, key)
    return string.match("|" .. tostring(payload or ""), "|" .. key .. "=([^|]+)")
end

local function smbErrorsModIds()
    local ids = {}
    if type(getActivatedMods) ~= "function" then
        return ids
    end
    local reached, list = pcall(getActivatedMods)
    if not reached or not list then
        return ids
    end
    local sized, count = pcall(list.size, list)
    if not sized or type(count) ~= "number" then
        return ids
    end
    for index = 0, count - 1 do
        local got, id = pcall(list.get, list, index)
        if got and id ~= nil then
            ids[#ids + 1] = tostring(id)
        end
    end
    return ids
end

local function smbErrorsModInfo(id)
    if type(getModInfoByID) ~= "function" then
        return nil
    end
    local reached, info = pcall(getModInfoByID, id)
    return reached and info or nil
end

local function smbErrorsModField(info, method)
    if not info or type(info[method]) ~= "function" then
        return ""
    end
    local reached, value = pcall(info[method], info)
    if not reached or value == nil then
        return ""
    end
    return tostring(value)
end

local function smbErrorsBuild()
    if type(getCore) ~= "function" then
        return "-"
    end
    local reached, core = pcall(getCore)
    if not reached or not core then
        return "-"
    end
    local named, version = pcall(core.getVersion, core)
    return named and version and tostring(version) or "-"
end

function SMB_ERRORS.smbEnvironment()
    local ids = smbErrorsModIds()
    local lines = {"Build        " .. smbErrorsBuild(), "Active mods  " .. tostring(#ids), "", "Load order"}
    for position, id in ipairs(ids) do
        local info = smbErrorsModInfo(id)
        local name = smbErrorsModField(info, "getName")
        lines[#lines + 1] = string.format("  %02d  %s (%s) %s %s", position, name ~= "" and name or id, id,
            smbErrorsModField(info, "getModVersion"), smbErrorsModField(info, "getWorkshopID"))
    end
    return table.concat(lines, "\n")
end

function SMB_ERRORS.smbContext()
    local ids = smbErrorsModIds()
    local lines = {"game.mode=dedicated server", "mods.active=" .. tostring(#ids)}
    for _, id in ipairs(ids) do
        local info = smbErrorsModInfo(id)
        local name = smbErrorsModField(info, "getName")
        if name ~= "" then
            local version = smbErrorsModField(info, "getModVersion")
            local workshop = smbErrorsModField(info, "getWorkshopID")
            if version ~= "" then
                lines[#lines + 1] = "mod.version." .. name .. "=" .. version
            end
            if workshop ~= "" then
                lines[#lines + 1] = "mod.workshop." .. name .. "=" .. workshop
            end
        end
    end
    return table.concat(lines, "\n")
end

function SMB_ERRORS.smbRefresh(now)
    local state = SMB_ERRORS.state
    if state.busy then
        return false
    end
    state.busy = true
    state.lastRefreshAt = now
    local ok, payload = smbErrorsCall("smbManagerServerErrorsRefresh")
    state.busy = false
    if not ok then
        state.reason = payload
        return false
    end
    local session = smbErrorsField(payload, "session")
    if not session or not string.match(session, "^[0-9a-f%-]+$") then
        state.reason = "invalid_session"
        return false
    end
    if session ~= state.session or (tonumber(smbErrorsField(payload, "new")) or 0) > 0 then
        state.dirty = true
    end
    state.session = session
    state.reason = nil
    return true
end

function SMB_ERRORS.smbTick()
    if type(isServer) ~= "function" or not isServer() or type(getTimestampMs) ~= "function" then
        return
    end
    local now = getTimestampMs()
    if now - SMB_ERRORS.state.lastRefreshAt >= SMB_ERRORS_REFRESH_MS then
        pcall(SMB_ERRORS.smbRefresh, now)
    end
end

function SMB_ERRORS.smbRows(now)
    local state = SMB_ERRORS.state
    if state.session == nil then
        SMB_ERRORS.smbRefresh(now)
    end
    if state.session == nil then
        return nil, state.reason or "errors_unavailable"
    end
    local stale = state.rows == nil or (state.dirty and now - state.lastScanAt >= SMB_ERRORS_SCAN_MIN_MS)
    if stale and not state.busy then
        state.busy = true
        local scanned, scanReason = smbErrorsCall("smbManagerServerErrorsScan", SMB_ERRORS.smbEnvironment(), "")
        local listed, listing = false, nil
        if scanned then
            listed, listing = smbErrorsCall("smbManagerServerErrorsList")
        end
        state.busy = false
        state.lastScanAt = now
        if not scanned then
            return nil, scanReason
        end
        if not listed then
            return nil, listing
        end
        local rows = {}
        for line in string.gmatch(listing, "[^\n]+") do
            if string.find(line, "\t", 1, true) then
                rows[#rows + 1] = line
            end
        end
        state.rows = rows
        state.dirty = false
    end
    return state.rows, nil
end

function SMB_ERRORS.smbPage(rows, page)
    local chunks, current, size = {}, {}, 0
    for _, line in ipairs(rows) do
        local cost = #line + 1
        if size + cost > SMBManagerServer.ERRORS_PAGE_BYTES - 512 and #current > 0 then
            chunks[#chunks + 1] = current
            current, size = {}, 0
        end
        if cost <= SMBManagerServer.ERRORS_PAGE_BYTES - 512 then
            current[#current + 1] = line
            size = size + cost
        end
    end
    if #current > 0 or #chunks == 0 then
        chunks[#chunks + 1] = current
    end
    local index = math.max(1, math.min(page or 1, #chunks))
    return table.concat(chunks[index], "\n"), index, #chunks
end

local function smbErrorsClip(text)
    if #text <= SMB_ERRORS_TEXT_MAX then
        return text, false
    end
    local cut = string.sub(text, 1, SMB_ERRORS_TEXT_MAX)
    local lastBreak = nil
    local position = 1
    while true do
        local found = string.find(cut, "\n", position, true)
        if not found then
            break
        end
        lastBreak = found
        position = found + 1
    end
    if lastBreak and lastBreak > SMB_ERRORS_TEXT_MAX / 2 then
        cut = string.sub(cut, 1, lastBreak - 1)
    end
    return cut, true
end

local function smbErrorsReply(player, payload, ok, reason, extra)
    SMBManagerServer.smbSafeSendServerCommand(player, SMBManagerServer.ERRORS_RESPONSE,
        SMBManagerServer.smbErrorsPayload(payload and payload.requestId, payload and payload.mode, ok, reason, extra))
    if type(SMBManagerServer.smbAuditClientCommand) == "function" then
        SMBManagerServer.smbAuditClientCommand(player, SMBManagerServer.ERRORS_REQUEST, payload, ok and "accepted" or "denied", reason)
    end
end

function SMB_ERRORS.smbOnRequest(player, payload)
    local valid, reason = SMBManagerServer.smbValidErrorsRequest(payload)
    if not valid then
        smbErrorsReply(player, payload, false, reason, nil)
        return
    end
    local now = getTimestampMs()
    if payload.mode == "list" then
        local rows, failure = SMB_ERRORS.smbRows(now)
        if not rows then
            smbErrorsReply(player, payload, false, failure or "errors_unavailable", nil)
            return
        end
        local text, page, pages = SMB_ERRORS.smbPage(rows, payload.page)
        smbErrorsReply(player, payload, true, nil, {session = SMB_ERRORS.state.session, page = page, pages = pages,
            count = #rows, lines = text})
        return
    end
    if payload.mode == "detail" then
        local ok, text = smbErrorsCall("smbManagerServerErrorsRead", payload.name)
        if not ok then
            smbErrorsReply(player, payload, false, text or "read_failed", nil)
            return
        end
        local clipped, truncated = smbErrorsClip(text)
        smbErrorsReply(player, payload, true, nil, {name = payload.name, text = clipped, truncated = truncated})
        return
    end
    local fn = payload.kind == "short" and "smbManagerServerErrorsShort" or "smbManagerServerErrorsPlain"
    local ok, text = smbErrorsCall(fn, payload.session, payload.group, "", SMB_ERRORS.smbContext())
    if not ok then
        smbErrorsReply(player, payload, false, text or "copy_failed", nil)
        return
    end
    local clipped, truncated = smbErrorsClip(text)
    smbErrorsReply(player, payload, true, nil, {kind = payload.kind, group = payload.group, text = clipped, truncated = truncated})
end

function SMB_ERRORS.smbRegister()
    local state = SMB_ERRORS.state
    if state.registered or type(isServer) ~= "function" or not isServer() or type(Events) ~= "table" then
        return
    end
    if Events.OnTick and type(Events.OnTick.Add) == "function" then
        Events.OnTick.Add(SMB_ERRORS.smbTick)
        state.registered = true
    end
end

SMB_ERRORS.smbRegister()
