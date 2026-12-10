--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerClaimsRegistry = SMBManagerServerClaimsRegistry or {} -- Server-only vehicle registry.
SMBManagerServerClaimsRegistry.SCHEMA = 3 -- Transactional vehicle registry schema.
SMBManagerServerClaimsRegistry.LEGACY_SCHEMA = 2 -- Read-only migration source schema.
SMBManagerServerClaimsRegistry.DIRECTORY = "SMB_ManagerServer/Claims" -- Private server storage.
SMBManagerServerClaimsRegistry.SNAPSHOT_FILE = SMBManagerServerClaimsRegistry.DIRECTORY .. "/registry-snapshot.txt" -- Durable snapshot.
SMBManagerServerClaimsRegistry.JOURNAL_FILE = SMBManagerServerClaimsRegistry.DIRECTORY .. "/registry-journal.txt" -- Append-only recovery journal.
SMBManagerServerClaimsRegistry.LEGACY_SNAPSHOT_FILE = SMBManagerServerClaimsRegistry.DIRECTORY .. "/registry.tsv" -- Read-only snapshot name written only where the game accepted it.
SMBManagerServerClaimsRegistry.LEGACY_JOURNAL_FILE = SMBManagerServerClaimsRegistry.DIRECTORY .. "/registry.journal" -- Read-only journal name written only where the game accepted it.
SMBManagerServerClaimsRegistry.MAX_CLAIMS = 4096 -- Bounded registry size.
SMBManagerServerClaimsRegistry.MAX_PROPOSALS = 128 -- Bounded pending proposals.
SMBManagerServerClaimsRegistry.MAX_TEXT = 512 -- Bounded field size.
SMBManagerServerClaimsRegistry.MAX_JOURNAL_LINES = 8192 -- Bounded recovery input.
SMBManagerServerClaimsRegistry.MAX_PROPOSAL_AGE_MS = 120000 -- Pending proposal lifetime.
SMBManagerServerClaimsRegistry.MAX_TOMBSTONES = 8192 -- Bounded revocation history.
SMBManagerServerClaimsRegistry.MAX_REQUEST_TOKEN = 96 -- Idempotency token limit.
SMBManagerServerClaimsRegistry.MAX_REASON = 96 -- Revocation reason limit.
SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY = "SMB_ManagerServerVehicleClaim" -- Persistent vehicle marker key.
SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX = "SMB:V3:" -- Marker namespace.
SMBManagerServerClaimsRegistry.state = SMBManagerServerClaimsRegistry.state or {loaded = false, revision = 0, claims = {}, claimIds = {}, tombstones = {}, tombstoneIds = {}, requests = {}, proposals = {}, proposalIds = {}, loadError = nil, journalPending = false} -- In-memory state.

local function smbClaimsRegistryHex(value)
    local output = {}
    for index = 1, #value do
        table.insert(output, string.format("%02x", string.byte(value, index)))
    end
    return table.concat(output)
end

local function smbClaimsRegistryUnhex(value)
    if type(value) ~= "string" or #value % 2 ~= 0 or string.match(value, "^[0-9a-f]*$") == nil then
        return nil
    end
    local output = {}
    for index = 1, #value, 2 do
        table.insert(output, string.char(tonumber(string.sub(value, index, index + 1), 16)))
    end
    return table.concat(output)
end

local function smbClaimsRegistryXor32(left, right)
    local result = 0
    local bit = 1
    local a = math.floor(left or 0)
    local b = math.floor(right or 0)
    for _ = 1, 32 do
        if math.fmod(a, 2) ~= math.fmod(b, 2) then
            result = result + bit
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bit = bit * 2
    end
    return result
end

local function smbClaimsRegistryHash(value)
    if SMBManagerServerAudit and type(SMBManagerServerAudit.smbHash) == "function" then
        local ok, result = pcall(SMBManagerServerAudit.smbHash, value)
        if ok and type(result) == "string" and result ~= "" then
            return result
        end
    end
    local hash = 2166136261
    local modulus = 4294967296
    local text = tostring(value or "")
    for index = 1, #text do
        hash = smbClaimsRegistryXor32(hash, string.byte(text, index) or 0)
        hash = math.fmod(hash * 16777619, modulus)
    end
    local digits = "0123456789ABCDEF"
    local output = ""
    for _ = 1, 8 do
        local remainder = math.fmod(hash, 16)
        output = string.sub(digits, remainder + 1, remainder + 1) .. output
        hash = math.floor(hash / 16)
    end
    return output
end

local function smbClaimsRegistryIndexAdd(index, value)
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

local function smbClaimsRegistryIndexRemove(index, value)
    if type(index) ~= "table" then
        return
    end
    for position = #index, 1, -1 do
        if index[position] == value then
            table.remove(index, position)
        end
    end
end

local function smbClaimsRegistrySort(values, selector)
    for index = 2, #values do
        local current = values[index]
        local cursor = index - 1
        local currentValue = selector and selector(current) or current
        local cursorValue = selector and selector(values[cursor]) or values[cursor]
        while cursor >= 1 and tostring(cursorValue) > tostring(currentValue) do
            values[cursor + 1] = values[cursor]
            cursor = cursor - 1
            cursorValue = cursor >= 1 and (selector and selector(values[cursor]) or values[cursor]) or nil
        end
        values[cursor + 1] = current
    end
end

local function smbClaimsRegistryEnsureIndexes(state)
    state.claims = type(state.claims) == "table" and state.claims or {}
    state.tombstones = type(state.tombstones) == "table" and state.tombstones or {}
    state.requests = type(state.requests) == "table" and state.requests or {}
    state.proposals = type(state.proposals) == "table" and state.proposals or {}
    state.claimIds = type(state.claimIds) == "table" and state.claimIds or {}
    state.tombstoneIds = type(state.tombstoneIds) == "table" and state.tombstoneIds or {}
    state.proposalIds = type(state.proposalIds) == "table" and state.proposalIds or {}
end

function SMBManagerServerClaimsRegistry.smbRequestToken(value)
    return type(value) == "string"
        and #value >= 1
        and #value <= SMBManagerServerClaimsRegistry.MAX_REQUEST_TOKEN
        and string.match(value, "^[%w_.:-]+$") ~= nil
        and string.find(value, "..", 1, true) == nil
end

function SMBManagerServerClaimsRegistry.smbMarkerForClaim(claimId)
    if type(claimId) ~= "string" or #claimId == 0 then
        return nil
    end
    local marker = SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX .. claimId
    if #marker > SMBManagerServer.CLAIMS_MAX_MARKER or string.find(marker, "[%c|]", 1) then
        return nil
    end
    return marker
end

function SMBManagerServerClaimsRegistry.smbQualificationSeal(proposal)
    if type(proposal) ~= "table" then
        return nil
    end
    local version = tonumber(proposal.qualificationVersion)
    local revision = tonumber(proposal.qualificationRevision)
    if not version or version ~= math.floor(version) or version <= 0
        or not revision or revision ~= math.floor(revision) or revision < 0 then
        return nil
    end
    return smbClaimsRegistryHash(table.concat({
        "vehicle-live", tostring(version), tostring(revision),
        tostring(proposal.claimId or ""), tostring(proposal.ownerRef or ""),
        tostring(proposal.assetKey or ""), tostring(proposal.sqlId or ""),
        tostring(proposal.fingerprint or "")
    }, "|"))
end

function SMBManagerServerClaimsRegistry.smbLegacyRequest(claimId)
    return "legacy_" .. smbClaimsRegistryHash(claimId)
end

local function smbClaimsRegistryNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        if ok and type(value) == "number" and value == value then
            return math.floor(value)
        end
    end
    return 0
end

local function smbClaimsRegistryPruneProposals(state)
    smbClaimsRegistryEnsureIndexes(state)
    local now = smbClaimsRegistryNowMs()
    if now <= 0 then
        return
    end
    for position = #state.proposalIds, 1, -1 do
        local claimId = state.proposalIds[position]
        local proposal = state.proposals[claimId]
        if not proposal or (proposal.createdAtMs and proposal.createdAtMs > 0 and now - proposal.createdAtMs > SMBManagerServerClaimsRegistry.MAX_PROPOSAL_AGE_MS) then
            state.proposals[claimId] = nil
            table.remove(state.proposalIds, position)
        end
    end
end

local function smbClaimsRegistryAssetConflict(state, assetKey)
    smbClaimsRegistryEnsureIndexes(state)
    for _, claimId in ipairs(state.claimIds) do
        local claim = state.claims[claimId]
        if claim and claim.status == "active" and claim.assetKey == assetKey then
            return true, claimId
        end
    end
    for _, claimId in ipairs(state.proposalIds) do
        local proposal = state.proposals[claimId]
        if proposal and proposal.assetKey == assetKey then
            return true, claimId
        end
    end
    return false, nil
end

local function smbClaimsRegistryMigrate(path)
    if path ~= SMBManagerServerClaimsRegistry.SNAPSHOT_FILE and path ~= SMBManagerServerClaimsRegistry.JOURNAL_FILE then
        return nil
    end
    if type(SMBManagerServerPlayerHistory) ~= "table" or type(SMBManagerServerPlayerHistory.smbMigrate4223) ~= "function" then
        return nil
    end
    return SMBManagerServerPlayerHistory.smbMigrate4223(path, path == SMBManagerServerClaimsRegistry.JOURNAL_FILE, "crlf")
end

local function smbClaimsRegistryExists(path)
    local ok, reader = pcall(getFileReader, path, false)
    if not ok or not reader then
        return false
    end
    pcall(reader.close, reader)
    return true
end

local function smbClaimsRegistryReadLines(path, maximumLines, maximumBytes)
    local lines = {}
    if type(getFileReader) ~= "function" then
        return lines
    end
    smbClaimsRegistryMigrate(path)
    local ok, reader = pcall(getFileReader, path, false)
    if not ok or not reader then
        return lines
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
    return lines, overflow
end

local function smbClaimsRegistryAppend(path, line)
    if type(getFileWriter) ~= "function" or type(line) ~= "string" or #line > SMBManagerServerClaimsRegistry.MAX_TEXT * 8 then
        return false
    end
    smbClaimsRegistryMigrate(path)
    local ok, writer = pcall(getFileWriter, path, true, true)
    if not ok or not writer then
        return false
    end
    local callOk, result = pcall(writer.write, writer, line .. "\r\n")
    pcall(writer.close, writer)
    return callOk and result ~= false
end

local function smbClaimsRegistryRecordLine(claim)
    return table.concat({
        "claim", smbClaimsRegistryHex(claim.claimId), smbClaimsRegistryHex(claim.ownerRef),
        smbClaimsRegistryHex(claim.assetKey), smbClaimsRegistryHex(claim.sqlId),
        smbClaimsRegistryHex(claim.fingerprint), smbClaimsRegistryHex(claim.stabilityReceipt),
        smbClaimsRegistryHex(claim.marker), tostring(claim.createdRevision),
        smbClaimsRegistryHex(claim.requestToken)
    }, "|")
end

local function smbClaimsRegistryTombstoneLine(tombstone)
    return table.concat({
        "tombstone", smbClaimsRegistryHex(tombstone.claimId),
        smbClaimsRegistryHex(tombstone.ownerRef), smbClaimsRegistryHex(tombstone.assetKey),
        smbClaimsRegistryHex(tombstone.marker), smbClaimsRegistryHex(tombstone.reason),
        tostring(tombstone.revokedRevision), smbClaimsRegistryHex(tombstone.requestToken)
    }, "|")
end

local function smbClaimsRegistrySnapshotRecords(state)
    smbClaimsRegistryEnsureIndexes(state)
    local keys = {}
    for _, claimId in ipairs(state.claimIds) do
        table.insert(keys, claimId)
    end
    smbClaimsRegistrySort(keys)
    local records = {}
    for _, claimId in ipairs(keys) do
        local claim = state.claims[claimId]
        if claim and claim.status == "active" then
            table.insert(records, smbClaimsRegistryRecordLine(claim))
        end
    end
    local tombstoneKeys = {}
    for _, claimId in ipairs(state.tombstoneIds) do
        table.insert(tombstoneKeys, claimId)
    end
    smbClaimsRegistrySort(tombstoneKeys)
    for _, claimId in ipairs(tombstoneKeys) do
        local tombstone = state.tombstones[claimId]
        if tombstone and tombstone.status == "revoked" then
            table.insert(records, smbClaimsRegistryTombstoneLine(tombstone))
        end
    end
    return records
end

local function smbClaimsRegistryWriteSnapshot(state)
    if type(getFileWriter) ~= "function" or state.loadError ~= nil then
        return false
    end
    local records = smbClaimsRegistrySnapshotRecords(state)
    local body = table.concat(records, "\n")
    local header = "schema=" .. tostring(SMBManagerServerClaimsRegistry.SCHEMA)
        .. "|revision=" .. tostring(state.revision) .. "|checksum=" .. smbClaimsRegistryHash(body)
    smbClaimsRegistryMigrate(SMBManagerServerClaimsRegistry.SNAPSHOT_FILE)
    local ok, writer = pcall(getFileWriter, SMBManagerServerClaimsRegistry.SNAPSHOT_FILE, true, false)
    if not ok or not writer then
        return false
    end
    local callOk, result = pcall(writer.write, writer, header .. "\r\n")
    local writeOk = callOk and result ~= false
    for _, record in ipairs(records) do
        if writeOk then
            local recordCallOk, recordResult = pcall(writer.write, writer, record .. "\r\n")
            writeOk = recordCallOk and recordResult ~= false
        end
    end
    pcall(writer.close, writer)
    return writeOk
end

local function smbClaimsRegistryInstallClaim(state, record)
    if type(record) ~= "table" or type(record.claimId) ~= "string"
        or type(record.ownerRef) ~= "string" or type(record.assetKey) ~= "string"
        or type(record.sqlId) ~= "string" or type(record.fingerprint) ~= "string"
        or type(record.stabilityReceipt) ~= "string" then
        return false
    end
    record.marker = record.marker or SMBManagerServerClaimsRegistry.smbMarkerForClaim(record.claimId)
    record.requestToken = record.requestToken or SMBManagerServerClaimsRegistry.smbLegacyRequest(record.claimId)
    if not record.marker or not SMBManagerServerClaimsRegistry.smbRequestToken(record.requestToken) then
        return false
    end
    record.status = "active"
    state.claims[record.claimId] = record
    smbClaimsRegistryIndexAdd(state.claimIds, record.claimId)
    state.requests[record.requestToken] = {action = "commit", claimId = record.claimId, revision = record.createdRevision, status = "active"}
    return true
end

local function smbClaimsRegistryInstallTombstone(state, record)
    if type(record) ~= "table" or type(record.claimId) ~= "string"
        or type(record.ownerRef) ~= "string" or type(record.assetKey) ~= "string"
        or type(record.marker) ~= "string" or type(record.reason) ~= "string"
        or not SMBManagerServerClaimsRegistry.smbRequestToken(record.requestToken) then
        return false
    end
    record.status = "revoked"
    state.claims[record.claimId] = nil
    smbClaimsRegistryIndexRemove(state.claimIds, record.claimId)
    state.tombstones[record.claimId] = record
    smbClaimsRegistryIndexAdd(state.tombstoneIds, record.claimId)
    state.requests[record.requestToken] = {action = "revoke", claimId = record.claimId, revision = record.revokedRevision, status = "revoked"}
    return true
end

local function smbClaimsRegistryLoadSnapshotRecord(state, line, schema)
    if schema == SMBManagerServerClaimsRegistry.LEGACY_SCHEMA then
        local kind, claimIdHex, ownerRefHex, assetKeyHex, sqlIdHex, fingerprintHex, receiptHex, createdRevision = string.match(line, "^(claim)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
        if kind ~= "claim" then
            return false
        end
        return smbClaimsRegistryInstallClaim(state, {
            claimId = smbClaimsRegistryUnhex(claimIdHex), ownerRef = smbClaimsRegistryUnhex(ownerRefHex),
            assetKey = smbClaimsRegistryUnhex(assetKeyHex), sqlId = smbClaimsRegistryUnhex(sqlIdHex),
            fingerprint = smbClaimsRegistryUnhex(fingerprintHex), stabilityReceipt = smbClaimsRegistryUnhex(receiptHex),
            createdRevision = tonumber(createdRevision) or 0
        })
    end
    local kind = string.match(line, "^([^|]+)|")
    if kind == "claim" then
        local claimIdHex, ownerRefHex, assetKeyHex, sqlIdHex, fingerprintHex, receiptHex, markerHex, createdRevision, requestHex = string.match(line, "^claim|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
        return smbClaimsRegistryInstallClaim(state, {
            claimId = smbClaimsRegistryUnhex(claimIdHex), ownerRef = smbClaimsRegistryUnhex(ownerRefHex),
            assetKey = smbClaimsRegistryUnhex(assetKeyHex), sqlId = smbClaimsRegistryUnhex(sqlIdHex),
            fingerprint = smbClaimsRegistryUnhex(fingerprintHex), stabilityReceipt = smbClaimsRegistryUnhex(receiptHex),
            marker = smbClaimsRegistryUnhex(markerHex), createdRevision = tonumber(createdRevision) or 0,
            requestToken = smbClaimsRegistryUnhex(requestHex)
        })
    end
    if kind == "tombstone" then
        local claimIdHex, ownerRefHex, assetKeyHex, markerHex, reasonHex, revokedRevision, requestHex = string.match(line, "^tombstone|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
        return smbClaimsRegistryInstallTombstone(state, {
            claimId = smbClaimsRegistryUnhex(claimIdHex), ownerRef = smbClaimsRegistryUnhex(ownerRefHex),
            assetKey = smbClaimsRegistryUnhex(assetKeyHex), marker = smbClaimsRegistryUnhex(markerHex),
            reason = smbClaimsRegistryUnhex(reasonHex), revokedRevision = tonumber(revokedRevision) or 0,
            requestToken = smbClaimsRegistryUnhex(requestHex)
        })
    end
    return false
end

local function smbClaimsRegistryLoad(state)
    if state.loaded then
        return true
    end
    state.loaded = true
    smbClaimsRegistryEnsureIndexes(state)
    local snapshotLimit = SMBManagerServerClaimsRegistry.MAX_CLAIMS + SMBManagerServerClaimsRegistry.MAX_TOMBSTONES + 2
    smbClaimsRegistryMigrate(SMBManagerServerClaimsRegistry.SNAPSHOT_FILE)
    smbClaimsRegistryMigrate(SMBManagerServerClaimsRegistry.JOURNAL_FILE)
    local snapshotPath = SMBManagerServerClaimsRegistry.SNAPSHOT_FILE
    local journalPath = SMBManagerServerClaimsRegistry.JOURNAL_FILE
    local legacy = type(getFileReader) == "function" and not smbClaimsRegistryExists(snapshotPath) and not smbClaimsRegistryExists(journalPath)
        and (smbClaimsRegistryExists(SMBManagerServerClaimsRegistry.LEGACY_SNAPSHOT_FILE) or smbClaimsRegistryExists(SMBManagerServerClaimsRegistry.LEGACY_JOURNAL_FILE))
    if legacy then
        snapshotPath = SMBManagerServerClaimsRegistry.LEGACY_SNAPSHOT_FILE
        journalPath = SMBManagerServerClaimsRegistry.LEGACY_JOURNAL_FILE
    end
    local snapshot, snapshotOverflow = smbClaimsRegistryReadLines(snapshotPath, snapshotLimit, SMBManagerServerClaimsRegistry.MAX_TEXT * snapshotLimit)
    local snapshotRecords = {}
    local snapshotValid = #snapshot == 0
    local snapshotSchema = SMBManagerServerClaimsRegistry.SCHEMA
    if snapshotOverflow then
        state.loadError = "snapshot_too_large"
        snapshotValid = false
    end
    if #snapshot > 0 then
        local schema, revision, checksum = string.match(snapshot[1], "^schema=(%d+)|revision=(%d+)|checksum=([0-9A-F]+)$")
        snapshotSchema = tonumber(schema)
        if schema and (snapshotSchema == SMBManagerServerClaimsRegistry.SCHEMA or snapshotSchema == SMBManagerServerClaimsRegistry.LEGACY_SCHEMA) and checksum then
            state.revision = tonumber(revision) or state.revision
            for index = 2, #snapshot do
                table.insert(snapshotRecords, snapshot[index])
            end
            snapshotValid = smbClaimsRegistryHash(table.concat(snapshotRecords, "\n")) == checksum
        end
    end
    if snapshotValid then
        for _, line in ipairs(snapshotRecords) do
            if line ~= "" and not smbClaimsRegistryLoadSnapshotRecord(state, line, snapshotSchema) then
                state.loadError = "snapshot_record_invalid"
            end
        end
    elseif #snapshot > 0 then
        state.loadError = "snapshot_checksum_mismatch"
    end
    local prepared = {}
    local preparedIds = {}
    local committed = {}
    local committedIds = {}
    local aborted = {}
    local journal, journalOverflow = smbClaimsRegistryReadLines(journalPath, SMBManagerServerClaimsRegistry.MAX_JOURNAL_LINES, SMBManagerServerClaimsRegistry.MAX_TEXT * SMBManagerServerClaimsRegistry.MAX_JOURNAL_LINES)
    if legacy and (#snapshot > 0 or #journal > 0) then
        state.journalPending = true
        print("SMB Manager Server: vehicle claims read from the previous file names; the next save moves them.")
    end
    if journalOverflow then
        state.loadError = state.loadError or "journal_too_large"
    end
    local journalLimit = #journal
    if journalLimit > SMBManagerServerClaimsRegistry.MAX_JOURNAL_LINES then
        journalLimit = SMBManagerServerClaimsRegistry.MAX_JOURNAL_LINES
    end
    for index = 1, journalLimit do
        local line = journal[index]
        local handled = false
        local prepareKind, prepareTx, claimIdHex, ownerRefHex, assetKeyHex, sqlIdHex, fingerprintHex, receiptHex, revision = string.match(line, "^(prepare)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
        if prepareKind == "prepare" then
            local legacyClaimId = smbClaimsRegistryUnhex(claimIdHex)
            prepared[prepareTx] = {operation = "commit", claimId = legacyClaimId, ownerRef = smbClaimsRegistryUnhex(ownerRefHex), assetKey = smbClaimsRegistryUnhex(assetKeyHex), sqlId = smbClaimsRegistryUnhex(sqlIdHex), fingerprint = smbClaimsRegistryUnhex(fingerprintHex), stabilityReceipt = smbClaimsRegistryUnhex(receiptHex), marker = SMBManagerServerClaimsRegistry.smbMarkerForClaim(legacyClaimId), requestToken = SMBManagerServerClaimsRegistry.smbLegacyRequest(legacyClaimId), revision = tonumber(revision)}
            smbClaimsRegistryIndexAdd(preparedIds, prepareTx)
            handled = true
        else
            local txIdHex, requestHex, claimHex, ownerHex, assetHex, sqlHex, fingerprintHex3, receiptHex3, markerHex, revision3 = string.match(line, "^prepare3|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
            if txIdHex then
                prepared[txIdHex] = {operation = "commit", requestToken = smbClaimsRegistryUnhex(requestHex), claimId = smbClaimsRegistryUnhex(claimHex), ownerRef = smbClaimsRegistryUnhex(ownerHex), assetKey = smbClaimsRegistryUnhex(assetHex), sqlId = smbClaimsRegistryUnhex(sqlHex), fingerprint = smbClaimsRegistryUnhex(fingerprintHex3), stabilityReceipt = smbClaimsRegistryUnhex(receiptHex3), marker = smbClaimsRegistryUnhex(markerHex), revision = tonumber(revision3)}
                smbClaimsRegistryIndexAdd(preparedIds, txIdHex)
                handled = true
            else
                local revokeTx, revokeRequest, revokeClaim, revokeOwner, revokeAsset, revokeMarker, revokeReason, revokeRevision = string.match(line, "^revoke3|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
                if revokeTx then
                    prepared[revokeTx] = {operation = "revoke", requestToken = smbClaimsRegistryUnhex(revokeRequest), claimId = smbClaimsRegistryUnhex(revokeClaim), ownerRef = smbClaimsRegistryUnhex(revokeOwner), assetKey = smbClaimsRegistryUnhex(revokeAsset), marker = smbClaimsRegistryUnhex(revokeMarker), reason = smbClaimsRegistryUnhex(revokeReason), revision = tonumber(revokeRevision)}
                    smbClaimsRegistryIndexAdd(preparedIds, revokeTx)
                    handled = true
                end
            end
        end
        if not handled then
            local commitKind, commitTx, commitRevision = string.match(line, "^(commit)|([^|]+)|([^|]+)$")
            if commitKind == "commit" then
                committed[commitTx] = tonumber(commitRevision)
                smbClaimsRegistryIndexAdd(committedIds, commitTx)
                handled = true
            else
                local abortKind, abortTx = string.match(line, "^(abort)|([^|]+)$")
                if abortKind == "abort" then
                    aborted[abortTx] = true
                    handled = true
                end
            end
        end
        if not handled and line ~= "" then
            state.loadError = state.loadError or "journal_record_invalid"
        end
    end
    for _, txIdHex in ipairs(committedIds) do
        local revision = committed[txIdHex]
        local record = prepared[txIdHex]
        if record and not aborted[txIdHex] then
            local installed = false
            if record.operation == "commit" then
                record.createdRevision = revision or record.revision or 0
                installed = smbClaimsRegistryInstallClaim(state, record)
            elseif record.operation == "revoke" then
                record.revokedRevision = revision or record.revision or 0
                installed = smbClaimsRegistryInstallTombstone(state, record)
            end
            if not installed then
                state.loadError = state.loadError or "journal_record_invalid"
            end
            local recoveredRevision = revision or record.revision or state.revision
            if installed and recoveredRevision > state.revision then
                state.revision = recoveredRevision
            end
        elseif not aborted[txIdHex] then
            state.loadError = state.loadError or "journal_orphan_commit"
        end
    end
    return true
end

function SMBManagerServerClaimsRegistry.smbActor(player)
    local identity = SMBManagerServer.smbClaimsStrongOwnerFromPlayer and SMBManagerServer.smbClaimsStrongOwnerFromPlayer(player) or nil
    return identity and identity.ownerRef or nil
end

function SMBManagerServerClaimsRegistry.smbAdmin(player)
    if not player or type(player.getAccessLevel) ~= "function" then
        return false
    end
    local ok, accessLevel = pcall(player.getAccessLevel, player)
    return ok and tostring(accessLevel or "") == "admin"
end

local function smbClaimsRegistryLoadedVehicle(sqlId, vehicleId)
    local function smbClaimsRegistryMatchesVehicle(vehicle)
        if not vehicle or type(vehicle.getSqlId) ~= "function" then
            return false
        end
        local okId, actualId = pcall(vehicle.getSqlId, vehicle)
        return okId and tonumber(actualId) == tonumber(sqlId)
    end
    local runtimeId = tonumber(vehicleId)
    if runtimeId and runtimeId == math.floor(runtimeId) and runtimeId >= 0
        and runtimeId <= 32767 and type(getVehicleById) == "function" then
        local okVehicle, runtimeVehicle = pcall(getVehicleById, runtimeId)
        if okVehicle and smbClaimsRegistryMatchesVehicle(runtimeVehicle) then
            return runtimeVehicle
        end
    end
    if type(getCell) ~= "function" then
        return nil
    end
    local okCell, cell = pcall(getCell)
    if not okCell or not cell or type(cell.getVehicles) ~= "function" then
        return nil
    end
    local okVehicles, vehicles = pcall(cell.getVehicles, cell)
    if not okVehicles or not vehicles then
        return nil
    end
    if type(vehicles.iterator) == "function" then
        local okIterator, iterator = pcall(vehicles.iterator, vehicles)
        if okIterator and iterator then
            while iterator:hasNext() do
                local vehicle = iterator:next()
                if smbClaimsRegistryMatchesVehicle(vehicle) then
                    return vehicle
                end
            end
        end
    end
    if type(vehicles.size) == "function" and type(vehicles.get) == "function" then
        local okSize, size = pcall(vehicles.size, vehicles)
        size = tonumber(okSize and size or nil)
        if size then
            for index = 0, size - 1 do
                local okVehicle, vehicle = pcall(vehicles.get, vehicles, index)
                if okVehicle and smbClaimsRegistryMatchesVehicle(vehicle) then
                    return vehicle
                end
            end
        end
    end
    return nil
end

local function smbClaimsRegistryLocatorRuntimeId(locator)
    local runtimeId = type(locator) == "table" and tonumber(locator.vehicleId) or nil
    if runtimeId and runtimeId == math.floor(runtimeId) and runtimeId >= 0 and runtimeId <= 32767 then
        return runtimeId
    end
    return nil
end

function SMBManagerServerClaimsRegistry.smbVehicleFingerprint(vehicle)
    if not vehicle then
        return nil
    end
    local function smbClaimsRegistryReadVehicleValue(method, fallback)
        if type(vehicle[method]) ~= "function" then
            return fallback
        end
        local ok, value = pcall(vehicle[method], vehicle)
        return ok and value or fallback
    end
    return tostring(smbClaimsRegistryReadVehicleValue("getScriptName", "unknown")) .. ","
        .. string.format("%.1f", tonumber(smbClaimsRegistryReadVehicleValue("getX", 0)) or 0) .. ","
        .. string.format("%.1f", tonumber(smbClaimsRegistryReadVehicleValue("getY", 0)) or 0) .. ","
        .. string.format("%.1f", tonumber(smbClaimsRegistryReadVehicleValue("getZ", 0)) or 0)
end

function SMBManagerServerClaimsRegistry.smbVehicleModData(vehicle)
    if not vehicle or type(vehicle.getModData) ~= "function" then
        return nil
    end
    local ok, modData = pcall(vehicle.getModData, vehicle)
    return ok and type(modData) == "table" and modData or nil
end

function SMBManagerServerClaimsRegistry.smbReadVehicleMarker(vehicle)
    local modData = SMBManagerServerClaimsRegistry.smbVehicleModData(vehicle)
    local marker = modData and modData[SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY] or nil
    if marker == nil then
        return nil, nil
    end
    if type(marker) ~= "string" or #marker > SMBManagerServer.CLAIMS_MAX_MARKER
        or string.sub(marker, 1, #SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX) ~= SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX then
        return nil, "vehicle_marker_invalid"
    end
    return marker, nil
end

function SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(vehicle, marker)
    if marker ~= nil and (type(marker) ~= "string" or #marker > SMBManagerServer.CLAIMS_MAX_MARKER
        or string.sub(marker, 1, #SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX) ~= SMBManagerServerClaimsRegistry.VEHICLE_MARKER_PREFIX) then
        return false, "vehicle_marker_invalid"
    end
    local modData = SMBManagerServerClaimsRegistry.smbVehicleModData(vehicle)
    if not modData then
        return false, "vehicle_moddata_unavailable"
    end
    local previous = modData[SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY]
    modData[SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY] = marker
    if type(smbManagerServerQueueVehicleUpdate) ~= "function" then
        modData[SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY] = previous
        return false, "vehicle_persistence_unavailable"
    end
    local updateOk, updateResult = pcall(smbManagerServerQueueVehicleUpdate, vehicle)
    if not updateOk or updateResult ~= "ok:queued" then
        modData[SMBManagerServerClaimsRegistry.VEHICLE_MARKER_KEY] = previous
        return false, "vehicle_persistence_failed"
    end
    return true, previous
end

function SMBManagerServerClaimsRegistry.smbResolveLoadedVehicle(locator)
    if type(locator) ~= "table" then
        return nil, "vehicle_locator_invalid"
    end
    local sqlId = tonumber(locator.sqlId)
    if not sqlId or sqlId <= 0 or sqlId ~= math.floor(sqlId) then
        return nil, "vehicle_sql_id_invalid"
    end
    local vehicle = smbClaimsRegistryLoadedVehicle(sqlId, smbClaimsRegistryLocatorRuntimeId(locator))
    if not vehicle then
        return nil, "vehicle_not_loaded"
    end
    local function smbClaimsRegistryReadVehicleValue(method)
        if type(vehicle[method]) ~= "function" then
            return nil
        end
        local ok, value = pcall(vehicle[method], vehicle)
        return ok and value or nil
    end
    local actualScript = smbClaimsRegistryReadVehicleValue("getScriptName")
    local actualX = smbClaimsRegistryReadVehicleValue("getX")
    local actualY = smbClaimsRegistryReadVehicleValue("getY")
    local actualZ = smbClaimsRegistryReadVehicleValue("getZ")
    if type(actualScript) ~= "string" or type(actualX) ~= "number" or type(actualY) ~= "number" or type(actualZ) ~= "number" then
        return nil, "vehicle_fingerprint_unavailable"
    end
    local worldName = "unknown"
    if type(getCurrentSaveName) == "function" then
        local worldOk, worldValue = pcall(getCurrentSaveName)
        if worldOk and type(worldValue) == "string" and worldValue ~= "" then
            worldName = worldValue
        end
    end
    local candidate, reason = SMBManagerServer.smbClaimsVehicleCandidate({
        worldName = worldName,
        sqlId = sqlId,
        vehicleId = smbClaimsRegistryReadVehicleValue("getId"),
        script = actualScript,
        x = actualX,
        y = actualY,
        z = actualZ
    })
    if not candidate or candidate.ok ~= true then
        return nil, reason or "vehicle_candidate_failed"
    end
    return {candidate = candidate, fingerprint = SMBManagerServerClaimsRegistry.smbVehicleFingerprint(vehicle), runtimeId = candidate.locator.vehicleId, vehicle = vehicle}, nil
end

function SMBManagerServerClaimsRegistry.smbClaimIdSelector(value)
    return value.claimId
end

function SMBManagerServerClaimsRegistry.smbValidateActiveVehicle(claim)
    if type(claim) ~= "table" or claim.status ~= "active" or type(claim.sqlId) ~= "string"
        or type(claim.assetKey) ~= "string" or type(claim.fingerprint) ~= "string" then
        return false, "claim_record_invalid"
    end
    local resolved, reason = SMBManagerServerClaimsRegistry.smbResolveLoadedVehicle({sqlId = claim.sqlId})
    if not resolved then
        return false, reason or "vehicle_not_loaded"
    end
    if resolved.candidate.key ~= claim.assetKey then
        return false, "vehicle_asset_mismatch"
    end
    if resolved.fingerprint ~= claim.fingerprint then
        return false, "vehicle_fingerprint_mismatch"
    end
    local marker, markerReason = SMBManagerServerClaimsRegistry.smbReadVehicleMarker(resolved.vehicle)
    if markerReason then
        return false, markerReason
    end
    if claim.marker and marker ~= claim.marker then
        return false, marker and "vehicle_marker_conflict" or "vehicle_marker_missing"
    end
    return true, resolved
end

function SMBManagerServerClaimsRegistry.smbReadForPlayer(player)
    local state = SMBManagerServerClaimsRegistry.state
    smbClaimsRegistryLoad(state)
    if state.loadError ~= nil then
        return {schema = SMBManagerServerClaimsRegistry.SCHEMA, revision = state.revision, claims = {}, ok = false, reason = "registry_integrity_failed"}
    end
    smbClaimsRegistryEnsureIndexes(state)
    local ownerRef = SMBManagerServerClaimsRegistry.smbActor(player)
    local admin = SMBManagerServerClaimsRegistry.smbAdmin(player)
    local output = {}
    local tombstoneOutput = {}
    for _, claimId in ipairs(state.claimIds) do
        local claim = state.claims[claimId]
        if claim and claim.status == "active" and (admin or claim.ownerRef == ownerRef) then
            table.insert(output, {
                claimId = claim.claimId,
                assetKey = claim.assetKey,
                sqlId = claim.sqlId,
                fingerprint = admin and claim.fingerprint or nil,
                ownerRef = admin and claim.ownerRef or nil,
                stabilityReceipt = admin and claim.stabilityReceipt or nil,
                createdRevision = claim.createdRevision
            })
        end
    end
    for _, claimId in ipairs(state.tombstoneIds) do
        local tombstone = state.tombstones[claimId]
        if tombstone and tombstone.status == "revoked" and (admin or tombstone.ownerRef == ownerRef) then
            table.insert(tombstoneOutput, {
                claimId = tombstone.claimId,
                assetKey = tombstone.assetKey,
                ownerRef = admin and tombstone.ownerRef or nil,
                reason = tombstone.reason,
                revokedRevision = tombstone.revokedRevision
            })
        end
    end
    smbClaimsRegistrySort(output, SMBManagerServerClaimsRegistry.smbClaimIdSelector)
    smbClaimsRegistrySort(tombstoneOutput, SMBManagerServerClaimsRegistry.smbClaimIdSelector)
    return {schema = SMBManagerServerClaimsRegistry.SCHEMA, revision = state.revision, claims = output, tombstones = tombstoneOutput}
end

function SMBManagerServerClaimsRegistry.smbProposeVehicle(player, candidate, fingerprint, vehicle)
    local state = SMBManagerServerClaimsRegistry.state
    smbClaimsRegistryLoad(state)
    smbClaimsRegistryPruneProposals(state)
    if state.loadError ~= nil then
        return nil, "registry_integrity_failed"
    end
    smbClaimsRegistryEnsureIndexes(state)
    local proposalCount = #state.proposalIds
    if type(candidate) ~= "table" or candidate.ok ~= true or candidate.claimable ~= false then
        return nil, "candidate_invalid"
    end
    if candidate.confidence ~= SMBManagerServer.CLAIMS_CONFIDENCE_CANDIDATE
        or candidate.authority ~= SMBManagerServer.CLAIMS_AUTHORITY_UNVERIFIED
        or candidate.requiresStabilityProof ~= true
        or type(candidate.locator) ~= "table"
        or type(candidate.locator.sqlId) ~= "string" then
        return nil, "candidate_contract_invalid"
    end
    local canonicalCandidate, canonicalReason = SMBManagerServer.smbClaimsVehicleCandidate({
        worldRef = candidate.worldRef,
        sqlId = candidate.locator.sqlId
    })
    if not canonicalCandidate or canonicalCandidate.ok ~= true or canonicalCandidate.key ~= candidate.key then
        return nil, canonicalReason or "candidate_key_invalid"
    end
    local keyValid, keyReason = SMBManagerServer.smbClaimsValidAssetKey(candidate.key)
    if not keyValid then
        return nil, keyReason or "candidate_key_invalid"
    end
    if type(fingerprint) ~= "string" or fingerprint == "" or #fingerprint > SMBManagerServerClaimsRegistry.MAX_TEXT then
        return nil, "fingerprint_required"
    end
    if vehicle then
        local marker, markerReason = SMBManagerServerClaimsRegistry.smbReadVehicleMarker(vehicle)
        if markerReason then
            return nil, markerReason
        end
        if marker then
            return nil, "vehicle_marker_conflict"
        end
    end
    if string.find(fingerprint, "[%c]", 1) then
        return nil, "fingerprint_invalid"
    end
    local ownerRef = SMBManagerServerClaimsRegistry.smbActor(player)
    if not ownerRef then
        return nil, "strong_identity_required"
    end
    local policy = SMBManagerServerVehicleClaimPolicy
    local policyAvailable = type(policy) == "table" and type(policy.smbEvaluate) == "function"
    if not policyAvailable and type(isServer) == "function" and isServer() then
        return nil, "vehicle_claim_policy_unavailable"
    end
    local conflict, conflictId = smbClaimsRegistryAssetConflict(state, candidate.key)
    if conflict then
        local existingProposal = state.proposals[conflictId]
        if existingProposal and existingProposal.ownerRef == ownerRef
            and existingProposal.fingerprint == fingerprint and policyAvailable then
            local retryOk, retryQualification, retryReason = pcall(policy.smbEvaluate, player, {
                candidate = candidate,
                fingerprint = fingerprint,
                vehicle = vehicle
            }, state, "repropose", existingProposal.claimId)
            if retryOk and type(retryQualification) == "table" then
                return existingProposal, nil
            end
            return nil, retryOk and (retryReason or "vehicle_not_eligible") or "vehicle_eligibility_failed"
        end
        return nil, "asset_already_claimed:" .. tostring(conflictId)
    end
    if proposalCount >= SMBManagerServerClaimsRegistry.MAX_PROPOSALS then
        return nil, "proposal_limit"
    end
    local qualification = nil
    local qualificationReason = nil
    if policyAvailable then
        local policyOk = nil
        policyOk, qualification, qualificationReason = pcall(policy.smbEvaluate, player, {
            candidate = candidate,
            fingerprint = fingerprint,
            vehicle = vehicle
        }, state, "propose", nil)
        if not policyOk or type(qualification) ~= "table" then
            return nil, policyOk and (qualificationReason or "vehicle_not_eligible") or "vehicle_eligibility_failed"
        end
    end
    if qualification and qualification.ownerRef ~= ownerRef then
        return nil, "owner_identity_mismatch"
    end
    local claimId = type(getRandomUUID) == "function" and getRandomUUID() or nil
    if type(claimId) ~= "string" or claimId == "" then
        return nil, "claim_id_unavailable"
    end
    local proposal = {
        schema = SMBManagerServerClaimsRegistry.SCHEMA,
        claimId = "smb-claim-" .. smbClaimsRegistryHex(claimId),
        ownerRef = ownerRef,
        assetKey = candidate.key,
        sqlId = candidate.locator and candidate.locator.sqlId or nil,
        fingerprint = fingerprint,
        status = "proposed",
        authority = "server",
        requiresStabilityProof = qualification == nil,
        qualificationVersion = qualification and qualification.version or nil,
        qualificationRevision = qualification and qualification.revision or nil,
        createdAtMs = smbClaimsRegistryNowMs()
    }
    if qualification then
        proposal.stabilityReceipt = "vehicle-live-v" .. tostring(qualification.version)
        proposal.qualificationSeal = SMBManagerServerClaimsRegistry.smbQualificationSeal(proposal)
        proposal.stabilitySeal = smbClaimsRegistryHash(table.concat({proposal.claimId, proposal.ownerRef, proposal.assetKey, proposal.sqlId, proposal.fingerprint, proposal.stabilityReceipt}, "|"))
        if not proposal.qualificationSeal or not proposal.stabilitySeal then
            return nil, "vehicle_qualification_failed"
        end
    end
    state.proposals[proposal.claimId] = proposal
    smbClaimsRegistryIndexAdd(state.proposalIds, proposal.claimId)
    return proposal, nil
end

function SMBManagerServerClaimsRegistry.smbCommitVehicle(proposal)
    local state = SMBManagerServerClaimsRegistry.state
    local loadOk = smbClaimsRegistryLoad(state)
    if loadOk ~= true or state.loadError ~= nil then
        return nil, "registry_integrity_failed"
    end
    smbClaimsRegistryPruneProposals(state)
    if type(proposal) ~= "table" or proposal.status ~= "proposed" then
        return nil, "stability_proof_required"
    end
    local issued = state.proposals[proposal.claimId]
    if not issued or issued ~= proposal or proposal.requiresStabilityProof ~= false then
        return nil, "stability_proof_required"
    end
    if type(proposal.claimId) ~= "string" or type(proposal.ownerRef) ~= "string" or type(proposal.assetKey) ~= "string" then
        return nil, "proposal_invalid"
    end
    if type(proposal.sqlId) ~= "string" or proposal.sqlId == "" or string.match(proposal.sqlId, "^%d+$") == nil
        or type(proposal.fingerprint) ~= "string" or proposal.fingerprint == ""
        or string.find(proposal.fingerprint, "[%c]", 1)
        or type(proposal.stabilityReceipt) ~= "string" or proposal.stabilityReceipt == ""
        or type(proposal.stabilitySeal) ~= "string" or proposal.stabilitySeal == "" then
        return nil, "proposal_invalid"
    end
    local expectedSeal = smbClaimsRegistryHash(table.concat({proposal.claimId, proposal.ownerRef, proposal.assetKey, proposal.sqlId, proposal.fingerprint, proposal.stabilityReceipt}, "|"))
    if proposal.stabilitySeal ~= expectedSeal then
        return nil, "stability_binding_mismatch"
    end
    if proposal.qualificationVersion ~= nil then
        if proposal.qualificationSeal ~= SMBManagerServerClaimsRegistry.smbQualificationSeal(proposal) then
            return nil, "vehicle_qualification_mismatch"
        end
    end
    proposal.marker = proposal.marker or SMBManagerServerClaimsRegistry.smbMarkerForClaim(proposal.claimId)
    proposal.requestToken = proposal.requestToken or SMBManagerServerClaimsRegistry.smbLegacyRequest(proposal.claimId)
    if not proposal.marker or not SMBManagerServerClaimsRegistry.smbRequestToken(proposal.requestToken) then
        return nil, "transaction_contract_invalid"
    end
    local conflict, conflictId = smbClaimsRegistryAssetConflict(state, proposal.assetKey)
    if conflict and conflictId ~= proposal.claimId then
        return nil, "asset_already_claimed:" .. tostring(conflictId)
    end
    if state.claims[proposal.claimId] then
        return nil, "claim_conflict"
    end
    smbClaimsRegistryEnsureIndexes(state)
    local count = #state.claimIds
    if count >= SMBManagerServerClaimsRegistry.MAX_CLAIMS then
        return nil, "registry_full"
    end
    state.revision = state.revision + 1
    local claim = {
        claimId = proposal.claimId, ownerRef = proposal.ownerRef, assetKey = proposal.assetKey,
        sqlId = proposal.sqlId, fingerprint = proposal.fingerprint, stabilityReceipt = proposal.stabilityReceipt,
        marker = proposal.marker, requestToken = proposal.requestToken,
        createdRevision = state.revision, status = "active"
    }
    local transactionId = type(getRandomUUID) == "function" and getRandomUUID() or nil
    if type(transactionId) ~= "string" or transactionId == "" then
        state.revision = state.revision - 1
        return nil, "transaction_id_unavailable"
    end
    local transactionHex = smbClaimsRegistryHex(transactionId)
    local prepare = "prepare3|" .. transactionHex .. "|" .. smbClaimsRegistryHex(proposal.requestToken)
        .. "|" .. smbClaimsRegistryHex(proposal.claimId) .. "|" .. smbClaimsRegistryHex(proposal.ownerRef)
        .. "|" .. smbClaimsRegistryHex(proposal.assetKey) .. "|" .. smbClaimsRegistryHex(proposal.sqlId or "")
        .. "|" .. smbClaimsRegistryHex(proposal.fingerprint or "") .. "|" .. smbClaimsRegistryHex(proposal.stabilityReceipt or "")
        .. "|" .. smbClaimsRegistryHex(proposal.marker)
        .. "|" .. tostring(state.revision)
    if not smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, prepare) then
        state.revision = state.revision - 1
        return nil, "journal_prepare_failed"
    end
    if not smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, "commit|" .. transactionHex .. "|" .. tostring(state.revision)) then
        state.revision = state.revision - 1
        smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, "abort|" .. transactionHex)
        return nil, "journal_commit_failed"
    end
    state.claims[proposal.claimId] = claim
    smbClaimsRegistryIndexAdd(state.claimIds, proposal.claimId)
    state.requests[proposal.requestToken] = {action = "commit", claimId = proposal.claimId, revision = state.revision, status = "active"}
    local snapshotWritten = smbClaimsRegistryWriteSnapshot(state)
    state.proposals[proposal.claimId] = nil
    smbClaimsRegistryIndexRemove(state.proposalIds, proposal.claimId)
    if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
        SMBManagerServerAudit.smbEmit("integrity", "vehicle_claim_committed", proposal.ownerRef, {claimId = proposal.claimId, assetKey = proposal.assetKey, snapshotWritten = snapshotWritten}, {result = "success"})
    end
    if not snapshotWritten then
        state.journalPending = true
    end
    return {schema = SMBManagerServerClaimsRegistry.SCHEMA, claimId = proposal.claimId, revision = state.revision, status = "active", durability = snapshotWritten and "snapshot_and_journal" or "journal_only"}, nil
end

local function smbClaimsRegistryIdempotentResult(state, action, claimId, requestToken, ownerRef, admin)
    if not SMBManagerServerClaimsRegistry.smbRequestToken(requestToken) then
        return nil, "request_token_invalid"
    end
    local prior = state.requests[requestToken]
    if not prior then
        return false, nil
    end
    if prior.action ~= action or prior.claimId ~= claimId then
        return nil, "request_token_conflict"
    end
    local record = action == "commit" and state.claims[claimId] or state.tombstones[claimId]
    if not record or (not admin and record.ownerRef ~= ownerRef) then
        return nil, "request_token_conflict"
    end
    return {
        schema = SMBManagerServerClaimsRegistry.SCHEMA,
        claimId = claimId,
        revision = prior.revision,
        status = prior.status,
        durability = "idempotent_replay"
    }, nil
end

function SMBManagerServerClaimsRegistry.smbCommitVehicleAuthorized(player, claimId, requestToken, expectedRevision)
    local state = SMBManagerServerClaimsRegistry.state
    local loadOk = smbClaimsRegistryLoad(state)
    if loadOk ~= true or state.loadError ~= nil then
        return nil, "registry_integrity_failed"
    end
    local ownerRef = SMBManagerServerClaimsRegistry.smbActor(player)
    if not ownerRef then
        return nil, "strong_identity_required"
    end
    local replay, replayReason = smbClaimsRegistryIdempotentResult(state, "commit", claimId, requestToken, ownerRef, false)
    if replay or replayReason then
        return replay, replayReason
    end
    local revision = tonumber(expectedRevision)
    if not revision or revision ~= math.floor(revision) or revision ~= state.revision then
        return nil, "revision_conflict"
    end
    local proposal = state.proposals[claimId]
    if not proposal or proposal.ownerRef ~= ownerRef then
        return nil, "proposal_unknown"
    end
    if proposal.requiresStabilityProof ~= false then
        return nil, "stability_proof_required"
    end
    local resolved, resolvedReason = SMBManagerServerClaimsRegistry.smbResolveLoadedVehicle({sqlId = proposal.sqlId})
    if not resolved then
        return nil, resolvedReason or "vehicle_not_loaded"
    end
    if resolved.candidate.key ~= proposal.assetKey or resolved.fingerprint ~= proposal.fingerprint then
        return nil, "vehicle_identity_mismatch"
    end
    if proposal.qualificationVersion ~= nil then
        local policy = SMBManagerServerVehicleClaimPolicy
        if type(policy) ~= "table" or type(policy.smbEvaluate) ~= "function" then
            return nil, "vehicle_claim_policy_unavailable"
        end
        if tonumber(proposal.qualificationRevision) ~= state.revision
            or proposal.qualificationSeal ~= SMBManagerServerClaimsRegistry.smbQualificationSeal(proposal) then
            return nil, "vehicle_qualification_mismatch"
        end
        local policyOk, qualification, qualificationReason = pcall(policy.smbEvaluate, player, resolved, state, "commit", proposal.claimId)
        if not policyOk or type(qualification) ~= "table" then
            return nil, policyOk and (qualificationReason or "vehicle_not_eligible") or "vehicle_eligibility_failed"
        end
        if qualification.ownerRef ~= proposal.ownerRef or qualification.assetKey ~= proposal.assetKey
            or qualification.sqlId ~= proposal.sqlId or qualification.fingerprint ~= proposal.fingerprint
            or tonumber(qualification.revision) ~= state.revision
            or tonumber(qualification.version) ~= tonumber(proposal.qualificationVersion) then
            return nil, "vehicle_qualification_mismatch"
        end
    end
    local currentMarker, markerReason = SMBManagerServerClaimsRegistry.smbReadVehicleMarker(resolved.vehicle)
    if markerReason then
        return nil, markerReason
    end
    if currentMarker then
        return nil, "vehicle_marker_conflict"
    end
    local marker = SMBManagerServerClaimsRegistry.smbMarkerForClaim(proposal.claimId)
    if not marker then
        return nil, "vehicle_marker_invalid"
    end
    local markerWritten, previousMarker = SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, marker)
    if not markerWritten then
        return nil, previousMarker or "vehicle_marker_write_failed"
    end
    proposal.marker = marker
    proposal.requestToken = requestToken
    local result, commitReason = SMBManagerServerClaimsRegistry.smbCommitVehicle(proposal)
    if not result then
        local restored = SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, previousMarker)
        proposal.marker = nil
        proposal.requestToken = nil
        if not restored then
            state.loadError = "vehicle_marker_rollback_failed"
            return nil, state.loadError
        end
        return nil, commitReason or "commit_failed"
    end
    return result, nil
end

function SMBManagerServerClaimsRegistry.smbRevokeVehicleAuthorized(player, claimId, requestToken, expectedRevision, reason)
    local state = SMBManagerServerClaimsRegistry.state
    local loadOk = smbClaimsRegistryLoad(state)
    if loadOk ~= true or state.loadError ~= nil then
        return nil, "registry_integrity_failed"
    end
    local ownerRef = SMBManagerServerClaimsRegistry.smbActor(player)
    local admin = SMBManagerServerClaimsRegistry.smbAdmin(player)
    if not ownerRef then
        return nil, "strong_identity_required"
    end
    local replay, replayReason = smbClaimsRegistryIdempotentResult(state, "revoke", claimId, requestToken, ownerRef, admin)
    if replay or replayReason then
        return replay, replayReason
    end
    local revision = tonumber(expectedRevision)
    if not revision or revision ~= math.floor(revision) or revision ~= state.revision then
        return nil, "revision_conflict"
    end
    local claim = state.claims[claimId]
    if not claim or claim.status ~= "active" then
        return nil, "claim_not_active"
    end
    if not admin and claim.ownerRef ~= ownerRef then
        return nil, "claim_owner_required"
    end
    if not state.tombstones[claimId] and #state.tombstoneIds >= SMBManagerServerClaimsRegistry.MAX_TOMBSTONES then
        return nil, "tombstone_limit"
    end
    if type(reason) ~= "string" or #reason < 1 or #reason > SMBManagerServerClaimsRegistry.MAX_REASON
        or string.match(reason, "^[%w _.-]+$") == nil then
        return nil, "revocation_reason_invalid"
    end
    local validVehicle, resolved = SMBManagerServerClaimsRegistry.smbValidateActiveVehicle(claim)
    if not validVehicle then
        return nil, resolved or "vehicle_identity_mismatch"
    end
    local markerCleared, previousMarker = SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, nil)
    if not markerCleared then
        return nil, previousMarker or "vehicle_marker_clear_failed"
    end
    local transactionId = type(getRandomUUID) == "function" and getRandomUUID() or nil
    if type(transactionId) ~= "string" or transactionId == "" then
        SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, previousMarker)
        return nil, "transaction_id_unavailable"
    end
    local nextRevision = state.revision + 1
    local transactionHex = smbClaimsRegistryHex(transactionId)
    local prepare = "revoke3|" .. transactionHex .. "|" .. smbClaimsRegistryHex(requestToken)
        .. "|" .. smbClaimsRegistryHex(claim.claimId) .. "|" .. smbClaimsRegistryHex(claim.ownerRef)
        .. "|" .. smbClaimsRegistryHex(claim.assetKey) .. "|" .. smbClaimsRegistryHex(claim.marker)
        .. "|" .. smbClaimsRegistryHex(reason) .. "|" .. tostring(nextRevision)
    if not smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, prepare) then
        SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, previousMarker)
        return nil, "journal_prepare_failed"
    end
    if not smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, "commit|" .. transactionHex .. "|" .. tostring(nextRevision)) then
        smbClaimsRegistryAppend(SMBManagerServerClaimsRegistry.JOURNAL_FILE, "abort|" .. transactionHex)
        local restored = SMBManagerServerClaimsRegistry.smbPersistVehicleMarker(resolved.vehicle, previousMarker)
        if not restored then
            state.loadError = "vehicle_marker_rollback_failed"
            return nil, state.loadError
        end
        return nil, "journal_commit_failed"
    end
    state.revision = nextRevision
    local tombstone = {
        claimId = claim.claimId, ownerRef = claim.ownerRef, assetKey = claim.assetKey,
        marker = claim.marker, reason = reason, revokedRevision = nextRevision,
        requestToken = requestToken, status = "revoked"
    }
    smbClaimsRegistryInstallTombstone(state, tombstone)
    local snapshotWritten = smbClaimsRegistryWriteSnapshot(state)
    if SMBManagerServerAudit and SMBManagerServerAudit.smbEmit then
        SMBManagerServerAudit.smbEmit("integrity", "vehicle_claim_revoked", ownerRef, {claimId = claim.claimId, assetKey = claim.assetKey, snapshotWritten = snapshotWritten}, {result = "success", reason = reason})
    end
    if not snapshotWritten then
        state.journalPending = true
    end
    return {schema = SMBManagerServerClaimsRegistry.SCHEMA, claimId = claim.claimId, revision = nextRevision, status = "revoked", durability = snapshotWritten and "snapshot_and_journal" or "journal_only"}, nil
end

function SMBManagerServerClaimsRegistry.smbAttachStabilityProof(proposal, evidence)
    if type(SMBManagerServerVehicleClaimPolicy) == "table"
        and type(isServer) == "function" and isServer() then
        return false, "synthetic_proof_disabled"
    end
    local state = SMBManagerServerClaimsRegistry.state
    local loadOk = smbClaimsRegistryLoad(state)
    if loadOk ~= true or state.loadError ~= nil then
        return false, "registry_integrity_failed"
    end
    local issued = type(proposal) == "table" and state.proposals[proposal.claimId] or nil
    if not issued or issued ~= proposal or type(evidence) ~= "table" then
        return false, "proposal_unknown"
    end
    if evidence.claimId ~= proposal.claimId or evidence.sqlId ~= proposal.sqlId or evidence.fingerprint ~= proposal.fingerprint then
        return false, "stability_binding_mismatch"
    end
    if evidence.unloadObserved ~= true or evidence.reloadObserved ~= true or evidence.restartObserved ~= true then
        return false, "stability_incomplete"
    end
    if evidence.sqlIdStable ~= true or evidence.fingerprintStable ~= true then
        return false, "stability_mismatch"
    end
    if evidence.reuseEvaluated ~= true then
        return false, "reuse_not_evaluated"
    end
    if evidence.reuseSafe ~= true then
        return false, "reuse_guard_failed"
    end
    if type(evidence.receiptRef) ~= "string" or evidence.receiptRef == "" or #evidence.receiptRef > SMBManagerServerClaimsRegistry.MAX_TEXT
        or string.find(evidence.receiptRef, "[%c|]", 1)
        or string.find(evidence.receiptRef, "..", 1, true) then
        return false, "receipt_required"
    end
    proposal.requiresStabilityProof = false
    proposal.stabilityReceipt = evidence.receiptRef
    proposal.stabilitySeal = smbClaimsRegistryHash(table.concat({proposal.claimId, proposal.ownerRef, proposal.assetKey, proposal.sqlId, proposal.fingerprint, proposal.stabilityReceipt}, "|"))
    return true, nil
end

function SMBManagerServerClaimsRegistry.smbTick()
    local state = SMBManagerServerClaimsRegistry.state
    if state.loadError ~= nil then
        return
    end
    smbClaimsRegistryPruneProposals(state)
    if state.journalPending == true and smbClaimsRegistryWriteSnapshot(state) then
        state.journalPending = false
    end
end

if type(isServer) == "function" and isServer() then
    smbClaimsRegistryLoad(SMBManagerServerClaimsRegistry.state)
    if Events and Events.OnTick and Events.OnTick.Add then
        Events.OnTick.Add(SMBManagerServerClaimsRegistry.smbTick)
    end
end
