--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerPlayerHistory = SMBManagerServerPlayerHistory or {} -- Server-only player and character history.
SMBManagerServerPlayerHistory.SCHEMA = 1 -- Registry and timeline schema.
SMBManagerServerPlayerHistory.BASE_DIRECTORY = "SMB_ManagerServer/PlayerHistory" -- Private server storage root.
SMBManagerServerPlayerHistory.BINDING_TABLE = "SMB_ManagerServer_PlayerHistoryBinding" -- Per-save vanilla GlobalModData binding.
SMBManagerServerPlayerHistory.DIRECTORY = SMBManagerServerPlayerHistory.BASE_DIRECTORY -- Resolved private world storage.
SMBManagerServerPlayerHistory.SALT_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/identity-salt.txt" -- Persistent server-only identity salt.
SMBManagerServerPlayerHistory.SNAPSHOT_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/registry.txt" -- Durable character snapshot.
SMBManagerServerPlayerHistory.BACKUP_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/registry-backup.txt" -- Last validated snapshot backup.
SMBManagerServerPlayerHistory.JOURNAL_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/registry-journal.txt" -- Bounded recovery journal.
SMBManagerServerPlayerHistory.TIMELINE_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/timeline.txt" -- Append-only material lifecycle timeline.
SMBManagerServerPlayerHistory.EXPORT_DIRECTORY = SMBManagerServerPlayerHistory.DIRECTORY .. "/exports" -- Fresh per-character export directory.
SMBManagerServerPlayerHistory.ACCOUNT_LABELS_FILE = SMBManagerServerPlayerHistory.DIRECTORY .. "/account-labels.txt" -- Staff-only account username labels.
SMBManagerServerPlayerHistory.MAX_LABEL_BYTES = 64 -- Maximum stored username bytes.
SMBManagerServerPlayerHistory.MAX_CHARACTERS = 16384 -- Maximum registry records.
SMBManagerServerPlayerHistory.MAX_JOURNAL_LINES = 8192 -- Maximum journal replay input.
SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS = 16384 -- Maximum live timeline window.
SMBManagerServerPlayerHistory.MAX_LINE_BYTES = 4096 -- Maximum persisted line length.
SMBManagerServerPlayerHistory.MAX_EXPORT_EVENTS = 2048 -- Maximum events in one character export.
SMBManagerServerPlayerHistory.MAX_EXPORT_BYTES = 2097152 -- Maximum bytes in one character export.
SMBManagerServerPlayerHistory.RECONCILE_INTERVAL = 30 -- Ticks between bounded online reconciliation.
SMBManagerServerPlayerHistory.MISSING_SWEEPS = 2 -- Missing sweeps before material leave.
SMBManagerServerPlayerHistory.GENESIS = "GENESIS" -- Timeline chain origin.
SMBManagerServerPlayerHistory.worldInitObserved = SMBManagerServerPlayerHistory.worldInitObserved or false -- GlobalModData lifecycle observation.
SMBManagerServerPlayerHistory.worldIsNewGame = SMBManagerServerPlayerHistory.worldIsNewGame or false -- Current save creation state.
SMBManagerServerPlayerHistory.state = SMBManagerServerPlayerHistory.state or {loaded = false, healthy = false, revision = 0, sequence = 0, prevHash = "GENESIS", characters = {}, characterIds = {}, slotActive = {}, online = {}, timeline = {}, journalReplay = {}, journalRecovered = false, storageResolved = false, serverScopeRef = nil, worldInstanceId = nil, worldInstanceRef = nil, loadError = nil, warning = nil, salt = nil, ticks = 0} -- In-memory registry state.

local SMB_PLAYER_HISTORY_ACTIONS = {character_first_seen = true, character_joined = true, character_reconnected = true, character_left = true, character_died = true, character_replaced = true, identity_rejected = true, account_identity_promoted = true} -- Allowed material lifecycle actions.
local SMB_PLAYER_HISTORY_EXPORT_REASONS = {new_life = true, disconnect = true, reconciled = true, marker_missing = true, marker_repaired = true, marker_missing_repaired = true, marker_unknown = true, marker_unknown_repaired = true, marker_invalid = true, marker_invalid_repaired = true, marker_inactive = true, marker_inactive_repaired = true, marker_identity_mismatch = true, marker_identity_mismatch_repaired = true, marker_already_online = true, login_fallback_to_steam = true} -- Safe lifecycle reasons allowed in exports.

require "SMB_ManagerServer/SMB_ManagerServerPlayerIdentity"

local function smbPlayerHistoryHex(value)
    local text = tostring(value or "")
    local output = {}
    for index = 1, #text do
        table.insert(output, string.format("%02x", string.byte(text, index)))
    end
    return table.concat(output)
end

local function smbPlayerHistoryUnhex(value)
    if type(value) ~= "string" or #value % 2 ~= 0 or string.match(value, "^[0-9a-f]*$") == nil then
        return nil
    end
    local output = {}
    for index = 1, #value, 2 do
        table.insert(output, string.char(tonumber(string.sub(value, index, index + 1), 16)))
    end
    return table.concat(output)
end

local function smbPlayerHistoryHash(value)
    return SMBManagerServerPlayerIdentity.smbDigest(value)
end

local function smbPlayerHistoryNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value and value == value and value >= 0 then
            return math.floor(value)
        end
    end
    return 0
end

local function smbPlayerHistoryIndexAdd(index, value)
    if type(index) ~= "table" or type(value) ~= "string" or value == "" then
        return
    end
    for _, current in ipairs(index) do
        if current == value then
            return
        end
    end
    table.insert(index, value)
end

local function smbPlayerHistorySort(values, selector, descending)
    for index = 2, #values do
        local current = values[index]
        local currentValue = selector and selector(current) or current
        local cursor = index - 1
        while cursor >= 1 do
            local cursorValue = selector and selector(values[cursor]) or values[cursor]
            local left = type(cursorValue) == "number" and cursorValue or tostring(cursorValue)
            local right = type(currentValue) == "number" and currentValue or tostring(currentValue)
            local move = descending == true and left < right or descending ~= true and left > right
            if not move then
                break
            end
            values[cursor + 1] = values[cursor]
            cursor = cursor - 1
        end
        values[cursor + 1] = current
    end
end

local function smbPlayerHistoryRevisionSelector(value)
    return tonumber(value and value.revision) or 0
end

local SMB_PLAYER_HISTORY_MIGRATION_DIRECTORY = "SMB_ManagerServer/migracao-4223/" -- Markers and guards of the Build 42.23 storage migration.
local SMB_PLAYER_HISTORY_MIGRATION_CHECKED = {} -- Files already checked in this session.
local SMB_PLAYER_HISTORY_MIGRATION_SET = {["identity-salt.txt"] = false, ["registry.txt"] = false, ["registry-backup.txt"] = false, ["registry-journal.txt"] = false, ["timeline.txt"] = true, ["account-labels.txt"] = false} -- History files moved to mod storage; true joins old then new (only the timeline is appended across sessions).

local function smbPlayerHistoryMigrationRead(path)
    local opened, reader = pcall(getFileReader, path, false)
    if not opened then
        return nil, true
    end
    if not reader then
        return nil, false
    end
    local lines = {}
    while true do
        local lineOk, line = pcall(reader.readLine, reader)
        if not lineOk then
            pcall(reader.close, reader)
            return nil, true
        end
        if not line then
            break
        end
        lines[#lines + 1] = line
    end
    pcall(reader.close, reader)
    return lines, false
end

local function smbPlayerHistoryMigrationText(lines, format)
    if format == "lf" then
        return table.concat(lines, "\n")
    end
    local parts = {}
    for index = 1, #lines do
        parts[#parts + 1] = lines[index] .. "\r\n"
    end
    return table.concat(parts)
end

local function smbPlayerHistoryMigrationWrite(path, text)
    local opened, writer = pcall(getFileWriter, path, true, false)
    if not opened or not writer then
        return false
    end
    local written, result = pcall(writer.write, writer, text)
    pcall(writer.close, writer)
    return written and result ~= false
end

function SMBManagerServerPlayerHistory.smbMigrate4223(path, joins, format)
    if type(path) ~= "string" or SMB_PLAYER_HISTORY_MIGRATION_CHECKED[path] then
        return nil
    end
    SMB_PLAYER_HISTORY_MIGRATION_CHECKED[path] = true
    if type(getModStorage) ~= "function" then
        return nil
    end
    local reached, store = pcall(getModStorage)
    if not reached or not store then
        return nil
    end
    local base = SMB_PLAYER_HISTORY_MIGRATION_DIRECTORY .. SMBManagerServerPlayerIdentity.smbDigest(path) .. "-" .. string.gsub(string.match(path, "([^/]+)$") or "x", "[^%w%.%-]", "_")
    local marker = base .. ".feito.txt"
    local guard = base .. ".guarda.txt"
    local checked, done = pcall(cacheFileExists, marker)
    if not checked then
        return nil
    end
    if done == true then
        pcall(store.delete, store, guard)
        return nil
    end
    local current, failed = smbPlayerHistoryMigrationRead(guard)
    if failed then
        return nil
    end
    if not current then
        current, failed = smbPlayerHistoryMigrationRead(path)
        if failed then
            return nil
        end
        current = current or {}
    end
    local currentText = smbPlayerHistoryMigrationText(current, format)
    if not smbPlayerHistoryMigrationWrite(guard, currentText) then
        return nil
    end
    local deleted, existedNew = pcall(store.delete, store, path)
    if not deleted then
        return nil
    end
    local old
    old, failed = smbPlayerHistoryMigrationRead(path)
    if failed then
        if existedNew == true then
            smbPlayerHistoryMigrationWrite(path, currentText)
        end
        return nil
    end
    old = old or {}
    local oldText = smbPlayerHistoryMigrationText(old, format)
    local finalText = currentText
    local finalCount = #current
    if joins and string.sub(currentText, 1, #oldText) ~= oldText then
        finalText = oldText .. currentText
        finalCount = #old + #current
    end
    if finalText ~= "" and not smbPlayerHistoryMigrationWrite(path, finalText) then
        smbPlayerHistoryMigrationWrite(path, currentText)
        return nil
    end
    smbPlayerHistoryMigrationWrite(marker, tostring(#old) .. " " .. tostring(#current) .. " " .. tostring(finalCount) .. "\r\n")
    pcall(store.delete, store, guard)
    if #old > 0 or #current > 0 then
        print("SMB Manager Server: storage moved to Build 42.23 file=" .. base .. " old=" .. tostring(#old)
            .. " new=" .. tostring(existedNew == true and #current or 0) .. " final=" .. tostring(finalCount) .. ".")
    end
    return existedNew == true
end

local function smbPlayerHistoryMigrateFor(path)
    if type(path) ~= "string" then
        return nil
    end
    if string.find(path, "/bindings/", 1, true) then
        return SMBManagerServerPlayerHistory.smbMigrate4223(path, false, "crlf")
    end
    local joins = SMB_PLAYER_HISTORY_MIGRATION_SET[string.match(path, "([^/]+)$") or ""]
    if joins == nil then
        return nil
    end
    return SMBManagerServerPlayerHistory.smbMigrate4223(path, joins, "crlf")
end

local function smbPlayerHistoryReadLines(path, maximumLines, maximumBytes)
    local lines = {}
    if type(getFileReader) ~= "function" then
        return lines, false, "reader_unavailable"
    end
    smbPlayerHistoryMigrateFor(path)
    local ok, reader = pcall(getFileReader, path, false)
    if not ok or not reader then
        return lines, false, nil
    end
    local totalBytes = 0
    local overflow = false
    while true do
        if maximumLines and #lines >= maximumLines then
            overflow = true
            break
        end
        local lineOk, line = pcall(reader.readLine, reader)
        if not lineOk or not line then
            break
        end
        totalBytes = totalBytes + #line
        if maximumBytes and totalBytes > maximumBytes then
            overflow = true
            break
        end
        table.insert(lines, line)
    end
    pcall(reader.close, reader)
    return lines, overflow, nil
end

local function smbPlayerHistoryWriteLines(path, lines, append)
    if type(getFileWriter) ~= "function" or type(lines) ~= "table" then
        return false
    end
    smbPlayerHistoryMigrateFor(path)
    local ok, writer = pcall(getFileWriter, path, true, append == true)
    if not ok or not writer then
        return false
    end
    local written = true
    for _, line in ipairs(lines) do
        if type(line) ~= "string" or #line > SMBManagerServerPlayerHistory.MAX_LINE_BYTES then
            written = false
            break
        end
        local callOk, result = pcall(writer.write, writer, line .. "\r\n")
        if not callOk or result == false then
            written = false
            break
        end
    end
    pcall(writer.close, writer)
    return written
end

local function smbPlayerHistoryFileHasData(path)
    local lines, _, readError = smbPlayerHistoryReadLines(path, 2, SMBManagerServerPlayerHistory.MAX_LINE_BYTES * 2)
    if readError then
        return nil
    end
    return #lines > 0
end

local function smbPlayerHistoryFileExists(path)
    if type(getFileReader) ~= "function" then
        return nil
    end
    smbPlayerHistoryMigrateFor(path)
    local ok, reader = pcall(getFileReader, path, false)
    if not ok then
        return nil
    end
    if not reader then
        return false
    end
    pcall(reader.close, reader)
    return true
end

local function smbPlayerHistorySetStorageDirectory(state, directory, serverScopeRef, worldInstanceId, worldInstanceRef)
    SMBManagerServerPlayerHistory.DIRECTORY = directory
    SMBManagerServerPlayerHistory.SALT_FILE = directory .. "/identity-salt.txt"
    SMBManagerServerPlayerHistory.SNAPSHOT_FILE = directory .. "/registry.txt"
    SMBManagerServerPlayerHistory.BACKUP_FILE = directory .. "/registry-backup.txt"
    SMBManagerServerPlayerHistory.JOURNAL_FILE = directory .. "/registry-journal.txt"
    SMBManagerServerPlayerHistory.TIMELINE_FILE = directory .. "/timeline.txt"
    SMBManagerServerPlayerHistory.EXPORT_DIRECTORY = directory .. "/exports"
    SMBManagerServerPlayerHistory.ACCOUNT_LABELS_FILE = directory .. "/account-labels.txt"
    state.storageResolved = true
    state.serverScopeRef = serverScopeRef
    state.worldInstanceId = worldInstanceId
    state.worldInstanceRef = worldInstanceRef
end

local function smbPlayerHistoryReadServerName()
    return getServerName()
end

local function smbPlayerHistoryReadBindingTable()
    return ModData.getOrCreate(SMBManagerServerPlayerHistory.BINDING_TABLE)
end

local function smbPlayerHistoryReadBindingFile(path, serverScopeRef)
    local lines, overflow, readError = smbPlayerHistoryReadLines(path, 2, SMBManagerServerPlayerIdentity.MAX_SOURCE * 4)
    if readError then
        return nil, readError
    end
    if overflow or #lines > 1 then
        return nil, "world_binding_invalid"
    end
    if #lines == 0 then
        return nil, nil
    end
    local schema, storedServer, instanceHex, checksum = string.match(lines[1], "^schema=(%d+)|server=([%w_]+)|instance=([0-9a-f]+)|checksum=([0-9A-F]+)$")
    local instanceId = smbPlayerHistoryUnhex(instanceHex)
    if tonumber(schema) ~= SMBManagerServerPlayerHistory.SCHEMA
        or storedServer ~= serverScopeRef
        or not SMBManagerServerPlayerIdentity.smbValidSalt(instanceId)
        or checksum ~= smbPlayerHistoryHash(serverScopeRef .. "|" .. instanceId) then
        return nil, "world_binding_integrity_failed"
    end
    return instanceId, nil
end

local function smbPlayerHistoryWriteBindingFile(path, serverScopeRef, worldInstanceId)
    local line = "schema=" .. tostring(SMBManagerServerPlayerHistory.SCHEMA)
        .. "|server=" .. serverScopeRef
        .. "|instance=" .. smbPlayerHistoryHex(worldInstanceId)
        .. "|checksum=" .. smbPlayerHistoryHash(serverScopeRef .. "|" .. worldInstanceId)
    return smbPlayerHistoryWriteLines(path, {line}, false)
end

function SMBManagerServerPlayerHistory.smbResolveStorage()
    local state = SMBManagerServerPlayerHistory.state
    if state.storageResolved == true then
        return true, nil
    end
    if type(getServerName) ~= "function" or not ModData or not ModData.getOrCreate then
        smbPlayerHistorySetStorageDirectory(state, SMBManagerServerPlayerHistory.BASE_DIRECTORY, nil, nil, nil)
        return true, nil
    end
    local serverOk, serverName = pcall(smbPlayerHistoryReadServerName)
    if not serverOk or type(serverName) ~= "string" or serverName == "" or #serverName > SMBManagerServerPlayerIdentity.MAX_SOURCE then
        return false, "server_scope_unavailable"
    end
    local serverScopeRef = "server_" .. smbPlayerHistoryHash("server|" .. serverName)
    local bindingPath = SMBManagerServerPlayerHistory.BASE_DIRECTORY .. "/bindings/" .. serverScopeRef .. ".txt"
    local tableOk, bindingTable = pcall(smbPlayerHistoryReadBindingTable)
    if not tableOk or not bindingTable then
        return false, "world_binding_table_unavailable"
    end
    local tableInstance = type(bindingTable.instanceId) == "string" and bindingTable.instanceId or nil
    local tableValid = SMBManagerServerPlayerIdentity.smbValidSalt(tableInstance)
        and bindingTable.schema == SMBManagerServerPlayerHistory.SCHEMA
        and bindingTable.serverScopeRef == serverScopeRef
    local fileInstance, fileReason = smbPlayerHistoryReadBindingFile(bindingPath, serverScopeRef)
    if fileReason and not tableValid and SMBManagerServerPlayerHistory.worldIsNewGame ~= true then
        return false, fileReason
    end
    if SMBManagerServerPlayerHistory.worldInitObserved ~= true and not tableValid then
        return false, "world_binding_lifecycle_unobserved"
    end
    local worldInstanceId = nil
    if SMBManagerServerPlayerHistory.worldIsNewGame == true then
        worldInstanceId = tableValid and tableInstance or nil
    else
        worldInstanceId = tableValid and tableInstance or fileInstance
    end
    if not worldInstanceId then
        if type(getRandomUUID) ~= "function" then
            return false, "world_binding_generator_unavailable"
        end
        local uuidOk, uuid = pcall(getRandomUUID)
        if not uuidOk or not SMBManagerServerPlayerIdentity.smbValidSalt(uuid) then
            return false, "world_binding_generator_invalid"
        end
        worldInstanceId = uuid
    end
    bindingTable.schema = SMBManagerServerPlayerHistory.SCHEMA
    bindingTable.serverScopeRef = serverScopeRef
    bindingTable.instanceId = worldInstanceId
    if not smbPlayerHistoryWriteBindingFile(bindingPath, serverScopeRef, worldInstanceId) then
        return false, "world_binding_write_failed"
    end
    local worldInstanceRef = "world_" .. smbPlayerHistoryHash("world-instance|" .. worldInstanceId)
    local directory = SMBManagerServerPlayerHistory.BASE_DIRECTORY .. "/" .. serverScopeRef .. "/" .. worldInstanceRef
    smbPlayerHistorySetStorageDirectory(state, directory, serverScopeRef, worldInstanceId, worldInstanceRef)
    return true, nil
end

local function smbPlayerHistoryRecordLine(record)
    return table.concat({
        "character",
        smbPlayerHistoryHex(record.characterRef),
        smbPlayerHistoryHex(record.accountRef),
        smbPlayerHistoryHex(record.loginRef),
        smbPlayerHistoryHex(record.worldRef),
        smbPlayerHistoryHex(record.slotRef),
        smbPlayerHistoryHex(record.label),
        smbPlayerHistoryHex(record.accountStrength),
        tostring(record.slot),
        tostring(record.generation),
        tostring(record.status),
        tostring(record.firstSeenMs),
        tostring(record.lastSeenMs),
        tostring(record.lastSequence),
        tostring(record.sessions)
    }, "|")
end

local function smbPlayerHistoryParseRecord(line)
    local fields = {}
    for value in string.gmatch(tostring(line or "") .. "|", "([^|]*)|") do
        table.insert(fields, value)
    end
    if #fields ~= 15 or fields[1] ~= "character" then
        return nil
    end
    local record = {
        characterRef = smbPlayerHistoryUnhex(fields[2]),
        accountRef = smbPlayerHistoryUnhex(fields[3]),
        loginRef = smbPlayerHistoryUnhex(fields[4]),
        worldRef = smbPlayerHistoryUnhex(fields[5]),
        slotRef = smbPlayerHistoryUnhex(fields[6]),
        label = smbPlayerHistoryUnhex(fields[7]),
        accountStrength = smbPlayerHistoryUnhex(fields[8]),
        slot = tonumber(fields[9]),
        generation = tonumber(fields[10]),
        status = fields[11],
        firstSeenMs = tonumber(fields[12]),
        lastSeenMs = tonumber(fields[13]),
        lastSequence = tonumber(fields[14]),
        sessions = tonumber(fields[15])
    }
    if not SMBManagerServerPlayerIdentity.smbValidCharacterRef(record.characterRef)
        or not SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct")
        or not SMBManagerServerPlayerIdentity.smbValidRef(record.loginRef, "login")
        or not SMBManagerServerPlayerIdentity.smbValidRef(record.worldRef, "world")
        or not SMBManagerServerPlayerIdentity.smbValidRef(record.slotRef, "slot") then
        return nil
    end
    if type(record.label) ~= "string" or #record.label > SMBManagerServerPlayerIdentity.MAX_LABEL then
        return nil
    end
    if record.accountStrength ~= "steam" and record.accountStrength ~= "login_fallback" then
        return nil
    end
    if not record.slot or record.slot ~= math.floor(record.slot) or record.slot < 0 or record.slot > SMBManagerServerPlayerIdentity.MAX_SLOT then
        return nil
    end
    if not record.generation or record.generation ~= math.floor(record.generation) or record.generation < 1 then
        return nil
    end
    if record.status ~= "active" and record.status ~= "dead" and record.status ~= "replaced" then
        return nil
    end
    if not record.firstSeenMs or not record.lastSeenMs or not record.lastSequence or not record.sessions then
        return nil
    end
    if record.firstSeenMs < 0 or record.lastSeenMs < record.firstSeenMs or record.lastSequence < 0 or record.sessions < 0 then
        return nil
    end
    return record
end

local function smbPlayerHistoryApplyRecord(state, record)
    local previous = state.characters[record.characterRef]
    state.characters[record.characterRef] = record
    if not previous then
        smbPlayerHistoryIndexAdd(state.characterIds, record.characterRef)
    end
end

local function smbPlayerHistoryRebuildIndexes(state)
    state.characterIds = {}
    state.slotActive = {}
    local count = 0
    for characterRef, record in pairs(state.characters) do
        count = count + 1
        if count > SMBManagerServerPlayerHistory.MAX_CHARACTERS then
            return false, "registry_too_large"
        end
        smbPlayerHistoryIndexAdd(state.characterIds, characterRef)
        if record.status == "active" then
            local current = state.slotActive[record.slotRef]
            if current and current ~= characterRef then
                return false, "active_slot_conflict"
            end
            state.slotActive[record.slotRef] = characterRef
        end
    end
    return true, nil
end

local function smbPlayerHistorySnapshotRecords(state)
    local ids = {}
    for _, characterRef in ipairs(state.characterIds) do
        table.insert(ids, characterRef)
    end
    smbPlayerHistorySort(ids, nil, false)
    local records = {}
    for _, characterRef in ipairs(ids) do
        local record = state.characters[characterRef]
        if record then
            table.insert(records, smbPlayerHistoryRecordLine(record))
        end
    end
    return records
end

local function smbPlayerHistoryValidateSnapshot(lines)
    if type(lines) ~= "table" or #lines == 0 then
        return nil, nil, "snapshot_missing"
    end
    local schema, revision, checksum = string.match(lines[1], "^schema=(%d+)|revision=(%d+)|checksum=([0-9A-F]+)$")
    if tonumber(schema) ~= SMBManagerServerPlayerHistory.SCHEMA or not checksum then
        return nil, nil, "snapshot_header_invalid"
    end
    local records = {}
    for index = 2, #lines do
        table.insert(records, lines[index])
    end
    if smbPlayerHistoryHash(table.concat(records, "\n")) ~= checksum then
        return nil, nil, "snapshot_checksum_mismatch"
    end
    return records, tonumber(revision) or 0, nil
end

local function smbPlayerHistoryLoadSnapshot(path)
    local lines, overflow, readError = smbPlayerHistoryReadLines(path, SMBManagerServerPlayerHistory.MAX_CHARACTERS + 2, SMBManagerServerPlayerHistory.MAX_CHARACTERS * SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    if readError then
        return nil, nil, readError, lines
    end
    if overflow then
        return nil, nil, "snapshot_too_large", lines
    end
    local records, revision, reason = smbPlayerHistoryValidateSnapshot(lines)
    return records, revision, reason, lines
end

local function smbPlayerHistoryLoadSalt(state)
    local lines, overflow, readError = smbPlayerHistoryReadLines(SMBManagerServerPlayerHistory.SALT_FILE, 2, SMBManagerServerPlayerIdentity.MAX_SOURCE * 2)
    if readError then
        return false, readError
    end
    if overflow then
        return false, "salt_file_invalid"
    end
    if #lines == 0 then
        local historyFiles = {
            SMBManagerServerPlayerHistory.SNAPSHOT_FILE,
            SMBManagerServerPlayerHistory.BACKUP_FILE,
            SMBManagerServerPlayerHistory.JOURNAL_FILE,
            SMBManagerServerPlayerHistory.TIMELINE_FILE
        }
        for _, path in ipairs(historyFiles) do
            if smbPlayerHistoryFileHasData(path) then
                return false, "salt_missing_with_history"
            end
        end
        if type(getRandomUUID) ~= "function" then
            return false, "salt_generator_unavailable"
        end
        local salt = getRandomUUID()
        if not SMBManagerServerPlayerIdentity.smbValidSalt(salt) then
            return false, "salt_generator_invalid"
        end
        local line = "schema=" .. tostring(SMBManagerServerPlayerHistory.SCHEMA) .. "|salt=" .. smbPlayerHistoryHex(salt) .. "|checksum=" .. smbPlayerHistoryHash(salt)
        if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.SALT_FILE, {line}, false) then
            return false, "salt_write_failed"
        end
        state.salt = salt
        return true, nil
    end
    if #lines ~= 1 then
        return false, "salt_file_invalid"
    end
    local schema, saltHex, checksum = string.match(lines[1], "^schema=(%d+)|salt=([0-9a-f]+)|checksum=([0-9A-F]+)$")
    local salt = smbPlayerHistoryUnhex(saltHex)
    if tonumber(schema) ~= SMBManagerServerPlayerHistory.SCHEMA
        or not SMBManagerServerPlayerIdentity.smbValidSalt(salt)
        or smbPlayerHistoryHash(salt) ~= checksum then
        return false, "salt_integrity_failed"
    end
    state.salt = salt
    return true, nil
end

local function smbPlayerHistoryLoadRegistry(state)
    local records, revision, reason, mainLines = smbPlayerHistoryLoadSnapshot(SMBManagerServerPlayerHistory.SNAPSHOT_FILE)
    if reason == "snapshot_missing" then
        local backupRecords, backupRevision, backupReason = smbPlayerHistoryLoadSnapshot(SMBManagerServerPlayerHistory.BACKUP_FILE)
        if not backupReason then
            records = backupRecords
            revision = backupRevision
            reason = nil
            state.warning = "snapshot_recovered_from_backup"
        elseif backupReason == "snapshot_missing" then
            records = {}
            revision = 0
            reason = nil
        else
            return false, reason .. ":" .. backupReason
        end
    elseif reason then
        local backupRecords, backupRevision, backupReason = smbPlayerHistoryLoadSnapshot(SMBManagerServerPlayerHistory.BACKUP_FILE)
        if backupReason then
            return false, reason .. ":" .. backupReason
        end
        records = backupRecords
        revision = backupRevision
        state.warning = "snapshot_recovered_from_backup"
    end
    for _, line in ipairs(records) do
        local record = smbPlayerHistoryParseRecord(line)
        if not record then
            return false, "snapshot_record_invalid"
        end
        smbPlayerHistoryApplyRecord(state, record)
    end
    state.revision = revision or 0
    local snapshotRevision = state.revision
    local snapshotChecksum = smbPlayerHistoryHash(table.concat(records, "\n"))
    local journal, overflow, readError = smbPlayerHistoryReadLines(SMBManagerServerPlayerHistory.JOURNAL_FILE, SMBManagerServerPlayerHistory.MAX_JOURNAL_LINES + 1, SMBManagerServerPlayerHistory.MAX_JOURNAL_LINES * SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    if readError then
        return false, readError
    end
    if overflow then
        return false, "journal_too_large"
    end
    local prepared = {}
    local eventBundles = {}
    local committed = {}
    local checkpointRevision = 0
    for _, line in ipairs(journal) do
        local kind, txHex, txRevision, payloadHex, checksum = string.match(line, "^(prepare)|([^|]+)|(%d+)|([^|]*)|([0-9A-F]+)$")
        if kind == "prepare" then
            local payload = smbPlayerHistoryUnhex(payloadHex)
            local txId = smbPlayerHistoryUnhex(txHex)
            if not payload or not txId or smbPlayerHistoryHash(payload) ~= checksum then
                return false, "journal_prepare_invalid"
            end
            prepared[txHex] = {revision = tonumber(txRevision), payload = payload}
        else
            local eventsKind, eventsTx, eventsPayloadHex, eventsChecksum = string.match(line, "^(events)|([^|]+)|([^|]*)|([0-9A-F]+)$")
            if eventsKind == "events" then
                local eventsPayload = smbPlayerHistoryUnhex(eventsPayloadHex)
                if not eventsPayload or smbPlayerHistoryHash(eventsPayload) ~= eventsChecksum then
                    return false, "journal_events_invalid"
                end
                eventBundles[eventsTx] = eventsPayload
            else
                local commitKind, commitTx, commitRevision, commitChecksum = string.match(line, "^(commit)|([^|]+)|(%d+)|([0-9A-F]+)$")
                if commitKind == "commit" then
                    local preparedEntry = prepared[commitTx]
                    local eventsPayload = eventBundles[commitTx]
                    local expectedChecksum = preparedEntry and eventsPayload ~= nil and smbPlayerHistoryHash(preparedEntry.payload .. "|" .. eventsPayload .. "|" .. commitRevision) or nil
                    local legacyChecksum = preparedEntry and eventsPayload == nil and smbPlayerHistoryHash(preparedEntry.payload .. "|" .. commitRevision) or nil
                    if not preparedEntry or preparedEntry.revision ~= tonumber(commitRevision) or eventsPayload ~= nil and commitChecksum ~= expectedChecksum or eventsPayload == nil and commitChecksum ~= legacyChecksum then
                        return false, "journal_commit_invalid"
                    end
                    committed[commitTx] = {revision = preparedEntry.revision, payload = preparedEntry.payload, eventsPayload = eventsPayload or "", legacy = eventsPayload == nil}
                else
                    local checkpointKind, checkpointValue, checkpointChecksum = string.match(line, "^(checkpoint)|(%d+)|([0-9A-F]+)$")
                    if checkpointKind then
                        checkpointRevision = tonumber(checkpointValue) or checkpointRevision
                        if not checkpointChecksum or (checkpointRevision == snapshotRevision and checkpointChecksum ~= snapshotChecksum) then
                            return false, "journal_checkpoint_invalid"
                        end
                    elseif line ~= "" then
                        return false, "journal_record_invalid"
                    end
                end
            end
        end
    end
    local replay = {}
    for txHex, entry in pairs(committed) do
        if entry.revision > state.revision then
            table.insert(replay, {txHex = txHex, revision = entry.revision, payload = entry.payload, eventsPayload = entry.eventsPayload})
        end
    end
    smbPlayerHistorySort(replay, smbPlayerHistoryRevisionSelector, false)
    for _, entry in ipairs(replay) do
        if entry.revision ~= state.revision + 1 then
            return false, "journal_revision_gap"
        end
        for line in string.gmatch(entry.payload .. "\n", "([^\n]+)\n") do
            local record = smbPlayerHistoryParseRecord(line)
            if not record then
                return false, "journal_payload_invalid"
            end
            smbPlayerHistoryApplyRecord(state, record)
        end
        state.revision = entry.revision
    end
    if state.warning == "snapshot_recovered_from_backup" and checkpointRevision > state.revision then
        return false, "backup_revision_gap"
    end
    local indexed, indexReason = smbPlayerHistoryRebuildIndexes(state)
    if not indexed then
        return false, indexReason
    end
    if mainLines and #mainLines > 0 and state.warning == nil then
        state.warning = nil
    end
    state.journalReplay = replay
    state.journalRecovered = #replay > 0
    return true, nil
end


local function smbPlayerHistoryTimelineLine(event)
    local values = {
        "event",
        tostring(event.sequence),
        tostring(event.timestampMs),
        tostring(event.action),
        smbPlayerHistoryHex(event.characterRef),
        smbPlayerHistoryHex(event.accountRef),
        smbPlayerHistoryHex(event.loginRef),
        smbPlayerHistoryHex(event.worldRef),
        smbPlayerHistoryHex(event.slotRef),
        smbPlayerHistoryHex(event.reason),
        tostring(event.prevHash)
    }
    local unsigned = table.concat(values, "|")
    event.eventHash = smbPlayerHistoryHash(unsigned)
    return unsigned .. "|" .. event.eventHash
end

local function smbPlayerHistoryParseTimeline(line, expectedSequence, expectedHash)
    local fields = {}
    for value in string.gmatch(tostring(line or "") .. "|", "([^|]*)|") do
        table.insert(fields, value)
    end
    if #fields ~= 12 or fields[1] ~= "event" then
        return nil
    end
    local event = {
        sequence = tonumber(fields[2]),
        timestampMs = tonumber(fields[3]),
        action = fields[4],
        characterRef = smbPlayerHistoryUnhex(fields[5]),
        accountRef = smbPlayerHistoryUnhex(fields[6]),
        loginRef = smbPlayerHistoryUnhex(fields[7]),
        worldRef = smbPlayerHistoryUnhex(fields[8]),
        slotRef = smbPlayerHistoryUnhex(fields[9]),
        reason = smbPlayerHistoryUnhex(fields[10]),
        prevHash = fields[11],
        eventHash = fields[12]
    }
    if event.sequence ~= expectedSequence or not event.timestampMs or event.timestampMs < 0 or SMB_PLAYER_HISTORY_ACTIONS[event.action] ~= true then
        return nil
    end
    if event.prevHash ~= expectedHash or string.match(event.eventHash or "", "^[0-9A-F]+$") == nil then
        return nil
    end
    if event.characterRef ~= "" and not SMBManagerServerPlayerIdentity.smbValidCharacterRef(event.characterRef) then
        return nil
    end
    if event.accountRef ~= "" and not SMBManagerServerPlayerIdentity.smbValidRef(event.accountRef, "acct") then
        return nil
    end
    if event.loginRef ~= "" and not SMBManagerServerPlayerIdentity.smbValidRef(event.loginRef, "login") then
        return nil
    end
    if event.worldRef ~= "" and not SMBManagerServerPlayerIdentity.smbValidRef(event.worldRef, "world") then
        return nil
    end
    if event.slotRef ~= "" and not SMBManagerServerPlayerIdentity.smbValidRef(event.slotRef, "slot") then
        return nil
    end
    if type(event.reason) ~= "string" or #event.reason > 96 or string.find(event.reason, "[%c]", 1) then
        return nil
    end
    local unsigned = table.concat({fields[1], fields[2], fields[3], fields[4], fields[5], fields[6], fields[7], fields[8], fields[9], fields[10], fields[11]}, "|")
    if smbPlayerHistoryHash(unsigned) ~= event.eventHash then
        return nil
    end
    return event
end

local function smbPlayerHistoryAppendTimelineLine(state, line, event)
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.TIMELINE_FILE, {line}, true) then
        return false
    end
    state.sequence = event.sequence
    state.prevHash = event.eventHash
    table.insert(state.timeline, event)
    return true
end

local function smbPlayerHistoryReplayTimelineLine(state, line)
    local sequence = tonumber(string.match(tostring(line or ""), "^event|(%d+)|"))
    if not sequence or sequence < 1 or sequence > state.sequence + 1 then
        return false, "journal_timeline_gap"
    end
    if sequence <= state.sequence then
        local existing = state.timeline[sequence]
        local expectedHash = sequence == 1 and SMBManagerServerPlayerHistory.GENESIS or state.timeline[sequence - 1] and state.timeline[sequence - 1].eventHash
        local event = expectedHash and smbPlayerHistoryParseTimeline(line, sequence, expectedHash) or nil
        if not event or not existing or event.eventHash ~= existing.eventHash then
            return false, "journal_timeline_conflict"
        end
        return true, nil
    end
    local event = smbPlayerHistoryParseTimeline(line, sequence, state.prevHash)
    if not event then
        return false, "journal_timeline_invalid"
    end
    if event.action ~= "identity_rejected" and event.characterRef ~= "" and not state.characters[event.characterRef] then
        return false, "journal_timeline_registry_drift"
    end
    if not smbPlayerHistoryAppendTimelineLine(state, line, event) then
        return false, "journal_timeline_write_failed"
    end
    return true, nil
end

local function smbPlayerHistoryLoadTimeline(state)
    local lines, overflow, readError = smbPlayerHistoryReadLines(SMBManagerServerPlayerHistory.TIMELINE_FILE, SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS + 1, SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS * SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    if readError then
        return false, readError
    end
    if overflow then
        return false, "timeline_too_large"
    end
    local expectedHash = SMBManagerServerPlayerHistory.GENESIS
    local expectedSequence = 1
    for _, line in ipairs(lines) do
        local event = smbPlayerHistoryParseTimeline(line, expectedSequence, expectedHash)
        if not event then
            return false, "timeline_integrity_failed"
        end
        if event.action ~= "identity_rejected" and event.characterRef ~= "" and not state.characters[event.characterRef] then
            return false, "timeline_registry_drift"
        end
        table.insert(state.timeline, event)
        state.sequence = event.sequence
        state.prevHash = event.eventHash
        expectedHash = event.eventHash
        expectedSequence = expectedSequence + 1
    end
    for _, transaction in ipairs(state.journalReplay or {}) do
        for line in string.gmatch(tostring(transaction.eventsPayload or "") .. "\n", "([^\n]+)\n") do
            local replayed, replayReason = smbPlayerHistoryReplayTimelineLine(state, line)
            if not replayed then
                return false, replayReason
            end
        end
    end
    local highestRecordSequence = 0
    for _, record in pairs(state.characters) do
        if record.lastSequence > highestRecordSequence then
            highestRecordSequence = record.lastSequence
        end
    end
    if highestRecordSequence > state.sequence then
        return false, "timeline_registry_drift"
    end
    return true, nil
end

local function smbPlayerHistoryWriteSnapshot(state)
    local records = smbPlayerHistorySnapshotRecords(state)
    local body = table.concat(records, "\n")
    local header = "schema=" .. tostring(SMBManagerServerPlayerHistory.SCHEMA) .. "|revision=" .. tostring(state.revision) .. "|checksum=" .. smbPlayerHistoryHash(body)
    local lines = {header}
    for _, record in ipairs(records) do
        table.insert(lines, record)
    end
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.SNAPSHOT_FILE, lines, false) then
        return false
    end
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.BACKUP_FILE, lines, false) then
        state.warning = "snapshot_backup_failed"
    end
    local checkpoint = "checkpoint|" .. tostring(state.revision) .. "|" .. smbPlayerHistoryHash(body)
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.JOURNAL_FILE, {checkpoint}, false) then
        state.warning = "journal_checkpoint_failed"
    end
    return true
end

local function smbPlayerHistoryValidateMutationRecords(state, records)
    if type(records) ~= "table" then
        return false, "records_invalid"
    end
    local projected = {characters = {}, characterIds = {}, slotActive = {}}
    for characterRef, record in pairs(state.characters) do
        projected.characters[characterRef] = record
    end
    local lines = {}
    for _, record in ipairs(records) do
        local line = smbPlayerHistoryRecordLine(record)
        if #line > SMBManagerServerPlayerHistory.MAX_LINE_BYTES or not smbPlayerHistoryParseRecord(line) then
            return false, "record_invalid"
        end
        table.insert(lines, line)
        projected.characters[record.characterRef] = record
    end
    local indexed, indexReason = smbPlayerHistoryRebuildIndexes(projected)
    if not indexed then
        return false, indexReason
    end
    return true, lines
end

local function smbPlayerHistoryPrepareMutationEvents(state, events)
    if type(events) ~= "table" or #events == 0 then
        return false, "events_invalid"
    end
    if #state.timeline + #events > SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS then
        return false, "timeline_capacity_reached"
    end
    local lines = {}
    local expectedSequence = state.sequence + 1
    local expectedHash = state.prevHash
    for _, item in ipairs(events) do
        local event = type(item) == "table" and item.event or nil
        if type(event) ~= "table" or event.sequence ~= expectedSequence then
            return false, "timeline_sequence_invalid"
        end
        event.timestampMs = tonumber(event.timestampMs) or smbPlayerHistoryNowMs()
        event.prevHash = expectedHash
        event.characterRef = tostring(event.characterRef or "")
        event.accountRef = tostring(event.accountRef or "")
        event.loginRef = tostring(event.loginRef or "")
        event.worldRef = tostring(event.worldRef or "")
        event.slotRef = tostring(event.slotRef or "")
        event.reason = tostring(event.reason or "")
        local line = smbPlayerHistoryTimelineLine(event)
        if #line > SMBManagerServerPlayerHistory.MAX_LINE_BYTES or not smbPlayerHistoryParseTimeline(line, expectedSequence, expectedHash) then
            return false, "timeline_event_invalid"
        end
        table.insert(lines, line)
        expectedSequence = expectedSequence + 1
        expectedHash = event.eventHash
    end
    return true, lines
end

local function smbPlayerHistoryWriteMutationJournal(state, recordLines, eventLines)
    local recordPayload = table.concat(recordLines, "\n")
    local eventsPayload = table.concat(eventLines, "\n")
    local revision = state.revision + 1
    local nonce = type(getRandomUUID) == "function" and getRandomUUID() or tostring(smbPlayerHistoryNowMs()) .. "|" .. tostring(revision)
    local txId = smbPlayerHistoryHash(tostring(nonce) .. "|" .. tostring(revision) .. "|" .. smbPlayerHistoryHash(recordPayload) .. "|" .. smbPlayerHistoryHash(eventsPayload))
    local txHex = smbPlayerHistoryHex(txId)
    local prepare = "prepare|" .. txHex .. "|" .. tostring(revision) .. "|" .. smbPlayerHistoryHex(recordPayload) .. "|" .. smbPlayerHistoryHash(recordPayload)
    local eventBundle = "events|" .. txHex .. "|" .. smbPlayerHistoryHex(eventsPayload) .. "|" .. smbPlayerHistoryHash(eventsPayload)
    local commit = "commit|" .. txHex .. "|" .. tostring(revision) .. "|" .. smbPlayerHistoryHash(recordPayload .. "|" .. eventsPayload .. "|" .. tostring(revision))
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.JOURNAL_FILE, {prepare}, true) then
        return false, "journal_prepare_failed"
    end
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.JOURNAL_FILE, {eventBundle}, true) then
        return false, "journal_events_failed"
    end
    if not smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.JOURNAL_FILE, {commit}, true) then
        return false, "journal_commit_failed"
    end
    return true, {revision = revision, txHex = txHex}
end

local function smbPlayerHistoryEmitAudit(event, record)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return
    end
    local values = {
        generation = record and record.generation or nil,
        accountStrength = record and record.accountStrength or nil,
        historySequence = event.sequence
    }
    if type(SMBManagerServerAdminEvents) == "table" and type(SMBManagerServerAdminEvents.smbSubjectFromRecord) == "function" then
        local subjectOk, subject = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
        if subjectOk and type(subject) == "table" then
            values.adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA
            values.eventKind = "identity.lifecycle"
            values.phase = "observed"
            values.authority = "server.player_history"
            values.authorityQuality = "authoritative"
            values.targetAccountRef = subject.accountRef
            values.targetLoginRef = subject.loginRef
            values.targetCharacterRef = subject.characterRef
            values.targetSlotRef = subject.slotRef
            values.worldRef = subject.worldRef
            values.sensorId = "identity.lifecycle"
        end
    end
    local emitted, accepted = pcall(SMBManagerServerAudit.smbEmit, "session", event.action, record and record.accountRef or event.accountRef, values, {
        target = record and record.characterRef or event.characterRef,
        result = event.action == "identity_rejected" and "denied" or "observed",
        reason = event.reason ~= "" and event.reason or nil,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    if type(SMBManagerServerAdminEvents) == "table" and type(SMBManagerServerAdminEvents.smbTouchSensor) == "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("identity.lifecycle", emitted and accepted == true, emitted and accepted == true and nil or "audit_rejected")
    end
end

local function smbPlayerHistoryCommitMutation(state, records, events)
    if state.loadError or state.healthy ~= true then
        return false, state.loadError or "history_unavailable"
    end
    local recordsValid, recordLines = smbPlayerHistoryValidateMutationRecords(state, records)
    if not recordsValid then
        return false, recordLines
    end
    local eventsValid, eventLines = smbPlayerHistoryPrepareMutationEvents(state, events)
    if not eventsValid then
        return false, eventLines
    end
    local journaled, transaction = smbPlayerHistoryWriteMutationJournal(state, recordLines, eventLines)
    if not journaled then
        return false, transaction
    end
    for index, item in ipairs(events) do
        if not smbPlayerHistoryAppendTimelineLine(state, eventLines[index], item.event) then
            state.loadError = "timeline_write_failed"
            state.healthy = false
            return false, state.loadError
        end
    end
    for _, record in ipairs(records) do
        smbPlayerHistoryApplyRecord(state, record)
    end
    state.revision = transaction.revision
    local indexed, indexReason = smbPlayerHistoryRebuildIndexes(state)
    if not indexed then
        state.loadError = indexReason
        state.healthy = false
        return false, indexReason
    end
    if not smbPlayerHistoryWriteSnapshot(state) then
        state.warning = "snapshot_write_failed"
    end
    for _, item in ipairs(events) do
        smbPlayerHistoryEmitAudit(item.event, item.record)
        if type(SMBManagerServerPresence) == "table" and type(SMBManagerServerPresence.smbCommitted) == "function" then
            local notified = pcall(SMBManagerServerPresence.smbCommitted, item.event, item.record)
            if not notified then
                print("SMB Manager Server: presence notice callback failed.")
            end
        end
    end
    return true, nil
end

local function smbPlayerHistoryCopyRecord(record)
    local copy = {}
    for key, value in pairs(record) do
        copy[key] = value
    end
    return copy
end

local function smbPlayerHistoryReadUsername(player)
    return player:getUsername()
end

local function smbPlayerHistoryReadDescriptor(player)
    return player:getDescriptor()
end

local function smbPlayerHistoryReadForename(descriptor)
    return descriptor:getForename()
end

local function smbPlayerHistoryReadSurname(descriptor)
    return descriptor:getSurname()
end

local function smbPlayerHistoryReadCharacterLabel(player)
    local descriptorOk, descriptor = pcall(smbPlayerHistoryReadDescriptor, player)
    if not descriptorOk or not descriptor then
        return "Personagem"
    end
    local forenameOk, forename = pcall(smbPlayerHistoryReadForename, descriptor)
    local surnameOk, surname = pcall(smbPlayerHistoryReadSurname, descriptor)
    local values = {}
    if forenameOk and type(forename) == "string" and forename ~= "" then
        table.insert(values, forename)
    end
    if surnameOk and type(surname) == "string" and surname ~= "" then
        table.insert(values, surname)
    end
    if #values == 0 then
        return "Personagem"
    end
    return table.concat(values, " ")
end

local function smbPlayerHistoryReadSteamId(username)
    return getSteamIDFromUsername(username)
end

local function smbPlayerHistoryReadSteamMode()
    return getSteamModeActive()
end

local function smbPlayerHistoryReadIdentityBridge(player)
    return smbManagerServerSteamId(player)
end

local function smbPlayerHistoryBridgeSteamId(player)
    if type(smbManagerServerSteamId) ~= "function" then
        return nil
    end
    local bridgeOk, bridgeValue = pcall(smbPlayerHistoryReadIdentityBridge, player)
    if not bridgeOk or type(bridgeValue) ~= "string" then
        return nil
    end
    local steamId = string.match(bridgeValue, "^ok:(%d+)$")
    if not steamId or #steamId ~= 17 or steamId == "00000000000000000" then
        return nil
    end
    return steamId
end

local function smbPlayerHistoryReadWorldName()
    local worldInstanceId = SMBManagerServerPlayerHistory.state.worldInstanceId
    if SMBManagerServerPlayerIdentity.smbValidSalt(worldInstanceId) then
        return worldInstanceId
    end
    local world = getWorld()
    return world and world:getWorld() or nil
end

local function smbPlayerHistoryReadPlayerNum(player)
    return player:getPlayerNum()
end

local function smbPlayerHistoryReadSlot(player)
    local slotOk, slot = pcall(smbPlayerHistoryReadPlayerNum, player)
    local slotNumber = tonumber(slotOk and slot or nil)
    if slotNumber and slotNumber == math.floor(slotNumber) and slotNumber >= 0 and slotNumber <= SMBManagerServerPlayerIdentity.MAX_SLOT then
        return slotNumber
    end
    return player.playerIndex
end

local function smbPlayerHistoryReadModData(player)
    return player:getModData()
end

local function smbPlayerHistoryReadDead(player)
    return player:isDead()
end

local function smbPlayerHistoryCutLabel(value)
    local text = string.gsub(tostring(value or ""), "%c", " ")
    local limit = SMBManagerServerPlayerHistory.MAX_LABEL_BYTES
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

local function smbPlayerHistoryLoadAccountLabels(state)
    state.accountLabels = {}
    state.accountLabelCount = 0
    state.accountLabelsWarned = false
    state.loginMemo = {}
    state.loginMemoRevision = nil
    local maximum = SMBManagerServerPlayerHistory.MAX_CHARACTERS
    local lines = smbPlayerHistoryReadLines(SMBManagerServerPlayerHistory.ACCOUNT_LABELS_FILE, maximum + 1, maximum * SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    for _, line in ipairs(lines) do
        local ref, hex, seen = string.match(line, "^([%w_]+)|([0-9a-f]+)|(%d+)$")
        local username = hex and smbPlayerHistoryUnhex(hex) or nil
        if ref and username and #username >= 1 and #username <= SMBManagerServerPlayerHistory.MAX_LABEL_BYTES
            and SMBManagerServerPlayerIdentity.smbValidRef(ref, "acct") and state.accountLabels[ref] == nil
            and state.accountLabelCount < maximum then
            state.accountLabels[ref] = {username = username, lastSeenUtcMs = tonumber(seen) or 0}
            state.accountLabelCount = state.accountLabelCount + 1
        end
    end
end

local function smbPlayerHistoryEvictOldestLabel(state)
    local oldestRef = nil
    local oldestSeen = nil
    for ref, entry in pairs(state.accountLabels) do
        if oldestSeen == nil or entry.lastSeenUtcMs < oldestSeen then
            oldestRef = ref
            oldestSeen = entry.lastSeenUtcMs
        end
    end
    if oldestRef then
        state.accountLabels[oldestRef] = nil
        state.accountLabelCount = state.accountLabelCount - 1
    end
end

local function smbPlayerHistoryWriteAccountLabels(state)
    local lines = {}
    for ref, entry in pairs(state.accountLabels) do
        table.insert(lines, ref .. "|" .. smbPlayerHistoryHex(entry.username) .. "|" .. tostring(math.floor(entry.lastSeenUtcMs)))
    end
    return smbPlayerHistoryWriteLines(SMBManagerServerPlayerHistory.ACCOUNT_LABELS_FILE, lines, false)
end

local function smbPlayerHistoryNoteAccountLabel(state, accountRef, username)
    if state.loaded ~= true or type(state.accountLabels) ~= "table" or type(accountRef) ~= "string" or type(username) ~= "string" or username == "" then
        return
    end
    local clean = smbPlayerHistoryCutLabel(username)
    local now = smbPlayerHistoryNowMs()
    local entry = state.accountLabels[accountRef]
    if entry ~= nil and entry.username == clean then
        entry.lastSeenUtcMs = now
        return
    end
    if entry == nil then
        if state.accountLabelCount >= SMBManagerServerPlayerHistory.MAX_CHARACTERS then
            smbPlayerHistoryEvictOldestLabel(state)
        end
        state.accountLabelCount = state.accountLabelCount + 1
    end
    state.accountLabels[accountRef] = {username = clean, lastSeenUtcMs = now}
    if smbPlayerHistoryWriteAccountLabels(state) then
        state.accountLabelsWarned = false
        return
    end
    if state.accountLabelsWarned ~= true then
        state.accountLabelsWarned = true
        if type(SMBManagerServerAudit) == "table" and type(SMBManagerServerAudit.smbEmit) == "function" then
            pcall(SMBManagerServerAudit.smbEmit, "integrity", "account_labels_write_failed", nil, {}, {result = "failed", reason = "account_labels_write_failed"})
        end
    end
end

local function smbPlayerHistoryLoginAccount(state, loginRef)
    if state.loginMemoRevision ~= state.revision or type(state.loginMemo) ~= "table" then
        state.loginMemo = {}
        state.loginMemoRevision = state.revision
    end
    local known = state.loginMemo[loginRef]
    if known == nil then
        local resolved = SMBManagerServerPlayerHistory.smbAccountRefFor(loginRef)
        known = resolved or false
        state.loginMemo[loginRef] = known
    end
    return known or nil
end

local function smbPlayerHistoryObservation(state, player)
    if not player then
        return nil, "player_missing"
    end
    local usernameOk, username = pcall(smbPlayerHistoryReadUsername, player)
    if not usernameOk or type(username) ~= "string" or username == "" then
        return nil, "username_unavailable"
    end
    local steamId = smbPlayerHistoryBridgeSteamId(player)
    if type(getSteamIDFromUsername) == "function" then
        local steamOk, steamValue = pcall(smbPlayerHistoryReadSteamId, username)
        if steamOk and type(steamValue) == "string" and string.match(steamValue, "^%d+$") and steamValue ~= "0" then
            steamId = steamValue
        end
    end
    if not steamId and type(getSteamModeActive) == "function" then
        local modeOk = pcall(smbPlayerHistoryReadSteamMode)
        if not modeOk then
            return nil, "steam_mode_unavailable"
        end
    end
    local worldOk, worldName = pcall(smbPlayerHistoryReadWorldName)
    if not worldOk or type(worldName) ~= "string" or worldName == "" then
        return nil, "world_unavailable"
    end
    local slotOk, slot = pcall(smbPlayerHistoryReadSlot, player)
    if not slotOk then
        return nil, "slot_unavailable"
    end
    local labelOk, label = pcall(smbPlayerHistoryReadCharacterLabel, player)
    if not labelOk then
        label = "Personagem"
    end
    local observation, observationReason = SMBManagerServerPlayerIdentity.smbBuildObservation(state.salt, steamId, username, worldName, slot, label)
    if observation then
        smbPlayerHistoryNoteAccountLabel(state, observation.accountRef, username)
    end
    return observation, observationReason
end

local function smbPlayerHistoryMarker(player)
    local ok, modData = pcall(smbPlayerHistoryReadModData, player)
    if not ok or not modData then
        return nil, nil
    end
    local marker = modData[SMBManagerServerPlayerIdentity.MARKER_KEY]
    return type(marker) == "string" and marker or nil, modData
end

local function smbPlayerHistorySetMarker(player, characterRef, modData)
    local values = modData
    if not values then
        local ok, result = pcall(smbPlayerHistoryReadModData, player)
        if not ok or not result then
            return false
        end
        values = result
    end
    values[SMBManagerServerPlayerIdentity.MARKER_KEY] = characterRef
    return values[SMBManagerServerPlayerIdentity.MARKER_KEY] == characterRef, values
end

local function smbPlayerHistoryOnlineKeyPresent(playerKey, currentPlayer)
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return true
    end
    for index = 0, players:size() - 1 do
        local candidate = players:get(index)
        if candidate and candidate ~= currentPlayer and tostring(candidate) == playerKey then
            return true
        end
    end
    return false
end

local function smbPlayerHistoryMatches(record, observation)
    return record
        and record.status == "active"
        and record.accountRef == observation.accountRef
        and record.loginRef == observation.loginRef
        and record.worldRef == observation.worldRef
        and record.slotRef == observation.slotRef
        and record.slot == observation.slot
end

local function smbPlayerHistoryNewEvent(sequence, action, record, reason)
    return {
        sequence = sequence,
        timestampMs = smbPlayerHistoryNowMs(),
        action = action,
        characterRef = record and record.characterRef or "",
        accountRef = record and record.accountRef or "",
        loginRef = record and record.loginRef or "",
        worldRef = record and record.worldRef or "",
        slotRef = record and record.slotRef or "",
        reason = tostring(reason or "")
    }
end

local function smbPlayerHistorySameLoginSlot(record, observation)
    return record
        and observation
        and record.loginRef == observation.loginRef
        and record.worldRef == observation.worldRef
        and record.slot == observation.slot
end

local function smbPlayerHistoryAuditPromotion(previousAccountRef, accountRef, characterRef, count)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return
    end
    pcall(SMBManagerServerAudit.smbEmit, "integrity", "player_identity_promoted", previousAccountRef, {
        previousAccountRef = previousAccountRef,
        accountRef = accountRef,
        characters = count
    }, {
        target = characterRef,
        result = "success",
        reason = "login_fallback_to_steam",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
end

local function smbPlayerHistoryPromoteIdentity(state, anchor, observation)
    if not anchor or anchor.accountStrength ~= "login_fallback" or observation.accountStrength ~= "steam" then
        return nil, "identity_promotion_not_applicable"
    end
    if not smbPlayerHistorySameLoginSlot(anchor, observation) then
        return nil, "identity_promotion_anchor_mismatch"
    end
    local characterIds = {}
    local candidateSet = {}
    for _, characterRef in ipairs(state.characterIds) do
        local record = state.characters[characterRef]
        if record
            and record.accountStrength == "login_fallback"
            and record.accountRef == anchor.accountRef
            and record.loginRef == anchor.loginRef
            and record.worldRef == anchor.worldRef then
            table.insert(characterIds, characterRef)
            candidateSet[characterRef] = true
        end
    end
    if #characterIds == 0 then
        return nil, "identity_promotion_empty"
    end
    smbPlayerHistorySort(characterIds, nil, false)
    local slotRefs = {}
    local activeSlotRefs = {}
    for _, characterRef in ipairs(characterIds) do
        local record = state.characters[characterRef]
        local slotRef = SMBManagerServerPlayerIdentity.smbOpaqueRef("slot", state.salt, observation.accountRef .. "|" .. record.loginRef .. "|" .. record.worldRef .. "|" .. tostring(record.slot))
        if not slotRef then
            return nil, "identity_promotion_slot_unavailable"
        end
        slotRefs[characterRef] = slotRef
        if record.status == "active" then
            if activeSlotRefs[slotRef] and activeSlotRefs[slotRef] ~= characterRef then
                return nil, "identity_promotion_slot_conflict"
            end
            activeSlotRefs[slotRef] = characterRef
        end
    end
    for characterRef, record in pairs(state.characters) do
        if not candidateSet[characterRef]
            and record.accountRef == observation.accountRef
            and record.loginRef == anchor.loginRef
            and record.worldRef == anchor.worldRef then
            return nil, "identity_promotion_account_conflict"
        end
        if not candidateSet[characterRef]
            and record.status == "active"
            and activeSlotRefs[record.slotRef] then
            return nil, "identity_promotion_slot_conflict"
        end
    end
    local records = {}
    local events = {}
    local sequence = state.sequence
    for _, characterRef in ipairs(characterIds) do
        local updated = smbPlayerHistoryCopyRecord(state.characters[characterRef])
        updated.accountRef = observation.accountRef
        updated.accountStrength = "steam"
        updated.slotRef = slotRefs[characterRef]
        sequence = sequence + 1
        updated.lastSequence = sequence
        table.insert(records, updated)
        table.insert(events, {event = smbPlayerHistoryNewEvent(sequence, "account_identity_promoted", updated, "login_fallback_to_steam"), record = updated})
    end
    local persisted, persistReason = smbPlayerHistoryCommitMutation(state, records, events)
    if not persisted then
        return nil, persistReason
    end
    smbPlayerHistoryAuditPromotion(anchor.accountRef, observation.accountRef, anchor.characterRef, #records)
    return state.characters[anchor.characterRef], nil
end

local function smbPlayerHistoryActiveForObservation(state, observation, strength)
    local found = nil
    for _, record in pairs(state.characters) do
        if record.status == "active"
            and record.accountStrength == strength
            and smbPlayerHistorySameLoginSlot(record, observation) then
            if found and found.characterRef ~= record.characterRef then
                return nil, strength .. "_identity_ambiguous"
            end
            found = record
        end
    end
    return found, nil
end

local function smbPlayerHistoryRejectIdentity(state, observation, marker, reason)
    local record = {
        characterRef = SMBManagerServerPlayerIdentity.smbValidCharacterRef(marker) and marker or "",
        accountRef = observation.accountRef,
        loginRef = observation.loginRef,
        worldRef = observation.worldRef,
        slotRef = observation.slotRef
    }
    local event = smbPlayerHistoryNewEvent(state.sequence + 1, "identity_rejected", record, reason)
    return smbPlayerHistoryCommitMutation(state, {}, {{event = event, record = nil}})
end

local function smbPlayerHistoryGeneration(state, slotRef)
    local generation = 0
    for _, record in pairs(state.characters) do
        if record.slotRef == slotRef and record.generation > generation then
            generation = record.generation
        end
    end
    return generation + 1
end

local function smbPlayerHistoryLatestForSlot(state, slotRef)
    local latest = nil
    for _, record in pairs(state.characters) do
        if record.slotRef == slotRef and (not latest or record.generation > latest.generation) then
            latest = record
        end
    end
    return latest
end

local function smbPlayerHistoryCreateCharacter(state, player, observation, modData, replacementReason)
    if type(getRandomUUID) ~= "function" then
        return nil, "uuid_unavailable"
    end
    local nonce = getRandomUUID()
    local characterRef = SMBManagerServerPlayerIdentity.smbNewCharacterRef(state.salt, tostring(nonce) .. "|" .. observation.slotRef .. "|" .. tostring(state.revision + 1))
    if not characterRef then
        return nil, "character_ref_unavailable"
    end
    local now = smbPlayerHistoryNowMs()
    local records = {}
    local events = {}
    local sequence = state.sequence
    local previousRef = state.slotActive[observation.slotRef]
    local previous = previousRef and state.characters[previousRef] or smbPlayerHistoryLatestForSlot(state, observation.slotRef)
    if previousRef then
        if previous and previous.status == "active" then
            local replaced = smbPlayerHistoryCopyRecord(previous)
            replaced.status = "replaced"
            replaced.lastSeenMs = now
            sequence = sequence + 1
            replaced.lastSequence = sequence
            table.insert(records, replaced)
            table.insert(events, {event = smbPlayerHistoryNewEvent(sequence, "character_replaced", replaced, replacementReason or "new_life"), record = replaced})
        end
    end
    local record = {
        characterRef = characterRef,
        accountRef = observation.accountRef,
        loginRef = observation.loginRef,
        worldRef = observation.worldRef,
        slotRef = observation.slotRef,
        label = observation.label,
        accountStrength = observation.accountStrength,
        slot = observation.slot,
        generation = smbPlayerHistoryGeneration(state, observation.slotRef),
        status = "active",
        firstSeenMs = now,
        lastSeenMs = now,
        lastSequence = 0,
        sessions = 1
    }
    if previous and previous.status ~= "active" then
        sequence = sequence + 1
        table.insert(events, {event = smbPlayerHistoryNewEvent(sequence, "character_replaced", previous, replacementReason or "new_life"), record = previous})
    end
    sequence = sequence + 1
    record.lastSequence = sequence
    table.insert(events, {event = smbPlayerHistoryNewEvent(sequence, "character_first_seen", record, ""), record = record})
    sequence = sequence + 1
    record.lastSequence = sequence
    table.insert(events, {event = smbPlayerHistoryNewEvent(sequence, "character_joined", record, ""), record = record})
    table.insert(records, record)
    if not smbPlayerHistorySetMarker(player, characterRef, modData) then
        return nil, "marker_write_failed"
    end
    local persisted, persistReason = smbPlayerHistoryCommitMutation(state, records, events)
    if not persisted then
        modData[SMBManagerServerPlayerIdentity.MARKER_KEY] = nil
        return nil, persistReason
    end
    state.online[characterRef] = {playerKey = tostring(player), missing = 0}
    return record, nil
end

local function smbPlayerHistoryReconnectCharacter(state, player, record, observation, modData, reason)
    local online = state.online[record.characterRef]
    local playerKey = tostring(player)
    if online and online.playerKey == playerKey then
        if not smbPlayerHistorySetMarker(player, record.characterRef, modData) then
            return nil, "marker_write_failed"
        end
        online.missing = 0
        return record, nil
    end
    if online and smbPlayerHistoryOnlineKeyPresent(online.playerKey, player) then
        return nil, "marker_already_online"
    end
    state.online[record.characterRef] = nil
    if not smbPlayerHistorySetMarker(player, record.characterRef, modData) then
        return nil, "marker_write_failed"
    end
    local updated = smbPlayerHistoryCopyRecord(record)
    updated.lastSeenMs = smbPlayerHistoryNowMs()
    updated.sessions = updated.sessions + 1
    updated.label = observation.label
    updated.lastSequence = state.sequence + 1
    local event = smbPlayerHistoryNewEvent(updated.lastSequence, "character_reconnected", updated, reason or "")
    local persisted, persistReason = smbPlayerHistoryCommitMutation(state, {updated}, {{event = event, record = updated}})
    if not persisted then
        return nil, persistReason
    end
    state.online[updated.characterRef] = {playerKey = tostring(player), missing = 0}
    return updated, nil
end

local function smbPlayerHistoryRepairActive(state, player, observation, modData, reason)
    local activeRef = state.slotActive[observation.slotRef]
    local active = activeRef and state.characters[activeRef] or nil
    if not smbPlayerHistoryMatches(active, observation) then
        return nil, nil
    end
    local repaired, repairReason = smbPlayerHistoryReconnectCharacter(state, player, active, observation, modData, reason or "marker_repaired")
    if repairReason == "marker_already_online" then
        smbPlayerHistoryRejectIdentity(state, observation, active.characterRef, repairReason)
    end
    return repaired, repairReason
end

function SMBManagerServerPlayerHistory.smbLoad()
    local state = SMBManagerServerPlayerHistory.state
    if state.loaded then
        return state.healthy == true, state.loadError
    end
    state.loaded = true
    state.healthy = false
    state.revision = tonumber(state.revision) or 0
    state.sequence = 0
    state.prevHash = SMBManagerServerPlayerHistory.GENESIS
    state.characters = {}
    state.characterIds = {}
    state.slotActive = {}
    state.online = {}
    state.timeline = {}
    state.journalReplay = {}
    state.journalRecovered = false
    state.loadError = nil
    state.warning = nil
    local storageOk, storageReason = SMBManagerServerPlayerHistory.smbResolveStorage()
    if not storageOk then
        state.loadError = storageReason
        return false, storageReason
    end
    local saltOk, saltReason = smbPlayerHistoryLoadSalt(state)
    if not saltOk then
        state.loadError = saltReason
        return false, saltReason
    end
    local registryOk, registryReason = smbPlayerHistoryLoadRegistry(state)
    if not registryOk then
        state.loadError = registryReason
        return false, registryReason
    end
    smbPlayerHistoryLoadAccountLabels(state)
    local timelineOk, timelineReason = smbPlayerHistoryLoadTimeline(state)
    if not timelineOk then
        state.loadError = timelineReason
        return false, timelineReason
    end
    if state.journalRecovered == true then
        if not smbPlayerHistoryWriteSnapshot(state) then
            state.warning = "journal_recovery_snapshot_failed"
        end
        state.journalReplay = {}
        state.journalRecovered = false
    end
    state.healthy = true
    return true, nil
end

function SMBManagerServerPlayerHistory.smbOnInitGlobalModData(isNewGame)
    SMBManagerServerPlayerHistory.worldInitObserved = true
    SMBManagerServerPlayerHistory.worldIsNewGame = isNewGame == true
end

function SMBManagerServerPlayerHistory.smbResolvePlayer(player)
    local loaded, loadReason = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil, loadReason
    end
    local deadOk, dead = pcall(smbPlayerHistoryReadDead, player)
    if deadOk and dead == true then
        return nil, "player_dead"
    end
    local state = SMBManagerServerPlayerHistory.state
    local observation, observationReason = smbPlayerHistoryObservation(state, player)
    if not observation then
        return nil, observationReason
    end
    local marker, modData = smbPlayerHistoryMarker(player)
    local markerRecord = marker and state.characters[marker] or nil
    if observation.accountStrength == "steam" then
        local promotionAnchor = nil
        local promotionReason = nil
        if markerRecord
            and markerRecord.accountStrength == "login_fallback"
            and smbPlayerHistorySameLoginSlot(markerRecord, observation) then
            promotionAnchor = markerRecord
        elseif not markerRecord then
            promotionAnchor, promotionReason = smbPlayerHistoryActiveForObservation(state, observation, "login_fallback")
        end
        if promotionReason then
            return nil, promotionReason
        end
        if promotionAnchor then
            local previousMarker = marker
            local markerWritten, markerData = smbPlayerHistorySetMarker(player, promotionAnchor.characterRef, modData)
            if not markerWritten then
                return nil, "marker_write_failed"
            end
            local promoted, promotedReason = smbPlayerHistoryPromoteIdentity(state, promotionAnchor, observation)
            if not promoted then
                markerData[SMBManagerServerPlayerIdentity.MARKER_KEY] = previousMarker
                return nil, promotedReason
            end
            marker = promoted.characterRef
            markerRecord = state.characters[marker]
        end
    else
        local strongRecord, strongReason = smbPlayerHistoryActiveForObservation(state, observation, "steam")
        if strongReason then
            return nil, strongReason
        end
        if strongRecord then
            return nil, "steam_identity_pending"
        end
    end
    if marker then
        local record = markerRecord
        if SMBManagerServerPlayerIdentity.smbValidCharacterRef(marker) and smbPlayerHistoryMatches(record, observation) then
            local online = state.online[marker]
            if online and online.playerKey == tostring(player) then
                online.missing = 0
                return record, nil
            end
            if online and smbPlayerHistoryOnlineKeyPresent(online.playerKey, player) then
                smbPlayerHistoryRejectIdentity(state, observation, marker, "marker_already_online")
                return nil, "marker_already_online"
            end
            return smbPlayerHistoryReconnectCharacter(state, player, record, observation, modData, "")
        end
        local rejection = "marker_unknown"
        if not SMBManagerServerPlayerIdentity.smbValidCharacterRef(marker) then
            rejection = "marker_invalid"
        elseif record and record.status ~= "active" then
            rejection = "marker_inactive"
        elseif record then
            rejection = "marker_identity_mismatch"
        end
        if not smbPlayerHistoryRejectIdentity(state, observation, marker, rejection) then
            return nil, state.loadError or "identity_rejection_log_failed"
        end
        local repaired, repairReason = smbPlayerHistoryRepairActive(state, player, observation, modData, rejection .. "_repaired")
        if repaired or repairReason then
            return repaired, repairReason
        end
        return smbPlayerHistoryCreateCharacter(state, player, observation, modData, rejection)
    end
    local repaired, repairReason = smbPlayerHistoryRepairActive(state, player, observation, modData, "marker_missing_repaired")
    if repaired or repairReason then
        return repaired, repairReason
    end
    return smbPlayerHistoryCreateCharacter(state, player, observation, modData, "marker_missing")
end

function SMBManagerServerPlayerHistory.smbLoginSlotRecord(player)
    local loaded, loadReason = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil, loadReason or "history_unavailable"
    end
    local state = SMBManagerServerPlayerHistory.state
    local observation, observationReason = smbPlayerHistoryObservation(state, player)
    if not observation then
        return nil, observationReason
    end
    local found = nil
    for characterRef in pairs(state.online) do
        local record = state.characters[characterRef]
        if record and record.status == "active" and smbPlayerHistorySameLoginSlot(record, observation) then
            if found and found.characterRef ~= record.characterRef then
                return nil, "identity_ambiguous"
            end
            found = record
        end
    end
    if not found then
        return nil, "identity_not_found"
    end
    return smbPlayerHistoryCopyRecord(found), nil
end

function SMBManagerServerPlayerHistory.smbCurrentRecord(player)
    local loaded, loadReason = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil, loadReason or "history_unavailable"
    end
    local marker = smbPlayerHistoryMarker(player)
    local record = marker and SMBManagerServerPlayerHistory.state.characters[marker] or nil
    if not record then
        local deadOk, dead = pcall(smbPlayerHistoryReadDead, player)
        if deadOk and dead == true then
            local slotRecord, slotReason = SMBManagerServerPlayerHistory.smbLoginSlotRecord(player)
            if slotRecord then
                return slotRecord, nil, "login_slot_online"
            end
            return nil, slotReason
        end
        return nil, "history_character_not_found"
    end
    return smbPlayerHistoryCopyRecord(record), nil, "marker"
end

function SMBManagerServerPlayerHistory.smbModerationLoginRef(username)
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil
    end
    local state = SMBManagerServerPlayerHistory.state
    if not state.salt or type(SMBManagerServerPlayerIdentity) ~= "table"
        or type(SMBManagerServerPlayerIdentity.smbOpaqueRef) ~= "function" then
        return nil
    end
    return SMBManagerServerPlayerIdentity.smbOpaqueRef("login", state.salt, username)
end

function SMBManagerServerPlayerHistory.smbAccountRefFor(value)
    if value == nil or value == "" then
        return nil, "none"
    end
    local valueType = type(value)
    if valueType == "userdata" or valueType == "table" then
        local record = SMBManagerServerPlayerHistory.smbCurrentRecord(value)
        if record and SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct") then
            return record.accountRef, "player"
        end
        return nil, "player_unresolved"
    end
    local text = tostring(value)
    if SMBManagerServerPlayerIdentity.smbValidRef(text, "acct") then
        return text, "account"
    end
    if SMBManagerServerPlayerIdentity.smbValidRef(text, "asset") then
        return text, "asset"
    end
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil, "history_unavailable"
    end
    local state = SMBManagerServerPlayerHistory.state
    if SMBManagerServerPlayerIdentity.smbValidCharacterRef(text) then
        local record = state.characters[text]
        if record and SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct") then
            return record.accountRef, "character"
        end
        return nil, "character_unresolved"
    end
    local loginRef = SMBManagerServerPlayerIdentity.smbValidRef(text, "login") and text
        or SMBManagerServerPlayerHistory.smbModerationLoginRef(text)
    if not loginRef then
        return nil, "unresolved"
    end
    for index = #state.characterIds, 1, -1 do
        local record = state.characters[state.characterIds[index]]
        if record and record.loginRef == loginRef and SMBManagerServerPlayerIdentity.smbValidRef(record.accountRef, "acct") then
            return record.accountRef, "login"
        end
    end
    return nil, "login_unresolved"
end

function SMBManagerServerPlayerHistory.smbAccountLabel(ref)
    local state = SMBManagerServerPlayerHistory.state
    if state.loaded ~= true or type(ref) ~= "string" or type(state.accountLabels) ~= "table" then
        return nil
    end
    local accountRef = nil
    if SMBManagerServerPlayerIdentity.smbValidRef(ref, "acct") then
        accountRef = ref
    elseif SMBManagerServerPlayerIdentity.smbValidCharacterRef(ref) then
        local record = state.characters[ref]
        accountRef = record and record.accountRef or nil
    elseif SMBManagerServerPlayerIdentity.smbValidRef(ref, "login") then
        accountRef = smbPlayerHistoryLoginAccount(state, ref)
    end
    local entry = accountRef and state.accountLabels[accountRef] or nil
    return entry and entry.username or nil
end

function SMBManagerServerPlayerHistory.smbAssetRef(kind, value)
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return nil
    end
    local assetKind = tostring(kind or "")
    local source = tostring(value or "")
    if string.match(assetKind, "^[a-z][a-z0-9_]*$") == nil or source == ""
        or #source > SMBManagerServerPlayerIdentity.MAX_SOURCE
        or string.find(source, "[%c]", 1) then
        return nil
    end
    local state = SMBManagerServerPlayerHistory.state
    if not state.salt or type(SMBManagerServerPlayerIdentity) ~= "table"
        or type(SMBManagerServerPlayerIdentity.smbOpaqueRef) ~= "function" then
        return nil
    end
    return SMBManagerServerPlayerIdentity.smbOpaqueRef("asset", state.salt, assetKind .. "|" .. source)
end

function SMBManagerServerPlayerHistory.smbLatestEventForRecord(record)
    if type(record) ~= "table" then
        return nil, "history_record_invalid"
    end
    local sequence = tonumber(record.lastSequence)
    local event = sequence and SMBManagerServerPlayerHistory.state.timeline[sequence] or nil
    if type(event) ~= "table" or event.characterRef ~= record.characterRef then
        return nil, "history_event_not_found"
    end
    return {
        sequence = event.sequence,
        action = event.action,
        reason = event.reason,
        characterRef = event.characterRef
    }, nil
end

function SMBManagerServerPlayerHistory.smbMarkDeath(player)
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return false
    end
    local state = SMBManagerServerPlayerHistory.state
    local marker = smbPlayerHistoryMarker(player)
    local record = marker and state.characters[marker] or nil
    local reason = ""
    if not record or record.status ~= "active" then
        local slotCopy = SMBManagerServerPlayerHistory.smbLoginSlotRecord(player)
        record = slotCopy and state.characters[slotCopy.characterRef] or nil
        reason = "identity_login_slot"
    end
    if not record or record.status ~= "active" then
        return false
    end
    local updated = smbPlayerHistoryCopyRecord(record)
    updated.status = "dead"
    updated.lastSeenMs = smbPlayerHistoryNowMs()
    updated.lastSequence = state.sequence + 1
    local event = smbPlayerHistoryNewEvent(updated.lastSequence, "character_died", updated, reason)
    local persisted = smbPlayerHistoryCommitMutation(state, {updated}, {{event = event, record = updated}})
    if not persisted then
        return false
    end
    state.online[updated.characterRef] = nil
    if type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnCharacterDied) == "function" then
        SMBManagerServerCombatAudit.smbOnCharacterDied(updated.characterRef)
    end
    return true
end

function SMBManagerServerPlayerHistory.smbMarkLeft(player)
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return false
    end
    local deadOk, dead = pcall(smbPlayerHistoryReadDead, player)
    if deadOk and dead == true then
        return SMBManagerServerPlayerHistory.smbHandleDead(player, "disconnect")
    end
    local state = SMBManagerServerPlayerHistory.state
    local marker = smbPlayerHistoryMarker(player)
    local record = marker and state.characters[marker] or nil
    if not record or record.status ~= "active" or not state.online[record.characterRef] then
        return false
    end
    local updated = smbPlayerHistoryCopyRecord(record)
    updated.lastSeenMs = smbPlayerHistoryNowMs()
    updated.lastSequence = state.sequence + 1
    local event = smbPlayerHistoryNewEvent(updated.lastSequence, "character_left", updated, "disconnect")
    local persisted = smbPlayerHistoryCommitMutation(state, {updated}, {{event = event, record = updated}})
    if not persisted then
        return false
    end
    state.online[updated.characterRef] = nil
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbOnCharacterLeft) == "function" then
        SMBManagerServer.smbOnCharacterLeft(updated.characterRef)
    elseif type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnCharacterLeft) == "function" then
        SMBManagerServerCombatAudit.smbOnCharacterLeft(updated.characterRef)
    end
    return true
end

local function smbPlayerHistoryMarkLeftByRef(state, characterRef)
    local record = state.characters[characterRef]
    if not record or record.status ~= "active" or not state.online[characterRef] then
        return false
    end
    local updated = smbPlayerHistoryCopyRecord(record)
    updated.lastSeenMs = smbPlayerHistoryNowMs()
    updated.lastSequence = state.sequence + 1
    local event = smbPlayerHistoryNewEvent(updated.lastSequence, "character_left", updated, "reconciled")
    local persisted = smbPlayerHistoryCommitMutation(state, {updated}, {{event = event, record = updated}})
    if not persisted then
        return false
    end
    state.online[characterRef] = nil
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbOnCharacterLeft) == "function" then
        SMBManagerServer.smbOnCharacterLeft(characterRef)
    elseif type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnCharacterLeft) == "function" then
        SMBManagerServerCombatAudit.smbOnCharacterLeft(characterRef)
    end
    return true
end

function SMBManagerServerPlayerHistory.smbHandleDead(player, detectedBy)
    if type(SMBManagerServerDeathAudit) == "table" and type(SMBManagerServerDeathAudit.smbOnPlayerDeath) == "function" then
        SMBManagerServerDeathAudit.smbOnPlayerDeath(player, detectedBy)
    end
    if type(SMBManagerServerCombatAudit) == "table" and type(SMBManagerServerCombatAudit.smbOnPlayerDeath) == "function" then
        SMBManagerServerCombatAudit.smbOnPlayerDeath(player)
    end
    return SMBManagerServerPlayerHistory.smbMarkDeath(player)
end

function SMBManagerServerPlayerHistory.smbReconcile()
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return false
    end
    local state = SMBManagerServerPlayerHistory.state
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return false
    end
    local seen = {}
    for index = 0, players:size() - 1 do
        local player = players:get(index)
        if player then
            local deadOk, dead = pcall(smbPlayerHistoryReadDead, player)
            if deadOk and dead == true then
                SMBManagerServerPlayerHistory.smbHandleDead(player, "reconcile")
            else
                local record = SMBManagerServerPlayerHistory.smbResolvePlayer(player)
                if record and record.status == "active" then
                    seen[record.characterRef] = true
                    state.online[record.characterRef] = {playerKey = tostring(player), missing = 0}
                end
            end
        end
    end
    local missing = {}
    for characterRef, online in pairs(state.online) do
        if not seen[characterRef] then
            online.missing = (online.missing or 0) + 1
            if online.missing >= SMBManagerServerPlayerHistory.MISSING_SWEEPS then
                table.insert(missing, characterRef)
            end
        end
    end
    for _, characterRef in ipairs(missing) do
        smbPlayerHistoryMarkLeftByRef(state, characterRef)
    end
    return true
end

function SMBManagerServerPlayerHistory.smbTick()
    local state = SMBManagerServerPlayerHistory.state
    state.ticks = (state.ticks or 0) + 1
    if state.ticks < SMBManagerServerPlayerHistory.RECONCILE_INTERVAL then
        return
    end
    state.ticks = 0
    SMBManagerServerPlayerHistory.smbReconcile()
end

local function smbPlayerHistoryMatchesFilter(value, requested)
    return requested == nil or requested == "" or value == requested
end

local function smbPlayerHistoryEventMatchesAccount(state, event, requested)
    if requested == nil or requested == "" or event.accountRef == requested then
        return true
    end
    local record = event.characterRef ~= "" and state.characters[event.characterRef] or nil
    return record and record.accountRef == requested or false
end

local function smbPlayerHistoryPublicRecord(record)
    return {
        characterRef = record.characterRef,
        accountRef = record.accountRef,
        loginRef = record.loginRef,
        worldRef = record.worldRef,
        slotRef = record.slotRef,
        slot = record.slot,
        generation = record.generation,
        label = SMBManagerServerPlayerIdentity.smbSanitizeLabel(record.label),
        accountStrength = record.accountStrength,
        accountLabel = SMBManagerServerPlayerHistory.smbAccountLabel(record.accountRef),
        status = record.status,
        firstSeenMs = record.firstSeenMs,
        lastSeenMs = record.lastSeenMs,
        lastSequence = record.lastSequence,
        sessions = record.sessions,
        online = SMBManagerServerPlayerHistory.state.online[record.characterRef] ~= nil
    }
end

local function smbPlayerHistoryRecordSequence(record)
    return tonumber(record and record.lastSequence) or 0
end

local function smbPlayerHistoryQueryCharacters(state, request)
    local records = {}
    for _, characterRef in ipairs(state.characterIds) do
        local record = state.characters[characterRef]
        if record
            and smbPlayerHistoryMatchesFilter(record.accountRef, request.accountRef)
            and smbPlayerHistoryMatchesFilter(record.loginRef, request.loginRef)
            and smbPlayerHistoryMatchesFilter(record.characterRef, request.characterRef) then
            table.insert(records, record)
        end
    end
    smbPlayerHistorySort(records, smbPlayerHistoryRecordSequence, true)
    local offset = tonumber(request.offset) or 0
    local limit = tonumber(request.limit) or 32
    local output = {}
    local last = math.min(#records, offset + limit)
    for index = offset + 1, last do
        table.insert(output, smbPlayerHistoryPublicRecord(records[index]))
    end
    local nextOffset = last < #records and last or nil
    return {characters = output, count = #output, hasMore = nextOffset ~= nil, nextCursor = nextOffset and ("offset:" .. tostring(nextOffset)) or nil}
end

local function smbPlayerHistoryPublicEvent(event)
    return {
        sequence = event.sequence,
        timestampMs = event.timestampMs,
        action = event.action,
        characterRef = event.characterRef ~= "" and event.characterRef or nil,
        accountRef = event.accountRef ~= "" and event.accountRef or nil,
        loginRef = event.loginRef ~= "" and event.loginRef or nil,
        worldRef = event.worldRef ~= "" and event.worldRef or nil,
        slotRef = event.slotRef ~= "" and event.slotRef or nil,
        reason = event.reason ~= "" and event.reason or nil,
        eventHash = event.eventHash
    }
end

local function smbPlayerHistoryJsonEscapeControl(value)
    local byte = string.byte(value)
    return string.format("\\u%04X", tonumber(byte) or 0)
end

local function smbPlayerHistoryJsonString(value)
    local text = tostring(value or "")
    text = string.gsub(text, "\\", "\\\\")
    text = string.gsub(text, '"', '\\"')
    text = string.gsub(text, "%c", smbPlayerHistoryJsonEscapeControl)
    return '"' .. text .. '"'
end

local function smbPlayerHistoryJsonNullableString(value)
    if value == nil or value == "" then
        return "null"
    end
    return smbPlayerHistoryJsonString(value)
end

local function smbPlayerHistoryExportReason(value)
    if value == nil or value == "" then
        return nil
    end
    local text = tostring(value)
    if #text > 96 or SMB_PLAYER_HISTORY_EXPORT_REASONS[text] ~= true then
        return "redacted"
    end
    return text
end

local function smbPlayerHistoryExportEventLine(event)
    return "{\"type\":\"event\",\"schema\":" .. tostring(SMBManagerServerPlayerHistory.SCHEMA)
        .. ",\"sequence\":" .. tostring(math.floor(tonumber(event.sequence) or 0))
        .. ",\"timestampMs\":" .. tostring(math.floor(tonumber(event.timestampMs) or 0))
        .. ",\"action\":" .. smbPlayerHistoryJsonString(event.action)
        .. ",\"characterRef\":" .. smbPlayerHistoryJsonNullableString(event.characterRef)
        .. ",\"accountRef\":" .. smbPlayerHistoryJsonNullableString(event.accountRef)
        .. ",\"loginRef\":" .. smbPlayerHistoryJsonNullableString(event.loginRef)
        .. ",\"worldRef\":" .. smbPlayerHistoryJsonNullableString(event.worldRef)
        .. ",\"slotRef\":" .. smbPlayerHistoryJsonNullableString(event.slotRef)
        .. ",\"reason\":" .. smbPlayerHistoryJsonNullableString(smbPlayerHistoryExportReason(event.reason))
        .. ",\"eventHash\":" .. smbPlayerHistoryJsonString(event.eventHash) .. "}"
end

local function smbPlayerHistoryExportMetadataLine(characterRef, count, truncated, firstSequence, lastSequence, contentHash)
    return "{\"type\":\"player_history_export\",\"schema\":" .. tostring(SMBManagerServerPlayerHistory.SCHEMA)
        .. ",\"characterRef\":" .. smbPlayerHistoryJsonString(characterRef)
        .. ",\"count\":" .. tostring(count)
        .. ",\"truncated\":" .. tostring(truncated == true)
        .. ",\"firstSequence\":" .. tostring(firstSequence or 0)
        .. ",\"lastSequence\":" .. tostring(lastSequence or 0)
        .. ",\"contentHash\":" .. smbPlayerHistoryJsonString(contentHash)
        .. ",\"hashAlgorithm\":\"smb_digest_v1\"}"
end

local function smbPlayerHistoryExportPath(state, characterRef, firstSequence, lastSequence)
    state.exportCounter = (tonumber(state.exportCounter) or 0) + 1
    local timestamp = smbPlayerHistoryNowMs()
    local nonce = type(getRandomUUID) == "function" and getRandomUUID() or tostring(state.exportCounter)
    local unique = string.sub(smbPlayerHistoryHash(characterRef .. "|" .. tostring(timestamp) .. "|" .. tostring(nonce)), 1, 8)
    local suffix = string.sub(characterRef, -8)
    return SMBManagerServerPlayerHistory.EXPORT_DIRECTORY .. "/character-" .. suffix .. "-" .. tostring(firstSequence or 0) .. "-" .. tostring(lastSequence or 0) .. "-" .. tostring(timestamp) .. "-" .. unique .. ".json"
end

local function smbPlayerHistoryExportReadback(path, expected)
    local lines, overflow, readError = smbPlayerHistoryReadLines(path, #expected + 1, SMBManagerServerPlayerHistory.MAX_EXPORT_BYTES + SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    if readError or overflow or #lines ~= #expected then
        return false
    end
    for index = 1, #expected do
        if lines[index] ~= expected[index] then
            return false
        end
    end
    return true
end

function SMBManagerServerPlayerHistory.smbEnrichDeath(event)
    if event.action ~= "character_died" or not event.characterRef
        or not SMBManagerServerAudit or not SMBManagerServerAudit.smbReadSubjectWindow then return event end
    local timestamp = tonumber(event.timestampMs)
    if not timestamp then return event end
    local cursor = "before:" .. string.format("%.0f", timestamp + 1000) .. ":ZZZZZZZZ:2147483647"
    local ok, window = pcall(SMBManagerServerAudit.smbReadSubjectWindow, 32, "character", event.characterRef, "target", cursor)
    if not ok or not window then return event end
    local candidate
    for _, row in ipairs(window.events or {}) do
        if row.action == "pvp_death_candidate" and row.targetCharacterRef == event.characterRef
            and tonumber(row.timestampUtc) and math.abs(row.timestampUtc - timestamp) <= 1000 then
            if candidate then return event end
            candidate = row
        elseif row.action == "character_death" and row.targetCharacterRef == event.characterRef
            and tonumber(row.timestampUtc) and math.abs(row.timestampUtc - timestamp) <= 5000 then
            event.deathCause = row.cause
            event.deathCauseQuality = row.causeQuality
            event.deathAttackerKind = row.attackerKind
            event.deathKillerCharacterRef = row.actorCharacterRef
            event.deathWeapon = row.weapon
        end
    end
    if candidate then
        event.actorCharacterRef = candidate.actorCharacterRef
        local record = SMBManagerServerPlayerHistory.state.characters[candidate.actorCharacterRef]
        event.actorLabel = record and record.label or nil
        event.weapon = candidate.weapon
        event.observedDamage = candidate.observedDamage
        event.authorityQuality = "causal_candidate"
        event.correlationId = candidate.correlationId
        event.combatSessionId = candidate.sessionId
        event.combatSequence = candidate.sequence
        event.sourceAuditSequence = candidate.sourceAuditSequence
        event.correlationDeltaMs = candidate.correlationDeltaMs
    end
    return event
end

local function smbPlayerHistoryQueryTimeline(state, request)
    local before = tonumber(request.beforeSequence) or (state.sequence + 1)
    local limit = tonumber(request.limit) or 32
    local output = {}
    local oldest = nil
    local hasMore = false
    for index = #state.timeline, 1, -1 do
        local event = state.timeline[index]
        if event.sequence < before
            and smbPlayerHistoryEventMatchesAccount(state, event, request.accountRef)
            and smbPlayerHistoryMatchesFilter(event.loginRef, request.loginRef)
            and smbPlayerHistoryMatchesFilter(event.characterRef, request.characterRef) then
            if #output < limit then
                table.insert(output, SMBManagerServerPlayerHistory.smbEnrichDeath(smbPlayerHistoryPublicEvent(event)))
                oldest = event.sequence
            else
                hasMore = true
                break
            end
        end
    end
    return {events = output, count = #output, hasMore = hasMore, nextCursor = hasMore and oldest and ("before:" .. tostring(oldest)) or nil}
end

function SMBManagerServerPlayerHistory.smbRecoverTimelineWindow(request)
    local values = type(request) == "table" and request or {}
    local state = SMBManagerServerPlayerHistory.state
    local characterRef = values.characterRef
    if not SMBManagerServerPlayerIdentity.smbValidCharacterRef(characterRef)
        or not state.characters[characterRef] then
        return nil, "history_character_not_found"
    end
    local lines, overflow, readError = smbPlayerHistoryReadLines(
        SMBManagerServerPlayerHistory.TIMELINE_FILE,
        SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS + 1,
        SMBManagerServerPlayerHistory.MAX_TIMELINE_EVENTS * SMBManagerServerPlayerHistory.MAX_LINE_BYTES)
    if readError then
        return nil, readError
    end
    if overflow then
        return nil, "timeline_too_large"
    end
    local expectedHash = SMBManagerServerPlayerHistory.GENESIS
    local expectedSequence = 1
    local recovered = {timeline = {}, sequence = 0, prevHash = expectedHash, characters = state.characters}
    for _, line in ipairs(lines) do
        local event = smbPlayerHistoryParseTimeline(line, expectedSequence, expectedHash)
        if not event or event.action ~= "identity_rejected" and event.characterRef ~= "" and not state.characters[event.characterRef] then
            return nil, "timeline_integrity_failed"
        end
        table.insert(recovered.timeline, event)
        recovered.sequence = event.sequence
        recovered.prevHash = event.eventHash
        expectedHash = event.eventHash
        expectedSequence = expectedSequence + 1
    end
    local result = smbPlayerHistoryQueryTimeline(recovered, values)
    result.recoveredFromStorage = true
    return result, nil
end

function SMBManagerServerPlayerHistory.smbExportCharacter(characterRef, limit)
    local loaded, loadReason = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return {ok = false, reason = loadReason or "history_unavailable"}
    end
    if not SMBManagerServerPlayerIdentity.smbValidCharacterRef(characterRef) then
        return {ok = false, reason = "history_character_ref_invalid"}
    end
    local state = SMBManagerServerPlayerHistory.state
    if not state.characters[characterRef] then
        return {ok = false, reason = "history_character_not_found"}
    end
    local maximum = tonumber(limit) or SMBManagerServerPlayerHistory.MAX_EXPORT_EVENTS
    if maximum ~= math.floor(maximum) or maximum < 1 or maximum > SMBManagerServerPlayerHistory.MAX_EXPORT_EVENTS then
        return {ok = false, reason = "history_limit_invalid"}
    end
    local window = smbPlayerHistoryQueryTimeline(state, {characterRef = characterRef, limit = maximum})
    local eventLines = {}
    for index = #window.events, 1, -1 do
        table.insert(eventLines, smbPlayerHistoryExportEventLine(window.events[index]))
    end
    local firstSequence = #window.events > 0 and window.events[#window.events].sequence or nil
    local lastSequence = #window.events > 0 and window.events[1].sequence or nil
    local contentHash = smbPlayerHistoryHash(table.concat(eventLines, "\n"))
    local lines = {smbPlayerHistoryExportMetadataLine(characterRef, #eventLines, window.hasMore, firstSequence, lastSequence, contentHash)}
    local bytes = #lines[1] + 2
    for _, line in ipairs(eventLines) do
        bytes = bytes + #line + 2
        table.insert(lines, line)
    end
    if bytes > SMBManagerServerPlayerHistory.MAX_EXPORT_BYTES then
        return {ok = false, reason = "history_export_too_large"}
    end
    local path = smbPlayerHistoryExportPath(state, characterRef, firstSequence, lastSequence)
    local occupied = smbPlayerHistoryFileExists(path)
    if occupied == nil then
        return {ok = false, reason = "history_export_preflight_failed"}
    end
    if occupied then
        return {ok = false, reason = "history_export_collision"}
    end
    if not smbPlayerHistoryWriteLines(path, lines, false) then
        return {ok = false, reason = "history_export_write_failed"}
    end
    if not smbPlayerHistoryExportReadback(path, lines) then
        return {ok = false, reason = "history_export_readback_failed"}
    end
    return {
        ok = true,
        characterRef = characterRef,
        exportFile = path,
        count = #eventLines,
        truncated = window.hasMore == true,
        firstSequence = firstSequence,
        lastSequence = lastSequence,
        contentHash = contentHash,
        bytes = bytes
    }
end

local function smbPlayerHistoryStatus(state)
    local status = {active = 0, dead = 0, replaced = 0, online = 0, steam = 0, loginFallback = 0}
    for _, record in pairs(state.characters) do
        status[record.status] = (status[record.status] or 0) + 1
        if record.accountStrength == "steam" then
            status.steam = status.steam + 1
        else
            status.loginFallback = status.loginFallback + 1
        end
    end
    for _ in pairs(state.online) do
        status.online = status.online + 1
    end
    return {
        health = state.healthy == true and (state.warning and "degraded" or "healthy") or "failed",
        reason = state.loadError,
        warning = state.warning,
        registrySchema = SMBManagerServerPlayerHistory.SCHEMA,
        identitySchema = SMBManagerServerPlayerIdentity.SCHEMA,
        revision = state.revision,
        sequence = state.sequence,
        characters = #state.characterIds,
        active = status.active,
        dead = status.dead,
        replaced = status.replaced,
        online = status.online,
        strongAccounts = status.steam,
        weakAccounts = status.loginFallback
    }
end

function SMBManagerServerPlayerHistory.smbQuery(request)
    local loaded, loadReason = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return {ok = false, reason = loadReason or "history_unavailable"}
    end
    local values = type(request) == "table" and request or {}
    local state = SMBManagerServerPlayerHistory.state
    if values.mode == "status" then
        return {ok = true, status = smbPlayerHistoryStatus(state)}
    end
    if values.mode == "characters" then
        local result = smbPlayerHistoryQueryCharacters(state, values)
        result.ok = true
        return result
    end
    if values.mode == "stats" then
        return SMBManagerServerStatsServer.smbQuery(values.characterRef)
    end
    if values.mode == "timeline" then
        local result = smbPlayerHistoryQueryTimeline(state, values)
        local record = values.characterRef and state.characters[values.characterRef] or nil
        if result.count == 0 and record and (tonumber(record.lastSequence) or 0) > 0 then
            local recovered, recoveryReason = SMBManagerServerPlayerHistory.smbRecoverTimelineWindow(values)
            if not recovered then
                return {ok = false, reason = recoveryReason or "history_timeline_recovery_failed"}
            end
            result = recovered
        end
        result.ok = true
        return result
    end
    if values.mode == "export" then
        return SMBManagerServerPlayerHistory.smbExportCharacter(values.characterRef, values.limit)
    end
    return {ok = false, reason = "history_mode_invalid"}
end

function SMBManagerServerPlayerHistory.smbSnapshot()
    local loaded = SMBManagerServerPlayerHistory.smbLoad()
    if not loaded then
        return {health = "failed", reason = SMBManagerServerPlayerHistory.state.loadError}
    end
    return smbPlayerHistoryStatus(SMBManagerServerPlayerHistory.state)
end
