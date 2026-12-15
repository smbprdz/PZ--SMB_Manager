--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_DIAGNOSTICS_SET = "default" -- Active mod list the game loads at boot.
local SMB_MANAGER_DIAGNOSTICS_UNKNOWN = "-" -- Placeholder for metadata a mod did not declare.
local SMB_MANAGER_DIAGNOSTICS_SCANNED = false -- Guards the boot scan so it runs once per Lua lifetime.
local SMB_MANAGER_DIAGNOSTICS_LOG_DIR = "SMB_ErrorLOG" -- Folder the runtime writes incidents into, beside the save data.
local SMB_MANAGER_DIAGNOSTICS_POLL_MS = 250 -- Interval between bounded console-tail checks.
local SMB_MANAGER_DIAGNOSTICS_SETTLE_MS = 750 -- Quiet time before an open console block is committed.
local SMB_MANAGER_DIAGNOSTICS_MAX_DIRTY_MS = 2500 -- Maximum delay before a dirty ledger is rendered.
local SMB_MANAGER_DIAGNOSTICS_LAST_POLL = 0 -- Timestamp of the latest bounded console-tail check.
local SMB_MANAGER_DIAGNOSTICS_LAST_ACTIVITY = 0 -- Timestamp of the latest evidence or counter change.
local SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE = 0 -- Timestamp when the current render request began.
local SMB_MANAGER_DIAGNOSTICS_DIRTY = false -- True while new evidence awaits one grouped render.
local SMB_MANAGER_DIAGNOSTICS_RETRY_AT = 0 -- Next bounded retry after a monitor callback fails.
local SMB_MANAGER_DIAGNOSTICS_RETRY_MS = 5000 -- Backoff for a faulty callback without disabling capture.
local SMB_MANAGER_DIAGNOSTICS_INFO_LINES = 80 -- Upper bound of mod.info lines read for one version lookup.
local SMB_MANAGER_DIAGNOSTICS_JOB = nil -- Background scan the monitor waits for: ticket, kind and the console state it answers.
local SMB_MANAGER_DIAGNOSTICS_ROWS = nil -- Rows the finished background scan listed, handed to the next list refresh.
SMBManager.smbDiagnosticsFailure = nil -- Capture failure, independent of whether the cached list is readable.
SMBManager.smbDiagnosticsPending = false -- Evidence is still catching up with the local console.

local function smbDiagnosticsSetState(state, reason)
    local previousFailure = SMBManager.smbDiagnosticsFailure
    local previousPending = SMBManager.smbDiagnosticsPending
    SMBManager.smbDiagnosticsFailure = state == "failed"
        and tostring(reason or "diagnostics_refresh_failed") or nil
    SMBManager.smbDiagnosticsPending = state == "pending"
    if state == "failed" then
        SMB_MANAGER_DIAGNOSTICS_SCANNED = false
    end
    if previousFailure == SMBManager.smbDiagnosticsFailure
            and previousPending == SMBManager.smbDiagnosticsPending then
        return
    end
    local panel = SMBManager.smbErrorWindow
    if panel and type(panel.updateFilterSummary) == "function" then
        panel:updateFilterSummary()
    end
    if type(SMBManager.smbErrorBadgeTone) == "function" then
        SMBManager.smbErrorBadgeTone()
    end
    if type(SMBManager.smbErrorBadgeTooltip) == "function" then
        SMBManager.smbErrorBadgeTooltip()
    end
end

local function smbDiagnosticsRoot()
    if type(getMyDocumentFolder) ~= "function" then
        return nil
    end
    local reached, folder = pcall(getMyDocumentFolder)
    if not reached or type(folder) ~= "string" or folder == "" then
        return nil
    end
    return folder
end

local function smbDiagnosticsBuild()
    if type(getCore) ~= "function" then
        return SMB_MANAGER_DIAGNOSTICS_UNKNOWN
    end
    local reached, core = pcall(getCore)
    if not reached or not core then
        return SMB_MANAGER_DIAGNOSTICS_UNKNOWN
    end
    local named, version = pcall(core.getVersion, core)
    return named and version and tostring(version)
        or SMB_MANAGER_DIAGNOSTICS_UNKNOWN
end

function SMBManager.smbDiagnosticsActiveIds()
    local ids = {}
    if type(ActiveMods) ~= "table" then
        return ids
    end
    local reached, set = pcall(ActiveMods.getById, SMB_MANAGER_DIAGNOSTICS_SET)
    if not reached or not set then
        return ids
    end
    local listed, mods = pcall(set.getMods, set)
    if not listed or not mods then
        return ids
    end
    local sized, count = pcall(mods.size, mods)
    if not sized or not count then
        return ids
    end
    for index = 1, count do
        local read, modID = pcall(mods.get, mods, index - 1)
        if read and modID then
            ids[#ids + 1] = tostring(modID)
        end
    end
    return ids
end

function SMBManager.smbDiagnosticsLogRoot()
    local folder = smbDiagnosticsRoot()
    if not folder then
        return nil
    end
    return folder .. getFileSeparator() .. SMB_MANAGER_DIAGNOSTICS_LOG_DIR
end

function SMBManager.smbDiagnosticsWorkshopByName()
    local named = {}
    for _, modID in ipairs(SMBManager.smbDiagnosticsActiveIds()) do
        local found, info = pcall(getModInfoByID, modID)
        if found and info then
            local titled, title = pcall(info.getName, info)
            local carded, workshop = pcall(info.getWorkshopID, info)
            if titled and title and carded and workshop
                    and tostring(workshop) ~= "" then
                named[tostring(title)] = tostring(workshop)
            end
        end
    end
    return named
end

function SMBManager.smbDiagnosticsIsSimbaMod(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    for _, modID in ipairs(SMBManager.smbDiagnosticsActiveIds()) do
        local found, info = pcall(getModInfoByID, modID)
        if found and info then
            local titled, title = pcall(info.getName, info)
            local signed, author = pcall(info.getAuthor, info)
            if titled and tostring(title) == name and signed and author
                    and string.lower(tostring(author)) == "simbaproduz" then
                return true
            end
        end
    end
    return false
end

local function smbDiagnosticsField(info, reader)
    if not info then
        return SMB_MANAGER_DIAGNOSTICS_UNKNOWN
    end
    local reached, value = pcall(reader, info)
    if not reached or value == nil then
        return SMB_MANAGER_DIAGNOSTICS_UNKNOWN
    end
    local text = tostring(value)
    return text ~= "" and text or SMB_MANAGER_DIAGNOSTICS_UNKNOWN
end

local function smbDiagnosticsModLine(position, modID)
    local found, info = pcall(getModInfoByID, modID)
    info = found and info or nil
    local shown = smbDiagnosticsField(info, info and info.getName)
    if shown == SMB_MANAGER_DIAGNOSTICS_UNKNOWN then
        shown = modID
    end
    return string.format("  %02d  %-36s %-24s %-10s %-12s %s", position,
        string.sub(shown, 1, 36), string.sub(modID, 1, 24),
        smbDiagnosticsField(info, info and info.getModVersion),
        smbDiagnosticsField(info, info and info.getWorkshopID),
        smbDiagnosticsField(info, info and info.getSource))
end

function SMBManager.smbDiagnosticsEnvironment()
    local ids = SMBManager.smbDiagnosticsActiveIds()
    local lines = {}
    lines[#lines + 1] = "Build        " .. smbDiagnosticsBuild()
    lines[#lines + 1] = "Mods ativos  " .. tostring(#ids)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Ordem de carga"
    lines[#lines + 1] = "  ##  Nome exibido                          Mod ID                   "
        .. string.format("%-11s", getText("UI_SMB_Manager_ErrorEnvVersion"))
        .. "WorkshopID   Fonte"
    for position, modID in ipairs(ids) do
        lines[#lines + 1] = smbDiagnosticsModLine(position, modID)
    end
    return table.concat(lines, "\n")
end

function SMBManager.smbDiagnosticsVocabulary()
    local pairsList = {
        {"incident", "ErrorIncident"}, {"field", "ErrorField"},
        {"value", "ErrorValue"}, {"when", "ErrorWhen"},
        {"recovery", "ErrorRecovery"},
        {"recovery.repaired", "ErrorRecoveryRepaired"},
        {"recovery.continued", "ErrorRecoveryContinued"},
        {"recovery.aborted", "ErrorRecoveryAborted"},
        {"recovery.unknown", "ErrorRecoveryUnknown"},
        {"origin", "ErrorOrigin"}, {"origin.engine", "ErrorOriginEngine"},
        {"origin.unknownmod", "ErrorOriginUnknownMod"},
        {"involved", "ErrorInvolved"}, {"involved.none", "ErrorInvolvedNone"},
        {"occurrences", "ErrorOccurrences"}, {"session", "ErrorSession"},
        {"identity", "ErrorIdentity"}, {"summary", "ErrorSummary"},
        {"trace", "ErrorTrace"}, {"environment", "ErrorEnvironment"},
        {"diagnosis", "ErrorDiagnosis"},
        {"diagnosis.translation", "ErrorDiagTranslation"},
        {"diagnosis.probe", "ErrorDiagProbe"},
        {"diagnosis.container", "ErrorDiagContainer"},
        {"diagnosis.tiledef.resolved", "ErrorDiagTileDefResolved"},
        {"diagnosis.tiledef.unknown", "ErrorDiagTileDefUnknown"},
        {"fact.name", "ErrorFactName"},
        {"diagnosis.engine.involved", "ErrorDiagEngineInvolved"},
        {"diagnosis.engine", "ErrorDiagEngine"},
        {"diagnosis.engine.fallback", "ErrorDiagEngineFallback"},
        {"diagnosis.engine.missingcallback", "ErrorDiagEngineMissingCallback"},
        {"diagnosis.engine.missingbone", "ErrorDiagEngineMissingBone"},
        {"diagnosis.engine.missingproperties", "ErrorDiagEngineMissingProperties"},
        {"diagnosis.engine.duplicateroom", "ErrorDiagEngineDuplicateRoom"},
        {"diagnosis.engine.uncertain", "ErrorDiagEngineUncertain"},
        {"diagnosis.unknownmod", "ErrorDiagUnknownMod"},
        {"plain.blame.uncertain", "ErrorPlainBlameUncertain"},
        {"diagnosis.require", "ErrorDiagRequire"},
        {"diagnosis.lua.callnil", "ErrorDiagLuaCallNil"},
        {"diagnosis.lua.callnonfunction", "ErrorDiagLuaCallNonFunction"},
        {"diagnosis.lua.indextable", "ErrorDiagLuaIndexTable"},
        {"diagnosis.lua.concat", "ErrorDiagLuaConcat"},
        {"diagnosis.unknown", "ErrorDiagUnknown"},
        {"fact.caller", "ErrorFactCaller"},
        {"fact.missing", "ErrorFactMissing"},
        {"fact.conversion", "ErrorFactConversion"},
        {"fact.passedthrough", "ErrorFactPassedThrough"},
        {"fact.signature", "ErrorFactSignature"},
        {"fact.action", "ErrorFactAction"},
        {"fact.number", "ErrorFactDeclaredNumber"},
        {"fact.allowed", "ErrorFactAllowedRange"}
    }
    local lines = {}
    for _, entry in ipairs(pairsList) do
        lines[#lines + 1] = entry[1] .. "="
            .. getText("UI_SMB_Manager_" .. entry[2])
    end
    return table.concat(lines, "\n")
end

local function smbDiagnosticsMode()
    local hosted, client = pcall(isClient)
    if hosted and client then
        return "multiplayer"
    end
    local served, server = pcall(isServer)
    if served and server then
        return "dedicated server"
    end
    return "single player"
end

local function smbDiagnosticsLanguage()
    local reached, core = pcall(getCore)
    if not reached or not core then
        return nil
    end
    local named, language = pcall(core.getOptionLanguageName, core)
    return named and language and tostring(language) or nil
end

local function smbDiagnosticsInfoVersion(modID)
    if type(getModFileReader) ~= "function" then
        return nil
    end
    for _, filename in ipairs({"mod.info", "42/mod.info"}) do
        local opened, reader = pcall(getModFileReader, modID, filename, false)
        if opened and reader then
            local version = nil
            for _ = 1, SMB_MANAGER_DIAGNOSTICS_INFO_LINES do
                local read, line = pcall(reader.readLine, reader)
                if not read or not line then
                    break
                end
                local declared = string.match(tostring(line),
                    "^%s*version%s*=%s*(.-)%s*$")
                if declared and declared ~= "" then
                    version = declared
                    break
                end
            end
            pcall(reader.close, reader)
            if version then
                return version
            end
        end
    end
    return nil
end

function SMBManager.smbDiagnosticsContext(names)
    local wanted = {}
    for _, name in ipairs(type(names) == "table" and names or {}) do
        wanted[tostring(name)] = true
    end
    local ids = SMBManager.smbDiagnosticsActiveIds()
    local lines = {}
    lines[#lines + 1] = "game.mode=" .. smbDiagnosticsMode()
    local language = smbDiagnosticsLanguage()
    if language then
        lines[#lines + 1] = "game.language=" .. language
    end
    lines[#lines + 1] = "mods.active=" .. tostring(#ids)
    for _, modID in ipairs(ids) do
        local found, info = pcall(getModInfoByID, modID)
        if found and info then
            local titled, title = pcall(info.getName, info)
            local stamped, version = pcall(info.getModVersion, info)
            local carded, workshop = pcall(info.getWorkshopID, info)
            if titled and title then
                local shown = stamped and version and tostring(version) or ""
                if shown == "" and wanted[tostring(title)] then
                    shown = smbDiagnosticsInfoVersion(modID) or ""
                end
                if shown ~= "" then
                    lines[#lines + 1] = "mod.version." .. tostring(title) .. "="
                        .. shown
                end
                if carded and workshop and tostring(workshop) ~= "" then
                    lines[#lines + 1] = "mod.workshop." .. tostring(title) .. "="
                        .. tostring(workshop)
                end
            end
        end
    end
    return table.concat(lines, "\n")
end

local function smbDiagnosticsReport(bridge, group, names)
    local root = smbDiagnosticsRoot()
    if not root or not group or group == ""
            or not SMBManager.smbDiagnosticsSession then
        return false, "unavailable"
    end
    return SMBManager.smbRuntimeInvoke(bridge, root,
        SMBManager.smbDiagnosticsSession, group, "",
        SMBManager.smbDiagnosticsContext(names))
end

function SMBManager.smbDiagnosticsPlain(group, names)
    return smbDiagnosticsReport("smbManagerIncidentPlain", group, names)
end

function SMBManager.smbDiagnosticsShort(group, names)
    return smbDiagnosticsReport("smbManagerIncidentShort", group, names)
end

local function smbDiagnosticsPayloadField(payload, key)
    local value = string.match(tostring(payload or ""),
        "|" .. key .. "=([^|]+)")
    return value
end

function SMBManager.smbDiagnosticsAdvance()
    local root = smbDiagnosticsRoot()
    if not root then
        return false, "document_folder_unavailable"
    end
    local ok, payload = SMBManager.smbRuntimeInvoke("smbManagerIncidentRefresh",
        root)
    if not ok or type(payload) ~= "string" then
        return false, payload
    end
    local session = smbDiagnosticsPayloadField(payload, "session")
    if not session or not string.match(session, "^[0-9a-f%-]+$") then
        return false, "invalid_incident_session"
    end
    SMBManager.smbDiagnosticsSession = session
    return true, {
        session = session,
        new = tonumber(smbDiagnosticsPayloadField(payload, "new")) or 0,
        pending = tonumber(smbDiagnosticsPayloadField(payload, "pending")) or 0,
        open = smbDiagnosticsPayloadField(payload, "open") == "true",
        partial = smbDiagnosticsPayloadField(payload, "partial") == "true"
    }
end

function SMBManager.smbDiagnosticsScan()
    local root = smbDiagnosticsRoot()
    if not root then
        return false, "document_folder_unavailable"
    end
    return SMBManager.smbRuntimeInvoke("smbManagerDiagnosticsScan", root,
        SMBManager.smbDiagnosticsEnvironment(),
        SMBManager.smbDiagnosticsVocabulary())
end

local function smbDiagnosticsParseTokens(source, target)
    source = type(source) == "string" and source or ""
    target = type(target) == "table" and target or {}
    local position = 1
    while position <= #source do
        local boundary = string.find(source, "|", position, true)
        local item = string.sub(source, position,
            boundary and boundary - 1 or #source)
        local equals = string.find(item, "=", 1, true)
        if equals and equals > 1 then
            local key = string.sub(item, 1, equals - 1)
            if string.match(key, "^%w+$") then
                target[key] = string.sub(item, equals + 1)
            end
        end
        if not boundary then
            break
        end
        position = boundary + 1
    end
    return target
end

local function smbDiagnosticsApplyScan(payload)
    local fields = {}
    for value in string.gmatch(tostring(payload), "[^|]+") do
        fields[#fields + 1] = tonumber(value) or 0
    end
    SMBManager.smbErrorExplained = fields[4] or 0
    SMBManager.smbErrorDistinct = fields[5] or 0
    if SMBManager.smbErrorRefreshRows then
        SMBManager.smbErrorCount = SMBManager.smbErrorRefreshRows(true)
    end
    return SMBManager.smbErrorLoadError == nil
end

function SMBManager.smbDiagnosticsList()
    local prepared = SMB_MANAGER_DIAGNOSTICS_ROWS
    SMB_MANAGER_DIAGNOSTICS_ROWS = nil
    local ok, payload
    if prepared then
        ok, payload = prepared[1], prepared[2]
    else
        local root = smbDiagnosticsRoot()
        if not root then
            return false, "document_folder_unavailable"
        end
        ok, payload = SMBManager.smbRuntimeInvoke(
            "smbManagerDiagnosticsList", root)
    end
    if not ok then
        return false, payload
    end
    local rows = {}
    for line in string.gmatch(payload, "[^\n]+") do
        local name, tokens = string.match(line, "^([^\t]+)\t(.*)$")
        if name then
            local row = {name = name}
            smbDiagnosticsParseTokens(tokens, row)
            rows[#rows + 1] = row
        end
    end
    return true, rows
end

function SMBManager.smbDiagnosticsRead(name)
    local root = smbDiagnosticsRoot()
    if not root then
        return false, "document_folder_unavailable"
    end
    return SMBManager.smbRuntimeInvoke("smbManagerDiagnosticsRead", root, name)
end

local function smbDiagnosticsEnsureRuntimeGate()
    if type(SMBManager.smbRuntimeAvailable) ~= "function"
        or not SMBManager.smbRuntimeAvailable()
        or type(SMBManager.smbRuntimeSetEnabled) ~= "function" then
        return false
    end
    return SMBManager.smbRuntimeSetEnabled(true)
end

local function smbDiagnosticsBackground()
    return type(smbManagerDiagnosticsScanStart) == "function"
        and type(smbManagerDiagnosticsScanState) == "function"
        and type(smbManagerDiagnosticsScanResult) == "function"
        and type(smbManagerDiagnosticsScanRows) == "function"
end

local function smbDiagnosticsBeginScan(kind, detail, pending)
    local root = smbDiagnosticsRoot()
    if not root then
        smbDiagnosticsSetState("failed", "document_folder_unavailable")
        return false, "document_folder_unavailable"
    end
    local ok, ticket = SMBManager.smbRuntimeInvoke(
        "smbManagerDiagnosticsScanStart", root,
        SMBManager.smbDiagnosticsEnvironment(),
        SMBManager.smbDiagnosticsVocabulary())
    if not ok then
        smbDiagnosticsSetState("failed", ticket)
        return false, ticket
    end
    SMB_MANAGER_DIAGNOSTICS_JOB = {ticket = ticket, kind = kind,
        detail = detail, pending = pending}
    smbDiagnosticsSetState("pending")
    return true
end

local function smbDiagnosticsFinishScan()
    local job = SMB_MANAGER_DIAGNOSTICS_JOB
    local known, state = SMBManager.smbRuntimeInvoke(
        "smbManagerDiagnosticsScanState", job.ticket)
    if known and state == "running" then
        return true
    end
    SMB_MANAGER_DIAGNOSTICS_JOB = nil
    if not known then
        smbDiagnosticsSetState("failed", state)
        return false
    end
    local scanned, payload = SMBManager.smbRuntimeInvoke(
        "smbManagerDiagnosticsScanResult", job.ticket)
    if not scanned then
        smbDiagnosticsSetState("failed", payload)
        return false
    end
    SMB_MANAGER_DIAGNOSTICS_ROWS = {SMBManager.smbRuntimeInvoke(
        "smbManagerDiagnosticsScanRows", job.ticket)}
    local applied = smbDiagnosticsApplyScan(payload)
    SMB_MANAGER_DIAGNOSTICS_ROWS = nil
    if not applied then
        smbDiagnosticsSetState("failed", SMBManager.smbErrorLoadError)
        return false
    end
    SMB_MANAGER_DIAGNOSTICS_DIRTY = false
    SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE = 0
    if job.kind == "refresh" then
        local detail = job.detail
        SMB_MANAGER_DIAGNOSTICS_SCANNED = true
        smbDiagnosticsSetState((detail.partial or detail.open
            or detail.pending > 0) and "pending" or "current")
        return true
    end
    if type(SMBManager.smbErrorBadgeTone) == "function" then
        SMBManager.smbErrorBadgeTone()
    end
    if type(SMBManager.smbErrorBadgeTooltip) == "function" then
        SMBManager.smbErrorBadgeTooltip()
    end
    smbDiagnosticsSetState(job.pending and "pending" or "current")
    return true
end

function SMBManager.smbDiagnosticsRefresh()
    if not smbDiagnosticsEnsureRuntimeGate() then
        smbDiagnosticsSetState("failed", "runtime_gate_unavailable")
        return false, "runtime_gate_unavailable"
    end
    local advanced, detail = SMBManager.smbDiagnosticsAdvance()
    if not advanced then
        smbDiagnosticsSetState("failed", detail)
        return false, detail
    end
    if smbDiagnosticsBackground() then
        return smbDiagnosticsBeginScan("refresh", detail)
    end
    local ok, payload = SMBManager.smbDiagnosticsScan()
    if not ok then
        smbDiagnosticsSetState("failed", payload)
        return false, payload
    end
    if not smbDiagnosticsApplyScan(payload) then
        smbDiagnosticsSetState("failed", SMBManager.smbErrorLoadError)
        return false, SMBManager.smbErrorLoadError
    end
    SMB_MANAGER_DIAGNOSTICS_DIRTY = false
    SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE = 0
    SMB_MANAGER_DIAGNOSTICS_SCANNED = true
    smbDiagnosticsSetState((detail.partial or detail.open or detail.pending > 0)
        and "pending" or "current")
    return true
end

local function smbDiagnosticsNow()
    if type(getTimestampMs) == "function" then
        local reached, value = pcall(getTimestampMs)
        if reached and tonumber(value) then
            return tonumber(value)
        end
    end
    return math.floor(os.time() * 1000)
end

local function smbDiagnosticsMarkDirty(now)
    if not SMB_MANAGER_DIAGNOSTICS_DIRTY then
        SMB_MANAGER_DIAGNOSTICS_DIRTY = true
        SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE = now
    end
    SMB_MANAGER_DIAGNOSTICS_LAST_ACTIVITY = now
end

local function smbDiagnosticsRenderDirty()
    local ok, payload = SMBManager.smbDiagnosticsScan()
    if not ok then
        smbDiagnosticsSetState("failed", payload)
        return false, payload
    end
    if not smbDiagnosticsApplyScan(payload) then
        smbDiagnosticsSetState("failed", SMBManager.smbErrorLoadError)
        return false, SMBManager.smbErrorLoadError
    end
    SMB_MANAGER_DIAGNOSTICS_DIRTY = false
    SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE = 0
    if type(SMBManager.smbErrorBadgeTone) == "function" then
        SMBManager.smbErrorBadgeTone()
    end
    if type(SMBManager.smbErrorBadgeTooltip) == "function" then
        SMBManager.smbErrorBadgeTooltip()
    end
    return true
end

function SMBManager.smbDiagnosticsMonitorStep()
    local now = smbDiagnosticsNow()
    if now < SMB_MANAGER_DIAGNOSTICS_RETRY_AT then
        return true
    end
    if SMB_MANAGER_DIAGNOSTICS_LAST_POLL > 0
            and now - SMB_MANAGER_DIAGNOSTICS_LAST_POLL
                < SMB_MANAGER_DIAGNOSTICS_POLL_MS then
        return true
    end
    SMB_MANAGER_DIAGNOSTICS_LAST_POLL = now
    if SMB_MANAGER_DIAGNOSTICS_JOB then
        return smbDiagnosticsFinishScan()
    end
    if not SMB_MANAGER_DIAGNOSTICS_SCANNED then
        SMB_MANAGER_DIAGNOSTICS_SCANNED = SMBManager.smbDiagnosticsRefresh()
        return SMB_MANAGER_DIAGNOSTICS_SCANNED
    end
    local previousSession = SMBManager.smbDiagnosticsSession
    local advanced, state = SMBManager.smbDiagnosticsAdvance()
    if not advanced or type(state) ~= "table" then
        smbDiagnosticsSetState("failed", state)
        return false
    end
    if state.new > 0 or state.session ~= previousSession then
        smbDiagnosticsMarkDirty(now)
    end
    local pending = state.partial or state.open or state.pending > 0
    smbDiagnosticsSetState((pending or SMB_MANAGER_DIAGNOSTICS_DIRTY)
        and "pending" or "current")
    if not SMB_MANAGER_DIAGNOSTICS_DIRTY then
        return true
    end
    local settled = not state.partial and not state.open and state.pending == 0
        and now - SMB_MANAGER_DIAGNOSTICS_LAST_ACTIVITY
            >= SMB_MANAGER_DIAGNOSTICS_SETTLE_MS
    local expired = now - SMB_MANAGER_DIAGNOSTICS_DIRTY_SINCE
        >= SMB_MANAGER_DIAGNOSTICS_MAX_DIRTY_MS
    if settled or expired then
        if smbDiagnosticsBackground() then
            return smbDiagnosticsBeginScan("render", nil, pending)
        end
        local rendered = smbDiagnosticsRenderDirty()
        if rendered then
            smbDiagnosticsSetState(pending and "pending" or "current")
        end
        return rendered
    end
    return true
end

local function smbDiagnosticsMonitorProtected()
    local reached, result = pcall(SMBManager.smbDiagnosticsMonitorStep)
    if not reached or result == false then
        local clockOk, now = pcall(smbDiagnosticsNow)
        SMB_MANAGER_DIAGNOSTICS_RETRY_AT = (clockOk and now
            or SMB_MANAGER_DIAGNOSTICS_LAST_POLL) + SMB_MANAGER_DIAGNOSTICS_RETRY_MS
        if not reached then
            smbDiagnosticsSetState("failed", "monitor_callback_failed")
        end
    end
end

local function smbDiagnosticsOnMainMenuEnter()
    if SMB_MANAGER_DIAGNOSTICS_SCANNED then
        return
    end

    SMB_MANAGER_DIAGNOSTICS_SCANNED = SMBManager.smbDiagnosticsRefresh()
end

Events.OnMainMenuEnter.Add(smbDiagnosticsOnMainMenuEnter)
Events.OnPostUIDraw.Add(smbDiagnosticsMonitorProtected)
