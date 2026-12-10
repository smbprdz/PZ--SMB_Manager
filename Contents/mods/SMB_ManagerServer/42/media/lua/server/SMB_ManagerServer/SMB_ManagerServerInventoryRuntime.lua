--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerInventoryRuntime = SMBManagerServerInventoryRuntime or {} -- Server bridge for general item transfers and trade observation.
SMBManagerServerInventoryRuntime.SCHEMA = 2 -- Runtime inventory observer schema.
SMBManagerServerInventoryRuntime.OUTSIDER_WINDOW_MS = 30000 -- Outsider base aggregate window measured from the first transfer.
SMBManagerServerInventoryRuntime.MEMBER_WINDOW_MS = 600000 -- Member base aggregate window measured from the first transfer.
SMBManagerServerInventoryRuntime.MAX_OPEN_ROWS = 256 -- Bounded open base aggregate rows shared across both tiers.
SMBManagerServerInventoryRuntime.MAX_TYPES = 8 -- Distinct item types kept per row before folding into moreTypes.
SMBManagerServerInventoryRuntime.OUTSIDER_MAX_ITEMS = 64 -- Outsider row item count that forces an early flush.
SMBManagerServerInventoryRuntime.RECENT_PUT_MS = 10800000 -- Recent-put lookup horizon for the fire sensor (3h).
SMBManagerServerInventoryRuntime.RECENT_PUT_MAX = 256 -- Bounded recent-put squares.
SMBManagerServerInventoryRuntime.state = SMBManagerServerInventoryRuntime.state or {registered = false, available = false, ticks = 0, processed = 0, pendingReceipt = nil,
    skippedRequested = 0, outOfScope = 0, aggregated = 0, flushedRows = 0, openRows = 0, baseRows = {}, baseRowOrder = {}, recentPuts = {}, recentPutOrder = {}, lastRowSweepMs = nil, fallbackClock = 0} -- Durable polling, ack and base aggregation state.

local SMB_MANAGER_INVENTORY_RUNTIME_MAX_PER_TICK = 16 -- Maximum observer events drained per tick.
local SMB_MANAGER_INVENTORY_RUNTIME_ACTIONS = {inventory_transfer = true, inventory_replace = true, trade_item_add = true, trade_item_remove = true, trade_state = true, trade_item_transfer = true, trade_finalization = true, inventory_runtime_gap = true} -- Allowed runtime observer actions.
local SMB_MANAGER_INVENTORY_RUNTIME_PHASES = {requested = true, completed = true, terminal = true, returned = true, observed = true} -- Allowed runtime observer phases.
local SMB_MANAGER_INVENTORY_RUNTIME_OUTCOMES = {unknown = true, postcondition_true = true, rejected = true, return_observed = true, not_applied = true, duplicated = true, missing = true, precondition_invalid = true, no_items = true, postcondition_ambiguous = true, incomplete = true} -- Allowed runtime outcomes.
local SMB_MANAGER_INVENTORY_RUNTIME_QUALITIES = {server_method = true, postcondition = true, postcondition_ambiguous = true, server_packet = true, server_packet_unbound = true, server_call_returned = true, server_call_returned_unbound = true, incomplete = true} -- Allowed runtime authority qualities.
local SMB_MANAGER_INVENTORY_RUNTIME_SOURCES = {transaction = true, trade = true, trade_finalizer = true, observer = true} -- Allowed runtime observer sources.
local SMB_MANAGER_INVENTORY_RUNTIME_CONTAINERS = {Unknown = true, Undefined = true, DeadBody = true, WorldObject = true, IsoObject = true, ObjectContainer = true, ObjectInVehicle = true, Vehicle = true, PlayerInventory = true, InventoryContainer = true, Floor = true} -- Allowed vanilla container types.
local SMB_MANAGER_INVENTORY_RUNTIME_TRADE_STATES = {window_closed = true, deal_sealed = true, deal_unsealed = true, finalization_requested = true, unknown = true} -- Allowed non-sensitive trade packet states.
local SMB_MANAGER_INVENTORY_RUNTIME_DIRECTIONS = {a_to_b = true, b_to_a = true} -- Allowed material trade directions.
local SMB_MANAGER_INVENTORY_RUNTIME_FINAL_STATES = {all_moved = true, none_moved = true, mixed_state = true, empty_trade = true, snapshot_truncated = true, snapshot_unresolved = true} -- Allowed material trade summaries.
local SMB_MANAGER_INVENTORY_RUNTIME_CORRELATION_QUALITIES = {observer = true, packet_bound = true, packet_unbound = true, generated = true} -- Allowed correlation provenance.
local SMB_MANAGER_INVENTORY_RUNTIME_FIELDS = {schema = true, source = true, action = true, phase = true, actor = true, counterparty = true, itemType = true, itemId = true, sourceType = true, destinationType = true, detail = true, outcome = true, quality = true, correlation = true, sequence = true, itemCountA = true, itemCountB = true, correlationQuality = true} -- Exact trusted observer wire fields.

local function smbInventoryRuntimeParse(line)
    local values = {}
    local text = tostring(line or "")
    local offset = 1
    while offset <= #text do
        local separator = string.find(text, "|", offset, true)
        local part = separator and string.sub(text, offset, separator - 1) or string.sub(text, offset)
        local equals = string.find(part, "=", 1, true)
        if equals and equals > 1 then
            local field = string.sub(part, 1, equals - 1)
            if not SMB_MANAGER_INVENTORY_RUNTIME_FIELDS[field] or values[field] ~= nil then
                values.smbInvalid = true
            else
                values[field] = string.sub(part, equals + 1)
            end
        end
        if not separator then
            break
        end
        offset = separator + 1
    end
    return values
end

local function smbInventoryRuntimeSafeText(value, maximum)
    local text = tostring(value or "")
    if #text > maximum or string.find(text, "[%c]", 1) then
        return nil
    end
    return text
end

local function smbInventoryRuntimeValidSemantics(values)
    if values.action == "inventory_runtime_gap" then
        return values.source == "observer" and values.phase == "observed"
            and values.outcome == "incomplete" and values.quality == "incomplete"
            and values.actor == "" and values.counterparty == ""
            and values.itemType == "" and values.itemId == ""
            and values.sourceType == "" and values.destinationType == ""
            and tonumber(values.detail) and tonumber(values.detail) > 0
            and tonumber(values.sequence) == 0
            and values.itemCountA == "" and values.itemCountB == ""
            and values.correlationQuality == "generated"
    end
    if values.source == "transaction" then
        if values.action ~= "inventory_transfer" and values.action ~= "inventory_replace"
            or values.counterparty ~= "" or (values.detail ~= "" and not string.match(values.detail, "^source:[%w,%-]+;destination:[%w,%-]+$"))
            or values.itemId == "" or values.sourceType == "" or values.destinationType == ""
            or values.itemCountA ~= "" or values.itemCountB ~= ""
            or values.correlationQuality ~= "observer" then
            return false
        end
        if values.phase == "requested" then
            return values.outcome == "unknown" and values.quality == "server_method"
        end
        if values.phase == "completed" then
            return values.outcome == "postcondition_true" and values.quality == "postcondition"
        end
        return values.phase == "terminal" and values.outcome == "rejected" and values.quality == "postcondition"
    end
    if values.source == "trade_finalizer" then
        if values.actor == "" or values.counterparty == ""
            or not SMB_MANAGER_INVENTORY_RUNTIME_CORRELATION_QUALITIES[values.correlationQuality]
            or values.correlationQuality == "observer" then
            return false
        end
        if values.action == "trade_item_transfer" then
            if values.itemType == "" or values.itemId == ""
                or values.sourceType ~= "PlayerInventory" or values.destinationType ~= "PlayerInventory"
                or not SMB_MANAGER_INVENTORY_RUNTIME_DIRECTIONS[values.detail]
                or values.itemCountA ~= "" or values.itemCountB ~= "" then
                return false
            end
            if values.phase == "completed" then
                return values.outcome == "postcondition_true" and values.quality == "postcondition"
            end
            return values.phase == "terminal"
                and (values.outcome == "not_applied" and values.quality == "postcondition"
                    or (values.outcome == "duplicated" or values.outcome == "missing" or values.outcome == "precondition_invalid") and values.quality == "postcondition_ambiguous"
                    or values.outcome == "incomplete" and values.quality == "incomplete")
        end
        if values.action ~= "trade_finalization" or values.itemType ~= "" or values.itemId ~= ""
            or values.sourceType ~= "" or values.destinationType ~= ""
            or not SMB_MANAGER_INVENTORY_RUNTIME_FINAL_STATES[values.detail]
            or string.match(values.itemCountA, "^%d+$") == nil or string.match(values.itemCountB, "^%d+$") == nil then
            return false
        end
        if values.detail == "all_moved" then
            return values.phase == "completed" and values.outcome == "postcondition_true" and values.quality == "postcondition"
        end
        if values.detail == "empty_trade" then
            return values.phase == "completed" and values.outcome == "no_items" and values.quality == "postcondition"
        end
        if values.detail == "none_moved" then
            return values.phase == "terminal" and values.outcome == "not_applied" and values.quality == "postcondition"
        end
        if values.detail == "mixed_state" then
            return values.phase == "terminal" and values.outcome == "postcondition_ambiguous" and values.quality == "postcondition_ambiguous"
        end
        return values.phase == "terminal" and values.outcome == "incomplete" and values.quality == "incomplete"
    end
    if values.source ~= "trade" or values.action ~= "trade_item_add"
        and values.action ~= "trade_item_remove" and values.action ~= "trade_state"
        or values.sourceType ~= "" or values.destinationType ~= ""
        or values.itemCountA ~= "" or values.itemCountB ~= ""
        or values.correlationQuality ~= "observer" then
        return false
    end
    if values.action == "trade_state" then
        if not SMB_MANAGER_INVENTORY_RUNTIME_TRADE_STATES[values.detail] or values.itemType ~= "" then
            return false
        end
    elseif values.detail ~= "" then
        return false
    end
    if values.phase == "requested" then
        return values.outcome == "unknown"
            and (values.quality == "server_packet" or values.quality == "server_packet_unbound")
    end
    return values.phase == "returned" and values.outcome == "return_observed"
        and (values.quality == "server_call_returned" or values.quality == "server_call_returned_unbound")
end

local function smbInventoryRuntimeValidate(values)
    if type(values) ~= "table" or values.smbInvalid == true or values.schema ~= tostring(SMBManagerServerInventoryRuntime.SCHEMA)
        or not SMB_MANAGER_INVENTORY_RUNTIME_ACTIONS[values.action]
        or not SMB_MANAGER_INVENTORY_RUNTIME_PHASES[values.phase]
        or not SMB_MANAGER_INVENTORY_RUNTIME_OUTCOMES[values.outcome]
        or not SMB_MANAGER_INVENTORY_RUNTIME_QUALITIES[values.quality]
        or not SMB_MANAGER_INVENTORY_RUNTIME_SOURCES[values.source] then
        return false
    end
    local correlation = smbInventoryRuntimeSafeText(values.correlation, 96)
    local actor = smbInventoryRuntimeSafeText(values.actor, 128)
    local counterparty = smbInventoryRuntimeSafeText(values.counterparty, 128)
    local itemType = smbInventoryRuntimeSafeText(values.itemType, 192)
    local itemId = smbInventoryRuntimeSafeText(values.itemId, 16)
    local sourceType = smbInventoryRuntimeSafeText(values.sourceType, 32)
    local destinationType = smbInventoryRuntimeSafeText(values.destinationType, 32)
    local detail = smbInventoryRuntimeSafeText(values.detail, values.source == "transaction" and 192 or 64)
    local itemCountA = smbInventoryRuntimeSafeText(values.itemCountA, 10)
    local itemCountB = smbInventoryRuntimeSafeText(values.itemCountB, 10)
    local correlationQuality = smbInventoryRuntimeSafeText(values.correlationQuality, 32)
    local sequence = tonumber(values.sequence)
    if not correlation or #correlation < 2 or string.match(correlation, "^[a-z0-9_%-]+$") == nil
        or not actor or not counterparty or not itemType or not itemId or not sourceType or not destinationType or not detail
        or not itemCountA or not itemCountB or not correlationQuality
        or itemId ~= "" and string.match(itemId, "^%-?%d+$") == nil
        or itemCountA ~= "" and string.match(itemCountA, "^%d+$") == nil
        or itemCountB ~= "" and string.match(itemCountB, "^%d+$") == nil
        or not SMB_MANAGER_INVENTORY_RUNTIME_CORRELATION_QUALITIES[correlationQuality]
        or sourceType ~= "" and not SMB_MANAGER_INVENTORY_RUNTIME_CONTAINERS[sourceType]
        or destinationType ~= "" and not SMB_MANAGER_INVENTORY_RUNTIME_CONTAINERS[destinationType]
        or not sequence or sequence ~= math.floor(sequence) or sequence < 0 then
        return false
    end
    return smbInventoryRuntimeValidSemantics(values)
end

local function smbInventoryRuntimeReadSize(players)
    return players:size()
end

local function smbInventoryRuntimeReadPlayer(players, index)
    return players:get(index)
end

local function smbInventoryRuntimeReadName(player)
    return player:getUsername()
end

local function smbInventoryRuntimePlayerByName(username)
    local requested = tostring(username or "")
    if requested == "" or requested == "unknown_actor" then
        return nil
    end
    local players = type(getOnlinePlayers) == "function" and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then
        return nil
    end
    local okSize, size = pcall(smbInventoryRuntimeReadSize, players)
    size = tonumber(okSize and size or nil) or 0
    if size > 128 then
        size = 128
    end
    for index = 0, size - 1 do
        local okPlayer, player = pcall(smbInventoryRuntimeReadPlayer, players, index)
        if okPlayer and player and player.getUsername then
            local okName, name = pcall(smbInventoryRuntimeReadName, player)
            if okName and tostring(name or "") == requested then
                return player
            end
        end
    end
    return nil
end

local function smbInventoryRuntimeSubject(player)
    if not player or type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function"
        or type(SMBManagerServerAdminEvents.smbSubjectFromRecord) ~= "function" then
        return nil
    end
    local okRecord, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if not okRecord or type(record) ~= "table" then
        return nil
    end
    local okSubject, subject = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
    return okSubject and type(subject) == "table" and subject or nil
end

local function smbInventoryRuntimeCandidateLogin(username)
    local requested = tostring(username or "")
    if requested == "" or requested == "unknown_actor"
        or type(SMBManagerServerPlayerHistory) ~= "table"
        or type(SMBManagerServerPlayerHistory.smbModerationLoginRef) ~= "function" then
        return nil
    end
    local okRef, reference = pcall(SMBManagerServerPlayerHistory.smbModerationLoginRef, requested)
    return okRef and reference or nil
end

local function smbInventoryRuntimeIdentityQuality(values, actor, target, actorLogin, targetLogin)
    if values.source == "transaction" then
        if actor and actor.accountStrength == "steam" then
            return "strong"
        end
        if actor or actorLogin then
            return "partial"
        end
        return "unresolved"
    end
    if actor and target and actor.accountStrength == "steam" and target.accountStrength == "steam" then
        return "strong"
    end
    if actor or target or actorLogin or targetLogin then
        return "partial"
    end
    return "unresolved"
end

local function smbInventoryRuntimePayload(values)
    local actor = smbInventoryRuntimeSubject(smbInventoryRuntimePlayerByName(values.actor))
    local target = smbInventoryRuntimeSubject(smbInventoryRuntimePlayerByName(values.counterparty))
    local actorLogin = actor and actor.loginRef or smbInventoryRuntimeCandidateLogin(values.actor)
    local targetLogin = target and target.loginRef or smbInventoryRuntimeCandidateLogin(values.counterparty)
    local itemId = tonumber(values.itemId)
    if not itemId or itemId < 0 then
        itemId = nil
    end
    local itemType = values.itemType ~= "" and values.itemType or nil
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        inventoryRuntimeSchema = SMBManagerServerInventoryRuntime.SCHEMA,
        eventKind = (values.source == "trade" or values.source == "trade_finalizer") and "inventory.trade" or "inventory.transaction",
        phase = values.phase,
        authority = "vanilla.server.observer",
        authorityQuality = values.quality,
        actorAccountRef = actor and actor.accountRef or nil,
        actorLoginRef = actorLogin,
        actorCharacterRef = actor and actor.characterRef or nil,
        actorSlotRef = actor and actor.slotRef or nil,
        actorAccountStrength = actor and actor.accountStrength or nil,
        actorGeneration = actor and actor.generation or nil,
        targetAccountRef = target and target.accountRef or nil,
        targetLoginRef = targetLogin,
        targetCharacterRef = target and target.characterRef or nil,
        targetSlotRef = target and target.slotRef or nil,
        targetAccountStrength = target and target.accountStrength or nil,
        targetGeneration = target and target.generation or nil,
        identityQuality = smbInventoryRuntimeIdentityQuality(values, actor, target, actorLogin, targetLogin),
        targetResolution = target and "online" or (targetLogin and "login_candidate" or "none"),
        transactionAction = values.action,
        itemType = itemType,
        runtimeItemId = itemId,
        itemIdentity = itemId and "runtime_only" or (itemType and "type_only" or "absent"),
        sourceContainerType = values.sourceType ~= "" and values.sourceType or nil,
        destinationContainerType = values.destinationType ~= "" and values.destinationType or nil,
        sourceContainerLocator = values.source == "transaction" and string.match(values.detail, "^source:([^;]+)") or nil,
        destinationContainerLocator = values.source == "transaction" and string.match(values.detail, ";destination:([^;]+)$") or nil,
        containerLocatorSchema = values.source == "transaction" and values.detail ~= "" and "xyz_objectIndex_containerIndex_vehicleRuntimeId_worldItemId" or nil,
        detail = values.detail ~= "" and values.detail or nil,
        outcome = values.outcome,
        outcomeQuality = values.quality,
        itemCountA = values.itemCountA ~= "" and tonumber(values.itemCountA) or nil,
        itemCountB = values.itemCountB ~= "" and tonumber(values.itemCountB) or nil,
        correlationQuality = values.correlationQuality,
        source = values.source,
        observerSequence = tonumber(values.sequence) or 0,
        sensorId = "inventory.runtime"
    }
    return payload, actor and actor.characterRef or nil, target and target.characterRef or nil
end

local function smbInventoryRuntimeEmit(values)
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return false
    end
    if values.action == "inventory_runtime_gap" then
        local payload = {
            adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
            inventoryRuntimeSchema = SMBManagerServerInventoryRuntime.SCHEMA,
            eventKind = "inventory.sensor_gap",
            phase = "observed",
            authority = "server.inventory_runtime_observer",
            authorityQuality = "incomplete",
            droppedCount = tonumber(values.detail) or 0,
            correlationQuality = values.correlationQuality,
            observerSequence = tonumber(values.sequence) or 0,
            sensorId = "inventory.runtime"
        }
        local accepted = SMBManagerServerAudit.smbEmit("inventory", "inventory_runtime_gap", nil, payload, {
            correlationId = values.correlation,
            result = "degraded",
            reason = "observer_event_loss",
            sensitivity = "internal",
            retentionClass = "operational_30d"
        })
        if accepted == true then
            SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "observer_gap")
        end
        return accepted == true
    end
    local payload, actorRef, targetRef = smbInventoryRuntimePayload(values)
    local result = "observed"
    if values.phase == "completed" then
        result = "success"
    elseif values.phase == "terminal" and (values.outcome == "rejected" or values.outcome == "not_applied") then
        result = "failed"
    elseif values.phase == "terminal" and values.outcome == "incomplete" then
        result = "degraded"
    elseif values.phase == "terminal" then
        result = "unknown"
    end
    local accepted = SMBManagerServerAudit.smbEmit("inventory", values.action .. "_" .. values.phase, actorRef, payload, {
        target = targetRef,
        correlationId = values.correlation,
        result = result,
        reason = values.outcome,
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", accepted == true, accepted and nil or "audit_rejected")
    return accepted == true
end

local function smbInventoryRuntimeAuditDurable()
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbFlush) ~= "function"
        or type(SMBManagerServerAudit.smbStatus) ~= "function" then
        return false
    end
    for _ = 1, 16 do
        local okFlush = pcall(SMBManagerServerAudit.smbFlush)
        if not okFlush then
            return false
        end
        local okStatus, status = pcall(SMBManagerServerAudit.smbStatus)
        if okStatus and type(status) == "table" and tonumber(status.queued) == 0 then
            return status.health == "healthy" and status.bridgeHealth == "healthy"
        end
    end
    return false
end

local function smbInventoryRuntimeCommitPending()
    local pending = SMBManagerServerInventoryRuntime.state.pendingReceipt
    if type(pending) ~= "table" then
        return true
    end
    if not smbInventoryRuntimeAuditDurable() then
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", true, false, "audit_flush_pending", "partial", false)
        return false
    end
    if type(smbManagerServerInventoryAck) ~= "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", true, false, "observer_ack_unavailable", "partial", false)
        return false
    end
    local okAck, acked = pcall(smbManagerServerInventoryAck, pending.correlation)
    if not okAck or acked ~= true then
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", true, false, "observer_ack_failed", "partial", false)
        return false
    end
    SMBManagerServerInventoryRuntime.state.pendingReceipt = nil
    SMBManagerServerInventoryRuntime.state.processed = SMBManagerServerInventoryRuntime.state.processed + 1
    return true
end

local function smbInventoryRuntimeNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value and value == value and value >= 0 then
            return math.floor(value)
        end
    end
    local state = SMBManagerServerInventoryRuntime.state
    state.fallbackClock = (tonumber(state.fallbackClock) or 0) + 33
    return state.fallbackClock
end

local function smbInventoryRuntimeAckOnly(correlation)
    if type(smbManagerServerInventoryAck) ~= "function" then
        return false
    end
    local okAck, acked = pcall(smbManagerServerInventoryAck, correlation)
    return okAck and acked == true
end

local function smbInventoryRuntimeLocator(text)
    if text == nil or text == "none" or text == "unresolved" or text == "" then
        return nil
    end
    local x, y, z, objectIndex, containerIndex, vid, worldItemId = string.match(text,
        "^(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+)$")
    if x == nil then
        return nil
    end
    return {
        x = tonumber(x), y = tonumber(y), z = tonumber(z),
        objectIndex = tonumber(objectIndex), containerIndex = tonumber(containerIndex),
        vid = tonumber(vid), worldItemId = tonumber(worldItemId),
        raw = text,
        key6 = x .. "," .. y .. "," .. z .. "," .. objectIndex .. "," .. containerIndex .. "," .. vid
    }
end

local function smbInventoryRuntimeMaybeScoped(locator)
    if locator == nil then
        return false
    end
    if locator.vid >= 0 then
        return true
    end
    if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbBaseBucketMarked) ~= "function" then
        return true
    end
    return SMBManagerServerAccessAudit.smbBaseBucketMarked(locator.x, locator.y) == true
end

local function smbInventoryRuntimeScope(locator, actorPlayer)
    if locator == nil then
        return nil
    end
    if locator.vid >= 0 then
        if type(getVehicleById) ~= "function" then
            return nil
        end
        local okVehicle, vehicle = pcall(getVehicleById, locator.vid)
        if not okVehicle or vehicle == nil then
            return nil
        end
        if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbVehicleClaim) ~= "function" then
            return nil
        end
        local okClaim, claim = pcall(SMBManagerServerAccessAudit.smbVehicleClaim, vehicle, actorPlayer)
        if not okClaim or claim == nil then
            return nil
        end
        return {
            baseKind = "claimed_vehicle",
            targetAccountRef = claim.ownerRef,
            assetRef = claim.assetRef,
            vehicleSqlId = claim.vehicleSqlId,
            actorAllowed = claim.actorIsClaimOwner,
            claimId = claim.claimId,
            containerPosition = {x = locator.x, y = locator.y, z = locator.z},
            containerLocator = locator.raw,
            key6 = locator.key6
        }
    end
    if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbBaseAt) ~= "function" then
        return nil
    end
    local okBase, base = pcall(SMBManagerServerAccessAudit.smbBaseAt, locator.x, locator.y, locator.z, actorPlayer)
    if not okBase or type(base) ~= "table" or base.inSafehouse ~= true then
        return nil
    end
    local targetRef = nil
    if type(SMBManagerServerAccessAudit.smbBaseOwnerRef) == "function" then
        local okOwner, owner = pcall(SMBManagerServerAccessAudit.smbBaseOwnerRef, base)
        targetRef = okOwner and owner or nil
    end
    local safeX, safeY = nil, nil
    if type(base.safe) == "table" then
        if type(base.safe.getX) == "function" then
            local okX, x = pcall(base.safe.getX, base.safe)
            safeX = okX and x or nil
        end
        if type(base.safe.getY) == "function" then
            local okY, y = pcall(base.safe.getY, base.safe)
            safeY = okY and y or nil
        end
    end
    return {
        baseKind = "safehouse",
        targetAccountRef = targetRef,
        actorAllowed = base.actorAllowed,
        containerPosition = {x = locator.x, y = locator.y, z = locator.z},
        containerLocator = locator.raw,
        key6 = locator.key6,
        safeX = safeX,
        safeY = safeY
    }
end

local function smbInventoryRuntimeActorKeyPart(values, subject)
    if subject ~= nil and subject.characterRef ~= nil then
        return subject.characterRef
    end
    return "unresolved:" .. tostring(values.actor)
end

local function smbInventoryRuntimeTrackType(row, itemType)
    local text = itemType ~= nil and itemType ~= "" and itemType or "unknown"
    if row.types[text] ~= nil then
        row.types[text] = row.types[text] + 1
        return
    end
    if #row.typeOrder < SMBManagerServerInventoryRuntime.MAX_TYPES then
        row.types[text] = 1
        table.insert(row.typeOrder, text)
        return
    end
    if row.overflowTypes[text] == nil then
        row.overflowTypes[text] = true
        row.moreTypes = row.moreTypes + 1
    end
end

local function smbInventoryRuntimeUpdateTopContainers(row, entry)
    local top = row.topContainers
    local foundIndex = nil
    for index = 1, #top do
        if top[index].key == entry.key then
            foundIndex = index
        end
    end
    if foundIndex ~= nil then
        table.remove(top, foundIndex)
    end
    local insertAt = #top + 1
    for index = 1, #top do
        if entry.takenCount > top[index].takenCount then
            insertAt = index
            break
        end
    end
    table.insert(top, insertAt, entry)
    while #top > 3 do
        table.remove(top, #top)
    end
end

local function smbInventoryRuntimeTrackContainer(row, scope, containerType)
    local key = tostring(scope.containerPosition and scope.containerPosition.x) .. ":"
        .. tostring(scope.containerPosition and scope.containerPosition.y) .. ":"
        .. tostring(scope.containerPosition and scope.containerPosition.z)
    local entry = row.containers[key]
    if entry == nil then
        entry = {key = key, position = scope.containerPosition, containerType = containerType, takenCount = 0}
        row.containers[key] = entry
    end
    entry.takenCount = entry.takenCount + 1
    smbInventoryRuntimeUpdateTopContainers(row, entry)
end

local function smbInventoryRuntimeTouchRecentPut(scope, subject, itemType, now)
    if scope.containerPosition == nil then
        return
    end
    local state = SMBManagerServerInventoryRuntime.state
    local key = tostring(scope.containerPosition.x) .. ":" .. tostring(scope.containerPosition.y) .. ":" .. tostring(scope.containerPosition.z)
    if state.recentPuts[key] ~= nil then
        for index = #state.recentPutOrder, 1, -1 do
            if state.recentPutOrder[index] == key then
                table.remove(state.recentPutOrder, index)
            end
        end
        table.insert(state.recentPutOrder, key)
    else
        if #state.recentPutOrder >= SMBManagerServerInventoryRuntime.RECENT_PUT_MAX then
            local oldestKey = state.recentPutOrder[1]
            table.remove(state.recentPutOrder, 1)
            if oldestKey ~= nil then
                state.recentPuts[oldestKey] = nil
            end
        end
        table.insert(state.recentPutOrder, key)
    end
    local text = itemType ~= nil and itemType ~= "" and itemType or "unknown"
    state.recentPuts[key] = {
        actorAccountRef = subject and subject.accountRef or nil,
        actorCharacterRef = subject and subject.characterRef or nil,
        atUtcMs = now,
        itemTypes = {text}
    }
end

local function smbInventoryRuntimeRowTypesPayload(row)
    local list = {}
    for index = 1, #row.typeOrder do
        local text = row.typeOrder[index]
        list[index] = text .. ":" .. tostring(row.types[text])
    end
    return list
end

local function smbInventoryRuntimeFlushRow(key)
    local state = SMBManagerServerInventoryRuntime.state
    local row = state.baseRows[key]
    if row == nil then
        return
    end
    state.baseRows[key] = nil
    if type(SMBManagerServerLiveFeed) == "table" and type(SMBManagerServerLiveFeed.smbProvisionalDone) == "function" then
        pcall(SMBManagerServerLiveFeed.smbProvisionalDone, key)
    end
    for index = #state.baseRowOrder, 1, -1 do
        if state.baseRowOrder[index] == key then
            table.remove(state.baseRowOrder, index)
        end
    end
    state.openRows = #state.baseRowOrder
    state.flushedRows = state.flushedRows + 1
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "audit_unavailable")
        return
    end
    local now = smbInventoryRuntimeNowMs()
    local accepted
    if row.tier == "outsider" then
        local payload = {
            adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
            inventoryRuntimeSchema = SMBManagerServerInventoryRuntime.SCHEMA,
            eventKind = "inventory.base_transfer",
            sensorId = "inventory.base",
            authority = "vanilla.server.observer",
            tier = "outsider",
            actorAccountRef = row.actorAccountRef,
            actorLoginRef = row.actorLoginRef,
            actorCharacterRef = row.actorCharacterRef,
            baseKind = row.baseKind,
            targetAccountRef = row.targetAccountRef,
            assetRef = row.assetRef,
            vehicleSqlId = row.vehicleSqlId,
            actorAllowed = row.actorAllowed,
            containerType = row.containerType,
            containerPosition = row.containerPosition,
            containerLocator = row.containerLocator,
            itemCount = row.itemCount,
            itemTypes = smbInventoryRuntimeRowTypesPayload(row),
            moreTypes = row.moreTypes,
            rejectedCount = row.rejectedCount,
            transferCount = row.transferCount,
            windowStartUtcMs = row.windowStartUtcMs,
            windowEndUtcMs = now,
            coverage = "aggregated_window"
        }
        local action = row.direction == "taken" and "base_items_taken" or "base_items_put"
        accepted = SMBManagerServerAudit.smbEmit("inventory", action, row.actorCharacterRef, payload, {
            target = row.targetAccountRef or row.assetRef,
            result = "observed",
            reason = "base_transfer",
            sensitivity = "internal",
            retentionClass = "operational_30d"
        })
    else
        local topContainers = {}
        for index = 1, #row.topContainers do
            local entry = row.topContainers[index]
            topContainers[index] = {position = entry.position, containerType = entry.containerType, takenCount = entry.takenCount}
        end
        local payload = {
            adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
            inventoryRuntimeSchema = SMBManagerServerInventoryRuntime.SCHEMA,
            eventKind = "inventory.base_transfer",
            sensorId = "inventory.base",
            authority = "vanilla.server.observer",
            tier = "member",
            actorAccountRef = row.actorAccountRef,
            actorLoginRef = row.actorLoginRef,
            actorCharacterRef = row.actorCharacterRef,
            baseKind = row.baseKind,
            targetAccountRef = row.targetAccountRef,
            assetRef = row.assetRef,
            vehicleSqlId = row.vehicleSqlId,
            takenCount = row.takenCount,
            putCount = row.putCount,
            topContainers = topContainers,
            itemTypes = smbInventoryRuntimeRowTypesPayload(row),
            windowStartUtcMs = row.windowStartUtcMs,
            windowEndUtcMs = now
        }
        accepted = SMBManagerServerAudit.smbEmit("inventory", "base_items_member_summary", row.actorCharacterRef, payload, {
            target = row.targetAccountRef or row.assetRef,
            result = "observed",
            reason = "base_transfer",
            sensitivity = "internal",
            retentionClass = "operational_30d"
        })
    end
    SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", accepted == true, accepted and nil or "audit_rejected")
end

local function smbInventoryRuntimeRow(key, tier, direction, subject, scope, now)
    local state = SMBManagerServerInventoryRuntime.state
    local row = state.baseRows[key]
    if row ~= nil then
        return row
    end
    if #state.baseRowOrder >= SMBManagerServerInventoryRuntime.MAX_OPEN_ROWS then
        local oldestKey = state.baseRowOrder[1]
        if oldestKey ~= nil then
            smbInventoryRuntimeFlushRow(oldestKey)
        end
    end
    row = {
        tier = tier,
        direction = direction,
        actorAccountRef = subject and subject.accountRef or nil,
        actorLoginRef = subject and subject.loginRef or nil,
        actorCharacterRef = subject and subject.characterRef or nil,
        baseKind = scope.baseKind,
        targetAccountRef = scope.targetAccountRef,
        assetRef = scope.assetRef,
        vehicleSqlId = scope.vehicleSqlId,
        actorAllowed = scope.actorAllowed,
        containerType = nil,
        containerPosition = scope.containerPosition,
        containerLocator = scope.containerLocator,
        itemCount = 0,
        rejectedCount = 0,
        transferCount = 0,
        takenCount = 0,
        putCount = 0,
        types = {},
        typeOrder = {},
        overflowTypes = {},
        moreTypes = 0,
        containers = {},
        topContainers = {},
        windowStartUtcMs = now,
        firstMs = now,
        lastMs = now
    }
    state.baseRows[key] = row
    table.insert(state.baseRowOrder, key)
    state.openRows = #state.baseRowOrder
    return row
end

local function smbInventoryRuntimeAggregate(values, subject, scope, direction, rejected, containerType, now)
    local state = SMBManagerServerInventoryRuntime.state
    local isMember = scope.actorAllowed == true
    local actorKey = smbInventoryRuntimeActorKeyPart(values, subject)
    if isMember then
        local baseKey
        if scope.baseKind == "safehouse" then
            baseKey = "sh:" .. tostring(scope.targetAccountRef) .. ":" .. tostring(scope.safeX) .. "," .. tostring(scope.safeY)
        else
            baseKey = "v:" .. tostring(scope.claimId)
        end
        local key = "member|" .. actorKey .. "|" .. baseKey
        local row = smbInventoryRuntimeRow(key, "member", nil, subject, scope, now)
        row.lastMs = now
        if not rejected then
            if direction == "taken" then
                row.takenCount = row.takenCount + 1
                smbInventoryRuntimeTrackContainer(row, scope, containerType)
                smbInventoryRuntimeTrackType(row, values.itemType)
            else
                row.putCount = row.putCount + 1
                smbInventoryRuntimeTouchRecentPut(scope, subject, values.itemType, now)
            end
        end
        state.aggregated = state.aggregated + 1
        return
    end
    local key = "outsider|" .. actorKey .. "|" .. tostring(scope.key6) .. "|" .. direction
    local row = smbInventoryRuntimeRow(key, "outsider", direction, subject, scope, now)
    row.containerType = containerType
    row.lastMs = now
    row.transferCount = row.transferCount + 1
    if rejected then
        row.rejectedCount = row.rejectedCount + 1
    else
        row.itemCount = row.itemCount + 1
        smbInventoryRuntimeTrackType(row, values.itemType)
        if direction == "put" then
            smbInventoryRuntimeTouchRecentPut(scope, subject, values.itemType, now)
        end
    end
    if type(SMBManagerServerLiveFeed) == "table" and type(SMBManagerServerLiveFeed.watchers) == "number" and SMBManagerServerLiveFeed.watchers > 0
        and (not rejected or row.transferCount == 1) then
        pcall(SMBManagerServerLiveFeed.smbProvisional, key, {
            direction = direction,
            actorAccountRef = row.actorAccountRef,
            actorCharacterRef = row.actorCharacterRef,
            targetAccountRef = row.targetAccountRef,
            baseKind = row.baseKind,
            containerType = row.containerType,
            containerPosition = row.containerPosition,
            itemCount = row.itemCount,
            itemTypes = smbInventoryRuntimeRowTypesPayload(row),
            moreTypes = row.moreTypes
        })
    end
    state.aggregated = state.aggregated + 1
    if row.itemCount >= SMBManagerServerInventoryRuntime.OUTSIDER_MAX_ITEMS then
        smbInventoryRuntimeFlushRow(key)
    end
end

local function smbInventoryRuntimeSweepRows()
    local state = SMBManagerServerInventoryRuntime.state
    local now = smbInventoryRuntimeNowMs()
    if state.lastRowSweepMs ~= nil and now - state.lastRowSweepMs < 1000 then
        return
    end
    state.lastRowSweepMs = now
    local due = {}
    for index = 1, #state.baseRowOrder do
        local key = state.baseRowOrder[index]
        local row = state.baseRows[key]
        if row ~= nil then
            local windowMs = row.tier == "outsider" and SMBManagerServerInventoryRuntime.OUTSIDER_WINDOW_MS or SMBManagerServerInventoryRuntime.MEMBER_WINDOW_MS
            if now - row.firstMs >= windowMs then
                table.insert(due, key)
            end
        end
    end
    for index = 1, #due do
        smbInventoryRuntimeFlushRow(due[index])
    end
end

local function smbInventoryRuntimeHandleTransaction(values)
    local state = SMBManagerServerInventoryRuntime.state
    if values.phase == "requested" then
        local acked = smbInventoryRuntimeAckOnly(values.correlation)
        if not acked then
            SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "observer_ack_failed")
            return false, "observer_ack_failed"
        end
        state.skippedRequested = state.skippedRequested + 1
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", true, nil)
        return true, "skipped_requested"
    end
    local sourceLocator = smbInventoryRuntimeLocator(string.match(values.detail, "^source:([^;]+)"))
    local destinationLocator = smbInventoryRuntimeLocator(string.match(values.detail, ";destination:([^;]+)$"))
    local sourceScope, destinationScope = nil, nil
    local actorPlayer = nil
    if smbInventoryRuntimeMaybeScoped(sourceLocator) or smbInventoryRuntimeMaybeScoped(destinationLocator) then
        actorPlayer = smbInventoryRuntimePlayerByName(values.actor)
        sourceScope = smbInventoryRuntimeScope(sourceLocator, actorPlayer)
        destinationScope = smbInventoryRuntimeScope(destinationLocator, actorPlayer)
    end
    if sourceScope == nil and destinationScope == nil then
        local acked = smbInventoryRuntimeAckOnly(values.correlation)
        if not acked then
            SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "observer_ack_failed")
            return false, "observer_ack_failed"
        end
        state.outOfScope = state.outOfScope + 1
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", true, nil)
        return true, "out_of_scope"
    end
    local rejected = values.phase == "terminal" and values.outcome == "rejected"
    local subject = smbInventoryRuntimeSubject(actorPlayer)
    local now = smbInventoryRuntimeNowMs()
    if sourceScope ~= nil then
        smbInventoryRuntimeAggregate(values, subject, sourceScope, "taken", rejected, values.sourceType, now)
    end
    if destinationScope ~= nil then
        smbInventoryRuntimeAggregate(values, subject, destinationScope, "put", rejected, values.destinationType, now)
    end
    local acked = smbInventoryRuntimeAckOnly(values.correlation)
    if not acked then
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "observer_ack_failed")
        return false, "observer_ack_failed"
    end
    state.processed = state.processed + 1
    SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", true, nil)
    return true, "aggregated"
end

local function smbInventoryRuntimePollOne()
    if type(smbManagerServerInventoryPoll) ~= "function" then
        return false, "observer_unavailable"
    end
    local okPoll, line = pcall(smbManagerServerInventoryPoll)
    if not okPoll or type(line) ~= "string" then
        return false, "observer_poll_failed"
    end
    if line == "" then
        return false, "empty"
    end
    if string.sub(line, 1, 6) == "error:" then
        return false, "observer_inactive"
    end
    local values = smbInventoryRuntimeParse(line)
    if not smbInventoryRuntimeValidate(values) then
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.runtime", false, "observer_event_invalid")
        return false, "observer_event_invalid"
    end
    if values.source == "transaction" then
        return smbInventoryRuntimeHandleTransaction(values)
    end
    if not smbInventoryRuntimeEmit(values) then
        return false, "audit_rejected"
    end
    SMBManagerServerInventoryRuntime.state.pendingReceipt = {correlation = values.correlation}
    return smbInventoryRuntimeCommitPending(), "receipt_pending"
end

local function smbInventoryRuntimeReady()
    if type(smbManagerServerInventoryStatus) ~= "function" then
        return false
    end
    local okStatus, status = pcall(smbManagerServerInventoryStatus)
    return okStatus and type(status) == "string" and string.sub(status, 1, 8) == "ready=1|"
end

function SMBManagerServerInventoryRuntime.smbTick()
    local state = SMBManagerServerInventoryRuntime.state
    state.ticks = state.ticks + 1
    smbInventoryRuntimeSweepRows()
    if type(smbManagerServerInventoryPoll) ~= "function" or not smbInventoryRuntimeReady() then
        state.available = false
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", false, false, "observer_unavailable", "none", false)
        return
    end
    if state.pendingReceipt and not smbInventoryRuntimeCommitPending() then
        return
    end
    if not state.available then
        state.available = true
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", true, true, nil, "partial", false)
    end
    for _ = 1, SMB_MANAGER_INVENTORY_RUNTIME_MAX_PER_TICK do
        local processed, reason = smbInventoryRuntimePollOne()
        if not processed then
            if reason ~= "empty" then
                state.available = false
                SMBManagerServerAdminEvents.smbSetSensorState("inventory.runtime", true, false, reason, "partial", false)
            end
            return
        end
    end
end

function SMBManagerServerInventoryRuntime.smbRecentPut(x, y, z)
    local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
    local state = SMBManagerServerInventoryRuntime.state
    local entry = state.recentPuts[key]
    if entry == nil then
        return nil
    end
    local now = smbInventoryRuntimeNowMs()
    if now - entry.atUtcMs > SMBManagerServerInventoryRuntime.RECENT_PUT_MS then
        return nil
    end
    return {actorAccountRef = entry.actorAccountRef, actorCharacterRef = entry.actorCharacterRef, atUtcMs = entry.atUtcMs, itemTypes = entry.itemTypes}
end

function SMBManagerServerInventoryRuntime.smbRegister()
    if type(isServer) ~= "function" or isServer() ~= true then
        return false
    end
    if SMBManagerServerInventoryRuntime.state.registered then
        return true
    end
    if not Events or not Events.OnTick or not Events.OnTick.Add then
        return false
    end
    Events.OnTick.Add(SMBManagerServerInventoryRuntime.smbTick)
    SMBManagerServerInventoryRuntime.state.registered = true
    return true
end

SMBManagerServerInventoryRuntime.smbRegister()
