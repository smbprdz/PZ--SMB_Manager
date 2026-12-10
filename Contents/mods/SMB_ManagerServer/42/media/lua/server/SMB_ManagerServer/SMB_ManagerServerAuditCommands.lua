--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerAuditCommands = SMBManagerServerAuditCommands or {} -- Read-only audit command namespace.

local function smbAuditCommandReadUsername(player)
    return player:getUsername()
end

local function smbAuditCommandActor(player)
    if not player or not player.getUsername then
        return "unknown"
    end
    local ok, username = pcall(smbAuditCommandReadUsername, player)
    if not ok or type(username) ~= "string" or username == "" then
        return "unknown"
    end
    return username
end

local function smbAuditCommandSend(player, payload)
    if not player or type(sendServerCommand) ~= "function" then
        return false
    end
    local ok = pcall(sendServerCommand, player, SMBManagerServer.MODULE, SMBManagerServer.AUDIT_RESPONSE, payload)
    return ok
end

local function smbAuditCommandHealthExtra(health)
    return {
        health = health and health.status or "unavailable",
        audit = health and health.audit or nil,
        modset = health and health.modset or nil,
        workshop = health and health.workshop or nil,
        compatibility = health and health.compatibility or nil,
        administration = health and health.administration or nil,
        retention = health and health.retention or nil
    }
end

local function smbAuditCommandSubjectExtra(health, window)
    local extra = smbAuditCommandHealthExtra(health)
    extra.events = window.events
    extra.count = window.count
    extra.truncated = window.truncated
    extra.scanTruncated = window.scanTruncated
    extra.firstSequence = window.firstSequence
    extra.lastSequence = window.lastSequence
    extra.contentHash = window.contentHash
    extra.sourceFiles = window.sourceFiles
    extra.cursor = window.cursor
    extra.nextCursor = window.nextCursor
    extra.hasMore = window.hasMore
    extra.rejectedRecords = window.rejectedRecords
    extra.scannedFiles = window.scannedFiles
    extra.scannedBytes = window.scannedBytes
    extra.scannedSessions = window.scannedSessions
    extra.responseBytes = window.responseBytes
    extra.responseBudget = window.responseBudget
    extra.budgetTruncated = window.budgetTruncated
    extra.subjectKind = window.subjectKind
    extra.subjectRef = window.subjectRef
    extra.subjectRelation = window.subjectRelation
    extra.fromUtcMs = window.fromUtcMs
    extra.toUtcMs = window.toUtcMs
    return extra
end

local function smbAuditCommandReceiptSequence()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return nil
    end
    local ok, status = pcall(SMBManagerServerAudit.smbStatus)
    return ok and type(status) == "table" and tonumber(status.sequence) or nil
end

local function smbAuditCommandFlushCritical()
    if type(SMBManagerServer.smbFlushAuditCritical) ~= "function" then
        return true
    end
    local ok, flushed = pcall(SMBManagerServer.smbFlushAuditCritical)
    return ok and flushed == true
end

local function smbAuditCommandEmit(action, player, payload, result, reason, extra)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    local values = type(extra) == "table" and extra or {}
    values.mode = payload and payload.mode or "unknown"
    values.limit = payload and payload.limit or nil
    values.count = values.count or 0
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "audit", action, smbAuditCommandActor(player), values, {
        requestId = payload and payload.requestId or "unknown",
        result = result or "recorded",
        reason = reason
    })
    return ok and accepted == true
end

local function smbAuditCommandDenied(player, payload, reason)
    smbAuditCommandEmit("read_denied", player, payload, "denied", reason, {})
    return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload and payload.requestId, payload and payload.mode, false, reason))
end

local function smbAuditCommandBlockedByDrift(player, payload, health)
    local reason = health and health.modset and health.modset.workshopUnverified == true
        and "workshop_unverified" or "modset_drift"
    local modset = health and health.modset or nil
    smbAuditCommandEmit("drift_blocked", player, payload, "blocked", reason, {
        modsetHash = modset and modset.modsetHash or "unavailable",
        missingMods = modset and modset.missingMods or nil,
        missingModsCount = modset and modset.missingModsCount or 0,
        missingWorkshopItems = modset and modset.missingWorkshopItems or nil,
        missingWorkshopCount = modset and modset.missingWorkshopCount or 0
    })
    return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, reason, smbAuditCommandHealthExtra(health)))
end

function SMBManagerServer.smbOnAuditCommand(player, payload)
    local valid, reason = SMBManagerServer.smbValidAuditRequest(payload)
    if not valid then
        smbAuditCommandEmit("request_invalid", player, payload, "denied", reason, {})
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload and payload.requestId, payload and payload.mode, false, reason))
    end
    local exportMode = payload.mode == "export" or payload.mode == "subject_export"
    local subjectMode = payload.mode == "subject" or payload.mode == "subject_export"
    local authorized = nil
    if exportMode then
        authorized = SMBManagerServer.smbCanExportAudit(player, payload)
    else
        authorized = SMBManagerServer.smbCanReadAudit(player, payload)
    end
    if not authorized then
        return smbAuditCommandDenied(player, payload, "capability_denied")
    end
    local health = SMBManagerServerHealth.smbBuild()
    if (payload.mode == "window" or payload.mode == "export" or subjectMode) and health.modset
        and (health.modset.drift == true or health.modset.workshopUnverified == true) then
        return smbAuditCommandBlockedByDrift(player, payload, health)
    end
    if not smbAuditCommandEmit("request_accepted", player, payload, "accepted", nil, {}) then
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
    end
    if payload.mode == "status" then
        local extra = smbAuditCommandHealthExtra(health)
        local completed = smbAuditCommandEmit("status_completed", player, payload, "success", nil, {count = tonumber(health.audit and health.audit.sequence) or 0})
        extra.receiptSequence = smbAuditCommandReceiptSequence()
        if not completed then
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
        end
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
    end
    if payload.mode == "retention_dry_run" then
        local dryRun = SMBManagerServerAudit.smbRetentionDryRun()
        local extra = smbAuditCommandHealthExtra(health)
        extra.dryRun = dryRun.dryRun == true
        extra.deleted = dryRun.deleted == true
        extra.candidates = dryRun.candidates
        extra.estimatedBytes = dryRun.estimatedBytes
        extra.count = dryRun.candidateCount
        local completed = smbAuditCommandEmit("retention_dry_run_completed", player, payload, "success", nil, {count = dryRun.candidateCount, estimatedBytes = dryRun.estimatedBytes})
        extra.receiptSequence = smbAuditCommandReceiptSequence()
        if not completed then
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
        end
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
    end
    if subjectMode then
        if not smbAuditCommandFlushCritical() then
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_flush_failed", smbAuditCommandHealthExtra(health)))
        end
        local limit = tonumber(payload.limit) or (exportMode and 128 or 32)
        if not exportMode then
            local window, subjectReason = SMBManagerServerAudit.smbReadSubjectWindow(limit, payload.subjectKind, payload.subjectRef, payload.subjectRelation, payload.cursor, payload.fromUtcMs, payload.toUtcMs)
            if not window then
                smbAuditCommandEmit("subject_failed", player, payload, "failed", subjectReason, {})
                return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, subjectReason, smbAuditCommandHealthExtra(health)))
            end
            local extra = smbAuditCommandSubjectExtra(health, window)
            local completed = smbAuditCommandEmit("subject_completed", player, payload, "success", nil, {
                count = window.count,
                subjectKind = window.subjectKind,
                subjectRef = window.subjectRef,
                subjectRelation = window.subjectRelation,
                fromUtcMs = window.fromUtcMs,
                toUtcMs = window.toUtcMs
            })
            extra.receiptSequence = smbAuditCommandReceiptSequence()
            if not completed or not smbAuditCommandFlushCritical() then
                return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
            end
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
        end
        local exportFile, exportReason, exportWindow = SMBManagerServerAudit.smbExportSubjectWindow(limit, payload.subjectKind, payload.subjectRef, payload.subjectRelation, payload.cursor, payload.fromUtcMs, payload.toUtcMs)
        if not exportFile then
            smbAuditCommandEmit("subject_export_failed", player, payload, "failed", exportReason, {count = exportWindow and exportWindow.count or 0})
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, exportReason, smbAuditCommandHealthExtra(health)))
        end
        local extra = smbAuditCommandSubjectExtra(health, exportWindow)
        extra.events = nil
        extra.exportFile = exportFile
        extra.exportTextFile = exportWindow.exportTextFile
        local completed = smbAuditCommandEmit("subject_export_completed", player, payload, "success", nil, {
            count = exportWindow.count,
            exportFile = exportFile,
            exportTextFile = exportWindow.exportTextFile,
            subjectKind = exportWindow.subjectKind,
            subjectRef = exportWindow.subjectRef,
            subjectRelation = exportWindow.subjectRelation,
            fromUtcMs = exportWindow.fromUtcMs,
            toUtcMs = exportWindow.toUtcMs
        })
        extra.receiptSequence = smbAuditCommandReceiptSequence()
        if not completed or not smbAuditCommandFlushCritical() then
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
        end
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
    end
    local limit = tonumber(payload.limit) or (payload.mode == "export" and 64 or 16)
    local window = SMBManagerServerAudit.smbReadWindow(limit, payload.sessionId, payload.cursor)
    if payload.mode == "window" then
        local extra = smbAuditCommandHealthExtra(health)
        extra.events = window.events
        extra.count = window.count
        extra.truncated = window.truncated
        extra.firstSequence = window.firstSequence
        extra.lastSequence = window.lastSequence
        extra.bytes = window.bytes
        extra.contentHash = window.contentHash
        extra.sourceFiles = window.sourceFiles
        extra.sessionId = window.sessionId
        extra.cursor = window.cursor
        extra.nextCursor = window.nextCursor
        extra.hasMore = window.hasMore
        extra.rejectedRecords = window.rejectedRecords
        extra.scannedFiles = window.scannedFiles
        extra.scannedBytes = window.scannedBytes
        local completed = smbAuditCommandEmit("window_completed", player, payload, "success", nil, {count = window.count, bytes = window.bytes})
        extra.receiptSequence = smbAuditCommandReceiptSequence()
        if not completed then
            return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
        end
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
    end
    local exportFile, exportReason, exportWindow = SMBManagerServerAudit.smbExportWindow(limit, payload.sessionId, payload.cursor)
    if not exportFile then
        smbAuditCommandEmit("export_failed", player, payload, "failed", exportReason, {count = exportWindow and exportWindow.count or 0})
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, exportReason, smbAuditCommandHealthExtra(health)))
    end
    local extra = smbAuditCommandHealthExtra(health)
    extra.events = exportWindow.events
    extra.count = exportWindow.count
    extra.truncated = exportWindow.truncated
    extra.firstSequence = exportWindow.firstSequence
    extra.lastSequence = exportWindow.lastSequence
    extra.bytes = exportWindow.bytes
    extra.contentHash = exportWindow.contentHash
    extra.sourceFiles = exportWindow.sourceFiles
    extra.sessionId = exportWindow.sessionId
    extra.cursor = exportWindow.cursor
    extra.nextCursor = exportWindow.nextCursor
    extra.hasMore = exportWindow.hasMore
    extra.rejectedRecords = exportWindow.rejectedRecords
    extra.scannedFiles = exportWindow.scannedFiles
    extra.scannedBytes = exportWindow.scannedBytes
    extra.exportFile = exportFile
    local completed = smbAuditCommandEmit("export_completed", player, payload, "success", nil, {count = exportWindow.count, bytes = exportWindow.bytes, exportFile = exportFile})
    extra.receiptSequence = smbAuditCommandReceiptSequence()
    if not completed then
        return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, false, "audit_unavailable"))
    end
    return smbAuditCommandSend(player, SMBManagerServer.smbAuditPayload(payload.requestId, payload.mode, true, nil, extra))
end
