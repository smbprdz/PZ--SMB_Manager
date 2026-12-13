--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerStorage"

SMBManagerServerAudit = SMBManagerServerAudit or {} -- Server-only bounded ledger; raw packets and private chat stay out.

SMBManagerServerAudit.SCHEMA = 2 -- Current audit envelope schema.
SMBManagerServerAudit.LEGACY_SCHEMA = 1 -- Read-only FNV audit envelope schema.
SMBManagerServerAudit.DIRECTORY = "SMB_ManagerServer/Audit" -- Server-only storage root.
SMBManagerServerAudit.MAX_QUEUE = 64 -- Bounded pending-event queue.
SMBManagerServerAudit.FLUSH_PER_TICK = 8 -- Maximum writes per server tick.
SMBManagerServerAudit.MAX_FILE_BYTES = 262144 -- Segment rotation threshold.
SMBManagerServerAudit.MAX_STRING = 512 -- Maximum serialized text field.
SMBManagerServerAudit.HASH_ALGORITHM = "sha256" -- Strong ledger chain algorithm.
SMBManagerServerAudit.LEGACY_HASH_ALGORITHM = "fnv1a32" -- Read-only legacy chain algorithm.
SMBManagerServerAudit.CONTENT_HASH_ALGORITHM = "fnv1a32" -- Existing bounded export content checksum.
SMBManagerServerAudit.GENESIS = "GENESIS" -- Initial chain link.
SMBManagerServerAudit.BRIDGE_FILE = SMBManagerServerAudit.DIRECTORY .. "/bridge-events.json" -- Sanitized bridge stream.
SMBManagerServerAudit.OUTBOX_SESSION_FILE = SMBManagerServerAudit.DIRECTORY .. "/outbox-session.json" -- Atomic current-session checkpoint.
SMBManagerServerAudit.EXPORT_DIRECTORY = SMBManagerServerAudit.DIRECTORY .. "/exports" -- Local export directory.
SMBManagerServerAudit.MAX_READ_LINES = 128 -- Maximum returned ledger records.
SMBManagerServerAudit.MAX_RESPONSE_BYTES = 12288 -- Serialized ceiling for one page of events; rows vary five to one, so counting rows is not a bound.
SMBManagerServerAudit.MAX_SCAN_FILES = 64 -- Maximum files scanned per request.
SMBManagerServerAudit.MAX_SCAN_BYTES = 2097152 -- Maximum bytes scanned per request.
SMBManagerServerAudit.MAX_RECOVERY_PENDING = 128 -- Maximum moderation correlations recovered after restart.
SMBManagerServerAudit.RETENTION_DAYS = 90 -- Fixed bounded retention policy.
SMBManagerServerAudit.DELIVERY_SCHEMA = 1 -- Outbox delivery receipt schema.
SMBManagerServerAudit.OUTBOX_SESSION_SCHEMA = 1 -- Atomic session checkpoint schema.
SMBManagerServerAudit.MAX_EXPORT_SUBJECT_EVENTS = 512 -- Maximum events written to one subject export file.
SMBManagerServerAudit.MAX_EXPORT_FILE_BYTES = 262144 -- Ceiling for one subject export JSON file.
SMBManagerServerAudit.EXPORT_RESERVED_BYTES = 4096 -- Envelope allowance kept out of the export row budget.
SMBManagerServerAudit.MAX_PROJECTION_TEXT = 240 -- Longest flattened text field in a subject projection.
SMBManagerServerAudit.MAX_NEARBY_PLAYERS = 6 -- Nearby players kept in a flattened projection.
local SMB_MANAGER_AUDIT_SENSITIVE_FRAGMENTS = { -- Compact fragments that must never leave the server raw.
    "password", "passwd", "token", "secret", "steamid", "ipaddress",
    "remoteip", "clientip", "hostip", "ipv4", "ipv6", "creditcard",
    "cardnumber", "webhook", "apikey", "authorization", "bearer",
    "privatekey", "sessioncookie", "cookie", "credential"
}

local SMB_MANAGER_AUDIT_SENSITIVE_KEYS = { -- Exact compact key aliases for network and credential data.
    ip = true,
    ipaddress = true,
    remoteip = true,
    clientip = true,
    hostip = true,
    ipv4 = true,
    ipv6 = true,
    creditcard = true,
    cardnumber = true,
    apikey = true,
    privatekey = true,
    sessioncookie = true
}

local SMB_MANAGER_AUDIT_JSON_NULL = {} -- Private sentinel for parsed JSON null values.
local SMB_MANAGER_AUDIT_MODERATION_ACTIONS = {ban_user = true, unban_user = true, ban_ip = true, unban_ip = true, ban_steamid = true, unban_steamid = true, kick_user = true, set_access_level = true} -- Recoverable moderation actions.
local SMB_MANAGER_AUDIT_MODERATION_PENDING_PHASES = {requested = true, returned = true} -- Non-terminal moderation phases.
local SMB_MANAGER_AUDIT_MODERATION_TERMINAL_PHASES = {completed = true, terminal = true} -- Terminal moderation phases.
local SMB_MANAGER_AUDIT_SUBJECT_FIELDS = {account = {prefix = "acct", actor = "actorAccountRef", target = "targetAccountRef"}, login = {prefix = "login", actor = "actorLoginRef", target = "targetLoginRef"}, character = {prefix = "chr", actor = "actorCharacterRef", target = "targetCharacterRef"}, asset = {prefix = "asset", target = "assetRef"}} -- Opaque subject field mapping.
local SMB_MANAGER_AUDIT_DELIVERY_MODES = {live = true, replay_at_least_once = true} -- Allowed outbox delivery modes.

SMBManagerServerAudit.state = SMBManagerServerAudit.state or { -- Ledger state retained across Lua reloads.
    initialized = false,
    queue = {},
    sequence = 0,
    prevHash = SMBManagerServerAudit.GENESIS,
    fileBytes = 0,
    filePart = 1,
    fileDay = nil,
    fileName = nil,
    sessionId = nil,
    salt = nil,
    health = "healthy",
    bridgeHealth = "healthy",
    modsetHash = "unavailable",
    exportCounter = 0,
    lastExportFile = nil,
    droppedEvents = 0,
    writeFailures = 0,
    consecutiveWriteFailures = 0,
    integrityFault = false,
    overflowReported = false,
    lastFlushTick = 0,
    fallbackClock = 0,
    hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM,
    hashFailures = 0,
    lastIntegrityFailure = nil,
    startPending = false,
    recoveryAttempted = false,
    recoveryStatus = "not_started",
    recoveryReplayed = 0,
    recoveryDuplicateWindow = 0,
    recoveryInvalidReceipts = 0,
    recoveryScannedFiles = 0,
    recoveryScannedBytes = 0,
    recoveryTruncated = false,
    recoveryFailure = nil,
    fileFirstSequence = nil,
    fileStartPrevHash = nil,
    previousTail = nil
}

local function smbAuditHash(text)
    return SMBManagerServerAudit.smbInternalHash(text)
end

local function smbAuditStrongHash(text)
    if type(smbManagerServerAuditSha256) ~= "function" then
        return nil, "audit_sha256_unavailable"
    end
    local ok, digest = pcall(smbManagerServerAuditSha256, tostring(text or ""))
    if not ok then
        return nil, "audit_sha256_failed"
    end
    if type(digest) ~= "string" or #digest ~= 64 or string.match(digest, "^[0-9A-F]+$") == nil then
        return nil, "audit_sha256_invalid"
    end
    return digest, nil
end

local function smbAuditJson(value, depth)
    return SMBManagerServerAudit.smbInternalJson(value, depth)
end

local function smbAuditState()
    return SMBManagerServerAudit.state
end

local function smbAuditReadSize(value)
    return value:size()
end

local function smbAuditReadItem(value, index)
    return value:get(index)
end

local function smbAuditReadLine(reader)
    return reader:readLine()
end

local function smbAuditCloseReader(reader)
    if reader then
        reader:close()
    end
end

local function smbAuditNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value then
            return math.floor(value)
        end
    end
    local state = smbAuditState()
    state.fallbackClock = state.fallbackClock + 33
    return state.fallbackClock
end

local function smbAuditString(value, fallback)
    if type(value) ~= "string" or value == "" then
        return fallback
    end
    return value
end

local function smbAuditCompactName(value)
    local text = string.lower(tostring(value or ""))
    text = string.gsub(text, "u00%x%x", "")
    return string.gsub(text, "[^%w]", "")
end

local function smbAuditSensitiveName(value)
    local text = smbAuditCompactName(value)
    for index = 1, #SMB_MANAGER_AUDIT_SENSITIVE_FRAGMENTS do
        if string.find(text, SMB_MANAGER_AUDIT_SENSITIVE_FRAGMENTS[index], 1, true) then
            return true
        end
    end
    return false
end

local function smbAuditSensitiveKey(value)
    local compact = smbAuditCompactName(value)
    return SMB_MANAGER_AUDIT_SENSITIVE_KEYS[compact] == true or smbAuditSensitiveName(compact)
end

local function smbAuditLooksLikeIpv4(value)
    local first, second, third, fourth, suffix = string.match(tostring(value or ""), "^%s*(%d+)%.(%d+)%.(%d+)%.(%d+)(%S*)%s*$")
    if not first then
        return false
    end
    if suffix ~= "" and not string.match(suffix, "^:%d+$") and not string.match(suffix, "^/%d+$") and not string.match(suffix, "^:%d+/%d+$") then
        return false
    end
    return tonumber(first) <= 255 and tonumber(second) <= 255 and tonumber(third) <= 255 and tonumber(fourth) <= 255
end

local function smbAuditLooksLikeIpv6(value)
    local text = tostring(value or "")
    local bracketed = string.match(text, "^%[([0-9A-Fa-f:]+)%]:%d+$")
    if bracketed then
        text = bracketed
    else
        text = string.gsub(text, "^%[", "")
        text = string.gsub(text, "%]$", "")
        text = string.gsub(text, "/%d+$", "")
        text = string.gsub(text, "%%[%w_.%-]+$", "")
    end
    local _, colonCount = string.gsub(text, ":", "")
    return colonCount >= 2 and string.match(text, "^[0-9A-Fa-f:]+$") ~= nil
end

local function smbAuditContainsIpv6(value)
    local text = tostring(value or "")
    local cursor = 1
    while true do
        local start, finish, candidate = string.find(text, "[0-9A-Fa-f:]+", cursor)
        if not start then
            break
        end
        if smbAuditLooksLikeIpv6(candidate) then
            return true
        end
        cursor = finish + 1
    end
    return false
end

local function smbAuditContainsIpv4(value)
    local text = tostring(value or "")
    local cursor = 1
    while true do
        local start, finish, first, second, third, fourth = string.find(text, "(%d+)%.(%d+)%.(%d+)%.(%d+)", cursor)
        if not start then
            break
        end
        if tonumber(first) <= 255 and tonumber(second) <= 255 and tonumber(third) <= 255 and tonumber(fourth) <= 255 then
            return true
        end
        cursor = finish + 1
    end
    return false
end

local function smbAuditContainsSteamId(value)
    local text = tostring(value or "")
    return string.find(text, "%f[%d]7656119%d%d%d%d%d%d%d%d%d%d%f[^%d]") ~= nil
end

local function smbAuditRedactString(value)
    local text = tostring(value or "")
    if smbAuditSensitiveName(text) or smbAuditSensitiveKey(text) or smbAuditLooksLikeIpv4(text)
        or smbAuditContainsSteamId(text)
        or smbAuditContainsIpv4(text) or smbAuditLooksLikeIpv6(text) or smbAuditContainsIpv6(text) then
        return "[REDACTED]"
    end
    if #text > SMBManagerServerAudit.MAX_STRING then
        text = string.sub(text, 1, SMBManagerServerAudit.MAX_STRING - 3) .. "..."
    end
    return text
end

local function smbAuditJsonSkipWhitespace(text, position)
    local cursor = position
    while cursor <= #text do
        local code = string.byte(text, cursor) or 0
        if code ~= 32 and code ~= 9 and code ~= 10 and code ~= 13 then
            break
        end
        cursor = cursor + 1
    end
    return cursor
end

local function smbAuditJsonHexValue(value)
    local digit = string.byte(string.lower(value or ""), 1) or 0
    if digit >= string.byte("0") and digit <= string.byte("9") then
        return digit - string.byte("0")
    end
    if digit >= string.byte("a") and digit <= string.byte("f") then
        return digit - string.byte("a") + 10
    end
    return nil
end

local function smbAuditJsonParseString(text, position)
    if string.sub(text, position, position) ~= '"' then
        return nil, position, "string_expected"
    end
    local cursor = position + 1
    local output = ""
    while cursor <= #text do
        local character = string.sub(text, cursor, cursor)
        if character == '"' then
            return output, cursor + 1, nil
        end
        if character == "\\" then
            local escaped = string.sub(text, cursor + 1, cursor + 1)
            if escaped == '"' or escaped == "\\" or escaped == "/" then
                output = output .. escaped
                cursor = cursor + 2
            elseif escaped == "b" then
                output = output .. string.char(8)
                cursor = cursor + 2
            elseif escaped == "f" then
                output = output .. string.char(12)
                cursor = cursor + 2
            elseif escaped == "n" then
                output = output .. string.char(10)
                cursor = cursor + 2
            elseif escaped == "r" then
                output = output .. string.char(13)
                cursor = cursor + 2
            elseif escaped == "t" then
                output = output .. string.char(9)
                cursor = cursor + 2
            elseif escaped == "u" then
                local code = 0
                for offset = 1, 4 do
                    local digit = smbAuditJsonHexValue(string.sub(text, cursor + 1 + offset, cursor + 1 + offset))
                    if digit == nil then
                        return nil, cursor, "unicode_escape_invalid"
                    end
                    code = code * 16 + digit
                end
                if code <= 255 then
                    output = output .. string.char(code)
                else
                    output = output .. "?"
                end
                cursor = cursor + 6
            else
                return nil, cursor, "escape_invalid"
            end
        else
            if (string.byte(character, 1) or 0) < 32 then
                return nil, cursor, "control_in_string"
            end
            output = output .. character
            cursor = cursor + 1
        end
        if #output > SMBManagerServerAudit.MAX_STRING then
            return nil, cursor, "string_too_long"
        end
    end
    return nil, cursor, "string_unterminated"
end

local function smbAuditJsonParseNumber(text, position)
    local cursor = position
    if string.sub(text, cursor, cursor) == "-" then
        cursor = cursor + 1
    end
    local first = string.sub(text, cursor, cursor)
    if first == "0" then
        cursor = cursor + 1
        if string.match(string.sub(text, cursor, cursor), "%d") then
            return nil, position, "number_leading_zero"
        end
    elseif string.match(first, "[1-9]") then
        cursor = cursor + 1
        while string.match(string.sub(text, cursor, cursor), "%d") do
            cursor = cursor + 1
        end
    else
        return nil, position, "number_invalid"
    end
    if string.sub(text, cursor, cursor) == "." then
        cursor = cursor + 1
        if not string.match(string.sub(text, cursor, cursor), "%d") then
            return nil, position, "fraction_invalid"
        end
        while string.match(string.sub(text, cursor, cursor), "%d") do
            cursor = cursor + 1
        end
    end
    local exponent = string.sub(text, cursor, cursor)
    if exponent == "e" or exponent == "E" then
        cursor = cursor + 1
        local sign = string.sub(text, cursor, cursor)
        if sign == "+" or sign == "-" then
            cursor = cursor + 1
        end
        if not string.match(string.sub(text, cursor, cursor), "%d") then
            return nil, position, "exponent_invalid"
        end
        while string.match(string.sub(text, cursor, cursor), "%d") do
            cursor = cursor + 1
        end
    end
    local number = tonumber(string.sub(text, position, cursor - 1))
    if not number or number ~= number or number == math.huge or number == -math.huge then
        return nil, position, "number_unusable"
    end
    return number, cursor, nil
end

local function smbAuditJsonParseValue(text, position, depth)
    if (depth or 0) > 8 then
        return nil, position, "json_depth"
    end
    local cursor = smbAuditJsonSkipWhitespace(text, position)
    local character = string.sub(text, cursor, cursor)
    if character == '"' then
        return smbAuditJsonParseString(text, cursor)
    end
    if character == "{" then
        local object = {}
        local seen = {}
        cursor = smbAuditJsonSkipWhitespace(text, cursor + 1)
        if string.sub(text, cursor, cursor) == "}" then
            return object, cursor + 1, nil
        end
        while cursor <= #text do
            local key, nextCursor, keyReason = smbAuditJsonParseString(text, cursor)
            if keyReason then
                return nil, cursor, keyReason
            end
            if seen[key] then
                return nil, cursor, "duplicate_key"
            end
            seen[key] = true
            cursor = smbAuditJsonSkipWhitespace(text, nextCursor)
            if string.sub(text, cursor, cursor) ~= ":" then
                return nil, cursor, "colon_expected"
            end
            local item, itemCursor, itemReason = smbAuditJsonParseValue(text, cursor + 1, (depth or 0) + 1)
            if itemReason then
                return nil, cursor, itemReason
            end
            object[key] = item
            cursor = smbAuditJsonSkipWhitespace(text, itemCursor)
            local delimiter = string.sub(text, cursor, cursor)
            if delimiter == "}" then
                return object, cursor + 1, nil
            end
            if delimiter ~= "," then
                return nil, cursor, "object_delimiter"
            end
            cursor = smbAuditJsonSkipWhitespace(text, cursor + 1)
        end
        return nil, cursor, "object_unterminated"
    end
    if character == "[" then
        local array = {}
        cursor = smbAuditJsonSkipWhitespace(text, cursor + 1)
        if string.sub(text, cursor, cursor) == "]" then
            return array, cursor + 1, nil
        end
        while cursor <= #text do
            local item, itemCursor, itemReason = smbAuditJsonParseValue(text, cursor, (depth or 0) + 1)
            if itemReason then
                return nil, cursor, itemReason
            end
            table.insert(array, item)
            cursor = smbAuditJsonSkipWhitespace(text, itemCursor)
            local delimiter = string.sub(text, cursor, cursor)
            if delimiter == "]" then
                return array, cursor + 1, nil
            end
            if delimiter ~= "," then
                return nil, cursor, "array_delimiter"
            end
            cursor = smbAuditJsonSkipWhitespace(text, cursor + 1)
        end
        return nil, cursor, "array_unterminated"
    end
    if string.sub(text, cursor, cursor + 3) == "true" then
        return true, cursor + 4, nil
    end
    if string.sub(text, cursor, cursor + 4) == "false" then
        return false, cursor + 5, nil
    end
    if string.sub(text, cursor, cursor + 3) == "null" then
        return SMB_MANAGER_AUDIT_JSON_NULL, cursor + 4, nil
    end
    return smbAuditJsonParseNumber(text, cursor)
end

local function smbAuditJsonParsedSensitive(value, key, depth)
    if (depth or 0) > 8 then
        return false
    end
    if key ~= nil and smbAuditSensitiveKey(key) then
        return value ~= "[REDACTED]"
    end
    if type(value) == "string" then
        return not (value == "[REDACTED]") and (smbAuditSensitiveName(value)
            or smbAuditContainsSteamId(value)
            or smbAuditContainsIpv4(value) or smbAuditContainsIpv6(value))
    end
    if type(value) == "table" and value ~= SMB_MANAGER_AUDIT_JSON_NULL then
        for childKey, childValue in pairs(value) do
            local childSensitive = smbAuditJsonParsedSensitive(childValue, childKey, (depth or 0) + 1)
            if childSensitive then
                return true
            end
        end
    end
    return false
end

local function smbAuditValidHash(value, allowGenesis, algorithm)
    if allowGenesis and value == SMBManagerServerAudit.GENESIS then
        return true
    end
    local length = algorithm == SMBManagerServerAudit.HASH_ALGORITHM and 64 or 8
    return type(value) == "string" and #value == length and string.match(value, "^[0-9A-F]+$") ~= nil
end

local function smbAuditEventAlgorithm(value)
    if value.schema == SMBManagerServerAudit.LEGACY_SCHEMA
        and (value.hashAlgorithm == nil or value.hashAlgorithm == SMBManagerServerAudit.LEGACY_HASH_ALGORITHM) then
        return SMBManagerServerAudit.LEGACY_HASH_ALGORITHM
    end
    if value.schema == SMBManagerServerAudit.SCHEMA and value.hashAlgorithm == SMBManagerServerAudit.HASH_ALGORITHM then
        return SMBManagerServerAudit.HASH_ALGORITHM
    end
    return nil
end

local function smbAuditValidateEventLine(line, selectedSession)
    local text = tostring(line or "")
    if text == "" or #text > SMBManagerServerAudit.MAX_FILE_BYTES then
        return nil, "line_size"
    end
    local value, cursor, reason = smbAuditJsonParseValue(text, 1, 0)
    if reason or type(value) ~= "table" or smbAuditJsonSkipWhitespace(text, cursor) <= #text then
        return nil, reason or "json_shape"
    end
    if (value.schema ~= SMBManagerServerAudit.SCHEMA and value.schema ~= SMBManagerServerAudit.LEGACY_SCHEMA)
        or type(value.sequence) ~= "number"
        or value.sequence < 1 or value.sequence ~= math.floor(value.sequence)
        or type(value.eventId) ~= "string" or type(value.timestampUtc) ~= "number"
        or type(value.eventHash) ~= "string" or type(value.prevHash) ~= "string"
        or type(value.category) ~= "string" or type(value.action) ~= "string"
        or type(value.result) ~= "string" then
        return nil, "envelope_missing"
    end
    local eventSession, eventSequence = string.match(value.eventId, "^([%w]+)%-(%d+)$")
    local algorithm = smbAuditEventAlgorithm(value)
    if not eventSession or tonumber(eventSequence) ~= value.sequence
        or (selectedSession and eventSession ~= tostring(selectedSession))
        or value.schema == SMBManagerServerAudit.SCHEMA and value.sessionId ~= eventSession
        or not algorithm or not smbAuditValidHash(value.eventHash, false, algorithm)
        or not smbAuditValidHash(value.prevHash, true, algorithm) then
        return nil, "envelope_invalid"
    end
    if smbAuditJsonParsedSensitive(value, nil, 0) then
        return nil, "sensitive_legacy_line"
    end
    local canonical = smbAuditJson(value)
    if canonical ~= text then
        return nil, "noncanonical_json"
    end
    local marker = ',"eventHash":"' .. value.eventHash .. '"'
    local markerStart = string.find(text, marker, 1, true)
    if not markerStart then
        return nil, "event_hash_missing"
    end
    local unsigned = string.sub(text, 1, markerStart - 1) .. string.sub(text, markerStart + #marker)
    local expected = nil
    if algorithm == SMBManagerServerAudit.HASH_ALGORITHM then
        expected = smbAuditStrongHash(value.prevHash .. "|" .. unsigned)
    else
        expected = smbAuditHash(value.prevHash .. "|" .. unsigned)
    end
    if expected ~= value.eventHash then
        return nil, "event_hash_mismatch"
    end
    return value, nil
end

local function smbAuditSerializedLineSafe(value)
    local event = smbAuditValidateEventLine(value, nil)
    return event ~= nil
end

local function smbAuditXor32(left, right)
    local result = 0
    local bit = 1
    local a = math.floor(left or 0)
    local b = math.floor(right or 0)
    for _ = 1, 32 do
        local abit = math.fmod(a, 2)
        local bbit = math.fmod(b, 2)
        if abit ~= bbit then
            result = result + bit
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bit = bit * 2
    end
    return result
end

function SMBManagerServerAudit.smbInternalHash(text)
    local hash = 2166136261
    local modulus = 4294967296
    local value = tostring(text or "")
    for index = 1, #value do
        hash = smbAuditXor32(hash, string.byte(value, index) or 0)
        hash = math.fmod(hash * 16777619, modulus)
    end
    local digits = "0123456789ABCDEF"
    local output = ""
    local value32 = hash
    for _ = 1, 8 do
        local remainder = math.fmod(value32, 16)
        output = string.sub(digits, remainder + 1, remainder + 1) .. output
        value32 = math.floor(value32 / 16)
    end
    return output
end

function SMBManagerServerAudit.smbHash(text)
    return smbAuditHash(text)
end


function SMBManagerServerAudit.smbSetModsetHash(value)
    local state = smbAuditState()
    if type(value) == "string" and value ~= "" then
        state.modsetHash = value
    else
        state.modsetHash = "unavailable"
    end
end

local function smbAuditPseudonym(value)
    local state = smbAuditState()
    if value == nil or tostring(value) == "" then
        return "unknown"
    end
    return "p:" .. smbAuditHash(tostring(state.salt or "") .. "|" .. tostring(value))
end

local function smbAuditCanonical(value)
    if value == nil or value == "" then
        return nil, "none"
    end
    local history = SMBManagerServerPlayerHistory
    if type(history) == "table" and type(history.smbAccountRefFor) == "function" then
        local ok, ref, kind = pcall(history.smbAccountRefFor, value)
        if ok and ref then
            return ref, kind
        end
        if ok and kind then
            return type(value) == "string" and value or nil, kind
        end
    end
    return type(value) == "string" and value or nil, "unresolved"
end

local function smbAuditEscapeControl(value)
    local code = string.byte(value or "", 1) or 0
    if code == 8 then
        return "\\b"
    end
    if code == 12 then
        return "\\f"
    end
    if code == 10 then
        return "\\n"
    end
    if code == 13 then
        return "\\r"
    end
    if code == 9 then
        return "\\t"
    end
    return string.format("\\u%04X", code)
end

local function smbAuditEscapeRaw(value)
    local text = tostring(value or "")
    text = string.gsub(text, "\\", "\\\\")
    text = string.gsub(text, '"', '\\"')
    text = string.gsub(text, "%c", smbAuditEscapeControl)
    return '"' .. text .. '"'
end

local function smbAuditEscape(value)
    return smbAuditEscapeRaw(smbAuditRedactString(value))
end

local function smbAuditSort(values)
    for index = 2, #values do
        local current = values[index]
        local cursor = index - 1
        while cursor >= 1 and tostring(values[cursor]) > tostring(current) do
            values[cursor + 1] = values[cursor]
            cursor = cursor - 1
        end
        values[cursor + 1] = current
    end
end

local function smbAuditIsArray(value)
    local count = 0
    local maximum = 0
    for key, _ in pairs(value) do
        if type(key) ~= "number" or key < 1 or math.floor(key) ~= key then
            return false
        end
        count = count + 1
        if key > maximum then
            maximum = key
        end
    end
    return maximum == count
end

function SMBManagerServerAudit.smbInternalJson(value, depth)
    local valueType = type(value)
    if value == nil then
        return "null"
    end
    if value == SMB_MANAGER_AUDIT_JSON_NULL then
        return "null"
    end
    if valueType == "boolean" then
        return value and "true" or "false"
    end
    if valueType == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return "null"
        end
        return tostring(value)
    end
    if valueType == "string" then
        return smbAuditEscape(smbAuditRedactString(value))
    end
    if valueType ~= "table" or (depth or 0) > 5 then
        return smbAuditEscape("[UNSERIALIZABLE]")
    end
    local parts = {}
    if smbAuditIsArray(value) then
        local maximum = 0
        for key, _ in pairs(value) do
            if key > maximum then
                maximum = key
            end
        end
        for index = 1, maximum do
            table.insert(parts, smbAuditJson(value[index], (depth or 0) + 1))
        end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    local values = {}
    for key, item in pairs(value) do
        table.insert(keys, tostring(key))
        values[tostring(key)] = item
    end
    smbAuditSort(keys)
    for index = 1, #keys do
        local name = keys[index]
        local sensitiveKey = smbAuditSensitiveKey(name)
        local serialValue = sensitiveKey and "[REDACTED]" or values[name]
        table.insert(parts, smbAuditEscapeRaw(name) .. ":" .. smbAuditJson(serialValue, (depth or 0) + 1))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end


local function smbAuditWriteVerified(path, text, append)
    if type(smbManagerServerAuditWrite) ~= "function" then
        return false
    end
    local ok, result = pcall(smbManagerServerAuditWrite, path, text, append)
    return ok and type(result) == "string"
        and string.match(result, "^ok:%d+$") ~= nil
        and tonumber(string.sub(result, 4)) > 0
end

local function smbAuditWrite(path, text, createDirectories)
    return smbAuditWriteVerified(path, text, true)
end

local function smbAuditWriteFresh(path, text, createDirectories)
    return smbAuditWriteVerified(path, text, false)
end

local function smbAuditDay(timestamp)
    return math.floor((tonumber(timestamp) or 0) / 86400000)
end

local function smbAuditLedgerParts(name)
    local version, day, session, part = string.match(tostring(name or ""), "^ledger%-v(%d+)%-day(%d+)%-session([%w]+)%-part(%d+)%.json$")
    if version then
        return tonumber(version), day, session, part
    end
    day, session, part = string.match(tostring(name or ""), "^ledger%-day(%d+)%-session([%w]+)%-part(%d+)%.json$")
    if day then
        return 1, day, session, part
    end
    return nil, nil, nil, nil
end

local function smbAuditFilePath(state)
    if not state.fileName then
        state.fileDay = smbAuditDay(smbAuditNowMs())
        state.fileName = SMBManagerServerAudit.DIRECTORY .. "/ledger-v2-day" .. tostring(state.fileDay) .. "-session" .. tostring(state.sessionId or "unknown") .. "-part" .. tostring(state.filePart) .. ".json"
    end
    return state.fileName
end

local function smbAuditManifest(state, event, ledgerPath, deliveryMode, isolateReplay)
    local ledgerName = string.match(tostring(ledgerPath or smbAuditFilePath(state)), "([^/\\]+)$")
    local _, day, _, part = smbAuditLedgerParts(ledgerName)
    local manifest = {
        schema = SMBManagerServerAudit.SCHEMA,
        type = "segment",
        file = ledgerPath or smbAuditFilePath(state),
        sessionId = event.sessionId,
        eventId = event.eventId,
        day = tonumber(day),
        part = tonumber(part),
        sequence = event.sequence,
        eventHash = event.eventHash,
        hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM,
        deliveryMode = deliveryMode or "live"
    }
    local separator = isolateReplay == true and "\r\n" or ""
    return smbAuditWrite(SMBManagerServerAudit.DIRECTORY .. "/manifest.json", separator .. smbAuditJson(manifest) .. "\r\n", true)
end

local function smbAuditBridgeEvent(event, line, deliveryMode, isolateReplay)
    if type(line) ~= "string" or smbAuditJson(event) ~= line then
        return false
    end
    local bridge = {
        schema = event.schema,
        eventId = event.eventId,
        sessionId = event.sessionId,
        sequence = event.sequence,
        timestampUtc = event.timestampUtc,
        category = event.category,
        action = event.action,
        source = event.source,
        requestId = event.requestId,
        correlationId = event.correlationId,
        result = event.result,
        reason = event.reason,
        hashAlgorithm = event.hashAlgorithm,
        prevHash = event.prevHash,
        eventHash = event.eventHash,
        deliveryMode = deliveryMode or "live",
        actorIdHash = event.actorIdHash,
        targetIdHash = event.targetIdHash,
        payload = {
            operationId = type(event.payload) == "table" and event.payload.operationId or nil,
            operation = type(event.payload) == "table" and event.payload.operation or nil,
            messageBytes = type(event.payload) == "table" and event.payload.messageBytes or nil,
            countdownSeconds = type(event.payload) == "table" and event.payload.countdownSeconds or nil,
            remainingSeconds = type(event.payload) == "table" and event.payload.remainingSeconds or nil,
            adapter = type(event.payload) == "table" and event.payload.adapter or nil,
            authority = type(event.payload) == "table" and event.payload.authority or nil,
            adminSchema = type(event.payload) == "table" and event.payload.adminSchema or nil,
            combatSchema = type(event.payload) == "table" and event.payload.combatSchema or nil,
            moderationSchema = type(event.payload) == "table" and event.payload.moderationSchema or nil,
            inventorySchema = type(event.payload) == "table" and event.payload.inventorySchema or nil,
            inventoryRuntimeSchema = type(event.payload) == "table" and event.payload.inventoryRuntimeSchema or nil,
            worldBuildSchema = type(event.payload) == "table" and event.payload.worldBuildSchema or nil,
            vehicleUsageSchema = type(event.payload) == "table" and event.payload.vehicleUsageSchema or nil,
            eventKind = type(event.payload) == "table" and event.payload.eventKind or nil,
            phase = type(event.payload) == "table" and event.payload.phase or nil,
            authorityQuality = type(event.payload) == "table" and event.payload.authorityQuality or nil,
            sourcePath = type(event.payload) == "table" and event.payload.sourcePath or nil,
            processorPath = type(event.payload) == "table" and event.payload.processorPath or nil,
            transactionAction = type(event.payload) == "table" and event.payload.transactionAction or nil,
            transactionResult = type(event.payload) == "table" and event.payload.transactionResult or nil,
            actorAccountRef = type(event.payload) == "table" and event.payload.actorAccountRef or nil,
            actorLoginRef = type(event.payload) == "table" and event.payload.actorLoginRef or nil,
            actorCharacterRef = type(event.payload) == "table" and event.payload.actorCharacterRef or nil,
            actorSlotRef = type(event.payload) == "table" and event.payload.actorSlotRef or nil,
            actorAccountStrength = type(event.payload) == "table" and event.payload.actorAccountStrength or nil,
            actorGeneration = type(event.payload) == "table" and event.payload.actorGeneration or nil,
            targetAccountRef = type(event.payload) == "table" and event.payload.targetAccountRef or nil,
            targetLoginRef = type(event.payload) == "table" and event.payload.targetLoginRef or nil,
            targetCharacterRef = type(event.payload) == "table" and event.payload.targetCharacterRef or nil,
            targetSlotRef = type(event.payload) == "table" and event.payload.targetSlotRef or nil,
            targetAccountStrength = type(event.payload) == "table" and event.payload.targetAccountStrength or nil,
            targetGeneration = type(event.payload) == "table" and event.payload.targetGeneration or nil,
            identityQuality = type(event.payload) == "table" and event.payload.identityQuality or nil,
            targetResolution = type(event.payload) == "table" and event.payload.targetResolution or nil,
            targetKind = type(event.payload) == "table" and event.payload.targetKind or nil,
            worldRef = type(event.payload) == "table" and event.payload.worldRef or nil,
            assetKind = type(event.payload) == "table" and event.payload.assetKind or nil,
            assetRef = type(event.payload) == "table" and event.payload.assetRef or nil,
            assetIdentity = type(event.payload) == "table" and event.payload.assetIdentity or nil,
            caseId = type(event.payload) == "table" and event.payload.caseId or nil,
            historySequence = type(event.payload) == "table" and event.payload.historySequence or nil,
            sensorId = type(event.payload) == "table" and event.payload.sensorId or nil,
            subjectKind = type(event.payload) == "table" and event.payload.subjectKind or nil,
            subjectRef = type(event.payload) == "table" and event.payload.subjectRef or nil,
            subjectRelation = type(event.payload) == "table" and event.payload.subjectRelation or nil,
            weapon = type(event.payload) == "table" and event.payload.weapon or nil,
            observedDamage = type(event.payload) == "table" and event.payload.observedDamage or nil,
            actorPosition = type(event.payload) == "table" and event.payload.actorPosition or nil,
            targetPosition = type(event.payload) == "table" and event.payload.targetPosition or nil,
            sourceAuditSequence = type(event.payload) == "table" and event.payload.sourceAuditSequence or nil,
            correlationDeltaMs = type(event.payload) == "table" and event.payload.correlationDeltaMs or nil,
            itemPresent = type(event.payload) == "table" and event.payload.itemPresent or nil,
            itemType = type(event.payload) == "table" and event.payload.itemType or nil,
            itemFullType = type(event.payload) == "table" and event.payload.itemFullType or nil,
            itemTypeQuality = type(event.payload) == "table" and event.payload.itemTypeQuality or nil,
            runtimeItemId = type(event.payload) == "table" and event.payload.runtimeItemId or nil,
            itemIdentity = type(event.payload) == "table" and event.payload.itemIdentity or nil,
            itemCountA = type(event.payload) == "table" and event.payload.itemCountA or nil,
            itemCountB = type(event.payload) == "table" and event.payload.itemCountB or nil,
            correlationQuality = type(event.payload) == "table" and event.payload.correlationQuality or nil,
            actorBinding = type(event.payload) == "table" and event.payload.actorBinding or nil,
            worldAction = type(event.payload) == "table" and event.payload.worldAction or nil,
            objectType = type(event.payload) == "table" and event.payload.objectType or nil,
            objectTypeQuality = type(event.payload) == "table" and event.payload.objectTypeQuality or nil,
            requestedSprite = type(event.payload) == "table" and event.payload.requestedSprite or nil,
            objectClass = type(event.payload) == "table" and event.payload.objectClass or nil,
            actualSprite = type(event.payload) == "table" and event.payload.actualSprite or nil,
            runtimeObjectIndex = type(event.payload) == "table" and event.payload.runtimeObjectIndex or nil,
            objectIdentity = type(event.payload) == "table" and event.payload.objectIdentity or nil,
            position = type(event.payload) == "table" and event.payload.position or nil,
            positionQuality = type(event.payload) == "table" and event.payload.positionQuality or nil,
            addedCount = type(event.payload) == "table" and event.payload.addedCount or nil,
            removedCount = type(event.payload) == "table" and event.payload.removedCount or nil,
            coverage = type(event.payload) == "table" and event.payload.coverage or nil,
            vehicleAction = type(event.payload) == "table" and event.payload.vehicleAction or nil,
            vehicleScript = type(event.payload) == "table" and event.payload.vehicleScript or nil,
            seatFrom = type(event.payload) == "table" and event.payload.seatFrom or nil,
            seatTo = type(event.payload) == "table" and event.payload.seatTo or nil,
            beforeSeat = type(event.payload) == "table" and event.payload.beforeSeat or nil,
            afterSeat = type(event.payload) == "table" and event.payload.afterSeat or nil,
            targetBefore = type(event.payload) == "table" and event.payload.targetBefore or nil,
            targetAfter = type(event.payload) == "table" and event.payload.targetAfter or nil,
            sourceContainerPresent = type(event.payload) == "table" and event.payload.sourceContainerPresent or nil,
            sourceContainerType = type(event.payload) == "table" and event.payload.sourceContainerType or nil,
            sourceContainerLocator = type(event.payload) == "table" and event.payload.sourceContainerLocator or nil,
            destinationContainerLocator = type(event.payload) == "table" and event.payload.destinationContainerLocator or nil,
            containerLocatorSchema = type(event.payload) == "table" and event.payload.containerLocatorSchema or nil,
            sourceContainerPosition = type(event.payload) == "table" and event.payload.sourceContainerPosition or nil,
            sourceContainerPositionQuality = type(event.payload) == "table" and event.payload.sourceContainerPositionQuality or nil,
            sourceContainerRuntimeId = type(event.payload) == "table" and event.payload.sourceContainerRuntimeId or nil,
            destinationContainerPresent = type(event.payload) == "table" and event.payload.destinationContainerPresent or nil,
            destinationContainerType = type(event.payload) == "table" and event.payload.destinationContainerType or nil,
            destinationContainerPosition = type(event.payload) == "table" and event.payload.destinationContainerPosition or nil,
            destinationContainerPositionQuality = type(event.payload) == "table" and event.payload.destinationContainerPositionQuality or nil,
            destinationContainerRuntimeId = type(event.payload) == "table" and event.payload.destinationContainerRuntimeId or nil,
            argsPresent = type(event.payload) == "table" and event.payload.argsPresent or nil,
            direction = type(event.payload) == "table" and event.payload.direction or nil,
            directionQuality = type(event.payload) == "table" and event.payload.directionQuality or nil,
            squarePosition = type(event.payload) == "table" and event.payload.squarePosition or nil,
            squarePositionQuality = type(event.payload) == "table" and event.payload.squarePositionQuality or nil,
            locatorIdentity = type(event.payload) == "table" and event.payload.locatorIdentity or nil,
            detail = type(event.payload) == "table" and event.payload.detail or nil,
            outcome = type(event.payload) == "table" and event.payload.outcome or nil,
            outcomeQuality = type(event.payload) == "table" and event.payload.outcomeQuality or nil,
            source = type(event.payload) == "table" and event.payload.source or nil,
            sourceSessionId = type(event.payload) == "table" and event.payload.sourceSessionId or nil,
            observerSequence = type(event.payload) == "table" and event.payload.observerSequence or nil,
            droppedCount = type(event.payload) == "table" and event.payload.droppedCount or nil,
            windowStartedAt = type(event.payload) == "table" and event.payload.windowStartedAt or nil,
            windowEndedAt = type(event.payload) == "table" and event.payload.windowEndedAt or nil,
            final = type(event.payload) == "table" and event.payload.final
        }
    }
    local text = smbAuditJson(bridge)
    if string.sub(text, -1) ~= "}" then
        return false
    end
    text = string.sub(text, 1, #text - 1) .. ",\"ledgerLine\":" .. smbAuditEscapeRaw(line) .. "}"
    local separator = isolateReplay == true and "\r\n" or ""
    return smbAuditWrite(SMBManagerServerAudit.BRIDGE_FILE, separator .. text .. "\r\n", true)
end

local function smbAuditDeliveryPath(ledgerPath)
    local name = string.match(tostring(ledgerPath or ""), "([^/\\]+)$")
    local version, day, session, part = smbAuditLedgerParts(name)
    if version ~= 2 or not day or not session or not part then
        return nil, nil, nil
    end
    local delivery = "delivery-v2-day" .. day .. "-session" .. session .. "-part" .. part .. ".json"
    return SMBManagerServerAudit.DIRECTORY .. "/" .. delivery, name, session
end

local function smbAuditDeliveryReceipt(event, ledgerPath, deliveryMode)
    local path, ledgerFile, session = smbAuditDeliveryPath(ledgerPath)
    local mode = tostring(deliveryMode or "live")
    if not path or not SMB_MANAGER_AUDIT_DELIVERY_MODES[mode]
        or type(event) ~= "table" or event.sessionId ~= session then
        return nil, nil, "audit_delivery_context_invalid"
    end
    local receipt = {
        schema = SMBManagerServerAudit.DELIVERY_SCHEMA,
        type = "bridge_delivery",
        sessionId = event.sessionId,
        eventId = event.eventId,
        sequence = event.sequence,
        eventHash = event.eventHash,
        ledgerFile = ledgerFile,
        deliveryMode = mode
    }
    local unsigned = smbAuditJson(receipt)
    local digest, reason = smbAuditStrongHash(event.eventHash .. "|" .. unsigned)
    if not digest then
        return nil, nil, reason
    end
    receipt.receiptHash = digest
    return path, smbAuditJson(receipt), nil
end

local function smbAuditWriteDeliveryReceipt(event, ledgerPath, deliveryMode, isolateReplay)
    local path, line = smbAuditDeliveryReceipt(event, ledgerPath, deliveryMode)
    if not path or not line then
        return false
    end
    local separator = isolateReplay == true and "\r\n" or ""
    return smbAuditWrite(path, separator .. line .. "\r\n", true)
end

local function smbAuditOutboxSessionLine(sessionId, ledgerFile, part, firstSequence, startPrevHash, lastSequence, lastEventHash)
    local marker = {
        schema = SMBManagerServerAudit.OUTBOX_SESSION_SCHEMA,
        type = "outbox_session",
        sessionId = sessionId,
        ledgerFile = ledgerFile,
        part = part,
        firstSequence = firstSequence,
        startPrevHash = startPrevHash,
        lastSequence = lastSequence,
        lastEventHash = lastEventHash
    }
    local unsigned = smbAuditJson(marker)
    local digest, reason = smbAuditStrongHash("outbox_session|" .. unsigned)
    if not digest then
        return nil, reason
    end
    marker.markerHash = digest
    return smbAuditJson(marker), nil
end

local function smbAuditWriteOutboxSession(state, ledgerPath, firstSequence, startPrevHash, lastSequence, lastEventHash)
    if type(smbManagerServerAuditCheckpoint) ~= "function" then
        return false, "audit_checkpoint_unavailable"
    end
    local ledgerFile = string.match(tostring(ledgerPath or ""), "([^/\\]+)$")
    local version, _, session, part = smbAuditLedgerParts(ledgerFile)
    if version ~= 2 or session ~= tostring(state.sessionId or "") then
        return false, "audit_checkpoint_context_invalid"
    end
    local line, lineReason = smbAuditOutboxSessionLine(session, ledgerFile, tonumber(part), firstSequence, startPrevHash, lastSequence, lastEventHash)
    if not line then
        return false, lineReason
    end
    local ok, result = pcall(smbManagerServerAuditCheckpoint, line)
    if not ok or type(result) ~= "string" or string.match(result, "^ok:%d+$") == nil then
        return false, "audit_checkpoint_write_failed"
    end
    return true, nil
end

local function smbAuditValidateOutboxSession(line)
    local text = tostring(line or "")
    if text == "" or #text > SMBManagerServerAudit.MAX_STRING * 4 then
        return nil, "outbox_session_line_size"
    end
    local value, cursor, reason = smbAuditJsonParseValue(text, 1, 0)
    if reason or type(value) ~= "table" or smbAuditJsonSkipWhitespace(text, cursor) <= #text then
        return nil, reason or "outbox_session_json_shape"
    end
    local version, _, ledgerSession, ledgerPart = smbAuditLedgerParts(value.ledgerFile)
    local firstSequence = tonumber(value.firstSequence)
    local lastSequence = tonumber(value.lastSequence)
    if value.schema ~= SMBManagerServerAudit.OUTBOX_SESSION_SCHEMA or value.type ~= "outbox_session"
        or type(value.sessionId) ~= "string" or #value.sessionId ~= 8
        or string.match(value.sessionId, "^[0-9A-F]+$") == nil
        or version ~= 2 or ledgerSession ~= value.sessionId or tonumber(ledgerPart) ~= tonumber(value.part)
        or not firstSequence or firstSequence < 1 or firstSequence ~= math.floor(firstSequence)
        or not lastSequence or lastSequence ~= math.floor(lastSequence) or lastSequence < firstSequence - 1
        or not smbAuditValidHash(value.startPrevHash, true, SMBManagerServerAudit.HASH_ALGORITHM)
        or not smbAuditValidHash(value.lastEventHash, true, SMBManagerServerAudit.HASH_ALGORITHM)
        or lastSequence == firstSequence - 1 and value.lastEventHash ~= value.startPrevHash
        or not smbAuditValidHash(value.markerHash, false, SMBManagerServerAudit.HASH_ALGORITHM) then
        return nil, "outbox_session_envelope_invalid"
    end
    if smbAuditJson(value) ~= text then
        return nil, "outbox_session_noncanonical"
    end
    local marker = ',"markerHash":"' .. value.markerHash .. '"'
    local markerStart = string.find(text, marker, 1, true)
    if not markerStart or string.find(text, marker, markerStart + #marker, true) then
        return nil, "outbox_session_hash_member_invalid"
    end
    local unsigned = string.sub(text, 1, markerStart - 1) .. string.sub(text, markerStart + #marker)
    local expected = smbAuditStrongHash("outbox_session|" .. unsigned)
    if expected ~= value.markerHash then
        return nil, "outbox_session_hash_mismatch"
    end
    return value, nil
end

local function smbAuditReadOutboxSession(knownFiles)
    local name = "outbox-session.json"
    local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, SMBManagerServerAudit.OUTBOX_SESSION_FILE)
    if not readerOk or not reader then
        if knownFiles[name] == true then
            return nil, "outbox_session_unreadable"
        end
        return nil, nil
    end
    local lineOk, line = pcall(smbAuditReadLine, reader)
    local extraOk, extra = pcall(smbAuditReadLine, reader)
    pcall(smbAuditCloseReader, reader)
    if not lineOk or not extraOk or not line or extra then
        return nil, "outbox_session_read_invalid"
    end
    return smbAuditValidateOutboxSession(line)
end

local function smbAuditIntegrityFailure(state, reason)
    state.health = "failed"
    state.integrityFault = true
    state.hashFailures = (tonumber(state.hashFailures) or 0) + 1
    state.lastIntegrityFailure = tostring(reason or "audit_integrity_failed")
    return false
end

local function smbAuditRotate(state, item)
    local previousPart = state.filePart
    local previousBytes = state.fileBytes
    local previousName = state.fileName
    local previousDay = state.fileDay
    local previousFirst = state.fileFirstSequence
    local previousHash = state.fileStartPrevHash
    state.filePart = state.filePart + 1
    state.fileBytes = 0
    state.fileName = nil
    state.fileDay = nil
    state.fileFirstSequence = item.event.sequence
    state.fileStartPrevHash = item.event.prevHash
    local path = smbAuditFilePath(state)
    local written = smbAuditWriteOutboxSession(state, path, state.fileFirstSequence,
        state.fileStartPrevHash, state.fileFirstSequence - 1, state.fileStartPrevHash)
    if not written then
        state.filePart = previousPart
        state.fileBytes = previousBytes
        state.fileName = previousName
        state.fileDay = previousDay
        state.fileFirstSequence = previousFirst
        state.fileStartPrevHash = previousHash
        return false
    end
    return true
end

local function smbAuditWriteLine(state, item)
    if item.ledgerWritten ~= true then
        local path = smbAuditFilePath(state)
        if state.fileBytes > 0 and state.fileBytes + #item.line + 2 > SMBManagerServerAudit.MAX_FILE_BYTES then
            if not smbAuditRotate(state, item) then
                return false
            end
            path = smbAuditFilePath(state)
        end
        if not smbAuditWrite(path, item.line .. "\r\n", true) then
            return false
        end
        state.fileBytes = state.fileBytes + #item.line + 2
        item.ledgerWritten = true
        item.ledgerPath = path
    end
    if item.manifestWritten ~= true then
        if not smbAuditManifest(state, item.event, item.ledgerPath, item.deliveryMode) then
            state.health = "degraded"
            return false
        end
        item.manifestWritten = true
    end
    if item.bridgeWritten ~= true then
        if not smbAuditBridgeEvent(item.event, item.line, item.deliveryMode) then
            state.health = "degraded"
            state.bridgeHealth = "degraded"
            return false
        end
        item.bridgeWritten = true
        state.bridgeHealth = "healthy"
    end
    if item.receiptWritten ~= true then
        if not smbAuditWriteDeliveryReceipt(item.event, item.ledgerPath, item.deliveryMode) then
            state.health = "degraded"
            state.bridgeHealth = "degraded"
            return false
        end
        item.receiptWritten = true
        state.bridgeHealth = "healthy"
    end
    if item.checkpointWritten ~= true then
        local written = smbAuditWriteOutboxSession(state, item.ledgerPath,
            state.fileFirstSequence, state.fileStartPrevHash,
            item.event.sequence, item.event.eventHash)
        if not written then
            state.health = "degraded"
            return false
        end
        item.checkpointWritten = true
    end
    return true
end

local function smbAuditFlushOne(state, item)
    local ok = smbAuditWriteLine(state, item)
    if ok then
        state.consecutiveWriteFailures = 0
        return true
    end
    state.writeFailures = state.writeFailures + 1
    state.consecutiveWriteFailures = (state.consecutiveWriteFailures or 0) + 1
    state.health = "degraded"
    item.attempts = (item.attempts or 0) + 1
    if item.attempts >= 3 or state.consecutiveWriteFailures >= 3 then
        state.health = "failed"
        print("SMB Manager Server: audit write failed event=" .. tostring(item.event.action))
    end
    return false
end

function SMBManagerServerAudit.smbInitialize()
    local state = smbAuditState()
    if state.initialized then
        if state.hashAlgorithm ~= SMBManagerServerAudit.HASH_ALGORITHM then
            return smbAuditIntegrityFailure(state, "audit_hash_migration_restart_required")
        end
        if state.recoveryStatus == "failed" then
            return false
        end
        if state.sequence > 0 or #state.queue > 0 then
            return true
        end
    else
        state.initialized = true
        state.queue = state.queue or {}
        state.sequence = tonumber(state.sequence) or 0
        state.consecutiveWriteFailures = tonumber(state.consecutiveWriteFailures) or 0
        state.integrityFault = state.integrityFault == true
        state.prevHash = SMBManagerServerAudit.GENESIS
        state.hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM
        state.hashFailures = tonumber(state.hashFailures) or 0
        state.startPending = true
        local uuid = type(getRandomUUID) == "function" and getRandomUUID() or nil
        state.sessionId = smbAuditHash(tostring(uuid or smbAuditNowMs()))
        state.salt = tostring(uuid or state.sessionId)
    end
    if state.recoveryAttempted ~= true and type(SMBManagerServerAudit.smbRecoverOutbox) == "function" then
        if not SMBManagerServerAudit.smbRecoverOutbox(state) then
            return false
        end
    end
    local started = {
        sessionId = state.sessionId,
        mode = isServer and (isServer() and "server" or "unknown") or "unknown",
        build = getCore and getCore():getVersion() or "unknown",
        hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM,
        recoveryStatus = state.recoveryStatus,
        recoveryReplayed = state.recoveryReplayed,
        recoveryDuplicateWindow = state.recoveryDuplicateWindow,
        recoveryTruncated = state.recoveryTruncated == true,
        previousTailSource = "none"
    }
    local tail = type(state.previousTail) == "table" and state.previousTail or nil
    if tail then
        started.previousTailSource = tail.source
        started.previousSessionId = tail.sessionId
        started.previousLastSequence = tail.lastSequence
        started.previousLastEventHash = tail.lastEventHash
        started.previousLedgerFile = tail.ledgerFile
        started.previousMarkerHash = tail.markerHash
    end
    return SMBManagerServerAudit.smbEmit("session", "started", nil, started)
end

function SMBManagerServerAudit.smbEmit(category, action, actor, payload, options)
    local state = smbAuditState()
    if not state.initialized then
        state.initialized = true
        state.queue = state.queue or {}
        state.sequence = tonumber(state.sequence) or 0
        state.consecutiveWriteFailures = tonumber(state.consecutiveWriteFailures) or 0
        state.integrityFault = state.integrityFault == true
        state.prevHash = SMBManagerServerAudit.GENESIS
        state.hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM
        state.hashFailures = tonumber(state.hashFailures) or 0
        state.startPending = true
        local uuid = type(getRandomUUID) == "function" and getRandomUUID() or nil
        state.sessionId = state.sessionId or smbAuditHash(tostring(uuid or smbAuditNowMs()))
        state.salt = state.salt or tostring(uuid or state.sessionId)
    end
    if state.hashAlgorithm ~= SMBManagerServerAudit.HASH_ALGORITHM then
        return smbAuditIntegrityFailure(state, "audit_hash_migration_restart_required")
    end
    if state.recoveryStatus == "failed" then
        return false
    end
    if state.startPending == true
        and not (category == "session" and action == "started") then
        if not SMBManagerServerAudit.smbInitialize() then
            return false
        end
    end
    local safeOptions = type(options) == "table" and options or {}
    local safePayload = type(payload) == "table" and payload or {}
    if #state.queue >= SMBManagerServerAudit.MAX_QUEUE then
        state.health = "degraded"
        state.droppedEvents = state.droppedEvents + 1
        if not state.overflowReported then
            state.overflowReported = true
            local overflow = "{\"schema\":" .. tostring(SMBManagerServerAudit.SCHEMA) .. ",\"type\":\"queue_overflow\",\"sequence\":" .. tostring(state.sequence + 1) .. "}"
            smbAuditWrite(SMBManagerServerAudit.DIRECTORY .. "/health.json", overflow .. "\r\n", true)
        end
        return false
    end
    local actorRef, actorKind = smbAuditCanonical(actor)
    local targetRef, targetKind = smbAuditCanonical(safeOptions.target)
    if actorKind ~= "none" or targetKind ~= "none" then
        local identified = {}
        for key, value in pairs(safePayload) do
            identified[key] = value
        end
        identified.actorRefKind = actorKind ~= "none" and actorKind or nil
        identified.targetRefKind = targetKind ~= "none" and targetKind or nil
        safePayload = identified
    end
    local nextSequence = state.sequence + 1
    local event = {
        schema = SMBManagerServerAudit.SCHEMA,
        eventId = state.sessionId .. "-" .. tostring(nextSequence),
        sessionId = state.sessionId,
        sequence = nextSequence,
        timestampUtc = smbAuditNowMs(),
        serverIdHash = smbAuditPseudonym(getCore and getCore():getVersion() or "server"),
        worldIdHash = smbAuditPseudonym(type(getCurrentSaveName) == "function" and getCurrentSaveName() or "world"),
        actorIdHash = smbAuditPseudonym(actorRef),
        targetIdHash = smbAuditPseudonym(targetRef),
        category = smbAuditRedactString(category or "unknown"),
        action = smbAuditRedactString(action or "unknown"),
        source = smbAuditRedactString(safeOptions.source or "SMB_ManagerServer"),
        requestId = smbAuditRedactString(safeOptions.requestId or "unknown"),
        correlationId = smbAuditRedactString(safeOptions.correlationId or "unknown"),
        build = getCore and getCore():getVersion() or "unknown",
        modsetHash = state.modsetHash or "unavailable",
        result = smbAuditRedactString(safeOptions.result or "recorded"),
        reason = safeOptions.reason and smbAuditRedactString(safeOptions.reason) or nil,
        payload = safePayload,
        retentionClass = smbAuditRedactString(safeOptions.retentionClass or "operational_30d"),
        sensitivity = smbAuditRedactString(safeOptions.sensitivity or "internal"),
        hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM,
        prevHash = state.prevHash
    }
    local unsigned = smbAuditJson(event)
    local digest, digestReason = smbAuditStrongHash(state.prevHash .. "|" .. unsigned)
    if not digest then
        return smbAuditIntegrityFailure(state, digestReason)
    end
    event.eventHash = digest
    local line = smbAuditJson(event)
    local immutable, _, immutableReason = smbAuditJsonParseValue(line, 1, 0)
    if immutableReason or type(immutable) ~= "table" then
        return smbAuditIntegrityFailure(state, "audit_canonical_snapshot_failed_" .. tostring(immutableReason or type(immutable)))
    end
    state.sequence = nextSequence
    state.prevHash = digest
    table.insert(state.queue, {line = line, event = immutable, attempts = 0, deliveryMode = "live", ledgerWritten = false, manifestWritten = false, bridgeWritten = false, receiptWritten = false, checkpointWritten = false})
    if type(SMBManagerServerLiveFeed) == "table" and type(SMBManagerServerLiveFeed.smbOnEvent) == "function" then
        pcall(SMBManagerServerLiveFeed.smbOnEvent, immutable)
    end
    if category == "session" and action == "started" then
        state.startPending = false
    end
    return true
end

function SMBManagerServerAudit.smbFlush()
    local state = smbAuditState()
    if not state.initialized then
        return
    end
    local count = 0
    while #state.queue > 0 and count < SMBManagerServerAudit.FLUSH_PER_TICK do
        if not smbAuditFlushOne(state, state.queue[1]) then
            break
        end
        table.remove(state.queue, 1)
        count = count + 1
    end
    if #state.queue == 0 and (state.health == "degraded" or state.health == "failed") and state.consecutiveWriteFailures == 0
        and state.droppedEvents == 0 and state.bridgeHealth == "healthy" and state.integrityFault ~= true then
        state.health = "healthy"
    end
end

function SMBManagerServerAudit.smbStatus()
    local state = smbAuditState()
    return {
        schema = SMBManagerServerAudit.SCHEMA,
        health = state.health,
        sequence = state.sequence,
        queued = #state.queue,
        droppedEvents = state.droppedEvents,
        writeFailures = state.writeFailures,
        consecutiveWriteFailures = state.consecutiveWriteFailures,
        integrityFault = state.integrityFault == true,
        bridgeHealth = state.bridgeHealth,
        hashAlgorithm = SMBManagerServerAudit.HASH_ALGORITHM,
        hashFailures = tonumber(state.hashFailures) or 0,
        lastIntegrityFailure = state.lastIntegrityFailure,
        recoveryStatus = state.recoveryStatus,
        recoveryReplayed = tonumber(state.recoveryReplayed) or 0,
        recoveryDuplicateWindow = tonumber(state.recoveryDuplicateWindow) or 0,
        recoveryInvalidReceipts = tonumber(state.recoveryInvalidReceipts) or 0,
        recoveryScannedFiles = tonumber(state.recoveryScannedFiles) or 0,
        recoveryScannedBytes = tonumber(state.recoveryScannedBytes) or 0,
        recoveryTruncated = state.recoveryTruncated == true,
        recoveryFailure = state.recoveryFailure,
        sessionId = state.sessionId,
        modsetHash = state.modsetHash,
        lastExportFile = state.lastExportFile
    }
end

local function smbAuditFileList()
    local result = {}
    local ok, files = false, nil
    if SMBManagerServerStorage.smbModern() and type(smbManagerServerAuditFiles) == "function" then
        ok, files = pcall(smbManagerServerAuditFiles)
    end
    if not ok or files == nil then
        if not SMBManagerServerStorage.smbAvailable() then
            return result, "audit_file_list_unavailable"
        end
        ok, files = pcall(SMBManagerServerStorage.smbList, SMBManagerServerAudit.DIRECTORY)
    end
    if not ok or (type(files) ~= "table" and type(files) ~= "userdata") then
        return result, "audit_file_list_failed"
    end
    local count = 0
    if files.size and files.get then
        local sizeOk, size = pcall(smbAuditReadSize, files)
        if not sizeOk or not tonumber(size) or tonumber(size) < 0
                or tonumber(size) ~= math.floor(tonumber(size)) then
            return result, "audit_file_list_failed"
        end
        count = tonumber(size)
        for index = 0, count - 1 do
            local itemOk, item = pcall(smbAuditReadItem, files, index)
            if itemOk and type(item) == "string" then
                table.insert(result, item)
            else
                return result, "audit_file_list_failed"
            end
        end
    elseif type(files) == "table" then
        for index = 1, #files do
            if type(files[index]) == "string" then
                table.insert(result, files[index])
            else
                return result, "audit_file_list_failed"
            end
        end
    else
        return result, "audit_file_list_failed"
    end
    return result, nil
end

local function smbAuditIsLedgerFile(name, sessionId)
    if type(name) ~= "string" then
        return false
    end
    local version, day, session, part = smbAuditLedgerParts(name)
    if not version or not day or not session or not part then
        return false
    end
    if sessionId and session ~= tostring(sessionId) then
        return false
    end
    return true
end

local function smbAuditLedgerNameBefore(left, right)
    local leftVersion, leftDay, leftSession, leftPart = smbAuditLedgerParts(left)
    local rightVersion, rightDay, rightSession, rightPart = smbAuditLedgerParts(right)
    if leftDay and rightDay then
        if tonumber(leftDay) ~= tonumber(rightDay) then
            return tonumber(leftDay) < tonumber(rightDay)
        end
        if leftSession ~= rightSession then
            return leftSession < rightSession
        end
        if tonumber(leftPart) ~= tonumber(rightPart) then
            return tonumber(leftPart) < tonumber(rightPart)
        end
        if tonumber(leftVersion) ~= tonumber(rightVersion) then
            return tonumber(leftVersion) < tonumber(rightVersion)
        end
    end
    return tostring(left) < tostring(right)
end

local function smbAuditSortStrings(values)
    for index = 2, #values do
        local current = values[index]
        local cursor = index - 1
        while cursor >= 1 and smbAuditLedgerNameBefore(current, values[cursor]) do
            values[cursor + 1] = values[cursor]
            cursor = cursor - 1
        end
        values[cursor + 1] = current
    end
end

local function smbAuditDeliveryReceiptKey(eventId, eventHash)
    return tostring(eventId or "") .. "|" .. tostring(eventHash or "")
end

local function smbAuditValidateDeliveryReceipt(line, ledgerFile, session)
    local text = tostring(line or "")
    if text == "" or #text > SMBManagerServerAudit.MAX_STRING * 4 then
        return nil, "delivery_line_size"
    end
    local value, cursor, reason = smbAuditJsonParseValue(text, 1, 0)
    if reason or type(value) ~= "table" or smbAuditJsonSkipWhitespace(text, cursor) <= #text then
        return nil, reason or "delivery_json_shape"
    end
    local eventSession, eventSequence = string.match(tostring(value.eventId or ""), "^([%w]+)%-(%d+)$")
    if value.schema ~= SMBManagerServerAudit.DELIVERY_SCHEMA or value.type ~= "bridge_delivery"
        or value.sessionId ~= session or eventSession ~= session
        or tonumber(eventSequence) ~= tonumber(value.sequence)
        or value.ledgerFile ~= ledgerFile or not SMB_MANAGER_AUDIT_DELIVERY_MODES[value.deliveryMode]
        or not smbAuditValidHash(value.eventHash, false, SMBManagerServerAudit.HASH_ALGORITHM)
        or not smbAuditValidHash(value.receiptHash, false, SMBManagerServerAudit.HASH_ALGORITHM) then
        return nil, "delivery_envelope_invalid"
    end
    if smbAuditJson(value) ~= text then
        return nil, "delivery_noncanonical"
    end
    local marker = ',"receiptHash":"' .. value.receiptHash .. '"'
    local markerStart = string.find(text, marker, 1, true)
    if not markerStart or string.find(text, marker, markerStart + #marker, true) then
        return nil, "delivery_hash_member_invalid"
    end
    local unsigned = string.sub(text, 1, markerStart - 1) .. string.sub(text, markerStart + #marker)
    local expected = smbAuditStrongHash(value.eventHash .. "|" .. unsigned)
    if expected ~= value.receiptHash then
        return nil, "delivery_hash_mismatch"
    end
    return value, nil
end

local function smbAuditReadDeliveryReceipts(ledgerPath, budget, knownFiles)
    local delivered = {}
    local conflicts = {}
    local deliveryPath, ledgerFile, session = smbAuditDeliveryPath(ledgerPath)
    if not deliveryPath then
        return delivered, 1, "delivery_path_invalid"
    end
    if budget.files >= SMBManagerServerAudit.MAX_SCAN_FILES then
        budget.truncated = true
        return delivered, 0, "delivery_file_budget"
    end
    local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, deliveryPath)
    if not readerOk or not reader then
        local deliveryName = string.match(tostring(deliveryPath or ""), "([^/\\]+)$")
        if type(knownFiles) == "table" and knownFiles[deliveryName] == true then
            budget.truncated = true
            return delivered, 1, "delivery_file_unreadable"
        end
        return delivered, 0, nil
    end
    budget.files = budget.files + 1
    local invalid = 0
    while true do
        local lineOk, line = pcall(smbAuditReadLine, reader)
        if not lineOk then
            budget.truncated = true
            invalid = invalid + 1
            break
        end
        if not line then
            break
        end
        budget.bytes = budget.bytes + #line + 2
        if budget.bytes > SMBManagerServerAudit.MAX_SCAN_BYTES then
            budget.truncated = true
            break
        end
        local receipt = smbAuditValidateDeliveryReceipt(line, ledgerFile, session)
        if receipt then
            local key = smbAuditDeliveryReceiptKey(receipt.eventId, receipt.eventHash)
            if conflicts[key] then
                invalid = invalid + 1
            elseif delivered[key] and delivered[key] ~= receipt.receiptHash then
                delivered[key] = nil
                conflicts[key] = true
                invalid = invalid + 1
            elseif not delivered[key] then
                delivered[key] = receipt.receiptHash
            end
        else
            invalid = invalid + 1
        end
    end
    pcall(smbAuditCloseReader, reader)
    return delivered, invalid, nil
end

local function smbAuditRecoveryFail(state, budget, reason)
    state.recoveryStatus = "failed"
    state.recoveryInvalidReceipts = budget and budget.invalidReceipts or 0
    state.recoveryScannedFiles = budget and budget.files or 0
    state.recoveryScannedBytes = budget and budget.bytes or 0
    state.recoveryTruncated = budget and budget.truncated == true or false
    state.recoveryFailure = reason or "audit_recovery_failed"
    state.health = "failed"
    state.integrityFault = true
    return false
end

local function smbAuditRecoverCheckpointLedger(marker, knownFiles, budget)
    local ledgerName = marker.ledgerFile
    local ledgerPath = SMBManagerServerAudit.DIRECTORY .. "/" .. ledgerName
    if knownFiles[ledgerName] ~= true then
        if marker.lastSequence >= marker.firstSequence then
            return nil, "audit_recovery_ledger_missing"
        end
        return {}, nil
    end
    local delivered, invalid, deliveryReason = smbAuditReadDeliveryReceipts(ledgerPath, budget, knownFiles)
    budget.invalidReceipts = budget.invalidReceipts + invalid
    if deliveryReason or budget.truncated then
        return nil, deliveryReason or "audit_recovery_truncated"
    end
    if budget.files >= SMBManagerServerAudit.MAX_SCAN_FILES then
        budget.truncated = true
        return nil, "audit_recovery_file_budget"
    end
    local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, ledgerPath)
    if not readerOk or not reader then
        return nil, "audit_recovery_ledger_unreadable"
    end
    budget.files = budget.files + 1
    local expectedSequence = marker.firstSequence
    local expectedPrevHash = marker.startPrevHash
    local observedSequence = marker.firstSequence - 1
    local pending = {}
    local observedReceipts = {}
    local checkpointHash = nil
    while true do
        local lineOk, line = pcall(smbAuditReadLine, reader)
        if not lineOk then
            budget.truncated = true
            break
        end
        if not line then
            break
        end
        budget.bytes = budget.bytes + #line + 2
        if budget.bytes > SMBManagerServerAudit.MAX_SCAN_BYTES then
            budget.truncated = true
            break
        end
        local event = smbAuditValidateEventLine(line, marker.sessionId)
        if not event or event.schema ~= SMBManagerServerAudit.SCHEMA
            or event.hashAlgorithm ~= SMBManagerServerAudit.HASH_ALGORITHM
            or event.sequence ~= expectedSequence or event.prevHash ~= expectedPrevHash then
            budget.truncated = true
            break
        end
        observedSequence = event.sequence
        if event.sequence == marker.lastSequence then
            checkpointHash = event.eventHash
        end
        expectedSequence = event.sequence + 1
        expectedPrevHash = event.eventHash
        local key = smbAuditDeliveryReceiptKey(event.eventId, event.eventHash)
        observedReceipts[key] = true
        if not delivered[key] then
            budget.pending = budget.pending + 1
            if budget.pending > SMBManagerServerAudit.MAX_RECOVERY_PENDING then
                budget.truncated = true
                break
            end
            table.insert(pending, {event = event, line = line, ledgerPath = ledgerPath, isolateReceipt = invalid > 0})
        end
    end
    pcall(smbAuditCloseReader, reader)
    if budget.truncated then
        return nil, "audit_recovery_chain_invalid"
    end
    if observedSequence < marker.lastSequence
        or marker.lastSequence >= marker.firstSequence and checkpointHash ~= marker.lastEventHash then
        return nil, "audit_recovery_checkpoint_mismatch"
    end
    for key, _ in pairs(delivered) do
        if not observedReceipts[key] then
            budget.invalidReceipts = budget.invalidReceipts + 1
        end
    end
    return pending, nil
end

local function smbAuditReplayRecovery(items)
    local replayed = 0
    for index = 1, #items do
        local item = items[index]
        local isolateProjection = index == 1
        local isolateReceipt = item.isolateReceipt == true and index == 1
        if not smbAuditManifest(nil, item.event, item.ledgerPath, "replay_at_least_once", isolateProjection)
            or not smbAuditBridgeEvent(item.event, item.line, "replay_at_least_once", isolateProjection)
            or not smbAuditWriteDeliveryReceipt(item.event, item.ledgerPath, "replay_at_least_once", isolateReceipt) then
            return replayed, "audit_recovery_write_failed"
        end
        replayed = replayed + 1
    end
    return replayed, nil
end

local function smbAuditStartCurrentOutbox(state)
    state.filePart = 1
    state.fileBytes = 0
    state.fileName = nil
    state.fileDay = nil
    state.fileFirstSequence = 1
    state.fileStartPrevHash = SMBManagerServerAudit.GENESIS
    local path = smbAuditFilePath(state)
    return smbAuditWriteOutboxSession(state, path, 1,
        SMBManagerServerAudit.GENESIS, 0, SMBManagerServerAudit.GENESIS)
end

function SMBManagerServerAudit.smbRecoverOutbox(state)
    state.recoveryAttempted = true
    state.recoveryStatus = "running"
    local allNames, listReason = smbAuditFileList()
    if listReason then
        return smbAuditRecoveryFail(state, nil, listReason)
    end
    local knownFiles = {}
    local hasV2Ledger = false
    for index = 1, #allNames do
        knownFiles[allNames[index]] = true
        local version = smbAuditLedgerParts(allNames[index])
        if version == 2 then
            hasV2Ledger = true
        end
    end
    local marker, markerReason = smbAuditReadOutboxSession(knownFiles)
    if markerReason then
        return smbAuditRecoveryFail(state, nil, markerReason)
    end
    if not marker and hasV2Ledger then
        return smbAuditRecoveryFail(state, nil, "audit_recovery_checkpoint_missing")
    end
    if marker then
        for index = 1, #allNames do
            local version, _, session, part = smbAuditLedgerParts(allNames[index])
            if version == 2 and session == marker.sessionId and tonumber(part) > tonumber(marker.part) then
                return smbAuditRecoveryFail(state, nil, "audit_recovery_checkpoint_stale")
            end
        end
    end
    local budget = {files = 0, bytes = 0, pending = 0, invalidReceipts = 0, truncated = false}
    local pending = {}
    if marker then
        pending, markerReason = smbAuditRecoverCheckpointLedger(marker, knownFiles, budget)
        if not pending then
            return smbAuditRecoveryFail(state, budget, markerReason)
        end
    end
    local replayed, replayReason = smbAuditReplayRecovery(pending)
    if replayReason then
        return smbAuditRecoveryFail(state, budget, replayReason)
    end
    local checkpointOk, checkpointReason = smbAuditStartCurrentOutbox(state)
    if not checkpointOk then
        return smbAuditRecoveryFail(state, budget, checkpointReason)
    end
    state.previousTail = nil
    if marker then
        local lastPending = #pending > 0 and pending[#pending].event or nil
        state.previousTail = {
            source = lastPending and "recovered_pending" or "checkpoint",
            sessionId = marker.sessionId,
            lastSequence = lastPending and lastPending.sequence or marker.lastSequence,
            lastEventHash = lastPending and lastPending.eventHash or marker.lastEventHash,
            ledgerFile = marker.ledgerFile,
            markerHash = marker.markerHash
        }
    end
    state.recoveryReplayed = replayed
    state.recoveryDuplicateWindow = replayed
    state.recoveryInvalidReceipts = budget.invalidReceipts
    state.recoveryScannedFiles = budget.files
    state.recoveryScannedBytes = budget.bytes
    state.recoveryTruncated = false
    if budget.invalidReceipts > 0 then
        state.recoveryStatus = "recovered_with_warnings"
        state.health = "degraded"
        state.integrityFault = true
        state.recoveryFailure = "audit_recovery_receipt_invalid"
        return true
    end
    state.recoveryStatus = replayed > 0 and "recovered" or "healthy"
    state.recoveryFailure = nil
    return true
end

local function smbAuditRecordSort(records)
    for index = 2, #records do
        local current = records[index]
        local cursor = index - 1
        while cursor >= 1 and tonumber(records[cursor].sequence or 0) > tonumber(current.sequence or 0) do
            records[cursor + 1] = records[cursor]
            cursor = cursor - 1
        end
        records[cursor + 1] = current
    end
end

local function smbAuditSubjectDefinition(subjectKind, subjectRef, relation)
    local kind = tostring(subjectKind or "")
    local fields = SMB_MANAGER_AUDIT_SUBJECT_FIELDS[kind]
    local ref = tostring(subjectRef or "")
    local selectedRelation = tostring(relation or "any")
    if not fields or (selectedRelation ~= "actor" and selectedRelation ~= "target" and selectedRelation ~= "any")
        or kind == "asset" and selectedRelation == "actor" then
        return nil, "audit_subject_invalid"
    end
    local valid = false
    if type(SMBManagerServerPlayerIdentity) == "table" then
        if kind == "character" and type(SMBManagerServerPlayerIdentity.smbValidCharacterRef) == "function" then
            valid = SMBManagerServerPlayerIdentity.smbValidCharacterRef(ref) == true
        elseif kind ~= "character" and type(SMBManagerServerPlayerIdentity.smbValidRef) == "function" then
            valid = SMBManagerServerPlayerIdentity.smbValidRef(ref, fields.prefix) == true
        end
    end
    if not valid then
        return nil, "audit_subject_ref_invalid"
    end
    return {kind = kind, ref = ref, relation = selectedRelation, fields = fields}, nil
end

local function smbAuditSubjectRelation(event, subject)
    local payload = type(event) == "table" and event.payload or nil
    if type(payload) ~= "table" or type(subject) ~= "table" then
        return nil
    end
    local actorMatch = subject.fields.actor and payload[subject.fields.actor] == subject.ref or false
    local targetMatch = subject.fields.target and payload[subject.fields.target] == subject.ref or false
    if subject.relation == "actor" and not actorMatch then
        return nil
    end
    if subject.relation == "target" and not targetMatch then
        return nil
    end
    if subject.relation == "any" and not actorMatch and not targetMatch then
        return nil
    end
    if actorMatch and targetMatch then
        return "actor_target"
    end
    return actorMatch and "actor" or "target"
end

local function smbAuditProjectionScalar(value)
    local valueType = type(value)
    if valueType == "string" or valueType == "number" or valueType == "boolean" then
        return value
    end
    return nil
end

local function smbAuditCutText(value)
    local text = tostring(value or "")
    local limit = SMBManagerServerAudit.MAX_PROJECTION_TEXT
    if #text <= limit then
        return text
    end
    local cut = limit
    while cut > 0 do
        local byte = string.byte(text, cut + 1) or 0
        if byte < 128 or byte >= 192 then
            break
        end
        cut = cut - 1
    end
    return string.sub(text, 1, cut)
end

local function smbAuditProjectionBounded(value)
    local scalar = smbAuditProjectionScalar(value)
    if type(scalar) == "string" then
        return smbAuditCutText(scalar)
    end
    return scalar
end

local function smbAuditPositionText(position)
    if type(position) ~= "table" then
        return nil
    end
    local x = tonumber(position.x)
    local y = tonumber(position.y)
    local z = tonumber(position.z)
    if not x or not y or not z then
        return nil
    end
    return tostring(math.floor(x)) .. "," .. tostring(math.floor(y)) .. "," .. tostring(math.floor(z))
end

local function smbAuditItemTypeText(item)
    if type(item) == "string" or type(item) == "number" then
        return tostring(item)
    end
    return nil
end

local function smbAuditContainerText(row)
    if type(row) ~= "table" then
        return nil
    end
    local position = smbAuditPositionText(row.position)
    local text = tostring(row.containerType or "?") .. (position and ("@" .. position) or "")
    local taken = tonumber(row.takenCount)
    if taken then
        text = text .. ":" .. tostring(math.floor(taken))
    end
    return text
end

local function smbAuditNearbyText(row)
    if type(row) ~= "table" then
        return nil
    end
    local ref = row.characterRef or row.accountRef
    if type(ref) ~= "string" or ref == "" then
        return nil
    end
    local distance = tonumber(row.distance)
    return string.sub(ref, -8) .. "@" .. (distance and tostring(distance) or "?")
end

local function smbAuditFlatList(list, formatter, more, maximum)
    if type(list) ~= "table" then
        return nil
    end
    local parts = {}
    local last = #list
    if maximum and last > maximum then
        last = maximum
    end
    for index = 1, last do
        local text = formatter(list[index])
        if text ~= nil and text ~= "" then
            table.insert(parts, text)
        end
    end
    local joined = table.concat(parts, ", ")
    local extra = tonumber(more)
    if extra and extra > 0 then
        joined = (joined == "" and "" or (joined .. " ")) .. "+" .. tostring(math.floor(extra))
    end
    if joined == "" then
        return nil
    end
    return smbAuditCutText(joined)
end

local function smbAuditSubjectProjection(event, subject, relation)
    local payload = type(event.payload) == "table" and event.payload or {}
    local position = payload.position
    if type(position)~="table" and event.action=="transaction_dropOnFloor" then position=payload.squarePosition end
    if type(position) ~= "table" then position = payload.containerPosition end
    local probable = type(payload.probableCause) == "table" and payload.probableCause or {}
    local eventKind = smbAuditProjectionScalar(payload.eventKind)
    local scope = eventKind == "identity.lifecycle" and "lifecycle" or "material"
    local detail = smbAuditProjectionScalar(payload.itemType)
        or smbAuditProjectionScalar(payload.runtimeItemId)
        or smbAuditProjectionScalar(payload.actualSprite)
        or smbAuditProjectionScalar(payload.objectType)
        or smbAuditProjectionScalar(payload.vehicleScript)
        or smbAuditProjectionScalar(payload.weapon)
        or smbAuditProjectionScalar(payload.detail)
        or smbAuditFlatList(payload.itemTypes, smbAuditItemTypeText, payload.moreTypes)
        or smbAuditProjectionScalar(payload.cause)
        or smbAuditProjectionScalar(payload.rule)
        or smbAuditProjectionScalar(payload.command)
        or smbAuditProjectionScalar(payload.applianceType)
        or smbAuditProjectionScalar(payload.outcome)
        or smbAuditProjectionScalar(event.reason)
    return {
        sequence = event.sequence,
        timestampUtc = event.timestampUtc,
        category = event.category,
        action = event.action,
        result = event.result,
        reason = event.reason,
        relation = relation,
        scope = scope,
        subjectKind = subject.kind,
        subjectRef = subject.ref,
        eventKind = eventKind,
        phase = smbAuditProjectionScalar(payload.phase),
        authorityQuality = smbAuditProjectionScalar(payload.authorityQuality),
        actorAccountRef = smbAuditProjectionScalar(payload.actorAccountRef),
        actorLoginRef = smbAuditProjectionScalar(payload.actorLoginRef),
        actorCharacterRef = smbAuditProjectionScalar(payload.actorCharacterRef),
        cause = smbAuditProjectionScalar(payload.cause),
        causeQuality = smbAuditProjectionScalar(payload.causeQuality),
        attackerKind = smbAuditProjectionScalar(payload.attackerKind),
        targetAccountRef = smbAuditProjectionScalar(payload.targetAccountRef),
        targetLoginRef = smbAuditProjectionScalar(payload.targetLoginRef),
        targetCharacterRef = smbAuditProjectionScalar(payload.targetCharacterRef),
        transactionAction = smbAuditProjectionScalar(payload.transactionAction),
        correlationId = smbAuditProjectionScalar(event.correlationId),
        sourceContainerType = smbAuditProjectionScalar(payload.sourceContainerType),
        destinationContainerType = smbAuditProjectionScalar(payload.destinationContainerType),
        sourceContainerLocator = smbAuditProjectionScalar(payload.sourceContainerLocator),
        destinationContainerLocator = smbAuditProjectionScalar(payload.destinationContainerLocator),
        containerLocatorSchema = smbAuditProjectionScalar(payload.containerLocatorSchema),
        previousHours = smbAuditProjectionScalar(payload.previousHours),
        observedHours = smbAuditProjectionScalar(payload.observedHours),
        beforeValue = smbAuditProjectionScalar(payload.beforeValue),
        afterValue = smbAuditProjectionScalar(payload.afterValue),
        itemType = smbAuditProjectionScalar(payload.itemType),
        itemFullType = smbAuditProjectionScalar(payload.itemFullType),
        itemTypeQuality = smbAuditProjectionScalar(payload.itemTypeQuality),
        runtimeItemId = smbAuditProjectionScalar(payload.runtimeItemId),
        itemCountA = smbAuditProjectionScalar(payload.itemCountA),
        itemCountB = smbAuditProjectionScalar(payload.itemCountB),
        correlationQuality = smbAuditProjectionScalar(payload.correlationQuality),
        actorBinding = smbAuditProjectionScalar(payload.actorBinding),
        worldAction = smbAuditProjectionScalar(payload.worldAction),
        objectType = smbAuditProjectionScalar(payload.objectType),
        objectTypeQuality = smbAuditProjectionScalar(payload.objectTypeQuality),
        requestedSprite = smbAuditProjectionScalar(payload.requestedSprite),
        objectClass = smbAuditProjectionScalar(payload.objectClass),
        actualSprite = smbAuditProjectionScalar(payload.actualSprite),
        runtimeObjectIndex = smbAuditProjectionScalar(payload.runtimeObjectIndex),
        positionX = type(position) == "table" and smbAuditProjectionScalar(position.x) or nil,
        positionY = type(position) == "table" and smbAuditProjectionScalar(position.y) or nil,
        positionZ = type(position) == "table" and smbAuditProjectionScalar(position.z) or nil,
        positionQuality = smbAuditProjectionScalar(payload.positionQuality),
        addedCount = smbAuditProjectionScalar(payload.addedCount),
        removedCount = smbAuditProjectionScalar(payload.removedCount),
        coverage = smbAuditProjectionScalar(payload.coverage),
        vehicleAction = smbAuditProjectionScalar(payload.vehicleAction),
        vehicleScript = smbAuditProjectionScalar(payload.vehicleScript),
        assetRef = smbAuditProjectionScalar(payload.assetRef),
        assetIdentity = smbAuditProjectionScalar(payload.assetIdentity),
        seatFrom = smbAuditProjectionScalar(payload.seatFrom),
        seatTo = smbAuditProjectionScalar(payload.seatTo),
        beforeSeat = smbAuditProjectionScalar(payload.beforeSeat),
        afterSeat = smbAuditProjectionScalar(payload.afterSeat),
        targetBefore = smbAuditProjectionScalar(payload.targetBefore),
        targetAfter = smbAuditProjectionScalar(payload.targetAfter),
        weapon = smbAuditProjectionScalar(payload.weapon),
        observedDamage = smbAuditProjectionScalar(payload.observedDamage),
        sourceAuditSequence = smbAuditProjectionScalar(payload.sourceAuditSequence),
        correlationDeltaMs = smbAuditProjectionScalar(payload.correlationDeltaMs),
        outcome = smbAuditProjectionScalar(payload.outcome),
        outcomeQuality = smbAuditProjectionScalar(payload.outcomeQuality),
        fireOrigin = smbAuditProjectionScalar(payload.fireOrigin),
        objectsAtIgnition = smbAuditProjectionScalar(payload.objectsAtIgnition),
        actorAllowed = smbAuditProjectionScalar(payload.actorAllowed),
        inSafehouse = smbAuditProjectionScalar(payload.inSafehouse),
        baseKind = smbAuditProjectionBounded(payload.baseKind),
        tier = smbAuditProjectionBounded(payload.tier),
        itemCount = smbAuditProjectionScalar(payload.itemCount),
        putCount = smbAuditProjectionScalar(payload.putCount),
        takenCount = smbAuditProjectionScalar(payload.takenCount),
        rejectedCount = smbAuditProjectionScalar(payload.rejectedCount),
        transferCount = smbAuditProjectionScalar(payload.transferCount),
        itemTypesText = smbAuditFlatList(payload.itemTypes, smbAuditItemTypeText, payload.moreTypes),
        containerType = smbAuditProjectionBounded(payload.containerType),
        containerPositionText = smbAuditPositionText(payload.containerPosition),
        topContainersText = smbAuditFlatList(payload.topContainers, smbAuditContainerText),
        vehicleSqlId = smbAuditProjectionScalar(payload.vehicleSqlId),
        claimId = smbAuditProjectionBounded(payload.claimId),
        script = smbAuditProjectionBounded(payload.script),
        keyId = smbAuditProjectionScalar(payload.keyId),
        actorHasKey = smbAuditProjectionScalar(payload.actorHasKey),
        lockedBefore = smbAuditProjectionScalar(payload.lockedBefore),
        lockedAfter = smbAuditProjectionScalar(payload.lockedAfter),
        hitCount = smbAuditProjectionScalar(payload.hitCount),
        rule = smbAuditProjectionBounded(payload.rule),
        module = smbAuditProjectionBounded(payload.module),
        command = smbAuditProjectionBounded(payload.command),
        commandArgs = smbAuditProjectionBounded(payload.commandArgs),
        sinkConsumed = smbAuditProjectionScalar(payload.sinkConsumed),
        actorSource = smbAuditProjectionBounded(payload.actorSource),
        actorAttribution = smbAuditProjectionBounded(payload.actorAttribution),
        power = smbAuditProjectionBounded(payload.power),
        incidentId = smbAuditProjectionBounded(payload.incidentId),
        tilesBurned = smbAuditProjectionScalar(payload.tilesBurned),
        spreadFromOutside = smbAuditProjectionScalar(payload.spreadFromOutside),
        probableCauseKind = smbAuditProjectionBounded(probable.kind),
        probableActorAccountRef = smbAuditProjectionBounded(probable.toggledByAccountRef or probable.loadedByAccountRef),
        probableActorCharacterRef = smbAuditProjectionBounded(probable.toggledByCharacterRef or probable.loadedByCharacterRef),
        nearbyPlayersText = smbAuditFlatList(payload.nearbyPlayers, smbAuditNearbyText, nil, SMBManagerServerAudit.MAX_NEARBY_PLAYERS),
        applianceType = smbAuditProjectionBounded(payload.applianceType),
        activatedAfter = smbAuditProjectionScalar(payload.activatedAfter),
        via = smbAuditProjectionBounded(payload.via),
        identitySource = smbAuditProjectionBounded(payload.identitySource),
        detail = detail
    }
end

local function smbAuditAccountUsername(accountRef, characterRef, loginRef)
    local history = SMBManagerServerPlayerHistory
    if type(history) ~= "table" or type(history.smbAccountLabel) ~= "function" then
        return nil
    end
    local candidates = {accountRef, characterRef, loginRef}
    for index = 1, 3 do
        local ref = candidates[index]
        if type(ref) == "string" and ref ~= "" then
            local ok, label = pcall(history.smbAccountLabel, ref)
            if ok and type(label) == "string" and label ~= "" then
                return label
            end
        end
    end
    return nil
end

local function smbAuditProjectionLabels(projection)
    return smbAuditAccountUsername(projection.actorAccountRef, projection.actorCharacterRef, projection.actorLoginRef),
        smbAuditAccountUsername(projection.targetAccountRef, projection.targetCharacterRef, projection.targetLoginRef)
end

local function smbAuditLabelBytes(actorLabel, targetLabel)
    return (actorLabel and #actorLabel + 18 or 0) + (targetLabel and #targetLabel + 18 or 0)
end

local function smbAuditCursorSequence(cursor)
    if cursor == nil or cursor == "" then
        return nil
    end
    return tonumber(string.match(tostring(cursor), "^before:(%d+)$"))
end

local function smbAuditModerationProjection(event, session)
    if type(event) ~= "table" or event.category ~= "moderation"
        or type(event.payload) ~= "table" or event.payload.moderationSchema ~= 1 then
        return nil
    end
    local correlation = event.correlationId
    local action = event.action
    local phase = event.payload.phase
    if not correlation or #correlation > 96
        or string.match(correlation, "^moderation%-%x+%-[a-z]+%-%d+$") == nil
        or not SMB_MANAGER_AUDIT_MODERATION_ACTIONS[action]
        or not SMB_MANAGER_AUDIT_MODERATION_PENDING_PHASES[phase]
            and not SMB_MANAGER_AUDIT_MODERATION_TERMINAL_PHASES[phase] then
        return nil
    end
    return {
        correlation = correlation,
        action = action,
        phase = phase,
        actorAccountRef = event.payload.actorAccountRef,
        actorLoginRef = event.payload.actorLoginRef,
        actorCharacterRef = event.payload.actorCharacterRef,
        actorSlotRef = event.payload.actorSlotRef,
        actorAccountStrength = event.payload.actorAccountStrength,
        actorGeneration = tonumber(event.payload.actorGeneration),
        targetAccountRef = event.payload.targetAccountRef,
        targetLoginRef = event.payload.targetLoginRef,
        targetCharacterRef = event.payload.targetCharacterRef,
        targetSlotRef = event.payload.targetSlotRef,
        targetAccountStrength = event.payload.targetAccountStrength,
        targetGeneration = tonumber(event.payload.targetGeneration),
        authorityQuality = event.payload.authorityQuality,
        targetResolution = event.payload.targetResolution,
        targetKind = event.payload.targetKind,
        detail = event.payload.detail,
        sourceSessionId = session
    }
end

local function smbAuditModerationRecoveryFiles()
    local names = {}
    local allNames, listReason = smbAuditFileList()
    local currentSession = smbAuditState().sessionId
    for index = 1, #allNames do
        local _, _, session = smbAuditLedgerParts(allNames[index])
        if session and smbAuditIsLedgerFile(allNames[index]) and session ~= tostring(currentSession or "") then
            table.insert(names, allNames[index])
        end
    end
    smbAuditSortStrings(names)
    return names, listReason
end

function SMBManagerServerAudit.smbRecoverModerationPending()
    local names, listReason = smbAuditModerationRecoveryFiles()
    local pending = {}
    local terminal = {}
    local order = {}
    local scannedFiles = 0
    local scannedBytes = 0
    local rejectedRecords = listReason and 1 or 0
    local truncated = listReason ~= nil
    local chains = {}
    local first = math.max(1, #names - SMBManagerServerAudit.MAX_SCAN_FILES + 1)
    if first > 1 then
        truncated = true
    end
    for index = first, #names do
        if scannedBytes >= SMBManagerServerAudit.MAX_SCAN_BYTES then
            truncated = true
            break
        end
        local _, _, session = smbAuditLedgerParts(names[index])
        local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, SMBManagerServerAudit.DIRECTORY .. "/" .. names[index])
        if readerOk and reader and session then
            scannedFiles = scannedFiles + 1
            while true do
                local lineOk, line = pcall(smbAuditReadLine, reader)
                if not lineOk then
                    rejectedRecords = rejectedRecords + 1
                    truncated = true
                    break
                end
                if not line then
                    break
                end
                scannedBytes = scannedBytes + #line + 2
                if scannedBytes > SMBManagerServerAudit.MAX_SCAN_BYTES then
                    truncated = true
                    break
                end
                local event = smbAuditValidateEventLine(line, session)
                if not event then
                    rejectedRecords = rejectedRecords + 1
                else
                    local chain = chains[session]
                    if not chain and (event.sequence ~= 1 or event.prevHash ~= SMBManagerServerAudit.GENESIS) then
                        rejectedRecords = rejectedRecords + 1
                        truncated = true
                        chains[session] = {sequence = event.sequence, eventHash = event.eventHash, broken = true}
                    elseif chain and (event.sequence ~= chain.sequence + 1 or event.prevHash ~= chain.eventHash) then
                        rejectedRecords = rejectedRecords + 1
                        truncated = true
                        chains[session] = {sequence = event.sequence, eventHash = event.eventHash, broken = true}
                    else
                        chains[session] = {sequence = event.sequence, eventHash = event.eventHash, broken = chain and chain.broken == true}
                        local row = not chains[session].broken and smbAuditModerationProjection(event, session) or nil
                        if row then
                            if SMB_MANAGER_AUDIT_MODERATION_TERMINAL_PHASES[row.phase] then
                                terminal[row.correlation] = true
                                pending[row.correlation] = nil
                            elseif not terminal[row.correlation] then
                                if pending[row.correlation] == nil then
                                    table.insert(order, row.correlation)
                                end
                                pending[row.correlation] = row
                            end
                        end
                    end
                end
            end
            pcall(smbAuditCloseReader, reader)
        else
            rejectedRecords = rejectedRecords + 1
            truncated = true
        end
    end
    local rows = {}
    for index = 1, #order do
        local row = pending[order[index]]
        if row then
            if #rows >= SMBManagerServerAudit.MAX_RECOVERY_PENDING then
                table.remove(rows, 1)
                truncated = true
            end
            table.insert(rows, row)
        end
    end
    local safe = not truncated and rejectedRecords == 0
    if not safe then
        rows = {}
    end
    return {
        pending = rows,
        count = #rows,
        safe = safe,
        truncated = truncated,
        rejectedRecords = rejectedRecords,
        scannedFiles = scannedFiles,
        scannedBytes = scannedBytes
    }
end

local function smbAuditReadWindow(limit, sessionId, cursor)
    local state = smbAuditState()
    local requested = tonumber(limit) or 32
    requested = math.max(1, math.min(SMBManagerServerAudit.MAX_READ_LINES, math.floor(requested)))
    local selectedSession = sessionId or state.sessionId
    local beforeSequence = smbAuditCursorSequence(cursor)
    local names = {}
    local allNames, listReason = smbAuditFileList()
    for index = 1, #allNames do
        if smbAuditIsLedgerFile(allNames[index], selectedSession) then
            table.insert(names, allNames[index])
        end
    end
    smbAuditSortStrings(names)
    local records = {}
    local sourceFiles = {}
    local scannedBytes = 0
    local scannedFiles = 0
    local rejectedRecords = listReason and 1 or 0
    local truncated = listReason ~= nil
    for index = 1, #names do
        if scannedFiles >= SMBManagerServerAudit.MAX_SCAN_FILES or scannedBytes >= SMBManagerServerAudit.MAX_SCAN_BYTES then
            truncated = true
            break
        end
        local relativePath = SMBManagerServerAudit.DIRECTORY .. "/" .. names[index]
        local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, relativePath)
        if readerOk and reader then
            scannedFiles = scannedFiles + 1
            local fileUsed = false
            while true do
                local lineOk, line = pcall(smbAuditReadLine, reader)
                if not lineOk then
                    rejectedRecords = rejectedRecords + 1
                    truncated = true
                    break
                end
                if not line then
                    break
                end
                local bytes = #line + 2
                scannedBytes = scannedBytes + bytes
                if scannedBytes > SMBManagerServerAudit.MAX_SCAN_BYTES then
                    truncated = true
                    break
                end
                fileUsed = true
                local event = smbAuditValidateEventLine(line, selectedSession)
                if not event then
                    rejectedRecords = rejectedRecords + 1
                    truncated = true
                elseif beforeSequence == nil or event.sequence < beforeSequence then
                    table.insert(records, {
                        line = line,
                        sequence = event.sequence,
                        eventHash = event.eventHash,
                        prevHash = event.prevHash
                    })
                end
            end
            pcall(smbAuditCloseReader, reader)
            if fileUsed then
                table.insert(sourceFiles, names[index])
            end
        else
            rejectedRecords = rejectedRecords + 1
            truncated = true
        end
    end
    smbAuditRecordSort(records)
    local chainRecords = {}
    local previous = nil
    local chainBroken = false
    for index = 1, #records do
        local record = records[index]
        if chainBroken then
            rejectedRecords = rejectedRecords + 1
            truncated = true
        elseif not previous and (record.sequence ~= 1 or record.prevHash ~= SMBManagerServerAudit.GENESIS) then
            rejectedRecords = rejectedRecords + 1
            truncated = true
            chainBroken = true
        elseif previous and (record.sequence ~= previous.sequence + 1 or record.prevHash ~= previous.eventHash) then
            rejectedRecords = rejectedRecords + 1
            truncated = true
            chainBroken = true
        else
            table.insert(chainRecords, record)
            previous = record
        end
    end
    records = chainRecords
    local firstIndex = math.max(1, #records - requested + 1)
    local hasMore = firstIndex > 1
    if hasMore then
        truncated = true
    end
    local events = {}
    local bytes = 0
    local firstSequence = nil
    local lastSequence = nil
    local hashInput = ""
    for index = firstIndex, #records do
        local record = records[index]
        table.insert(events, record.line)
        bytes = bytes + #record.line + 2
        hashInput = hashInput .. record.line .. "\n"
        if not firstSequence or record.sequence < firstSequence then
            firstSequence = record.sequence
        end
        if not lastSequence or record.sequence > lastSequence then
            lastSequence = record.sequence
        end
    end
    return {
        sessionId = selectedSession,
        cursor = cursor,
        nextCursor = hasMore and ("before:" .. tostring(firstSequence)) or nil,
        hasMore = hasMore,
        events = events,
        count = #events,
        truncated = truncated,
        rejectedRecords = rejectedRecords,
        firstSequence = firstSequence,
        lastSequence = lastSequence,
        bytes = bytes,
        contentHash = smbAuditHash(hashInput),
        sourceFiles = sourceFiles,
        scannedFiles = scannedFiles,
        scannedBytes = scannedBytes
    }
end

local function smbAuditSubjectCursor(cursor)
    if cursor == nil or cursor == "" then
        return nil, nil
    end
    local timestamp, session, sequence = string.match(tostring(cursor), "^before:(%d+):([%w]+):(%d+)$")
    timestamp = tonumber(timestamp)
    sequence = tonumber(sequence)
    if not timestamp or timestamp < 0 or not session or #session > 20 or not sequence or sequence < 1 then
        return nil, "audit_subject_cursor_invalid"
    end
    return {timestampUtc = timestamp, sessionId = session, sequence = sequence}, nil
end

local function smbAuditSubjectRecordBefore(left, right)
    if left.timestampUtc ~= right.timestampUtc then
        return left.timestampUtc < right.timestampUtc
    end
    if left.sessionId ~= right.sessionId then
        return left.sessionId < right.sessionId
    end
    return left.sequence < right.sequence
end

local function smbAuditSubjectBeforeCursor(record, cursor)
    if not cursor then
        return true
    end
    return smbAuditSubjectRecordBefore(record, cursor)
end

local function smbAuditSubjectInsert(records, record, capacity)
    local cursor = #records
    while cursor >= 1 and smbAuditSubjectRecordBefore(record, records[cursor]) do
        cursor = cursor - 1
    end
    table.insert(records, cursor + 1, record)
    if #records > capacity then
        table.remove(records, 1)
    end
end

local function smbAuditPeriod(fromUtcMs, toUtcMs)
    local from = nil
    local to = nil
    if fromUtcMs ~= nil then
        from = tonumber(fromUtcMs)
        if not from or from < 0 or from ~= math.floor(from) then
            return nil, nil, "audit_period_invalid"
        end
    end
    if toUtcMs ~= nil then
        to = tonumber(toUtcMs)
        if not to or to < 0 or to ~= math.floor(to) then
            return nil, nil, "audit_period_invalid"
        end
    end
    if from and to and from > to then
        return nil, nil, "audit_period_invalid"
    end
    return from, to, nil
end

local function smbAuditReadSubjectWindow(limit, subjectKind, subjectRef, relation, cursor, fromUtcMs, toUtcMs, exportMode)
    local ceiling = exportMode == true and SMBManagerServerAudit.MAX_EXPORT_SUBJECT_EVENTS or SMBManagerServerAudit.MAX_READ_LINES
    local budget = exportMode == true and (SMBManagerServerAudit.MAX_EXPORT_FILE_BYTES - SMBManagerServerAudit.EXPORT_RESERVED_BYTES) or SMBManagerServerAudit.MAX_RESPONSE_BYTES
    local rowOverhead = exportMode == true and 1 or 0
    local requested = tonumber(limit) or 32
    requested = math.max(1, math.min(ceiling, math.floor(requested)))
    local periodFrom, periodTo, periodReason = smbAuditPeriod(fromUtcMs, toUtcMs)
    if periodReason then
        return nil, periodReason
    end
    local subject, subjectReason = smbAuditSubjectDefinition(subjectKind, subjectRef, relation)
    if not subject then
        return nil, subjectReason
    end
    local selectedCursor, cursorReason = smbAuditSubjectCursor(cursor)
    if cursorReason then
        return nil, cursorReason
    end
    local names = {}
    local allNames, listReason = smbAuditFileList()
    if listReason then
        return nil, listReason
    end
    for index = 1, #allNames do
        if smbAuditIsLedgerFile(allNames[index], nil) then
            table.insert(names, allNames[index])
        end
    end
    smbAuditSortStrings(names)
    local periodMode = periodFrom ~= nil or periodTo ~= nil
    local firstFileOfSession = {}
    if periodMode then
        for index = 1, #names do
            local _, _, nameSession = smbAuditLedgerParts(names[index])
            if nameSession and not firstFileOfSession[nameSession] then
                firstFileOfSession[nameSession] = names[index]
            end
        end
        local fromDay = periodFrom and smbAuditDay(periodFrom) - 1 or nil
        local toDay = periodTo and smbAuditDay(periodTo) + 1 or nil
        if selectedCursor then
            local cursorDay = smbAuditDay(selectedCursor.timestampUtc) + 1
            toDay = toDay and math.min(toDay, cursorDay) or cursorDay
        end
        local inPeriod = {}
        for index = 1, #names do
            local _, nameDay = smbAuditLedgerParts(names[index])
            nameDay = tonumber(nameDay)
            if nameDay and (not fromDay or nameDay >= fromDay) and (not toDay or nameDay <= toDay) then
                table.insert(inPeriod, names[index])
            end
        end
        names = inPeriod
    end
    local startIndex = math.max(1, #names - SMBManagerServerAudit.MAX_SCAN_FILES + 1)
    local records = {}
    local sourceFiles = {}
    local chainBySession = {}
    local sessions = {}
    local scannedBytes = 0
    local scannedFiles = 0
    local rejectedRecords = 0
    local scanTruncated = startIndex > 1
    for index = startIndex, #names do
        if scannedFiles >= SMBManagerServerAudit.MAX_SCAN_FILES or scannedBytes >= SMBManagerServerAudit.MAX_SCAN_BYTES then
            scanTruncated = true
            break
        end
        local _, _, fileSession = smbAuditLedgerParts(names[index])
        local relativePath = SMBManagerServerAudit.DIRECTORY .. "/" .. names[index]
        local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, relativePath)
        if not readerOk or not reader then
            rejectedRecords = rejectedRecords + 1
            scanTruncated = true
        else
            scannedFiles = scannedFiles + 1
            table.insert(sourceFiles, names[index])
            if fileSession then
                sessions[fileSession] = true
            end
            local chain = chainBySession[fileSession] or {previous = nil, broken = false, anchored = periodMode and firstFileOfSession[fileSession] ~= names[index]}
            chainBySession[fileSession] = chain
            while true do
                local lineOk, line = pcall(smbAuditReadLine, reader)
                if not lineOk then
                    rejectedRecords = rejectedRecords + 1
                    scanTruncated = true
                    chain.broken = true
                    break
                end
                if not line then
                    break
                end
                scannedBytes = scannedBytes + #line + 2
                if scannedBytes > SMBManagerServerAudit.MAX_SCAN_BYTES then
                    scanTruncated = true
                    break
                end
                local event = smbAuditValidateEventLine(line, fileSession)
                if not event or chain.broken then
                    rejectedRecords = rejectedRecords + 1
                    scanTruncated = true
                    chain.broken = true
                elseif not chain.previous and not chain.anchored and (event.sequence ~= 1 or event.prevHash ~= SMBManagerServerAudit.GENESIS) then
                    rejectedRecords = rejectedRecords + 1
                    scanTruncated = true
                    chain.broken = true
                elseif chain.previous and (event.sequence ~= chain.previous.sequence + 1 or event.prevHash ~= chain.previous.eventHash) then
                    rejectedRecords = rejectedRecords + 1
                    scanTruncated = true
                    chain.broken = true
                else
                    chain.previous = event
                    local matchedRelation = smbAuditSubjectRelation(event, subject)
                    if matchedRelation and periodFrom and event.timestampUtc < periodFrom then
                        matchedRelation = nil
                    end
                    if matchedRelation and periodTo and event.timestampUtc > periodTo then
                        matchedRelation = nil
                    end
                    local record = matchedRelation and {
                        timestampUtc = event.timestampUtc,
                        sessionId = fileSession,
                        sequence = event.sequence,
                        event = event,
                        line = line,
                        relation = matchedRelation
                    } or nil
                    if record and smbAuditSubjectBeforeCursor(record, selectedCursor) then
                        smbAuditSubjectInsert(records, record, requested + 1)
                    end
                end
            end
            pcall(smbAuditCloseReader, reader)
        end
    end
    local hasMore = #records > requested
    if hasMore then
        table.remove(records, 1)
    end
    local selected = {}
    local responseBytes = 0
    local budgetTruncated = false
    for index = #records, 1, -1 do
        local record = records[index]
        local projection = smbAuditSubjectProjection(record.event, subject, record.relation)
        projection.sessionId = record.sessionId
        projection.eventId = record.event.eventId
        projection.eventHash = record.event.eventHash
        local encoded = smbAuditJson(projection)
        local actorLabel, targetLabel = smbAuditProjectionLabels(projection)
        local labelBytes = smbAuditLabelBytes(actorLabel, targetLabel)
        if #selected > 0 and responseBytes + #encoded + labelBytes + rowOverhead > budget then
            budgetTruncated = true
            break
        end
        responseBytes = responseBytes + #encoded + labelBytes + rowOverhead
        projection.actorLabel = actorLabel
        projection.targetLabel = targetLabel
        table.insert(selected, 1, {projection = projection, encoded = encoded, record = record})
    end
    local events = {}
    local firstSequence = nil
    local lastSequence = nil
    local hashInput = ""
    for index = 1, #selected do
        local entry = selected[index]
        table.insert(events, entry.projection)
        hashInput = hashInput .. entry.encoded .. "\n"
        if not firstSequence or entry.projection.sequence < firstSequence then
            firstSequence = entry.projection.sequence
        end
        if not lastSequence or entry.projection.sequence > lastSequence then
            lastSequence = entry.projection.sequence
        end
    end
    hasMore = hasMore or budgetTruncated
    local boundaryCursor = nil
    if periodMode and not hasMore and startIndex > 1 and names[startIndex] then
        local _, firstDay = smbAuditLedgerParts(names[startIndex])
        local boundary = (tonumber(firstDay) or 0) * 86400000
        if boundary > 0 and (not selectedCursor or boundary < selectedCursor.timestampUtc) then
            hasMore = true
            boundaryCursor = "before:" .. tostring(boundary) .. ":0:1"
        end
    end
    local nextCursor = nil
    if hasMore and #selected > 0 then
        local first = selected[1].record
        nextCursor = "before:" .. tostring(first.timestampUtc) .. ":" .. tostring(first.sessionId) .. ":" .. tostring(first.sequence)
    elseif boundaryCursor then
        nextCursor = boundaryCursor
    end
    local sessionCount = 0
    for _ in pairs(sessions) do
        sessionCount = sessionCount + 1
    end
    return {
        subjectKind = subject.kind,
        subjectRef = subject.ref,
        subjectRelation = subject.relation,
        fromUtcMs = periodFrom,
        toUtcMs = periodTo,
        cursor = cursor,
        nextCursor = nextCursor,
        hasMore = hasMore,
        events = events,
        count = #events,
        truncated = scanTruncated or hasMore,
        scanTruncated = scanTruncated,
        rejectedRecords = rejectedRecords,
        firstSequence = firstSequence,
        lastSequence = lastSequence,
        contentHash = smbAuditHash(hashInput),
        sourceFiles = sourceFiles,
        scannedFiles = scannedFiles,
        scannedBytes = scannedBytes,
        scannedSessions = sessionCount,
        responseBytes = responseBytes,
        responseBudget = budget,
        budgetTruncated = budgetTruncated
    }, nil
end

local function smbAuditPad(value, width)
    local text = tostring(math.floor(tonumber(value) or 0))
    while #text < width do
        text = "0" .. text
    end
    return text
end

local function smbAuditUtcParts(ms)
    local total = math.floor((tonumber(ms) or 0) / 1000)
    local days = math.floor(total / 86400)
    local rest = total - days * 86400
    local hour = math.floor(rest / 3600)
    local minute = math.floor((rest - hour * 3600) / 60)
    local second = rest - hour * 3600 - minute * 60
    local shifted = days + 719468
    local era = math.floor(shifted / 146097)
    local dayOfEra = shifted - era * 146097
    local yearOfEra = math.floor((dayOfEra - math.floor(dayOfEra / 1460) + math.floor(dayOfEra / 36524) - math.floor(dayOfEra / 146096)) / 365)
    local year = yearOfEra + era * 400
    local dayOfYear = dayOfEra - (365 * yearOfEra + math.floor(yearOfEra / 4) - math.floor(yearOfEra / 100))
    local monthIndex = math.floor((5 * dayOfYear + 2) / 153)
    local day = dayOfYear - math.floor((153 * monthIndex + 2) / 5) + 1
    local month = monthIndex < 10 and monthIndex + 3 or monthIndex - 9
    if month <= 2 then
        year = year + 1
    end
    return year, month, day, hour, minute, second
end

local function smbAuditExportStamp(state)
    local year, month, day, hour, minute, second = smbAuditUtcParts(smbAuditNowMs())
    state.exportCounter = (tonumber(state.exportCounter) or 0) + 1
    return smbAuditPad(year, 4) .. smbAuditPad(month, 2) .. smbAuditPad(day, 2) .. smbAuditPad(hour, 2)
        .. smbAuditPad(minute, 2) .. smbAuditPad(second, 2) .. tostring(state.exportCounter)
end

local function smbAuditSessionPart(sessionId)
    local id = tostring(sessionId or "unknown")
    if #id <= 16 and string.match(id, "^%x+$") then
        return id
    end
    return smbAuditHash(id)
end

local function smbAuditTextClean(value)
    local text = smbAuditRedactString(value)
    text = string.gsub(text, "[|%c]", " ")
    return text
end

local function smbAuditHistoryLabel(ref, cache)
    if type(ref) ~= "string" or ref == "" then
        return nil
    end
    if cache[ref] ~= nil then
        return cache[ref] or nil
    end
    local label = false
    local history = SMBManagerServerPlayerHistory
    local registry = type(history) == "table" and type(history.state) == "table" and history.state or nil
    if registry and type(registry.characters) == "table" then
        local record = registry.characters[ref]
        if type(record) ~= "table" then
            local ids = type(registry.characterIds) == "table" and registry.characterIds or {}
            for index = #ids, 1, -1 do
                local candidate = registry.characters[ids[index]]
                if type(candidate) == "table" and (candidate.accountRef == ref or candidate.loginRef == ref) then
                    record = candidate
                    break
                end
            end
        end
        if type(record) == "table" and type(record.label) == "string" and record.label ~= "" then
            label = record.label
        end
    end
    cache[ref] = label
    return label or nil
end

local function smbAuditTextParty(row, keys, cache, named)
    local ref = nil
    for index = 1, #keys do
        local candidate = row[keys[index]]
        if type(candidate) == "string" and candidate ~= "" then
            ref = candidate
            break
        end
    end
    if not ref then
        return "-"
    end
    local suffix = smbAuditTextClean(string.sub(ref, -8))
    local label = named or smbAuditHistoryLabel(ref, cache)
    if label then
        return smbAuditTextClean(label) .. " [" .. suffix .. "]"
    end
    return suffix
end

local function smbAuditTextLine(row, cache)
    local year, month, day, hour, minute, second = smbAuditUtcParts(row.timestampUtc)
    local moment = smbAuditPad(year, 4) .. "-" .. smbAuditPad(month, 2) .. "-" .. smbAuditPad(day, 2) .. "T"
        .. smbAuditPad(hour, 2) .. ":" .. smbAuditPad(minute, 2) .. ":" .. smbAuditPad(second, 2) .. "Z"
    local position = "-"
    if row.positionX ~= nil and row.positionY ~= nil and row.positionZ ~= nil then
        position = tostring(row.positionX) .. "," .. tostring(row.positionY) .. "," .. tostring(row.positionZ)
    end
    local parts = {
        moment,
        smbAuditTextClean(tostring(row.category) .. "/" .. tostring(row.action)),
        "actor=" .. smbAuditTextParty(row, {"actorCharacterRef", "actorAccountRef", "actorLoginRef"}, cache, row.actorLabel),
        "target=" .. smbAuditTextParty(row, {"targetCharacterRef", "targetAccountRef", "targetLoginRef", "assetRef"}, cache, row.targetLabel),
        "pos=" .. smbAuditTextClean(position),
        smbAuditTextClean(row.result or "-"),
        smbAuditTextClean(row.detail or row.reason or "-")
    }
    local extras = {{"items", row.itemTypesText}, {"cause", row.cause}, {"rule", row.rule}, {"command", row.command}, {"args", row.commandArgs}}
    for index = 1, #extras do
        if extras[index][2] ~= nil and tostring(extras[index][2]) ~= "" then
            table.insert(parts, extras[index][1] .. "=" .. smbAuditTextClean(extras[index][2]))
        end
    end
    if row.actorAllowed == false then
        table.insert(parts, "outsider=true")
    end
    return table.concat(parts, " | ")
end

local function smbAuditWriteCompanion(path, text)
    if smbAuditWriteFresh(path, text, true) then
        return true
    end
    if not SMBManagerServerStorage.smbAvailable() then
        return false
    end
    local opened, writer = pcall(SMBManagerServerStorage.smbWriter, path, false)
    if not opened or not writer then
        return false
    end
    local wrote = pcall(writer.write, writer, text)
    pcall(writer.close, writer)
    return wrote
end

local function smbAuditExportText(base, window)
    local rows = window.events or {}
    if #rows == 0 then
        return nil
    end
    local cache = {}
    local lines = {}
    for index = 1, #rows do
        table.insert(lines, smbAuditTextLine(rows[index], cache))
    end
    local path = base .. ".txt"
    if smbAuditWriteCompanion(path, table.concat(lines, "\r\n") .. "\r\n") then
        return path
    end
    return nil
end

local function smbAuditExportSubjectWindow(window)
    local state = smbAuditState()
    if type(window) ~= "table" or type(window.subjectRef) ~= "string" then
        return nil, "audit_subject_window_unavailable"
    end
    local stamp = smbAuditExportStamp(state)
    local subjectHash = smbAuditHash(window.subjectRef) .. smbAuditSessionPart(state.sessionId)
    local first = tostring(window.firstSequence or 0)
    local last = tostring(window.lastSequence or 0)
    local base = SMBManagerServerAudit.EXPORT_DIRECTORY .. "/subject-" .. tostring(window.subjectKind) .. "-" .. subjectHash .. "-" .. first .. "-" .. last .. "-" .. stamp
    local path = base .. ".json"
    local metadata = {
        schema = SMBManagerServerAudit.SCHEMA,
        type = "audit_subject_export",
        subjectKind = window.subjectKind,
        subjectRef = window.subjectRef,
        subjectRelation = window.subjectRelation,
        sessionId = state.sessionId,
        exportedAtUtcMs = smbAuditNowMs(),
        fromUtcMs = window.fromUtcMs,
        toUtcMs = window.toUtcMs,
        cursor = window.cursor,
        nextCursor = window.nextCursor,
        hasMore = window.hasMore == true,
        count = window.count,
        truncated = window.truncated == true,
        scanTruncated = window.scanTruncated == true,
        firstSequence = window.firstSequence,
        lastSequence = window.lastSequence,
        contentHash = window.contentHash,
        rejectedRecords = window.rejectedRecords,
        scannedFiles = window.scannedFiles,
        scannedBytes = window.scannedBytes,
        scannedSessions = window.scannedSessions,
        hashAlgorithm = SMBManagerServerAudit.CONTENT_HASH_ALGORITHM,
        retentionClass = "operational_30d"
    }
    local prefix = smbAuditJson(metadata)
    prefix = string.sub(prefix, 1, #prefix - 1) .. ",\"events\":["
    local encoded = {}
    for index = 1, #(window.events or {}) do
        local exported = window.events[index]
        local keptActor = exported.actorLabel
        local keptTarget = exported.targetLabel
        exported.actorLabel = nil
        exported.targetLabel = nil
        table.insert(encoded, smbAuditJson(exported))
        exported.actorLabel = keptActor
        exported.targetLabel = keptTarget
    end
    local text = prefix .. table.concat(encoded, ",") .. "]}\r\n"
    if #text > SMBManagerServerAudit.MAX_EXPORT_FILE_BYTES then
        return nil, "audit_subject_export_too_large"
    end
    if not smbAuditWriteFresh(path, text, true) then
        return nil, "audit_subject_export_write_failed"
    end
    state.lastExportFile = path
    local textOk, textPath = pcall(smbAuditExportText, base, window)
    window.exportTextFile = textOk and textPath or nil
    return path, nil
end

local function smbAuditExportWindow(window)
    local state = smbAuditState()
    if type(window) ~= "table" then
        return nil, "audit_window_unavailable"
    end
    local stamp = smbAuditExportStamp(state)
    local first = tostring(window.firstSequence or 0)
    local last = tostring(window.lastSequence or 0)
    local windowSession = tostring(window.sessionId or state.sessionId or "unknown")
    local currentSession = tostring(state.sessionId or "unknown")
    local sessionName = windowSession == currentSession and windowSession or (windowSession .. currentSession)
    local path = SMBManagerServerAudit.EXPORT_DIRECTORY .. "/export-session" .. sessionName .. "-" .. first .. "-" .. last .. "-" .. stamp .. ".json"
    local metadata = {
        schema = SMBManagerServerAudit.SCHEMA,
        type = "audit_export",
        sessionId = window.sessionId,
        cursor = window.cursor,
        nextCursor = window.nextCursor,
        hasMore = window.hasMore == true,
        count = window.count,
        truncated = window.truncated == true,
        firstSequence = window.firstSequence,
        lastSequence = window.lastSequence,
        bytes = window.bytes,
        contentHash = window.contentHash,
        rejectedRecords = window.rejectedRecords,
        hashAlgorithm = SMBManagerServerAudit.CONTENT_HASH_ALGORITHM,
        retentionClass = "operational_30d"
    }
    local prefix = smbAuditJson(metadata)
    prefix = string.sub(prefix, 1, #prefix - 1) .. ",\"events\":["
    local text = prefix .. table.concat(window.events or {}, ",") .. "]}\r\n"
    if #text > SMBManagerServerAudit.MAX_FILE_BYTES then
        return nil, "audit_export_too_large"
    end
    if not smbAuditWriteFresh(path, text, true) then
        return nil, "audit_export_write_failed"
    end
    state.lastExportFile = path
    return path, nil
end

local function smbAuditRetentionDryRun()
    local nowDay = smbAuditDay(smbAuditNowMs())
    local cutoff = nowDay - SMBManagerServerAudit.RETENTION_DAYS
    local candidates = {}
    local estimatedBytes = 0
    local names = smbAuditFileList()
    smbAuditSortStrings(names)
    for index = 1, #names do
        local _, day, session, part = smbAuditLedgerParts(names[index])
        day = tonumber(day)
        if day and day < cutoff then
            local bytes = 0
            local readerOk, reader = pcall(SMBManagerServerStorage.smbReader, SMBManagerServerAudit.DIRECTORY .. "/" .. names[index])
            if readerOk and reader then
                while true do
                    local lineOk, line = pcall(smbAuditReadLine, reader)
                    if not lineOk or not line then
                        break
                    end
                    bytes = bytes + #line + 2
                    if bytes > SMBManagerServerAudit.MAX_FILE_BYTES then
                        bytes = SMBManagerServerAudit.MAX_FILE_BYTES
                        break
                    end
                end
                pcall(smbAuditCloseReader, reader)
            end
            estimatedBytes = estimatedBytes + bytes
            table.insert(candidates, {file = names[index], day = day, session = session, part = tonumber(part), bytes = bytes})
        end
    end
    return {
        dryRun = true,
        retentionDays = SMBManagerServerAudit.RETENTION_DAYS,
        cutoffDay = cutoff,
        candidates = candidates,
        candidateCount = #candidates,
        estimatedBytes = estimatedBytes,
        deleted = false
    }
end

function SMBManagerServerAudit.smbReadWindow(limit, sessionId, cursor)
    local selectedSession = sessionId
    if selectedSession == nil or selectedSession == "" then
        selectedSession = smbAuditState().sessionId
    end
    return smbAuditReadWindow(limit, selectedSession, cursor)
end

function SMBManagerServerAudit.smbExportWindow(limit, sessionId, cursor)
    local window = SMBManagerServerAudit.smbReadWindow(limit, sessionId, cursor)
    local path, reason = smbAuditExportWindow(window)
    if not path then
        return nil, reason, window
    end
    return path, nil, window
end

function SMBManagerServerAudit.smbReadSubjectWindow(limit, subjectKind, subjectRef, relation, cursor, fromUtcMs, toUtcMs)
    return smbAuditReadSubjectWindow(limit, subjectKind, subjectRef, relation, cursor, fromUtcMs, toUtcMs, false)
end

function SMBManagerServerAudit.smbExportSubjectWindow(limit, subjectKind, subjectRef, relation, cursor, fromUtcMs, toUtcMs)
    local window, readReason = smbAuditReadSubjectWindow(limit, subjectKind, subjectRef, relation, cursor, fromUtcMs, toUtcMs, true)
    if not window then
        return nil, readReason, nil
    end
    local path, exportReason = smbAuditExportSubjectWindow(window)
    if not path then
        return nil, exportReason, window
    end
    return path, nil, window
end

function SMBManagerServerAudit.smbProjectEvent(event)
    if type(event) ~= "table" then
        return nil, 0
    end
    local projection = smbAuditSubjectProjection(event, {kind = "live", ref = ""}, nil)
    projection.subjectKind = nil
    projection.subjectRef = nil
    projection.eventId = event.eventId
    local bytes = #smbAuditJson(projection)
    projection.actorLabel, projection.targetLabel = smbAuditProjectionLabels(projection)
    return projection, bytes + smbAuditLabelBytes(projection.actorLabel, projection.targetLabel)
end

function SMBManagerServerAudit.smbRetentionDryRun()
    return smbAuditRetentionDryRun()
end

function SMBManagerServerAudit.smbTick()
    local state = smbAuditState()
    state.lastFlushTick = (state.lastFlushTick or 0) + 1
    if state.sequence == 0 and #state.queue == 0 then
        SMBManagerServerAudit.smbInitialize()
    end
    SMBManagerServerAudit.smbFlush()
end

if type(isServer) == "function" and isServer() then
    SMBManagerServerAudit.smbInitialize()
if Events and Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add then
        Events.OnTickEvenPaused.Add(SMBManagerServerAudit.smbTick)
    end
end
