--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Shared live-server protocol namespace.
SMBManagerServer.PROTOCOL_SCHEMA = 1 -- Protocol schema for live requests.
SMBManagerServer.MODULE = "SMB_ManagerServer" -- Network module name.
SMBManagerServer.SNAPSHOT_REQUEST = "snapshot_request" -- Read-only request.
SMBManagerServer.SNAPSHOT_RESPONSE = "snapshot_response" -- Read-only response.
SMBManagerServer.ERROR_RESPONSE = "error_response" -- Rejected response.
SMBManagerServer.SYSTEM_MESSAGE_REQUEST = "system_message_request" -- Ephemeral system message request.
SMBManagerServer.SYSTEM_MESSAGE_RESPONSE = "system_message" -- Ephemeral system message response.
SMBManagerServer.OPERATION_REQUEST = "operation_request" -- Versioned live operation request.
SMBManagerServer.OPERATION_RESPONSE = "operation_response" -- Correlated requester response.
SMBManagerServer.OPERATION_EVENT = "operation_event" -- Authoritative state transition broadcast.
SMBManagerServer.OPERATION_EXECUTE = "operation_execute" -- Server-authorized vanilla command dispatch.
SMBManagerServer.OPERATION_LIFECYCLE = "operation_lifecycle" -- Client-observed vanilla lifecycle callback.
SMBManagerServer.AUDIT_REQUEST = "audit_request" -- Read-only audit window request.
SMBManagerServer.AUDIT_RESPONSE = "audit_response" -- Read-only audit window response.
SMBManagerServer.CLAIMS_LIST_REQUEST = "claims_list_request" -- Read-only claims view request.
SMBManagerServer.CLAIMS_LIST_RESPONSE = "claims_list_response" -- Read-only claims view response.
SMBManagerServer.CLAIMS_PROPOSE_REQUEST = "claims_propose_request" -- Reserved server-side proposal request.
SMBManagerServer.CLAIMS_PROPOSE_RESPONSE = "claims_propose_response" -- Reserved proposal response.
SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_REQUEST = "claims_vehicle_preview_request" -- Read-only vehicle eligibility request.
SMBManagerServer.CLAIMS_VEHICLE_PREVIEW_RESPONSE = "claims_vehicle_preview_response" -- Correlated eligibility preview.
SMBManagerServer.CLAIMS_COMMIT_REQUEST = "claims_commit_request" -- Gated idempotent vehicle commit request.
SMBManagerServer.CLAIMS_COMMIT_RESPONSE = "claims_commit_response" -- Gated commit result.
SMBManagerServer.CLAIMS_REVOKE_REQUEST = "claims_revoke_request" -- Gated owner or admin revocation request.
SMBManagerServer.CLAIMS_REVOKE_RESPONSE = "claims_revoke_response" -- Gated revocation result.
SMBManagerServer.TERRITORY_REQUEST = "territory_request" -- Read-only territory request.
SMBManagerServer.TERRITORY_RESPONSE = "territory_response" -- Read-only territory response.
SMBManagerServer.PLAYER_HISTORY_REQUEST = "player_history_request" -- Read-only player and character history request.
SMBManagerServer.PLAYER_HISTORY_RESPONSE = "player_history_response" -- Read-only player and character history response.
SMBManagerServer.STAFF_DIRECTORY_REQUEST = "staff_directory_request" -- Read-only staff authority directory request.
SMBManagerServer.STAFF_DIRECTORY_RESPONSE = "staff_directory_response" -- Read-only staff authority directory response.
SMBManagerServer.STAFF_MANAGE_REQUEST = "staff_manage" -- Gated staff authority mutation request.
SMBManagerServer.STAFF_MANAGE_RESPONSE = "staff_manage_response" -- Gated staff authority mutation result.
SMBManagerServer.STAFF_BOOTSTRAP_REQUEST = "staff_bootstrap_request" -- Explicit first-admin authority request.
SMBManagerServer.STAFF_BOOTSTRAP_RESPONSE = "staff_bootstrap_response" -- Correlated first-admin result.
SMBManagerServer.WORLD_LOOKUP_REQUEST = "world_lookup_request" -- Read-only build attribution area request.
SMBManagerServer.WORLD_LOOKUP_RESPONSE = "world_lookup_response" -- Read-only build attribution area response.
SMBManagerServer.PLAYER_ACTION_REQUEST = "player_action_request" -- Gated per-player operator action request.
SMBManagerServer.PLAYER_ACTION_RESPONSE = "player_action_response" -- Authorized dispatch instruction or refusal.
SMBManagerServer.PLAYER_ACTION_LIFECYCLE = "player_action_lifecycle" -- Client report of the vanilla dispatch.
SMBManagerServer.EVENT_TRIGGER_REQUEST = "event_trigger_request" -- Gated authored event trigger request.
SMBManagerServer.EVENT_TRIGGER_RESPONSE = "event_trigger_response" -- Authorized event grant or scheduled acknowledgement.
SMBManagerServer.EVENT_CANCEL_REQUEST = "event_cancel_request" -- Cancel a scheduled or running authored event.
SMBManagerServer.EVENT_LIFECYCLE = "event_lifecycle" -- Client report of what the event actually ran.
SMBManagerServer.LIVE_SUBSCRIBE = "live_subscribe" -- Start or renew a live event feed subscription.
SMBManagerServer.LIVE_UNSUBSCRIBE = "live_unsubscribe" -- End a live event feed subscription.
SMBManagerServer.LIVE_EVENTS = "live_events" -- Pushed live event feed rows.
SMBManagerServer.LIVE_DENIED = "live_denied" -- Live event feed subscription refusal.
SMBManagerServer.MAX_REQUEST_ID = 96 -- Maximum request identifier length.
SMBManagerServer.MAX_PAYLOAD_KEYS = 12 -- Maximum request key count.
SMBManagerServer.HOST_CAPABILITY_FILE = "SMB_ManagerServer_HostCapability.txt" -- Shared co-op host capability file.
SMBManagerServer.MAX_HOST_CAPABILITY = 64 -- Maximum local capability length.
SMBManagerServer.MAX_SYSTEM_MESSAGE = 240 -- Maximum system message length.
SMBManagerServer.MAX_OPERATION_ID = 96 -- Maximum operation identifier length.
SMBManagerServer.MAX_CORRELATION_ID = 96 -- Maximum external correlation identifier length.
SMBManagerServer.MAX_AUDIT_LIMIT = 32 -- Maximum events returned to one client request.
SMBManagerServer.MAX_AUDIT_EXPORT_LIMIT = 128 -- Maximum events written to one export.
SMBManagerServer.MAX_AUDIT_SUBJECT_EXPORT_LIMIT = 512 -- Maximum events written to one subject export file.
SMBManagerServer.MAX_AUDIT_PERIOD_MS = 9007199254740991 -- Largest exact integer accepted as a period bound.
SMBManagerServer.MAX_AUDIT_CURSOR = 64 -- Maximum audit pagination cursor length.
SMBManagerServer.MAX_AUDIT_SESSION_ID = 20 -- Maximum audit session identifier length.
SMBManagerServer.MAX_CLAIMS_VIEW = 128 -- Maximum claims returned to one player.
SMBManagerServer.MAX_CLAIM_ID = 96 -- Maximum SMB claim identifier length.
SMBManagerServer.MAX_CLAIM_REASON = 96 -- Maximum revocation reason length.
SMBManagerServer.MAX_CLAIM_MUTATION_TOKEN = 96 -- Durable idempotency token length.
SMBManagerServer.MAX_PLAYER_HISTORY_LIMIT = 64 -- Maximum history rows returned to one request.
SMBManagerServer.MAX_PLAYER_HISTORY_EXPORT_LIMIT = 2048 -- Maximum character events written to one export.
SMBManagerServer.MAX_PLAYER_HISTORY_CURSOR = 32 -- Maximum history cursor length.
SMBManagerServer.MAX_LIFECYCLE_TOKEN = 128 -- Maximum per-operation lifecycle proof length.
SMBManagerServer.MAX_COUNTDOWN_SECONDS = 600 -- Maximum destructive countdown.
SMBManagerServer.MIN_SHUTDOWN_COUNTDOWN_SECONDS = 5 -- Safety floor before process exit.
SMBManagerServer.OPERATION_ANNOUNCE = "announce" -- Audited server announcement.
SMBManagerServer.OPERATION_SAVE = "save" -- Queue a vanilla world save.
SMBManagerServer.OPERATION_SHUTDOWN = "shutdown" -- Save and close the server.
SMBManagerServer.OPERATION_RESTART = "restart" -- Close and emit supervisor intent.
SMBManagerServer.OPERATION_ACTION_REQUEST = "request" -- Create an operation.
SMBManagerServer.OPERATION_ACTION_CANCEL = "cancel" -- Cancel before commit.

require "SMB_ManagerServer/SMB_ManagerServerPlayerIdentity"

function SMBManagerServer.smbString(value, fallback)
    if type(value) ~= "string" or value == "" then
        return fallback
    end
    return value
end

function SMBManagerServer.smbValidRequest(payload)
    if type(payload) ~= "table" then
        return false, "payload_invalid"
    end
    if payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA then
        return false, "schema_unsupported"
    end
    if type(payload.requestId) ~= "string" or payload.requestId == "" or string.find(payload.requestId, "[%c]", 1) then
        return false, "request_id_invalid"
    end
    if #payload.requestId > SMBManagerServer.MAX_REQUEST_ID then
        return false, "request_id_too_long"
    end
    if payload.hostCapability ~= nil and (type(payload.hostCapability) ~= "string" or payload.hostCapability == "" or #payload.hostCapability > SMBManagerServer.MAX_HOST_CAPABILITY or string.find(payload.hostCapability, "[%c]", 1)) then
        return false, "host_capability_invalid"
    end
    local keys = 0
    for _ in pairs(payload) do
        keys = keys + 1
    end
    if keys > SMBManagerServer.MAX_PAYLOAD_KEYS then
        return false, "payload_too_large"
    end
    return true, nil
end

function SMBManagerServer.smbValidStaffBootstrapRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then return false, reason end
    for key in pairs(payload) do
        if key ~= "schema" and key ~= "requestId" and key ~= "confirm" then
            return false, "bootstrap_field_unexpected"
        end
    end
    if payload.confirm ~= true then return false, "confirmation_required" end
    return true, nil
end

function SMBManagerServer.smbValidSystemMessageRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if type(payload.text) ~= "string" or payload.text == "" or string.match(payload.text, "^%s*$") then
        return false, "message_empty"
    end
    if #payload.text > SMBManagerServer.MAX_SYSTEM_MESSAGE then
        return false, "message_too_long"
    end
    if string.find(payload.text, "[%c]", 1) then
        return false, "message_newline"
    end
    return true, nil
end

function SMBManagerServer.smbValidProtocolIdentifier(value, maximum, required)
    if value == nil and required ~= true then
        return true, nil
    end
    if type(value) ~= "string" or value == "" then
        return false, "identifier_invalid"
    end
    if #value > maximum or string.find(value, "[^%w%-%._:]", 1) then
        return false, "identifier_invalid"
    end
    return true, nil
end

function SMBManagerServer.smbOperationSupported(operation)
    return operation == SMBManagerServer.OPERATION_ANNOUNCE
        or operation == SMBManagerServer.OPERATION_SAVE
        or operation == SMBManagerServer.OPERATION_SHUTDOWN
        or operation == SMBManagerServer.OPERATION_RESTART
end

function SMBManagerServer.smbValidOperationRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if not SMBManagerServer.smbOperationSupported(payload.operation) then
        return false, "operation_unsupported"
    end
    local action = payload.action or SMBManagerServer.OPERATION_ACTION_REQUEST
    if action ~= SMBManagerServer.OPERATION_ACTION_REQUEST and action ~= SMBManagerServer.OPERATION_ACTION_CANCEL then
        return false, "operation_action_invalid"
    end
    valid = SMBManagerServer.smbValidProtocolIdentifier(payload.correlationId, SMBManagerServer.MAX_CORRELATION_ID, false)
    if not valid then
        return false, "correlation_id_invalid"
    end
    if action == SMBManagerServer.OPERATION_ACTION_CANCEL then
        if payload.text ~= nil or payload.confirm ~= nil or payload.countdownSeconds ~= nil then
            return false, "operation_cancel_arguments"
        end
        valid = SMBManagerServer.smbValidProtocolIdentifier(payload.operationId, SMBManagerServer.MAX_OPERATION_ID, true)
        if not valid then
            return false, "operation_id_invalid"
        end
        return true, nil
    end
    if payload.confirm ~= true then
        return false, "confirmation_required"
    end
    local countdown = payload.countdownSeconds
    if countdown == nil then
        countdown = 0
    end
    if type(countdown) ~= "number" or countdown ~= math.floor(countdown) or countdown < 0 or countdown > SMBManagerServer.MAX_COUNTDOWN_SECONDS then
        return false, "countdown_invalid"
    end
    if (payload.operation == SMBManagerServer.OPERATION_SHUTDOWN or payload.operation == SMBManagerServer.OPERATION_RESTART)
        and countdown < SMBManagerServer.MIN_SHUTDOWN_COUNTDOWN_SECONDS then
        return false, "countdown_too_short"
    end
    if payload.operation == SMBManagerServer.OPERATION_ANNOUNCE then
        if countdown ~= 0 then
            return false, "countdown_not_supported"
        end
        local messageValid, messageReason = SMBManagerServer.smbValidSystemMessageRequest(payload)
        if not messageValid then
            return false, messageReason
        end
    elseif payload.text ~= nil then
        return false, "operation_text_unexpected"
    end
    return true, nil
end

function SMBManagerServer.smbValidOperationLifecycle(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    valid = SMBManagerServer.smbValidProtocolIdentifier(payload.operationId, SMBManagerServer.MAX_OPERATION_ID, true)
    if not valid then
        return false, "operation_id_invalid"
    end
    valid = SMBManagerServer.smbValidProtocolIdentifier(payload.lifecycleToken, SMBManagerServer.MAX_LIFECYCLE_TOKEN, true)
    if not valid then
        return false, "lifecycle_token_invalid"
    end
    if payload.operation ~= SMBManagerServer.OPERATION_SAVE
        and payload.operation ~= SMBManagerServer.OPERATION_SHUTDOWN
        and payload.operation ~= SMBManagerServer.OPERATION_RESTART then
        return false, "operation_unsupported"
    end
    if payload.phase ~= "command_sent"
        and payload.phase ~= "saving_started"
        and payload.phase ~= "saving_finished"
        and payload.phase ~= "save_failed"
        and payload.phase ~= "dispatch_failed" then
        return false, "lifecycle_phase_invalid"
    end
    return true, nil
end

function SMBManagerServer.smbValidAuditPeriodBound(bound)
    if bound == nil then
        return true
    end
    return type(bound) == "number" and bound == math.floor(bound) and bound >= 0 and bound <= SMBManagerServer.MAX_AUDIT_PERIOD_MS
end

function SMBManagerServer.smbValidAuditRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    local subjectMode = payload.mode == "subject" or payload.mode == "subject_export"
    if payload.mode ~= "status" and payload.mode ~= "window" and payload.mode ~= "export"
        and payload.mode ~= "retention_dry_run" and not subjectMode then
        return false, "audit_mode_invalid"
    end
    for key in pairs(payload) do
        if key ~= "schema" and key ~= "requestId" and key ~= "clientRevision" and key ~= "hostCapability"
            and key ~= "mode" and key ~= "limit" and key ~= "cursor" and key ~= "sessionId"
            and key ~= "subjectKind" and key ~= "subjectRef" and key ~= "subjectRelation"
            and key ~= "fromUtcMs" and key ~= "toUtcMs" then
            return false, "audit_field_unexpected"
        end
    end
    local limitCeiling = payload.mode == "subject_export" and SMBManagerServer.MAX_AUDIT_SUBJECT_EXPORT_LIMIT or SMBManagerServer.MAX_AUDIT_EXPORT_LIMIT
    if payload.limit ~= nil and (type(payload.limit) ~= "number" or payload.limit ~= math.floor(payload.limit) or payload.limit < 1 or payload.limit > limitCeiling) then
        return false, "audit_limit_invalid"
    end
    if payload.fromUtcMs ~= nil or payload.toUtcMs ~= nil then
        if not subjectMode then
            return false, "audit_period_arguments"
        end
        if not SMBManagerServer.smbValidAuditPeriodBound(payload.fromUtcMs) or not SMBManagerServer.smbValidAuditPeriodBound(payload.toUtcMs) then
            return false, "audit_period_invalid"
        end
        if payload.fromUtcMs ~= nil and payload.toUtcMs ~= nil and payload.fromUtcMs > payload.toUtcMs then
            return false, "audit_period_invalid"
        end
    end
    if payload.cursor ~= nil then
        if type(payload.cursor) ~= "string" or #payload.cursor > SMBManagerServer.MAX_AUDIT_CURSOR then
            return false, "audit_cursor_invalid"
        end
        if subjectMode and not string.match(payload.cursor, "^before:%d+:[%w]+:%d+$") then
            return false, "audit_cursor_invalid"
        end
        if not subjectMode and not string.match(payload.cursor, "^before:%d+$") then
            return false, "audit_cursor_invalid"
        end
    end
    if payload.sessionId ~= nil and (type(payload.sessionId) ~= "string" or #payload.sessionId > SMBManagerServer.MAX_AUDIT_SESSION_ID or string.find(payload.sessionId, "[^%w]", 1)) then
        return false, "audit_session_invalid"
    end
    if subjectMode then
        if payload.sessionId ~= nil then
            return false, "audit_subject_session_unsupported"
        end
        if payload.subjectKind ~= "account" and payload.subjectKind ~= "login" and payload.subjectKind ~= "character" then
            return false, "audit_subject_kind_invalid"
        end
        if payload.subjectRelation ~= nil and payload.subjectRelation ~= "actor"
            and payload.subjectRelation ~= "target" and payload.subjectRelation ~= "any" then
            return false, "audit_subject_relation_invalid"
        end
        if payload.subjectKind == "character" then
            if not SMBManagerServerPlayerIdentity.smbValidCharacterRef(payload.subjectRef) then
                return false, "audit_subject_ref_invalid"
            end
        elseif not SMBManagerServerPlayerIdentity.smbValidRef(payload.subjectRef, payload.subjectKind == "account" and "acct" or "login") then
            return false, "audit_subject_ref_invalid"
        end
        return true, nil
    end
    if payload.subjectKind ~= nil or payload.subjectRef ~= nil or payload.subjectRelation ~= nil then
        return false, "audit_subject_arguments"
    end
    if payload.mode == "status" and (payload.limit ~= nil or payload.cursor ~= nil or payload.sessionId ~= nil) then
        return false, "audit_status_arguments"
    end
    if payload.mode == "retention_dry_run" and (payload.limit ~= nil or payload.cursor ~= nil or payload.sessionId ~= nil) then
        return false, "audit_retention_arguments"
    end
    return true, nil
end

function SMBManagerServer.smbValidClaimsListRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if payload.cursor ~= nil then
        return false, "claims_cursor_unsupported"
    end
    return true, nil
end

function SMBManagerServer.smbValidClaimsProposeRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if type(payload.locator) ~= "table" then
        return false, "vehicle_locator_required"
    end
    local sqlId = payload.locator.sqlId
    if type(sqlId) ~= "string" and type(sqlId) ~= "number" then
        return false, "vehicle_sql_id_invalid"
    end
    local text = tostring(sqlId)
    if #text == 0 or #text > 20 or string.match(text, "^%d+$") == nil or text == "0" then
        return false, "vehicle_sql_id_invalid"
    end
    local vehicleId = payload.locator.vehicleId
    if vehicleId ~= nil then
        vehicleId = tonumber(vehicleId)
        if not vehicleId or vehicleId ~= math.floor(vehicleId) or vehicleId < 0 or vehicleId > 32767 then
            return false, "vehicle_runtime_id_invalid"
        end
    end
    for key in pairs(payload.locator) do
        if key ~= "sqlId" and key ~= "vehicleId" then
            return false, "vehicle_locator_extra_field"
        end
    end
    return true, nil
end

function SMBManagerServer.smbValidClaimsVehiclePreviewRequest(payload)
    return SMBManagerServer.smbValidClaimsProposeRequest(payload)
end

local function smbClaimsProtocolClaimId(value)
    return type(value) == "string"
        and #value >= 20
        and #value <= SMBManagerServer.MAX_CLAIM_ID
        and string.match(value, "^smb%-claim%-[0-9a-f]+$") ~= nil
end

local function smbClaimsProtocolMutationFields(payload, revoke)
    for key in pairs(payload) do
        if key ~= "schema" and key ~= "requestId" and key ~= "clientRevision"
            and key ~= "hostCapability" and key ~= "claimId" and key ~= "expectedRevision"
            and key ~= "mutationToken"
            and (not revoke or key ~= "reason") then
            return false
        end
    end
    return true
end

local function smbClaimsProtocolMutationToken(value)
    return SMBManagerServer.smbValidProtocolIdentifier(value, SMBManagerServer.MAX_CLAIM_MUTATION_TOKEN, true)
end

function SMBManagerServer.smbValidClaimsCommitRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if not smbClaimsProtocolMutationFields(payload, false) then
        return false, "claims_commit_field_unexpected"
    end
    if not smbClaimsProtocolClaimId(payload.claimId) then
        return false, "claim_id_invalid"
    end
    if not smbClaimsProtocolMutationToken(payload.mutationToken) then
        return false, "mutation_token_invalid"
    end
    local revision = tonumber(payload.expectedRevision)
    if not revision or revision ~= math.floor(revision) or revision < 0 then
        return false, "claim_revision_invalid"
    end
    return true, nil
end

function SMBManagerServer.smbValidClaimsRevokeRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if not smbClaimsProtocolMutationFields(payload, true) then
        return false, "claims_revoke_field_unexpected"
    end
    if not smbClaimsProtocolClaimId(payload.claimId) then
        return false, "claim_id_invalid"
    end
    if not smbClaimsProtocolMutationToken(payload.mutationToken) then
        return false, "mutation_token_invalid"
    end
    local revision = tonumber(payload.expectedRevision)
    if not revision or revision ~= math.floor(revision) or revision < 0 then
        return false, "claim_revision_invalid"
    end
    if type(payload.reason) ~= "string" or #payload.reason < 1
        or #payload.reason > SMBManagerServer.MAX_CLAIM_REASON
        or string.match(payload.reason, "^[%w _.-]+$") == nil then
        return false, "revocation_reason_invalid"
    end
    return true, nil
end

function SMBManagerServer.smbValidTerritoryRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    for key in pairs(payload) do
        if key ~= "schema" and key ~= "requestId" and key ~= "clientRevision" and key ~= "hostCapability" then
            return false, "territory_field_unexpected"
        end
    end
    return true, nil
end

function SMBManagerServer.smbValidPlayerHistoryRequest(payload)
    local valid, reason = SMBManagerServer.smbValidRequest(payload)
    if not valid then
        return false, reason
    end
    if payload.mode ~= "status" and payload.mode ~= "characters" and payload.mode ~= "timeline" and payload.mode ~= "export" and payload.mode ~= "stats" then
        return false, "history_mode_invalid"
    end
    for key in pairs(payload) do
        if key ~= "schema" and key ~= "requestId" and key ~= "clientRevision" and key ~= "hostCapability"
            and key ~= "mode" and key ~= "limit" and key ~= "cursor" and key ~= "accountRef"
            and key ~= "loginRef" and key ~= "characterRef" then
            return false, "history_field_unexpected"
        end
    end
    local maximumLimit = payload.mode == "export" and SMBManagerServer.MAX_PLAYER_HISTORY_EXPORT_LIMIT or SMBManagerServer.MAX_PLAYER_HISTORY_LIMIT
    if payload.limit ~= nil and (type(payload.limit) ~= "number" or payload.limit ~= math.floor(payload.limit) or payload.limit < 1 or payload.limit > maximumLimit) then
        return false, "history_limit_invalid"
    end
    if payload.cursor ~= nil and (type(payload.cursor) ~= "string" or #payload.cursor > SMBManagerServer.MAX_PLAYER_HISTORY_CURSOR) then
        return false, "history_cursor_invalid"
    end
    if payload.accountRef ~= nil and not SMBManagerServerPlayerIdentity.smbValidRef(payload.accountRef, "acct") then
        return false, "history_account_ref_invalid"
    end
    if payload.loginRef ~= nil and not SMBManagerServerPlayerIdentity.smbValidRef(payload.loginRef, "login") then
        return false, "history_login_ref_invalid"
    end
    if payload.characterRef ~= nil and not SMBManagerServerPlayerIdentity.smbValidCharacterRef(payload.characterRef) then
        return false, "history_character_ref_invalid"
    end
    if payload.mode == "status" then
        if payload.limit ~= nil or payload.cursor ~= nil or payload.accountRef ~= nil or payload.loginRef ~= nil or payload.characterRef ~= nil then
            return false, "history_status_arguments"
        end
        return true, nil
    end
    if payload.mode == "export" or payload.mode == "stats" then
        if payload.characterRef == nil then
            return false, "history_character_ref_required"
        end
        if payload.cursor ~= nil or payload.accountRef ~= nil or payload.loginRef ~= nil then
            return false, "history_export_arguments"
        end
        return true, nil
    end
    if payload.mode == "characters" and payload.cursor ~= nil and string.match(payload.cursor, "^offset:%d+$") == nil then
        return false, "history_cursor_invalid"
    end
    if payload.mode == "timeline" and payload.cursor ~= nil and string.match(payload.cursor, "^before:%d+$") == nil then
        return false, "history_cursor_invalid"
    end
    return true, nil
end

function SMBManagerServer.smbTerritoryPayload(requestId, territory, ok, reason)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        ok = ok == true
    }
    if payload.ok then
        payload.territory = territory
    else
        payload.reason = SMBManagerServer.smbString(reason, "territory_unavailable")
    end
    return payload
end

function SMBManagerServer.smbPlayerHistoryPayload(requestId, mode, ok, reason, extra)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        mode = SMBManagerServer.smbString(mode, "status"),
        ok = ok == true
    }
    if not payload.ok then
        payload.reason = SMBManagerServer.smbString(reason, "history_unavailable")
        return payload
    end
    local values = type(extra) == "table" and extra or {}
    payload.status = values.status
    payload.characters = values.characters
    payload.events = values.events
    payload.count = tonumber(values.count) or 0
    payload.hasMore = values.hasMore == true
    payload.nextCursor = SMBManagerServer.smbString(values.nextCursor, nil)
    payload.characterRef = SMBManagerServer.smbString(values.characterRef, nil)
    payload.exportFile = SMBManagerServer.smbString(values.exportFile, nil)
    payload.firstSequence = tonumber(values.firstSequence)
    payload.lastSequence = tonumber(values.lastSequence)
    payload.contentHash = SMBManagerServer.smbString(values.contentHash, nil)
    payload.receiptSequence = tonumber(values.receiptSequence)
    payload.truncated = values.truncated == true
    payload.recoveredFromStorage = values.recoveredFromStorage == true
    return payload
end

function SMBManagerServer.smbAuditPayload(requestId, mode, ok, reason, extra)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        mode = SMBManagerServer.smbString(mode, "status"),
        ok = ok == true
    }
    if reason then
        payload.reason = SMBManagerServer.smbString(reason, "request_rejected")
    end
    if type(extra) == "table" then
        payload.health = SMBManagerServer.smbString(extra.health, nil)
        payload.audit = extra.audit
        payload.modset = extra.modset
        payload.workshop = extra.workshop
        payload.compatibility = extra.compatibility
        payload.administration = extra.administration
        payload.retention = extra.retention
        payload.events = extra.events
        payload.count = tonumber(extra.count)
        payload.truncated = extra.truncated == true
        payload.firstSequence = tonumber(extra.firstSequence)
        payload.lastSequence = tonumber(extra.lastSequence)
        payload.bytes = tonumber(extra.bytes)
        payload.contentHash = SMBManagerServer.smbString(extra.contentHash, nil)
        payload.exportFile = SMBManagerServer.smbString(extra.exportFile, nil)
        payload.sourceFiles = extra.sourceFiles
        payload.sessionId = SMBManagerServer.smbString(extra.sessionId, nil)
        payload.cursor = SMBManagerServer.smbString(extra.cursor, nil)
        payload.nextCursor = SMBManagerServer.smbString(extra.nextCursor, nil)
        payload.hasMore = extra.hasMore == true
        payload.rejectedRecords = tonumber(extra.rejectedRecords)
        payload.scannedFiles = tonumber(extra.scannedFiles)
        payload.scannedBytes = tonumber(extra.scannedBytes)
        payload.scannedSessions = tonumber(extra.scannedSessions)
        payload.scanTruncated = extra.scanTruncated == true
        payload.responseBytes = tonumber(extra.responseBytes)
        payload.responseBudget = tonumber(extra.responseBudget)
        payload.budgetTruncated = extra.budgetTruncated == true
        payload.subjectKind = SMBManagerServer.smbString(extra.subjectKind, nil)
        payload.subjectRef = SMBManagerServer.smbString(extra.subjectRef, nil)
        payload.subjectRelation = SMBManagerServer.smbString(extra.subjectRelation, nil)
        payload.fromUtcMs = tonumber(extra.fromUtcMs)
        payload.toUtcMs = tonumber(extra.toUtcMs)
        payload.exportTextFile = SMBManagerServer.smbString(extra.exportTextFile, nil)
        payload.receiptSequence = tonumber(extra.receiptSequence)
        payload.dryRun = extra.dryRun == true
        payload.deleted = extra.deleted == true
        payload.candidates = extra.candidates
        payload.estimatedBytes = tonumber(extra.estimatedBytes)
    end
    return payload
end

function SMBManagerServer.smbNewRequestId()
    SMBManagerServer.requestSequence = (SMBManagerServer.requestSequence or 0) + 1
    return tostring(SMBManagerServer.requestSequence)
end

function SMBManagerServer.smbErrorPayload(requestId, reason)
    return {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        ok = false,
        reason = SMBManagerServer.smbString(reason, "request_rejected")
    }
end

function SMBManagerServer.smbSystemMessagePayload(requestId, sequence, text, reason)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        ok = type(text) == "string" and text ~= "",
        sequence = tonumber(sequence) or 0
    }
    if payload.ok then
        payload.author = "Server"
        payload.text = text
    else
        payload.reason = SMBManagerServer.smbString(reason, "request_rejected")
    end
    return payload
end

function SMBManagerServer.smbOperationPayload(requestId, operationId, operation, phase, sequence, ok, reason, extra)
    local payload = {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = SMBManagerServer.smbString(requestId, "unknown"),
        operationId = SMBManagerServer.smbString(operationId, "unknown"),
        operation = SMBManagerServer.smbString(operation, "unknown"),
        phase = SMBManagerServer.smbString(phase, "unknown"),
        sequence = tonumber(sequence) or 0,
        ok = ok == true
    }
    if reason then
        payload.reason = SMBManagerServer.smbString(reason, "request_rejected")
    end
    if type(extra) == "table" then
        payload.correlationId = SMBManagerServer.smbString(extra.correlationId, nil)
        payload.countdownSeconds = tonumber(extra.countdownSeconds)
        payload.remainingSeconds = tonumber(extra.remainingSeconds)
        payload.committed = extra.committed == true
        payload.externalIntent = extra.externalIntent == true
        payload.auditSequence = tonumber(extra.auditSequence)
        payload.auditHealth = SMBManagerServer.smbString(extra.auditHealth, nil)
        payload.lifecycleToken = SMBManagerServer.smbString(extra.lifecycleToken, nil)
    end
    return payload
end
