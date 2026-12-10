--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerInventoryAudit = SMBManagerServerInventoryAudit or {} -- Server-only partial inventory transaction sensor.
SMBManagerServerInventoryAudit.SCHEMA = 1 -- Inventory transaction event schema.
SMBManagerServerInventoryAudit.MAX_ACTION = 64 -- Maximum action identifier bytes.
SMBManagerServerInventoryAudit.MAX_ITEM_TYPE = 192 -- Maximum item type bytes.
SMBManagerServerInventoryAudit.MAX_CONTAINER_TYPE = 64 -- Maximum container type bytes.
SMBManagerServerInventoryAudit.MAX_RUNTIME_ID = 2147483647 -- Maximum non-durable runtime identifier.
SMBManagerServerInventoryAudit.MAX_COORDINATE = 10000000 -- Maximum accepted world coordinate.
SMBManagerServerInventoryAudit.MAX_DIRECTION = 32 -- Maximum accepted moveable direction.
SMBManagerServerInventoryAudit.MAX_GAP_COUNT = 2147483647 -- Maximum represented events in one gap receipt.
SMBManagerServerInventoryAudit.MOVEABLE_MODES = {pickup = "pickUpMoveable", scrap = "scrapMoveable", place = "placeMoveable", rotate = "rotateMoveable"} -- ISMoveablesAction modes observed on the server.
SMBManagerServerInventoryAudit.state = SMBManagerServerInventoryAudit.state or {registered = false, observed = 0, ignored = 0, dropped = 0, outOfScope = 0, gapOpen = false, gapDropped = 0, gapStartedAt = 0, lastFailure = nil} -- Bounded sensor counters.

local SMB_MANAGER_INVENTORY_ACTIONS = { -- Server callbacks proved by the vanilla transaction path.
    pickUpMoveable = true,
    rotateMoveable = true,
    scrapMoveable = true,
    placeMoveable = true,
    dropOnFloor = true
}
local SMB_MANAGER_INVENTORY_MEMBER_ONLY_ACTIONS = {placeMoveable = true, rotateMoveable = true, dropOnFloor = true} -- Actions suppressed for allowed base members.

local function smbInventoryState()
    local state = SMBManagerServerInventoryAudit.state
    state.observed = tonumber(state.observed) or 0
    state.ignored = tonumber(state.ignored) or 0
    state.dropped = tonumber(state.dropped) or 0
    state.outOfScope = tonumber(state.outOfScope) or 0
    state.gapOpen = state.gapOpen == true
    state.gapDropped = tonumber(state.gapDropped) or 0
    state.gapStartedAt = tonumber(state.gapStartedAt) or 0
    return state
end

local function smbInventoryNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value and value == value and value >= 0 then
            return math.floor(value)
        end
    end
    local state = smbInventoryState()
    state.fallbackClock = (tonumber(state.fallbackClock) or 0) + 33
    return state.fallbackClock
end

local function smbInventoryServerAuthority()
    if type(isServer) ~= "function" then
        return false
    end
    local ok, value = pcall(isServer)
    return ok and value == true
end

local function smbInventoryText(value, limit, fallback)
    if value == nil then
        return fallback
    end
    local textOk, text = pcall(tostring, value)
    if not textOk then
        return fallback
    end
    text = string.gsub(text, "[%c]", "")
    if text == "" then
        return fallback
    end
    if #text > limit then
        text = string.sub(text, 1, limit)
    end
    return text
end

local function smbInventoryReadMember(value, key)
    return value[key]
end

local function smbInventoryMember(value, key)
    if value == nil then
        return nil
    end
    local ok, result = pcall(smbInventoryReadMember, value, key)
    if ok then
        return result
    end
    return nil
end

local function smbInventoryMethod(value, key)
    local method = smbInventoryMember(value, key)
    if type(method) ~= "function" then
        return nil
    end
    local ok, result = pcall(method, value)
    if ok then
        return result
    end
    return nil
end

local function smbInventoryNumber(value, limit)
    local numberOk, number = pcall(tonumber, value)
    if not numberOk then
        return nil
    end
    if not number or number ~= number or number == math.huge or number == -math.huge then
        return nil
    end
    if limit and (number < -limit or number > limit) then
        return nil
    end
    return math.floor(number * 100 + 0.5) / 100
end

local function smbInventoryRuntimeId(value)
    local raw = smbInventoryMethod(value, "getID")
    if raw == nil then
        raw = smbInventoryMember(value, "id")
    end
    local numberOk, number = pcall(tonumber, raw)
    if not numberOk then
        return nil
    end
    if not number or number ~= number or number < 0 or number > SMBManagerServerInventoryAudit.MAX_RUNTIME_ID then
        return nil
    end
    return math.floor(number)
end

local function smbInventoryContainerRuntimeId(value, kind)
    local normalizedKind = string.gsub(tostring(kind or ""), "^ContainerType%.", "")
    if normalizedKind ~= "WorldObject" and normalizedKind ~= "InventoryContainer" then
        return nil
    end
    local raw = smbInventoryMember(value, "worldItemId")
    local numberOk, number = pcall(tonumber, raw)
    if not numberOk then
        return nil
    end
    if not number or number ~= number or number <= 0 or number > SMBManagerServerInventoryAudit.MAX_RUNTIME_ID then
        return nil
    end
    return math.floor(number)
end

local function smbInventoryCoordinate(value, methodName, fieldName)
    local raw = smbInventoryMethod(value, methodName)
    if raw == nil then
        raw = smbInventoryMember(value, fieldName)
    end
    return smbInventoryNumber(raw, SMBManagerServerInventoryAudit.MAX_COORDINATE)
end

local function smbInventoryPosition(value)
    if value == nil then
        return nil, "none"
    end
    local position = {
        x = smbInventoryCoordinate(value, "getX", "x"),
        y = smbInventoryCoordinate(value, "getY", "y"),
        z = smbInventoryCoordinate(value, "getZ", "z")
    }
    local count = 0
    if position.x ~= nil then
        count = count + 1
    end
    if position.y ~= nil then
        count = count + 1
    end
    if position.z ~= nil then
        count = count + 1
    end
    if count == 0 then
        return nil, "none"
    end
    if count < 3 then
        return position, "partial"
    end
    return position, "complete"
end

local function smbInventoryContainer(value)
    if value == nil then
        return {present = false, kind = "absent", position = nil, positionQuality = "none", runtimeId = nil}
    end
    local rawKind = smbInventoryMethod(value, "getContainerType")
    if rawKind == nil then
        rawKind = smbInventoryMember(value, "containerType")
    end
    local kind = smbInventoryText(rawKind, SMBManagerServerInventoryAudit.MAX_CONTAINER_TYPE, "unknown")
    local position, positionQuality = smbInventoryPosition(value)
    if position ~= nil and (kind == "PlayerInventory" or kind == "InventoryContainer") then
        positionQuality = "holder"
    end
    return {
        present = true,
        kind = kind,
        position = position,
        positionQuality = positionQuality,
        runtimeId = smbInventoryContainerRuntimeId(value, kind)
    }
end

local function smbInventoryItem(value)
    if value == nil then
        return {present = false, itemType = nil, fullType = nil, typeQuality = "absent", runtimeId = nil, identity = "absent"}
    end
    local rawType = smbInventoryMethod(value, "getFullType")
    local typeQuality = "full"
    local typeText = smbInventoryText(rawType, SMBManagerServerInventoryAudit.MAX_ITEM_TYPE, "")
    if rawType == nil or typeText == "" then
        rawType = smbInventoryMethod(value, "getType")
        typeQuality = "partial"
    end
    local itemType = smbInventoryText(rawType, SMBManagerServerInventoryAudit.MAX_ITEM_TYPE, "unknown")
    local fullType = typeQuality == "full" and itemType or nil
    local runtimeId = smbInventoryRuntimeId(value)
    local identity = runtimeId ~= nil and "runtime_only" or "type_only"
    return {present = true, itemType = itemType, fullType = fullType, typeQuality = typeQuality, runtimeId = runtimeId, identity = identity}
end

local function smbInventoryArgs(value)
    if type(value) ~= "table" then
        return {present = false, direction = nil, directionQuality = "none", squarePosition = nil, squarePositionQuality = "none"}
    end
    local rawDirection = smbInventoryMember(value, "direction")
    local direction = nil
    local directionQuality = "none"
    if type(rawDirection) == "number" then
        local numericDirection = smbInventoryNumber(rawDirection, SMBManagerServerInventoryAudit.MAX_DIRECTION)
        if numericDirection ~= nil and numericDirection >= 0 then
            direction = math.floor(numericDirection)
            directionQuality = "numeric"
        end
    elseif rawDirection ~= nil then
        direction = smbInventoryText(rawDirection, SMBManagerServerInventoryAudit.MAX_DIRECTION, "unknown")
        directionQuality = direction ~= "unknown" and "text" or "none"
    end
    local squarePosition, squarePositionQuality = smbInventoryPosition(smbInventoryMember(value, "square"))
    local sprite = smbInventoryText(smbInventoryMember(value, "sprite"), SMBManagerServerInventoryAudit.MAX_ITEM_TYPE, "")
    return {
        present = true,
        direction = direction,
        directionQuality = directionQuality,
        squarePosition = squarePosition,
        squarePositionQuality = squarePositionQuality,
        sprite = sprite ~= "" and sprite or nil,
        via = smbInventoryMember(value, "via") == "timed_action" and "timed_action" or nil
    }
end

local function smbInventoryIsPlayer(value)
    if value == nil then
        return false
    end
    if type(instanceof) == "function" then
        local ok, result = pcall(instanceof, value, "IsoPlayer")
        if ok then
            return result == true
        end
    end
    return type(smbInventoryMember(value, "getUsername")) == "function"
        and type(smbInventoryMember(value, "getModData")) == "function"
        and type(smbInventoryMember(value, "getPlayerNum")) == "function"
end

local function smbInventorySubject(value)
    if type(SMBManagerServerAdminEvents) ~= "table"
        or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function"
        or type(SMBManagerServerAdminEvents.smbSubjectFromRecord) ~= "function" then
        return nil, "admin_identity_unavailable"
    end
    local ok, record, reason = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, value)
    if not ok or type(record) ~= "table" then
        return nil, ok and (reason or "subject_unavailable") or "subject_read_failed"
    end
    local subjectOk, subject, subjectReason = pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord, record)
    if not subjectOk or type(subject) ~= "table" then
        return nil, subjectOk and (subjectReason or "subject_invalid") or "subject_read_failed"
    end
    return subject, nil
end

local function smbInventoryMarkSensorFailure(state)
    if type(SMBManagerServerAdminEvents) == "table"
        and type(SMBManagerServerAdminEvents.smbTouchSensor) == "function" then
        SMBManagerServerAdminEvents.smbTouchSensor("inventory.transaction", false, state.lastFailure)
    end
    if type(SMBManagerServerAdminEvents) == "table"
        and type(SMBManagerServerAdminEvents.smbSetSensorGap) == "function" then
        SMBManagerServerAdminEvents.smbSetSensorGap("inventory.transaction", true, state.lastFailure)
    end
end

local function smbInventoryClearSensorGap()
    if type(SMBManagerServerAdminEvents) == "table"
        and type(SMBManagerServerAdminEvents.smbSetSensorGap) == "function" then
        SMBManagerServerAdminEvents.smbSetSensorGap("inventory.transaction", false, nil)
    end
end

local function smbInventoryTouchSensorSuccess(state)
    if state.gapOpen then
        state.lastFailure = "inventory_gap_open"
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.transaction", true, false, "inventory_gap_open", "partial", false)
        if type(SMBManagerServerAdminEvents.smbSetSensorGap) == "function" then
            SMBManagerServerAdminEvents.smbSetSensorGap("inventory.transaction", true, "inventory_gap_open")
        end
        return
    end
    SMBManagerServerAdminEvents.smbTouchSensor("inventory.transaction", true, nil)
end

local function smbInventoryFailure(reason)
    local state = smbInventoryState()
    local now = smbInventoryNowMs()
    if not state.gapOpen then
        state.gapStartedAt = now
    end
    state.dropped = state.dropped + 1
    state.gapOpen = true
    state.gapDropped = state.gapDropped + 1
    if state.gapDropped > SMBManagerServerInventoryAudit.MAX_GAP_COUNT then
        state.gapDropped = SMBManagerServerInventoryAudit.MAX_GAP_COUNT
    end
    state.lastFailure = smbInventoryText(reason, 96, "sensor_failure")
    pcall(smbInventoryMarkSensorFailure, state)
    return false, state.lastFailure
end

local function smbInventoryFlushGap(subject)
    local state = smbInventoryState()
    if not state.gapOpen then
        return true, nil
    end
    local now = smbInventoryNowMs()
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        inventorySchema = SMBManagerServerInventoryAudit.SCHEMA,
        eventKind = "inventory.sensor_gap",
        phase = "observed",
        authority = "server.inventory_sensor",
        authorityQuality = "incomplete",
        worldRef = subject and subject.worldRef or nil,
        droppedCount = state.gapDropped,
        windowStartedAt = state.gapStartedAt,
        windowEndedAt = now,
        final = true,
        sensorId = "inventory.transaction"
    }
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "inventory", "inventory_sensor_gap", nil, payload, {
        target = nil,
        result = "degraded",
        reason = "inventory_event_loss",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    if not ok then
        return false, "inventory_gap_audit_failed"
    end
    if accepted ~= true then
        return false, "inventory_gap_audit_rejected"
    end
    state.gapOpen = false
    state.gapDropped = 0
    state.gapStartedAt = 0
    state.lastFailure = nil
    pcall(smbInventoryClearSensorGap)
    return true, nil
end

local function smbInventoryBasePosition(source, destination)
    local position = smbInventoryPosition(source)
    if position ~= nil and position.x ~= nil and position.y ~= nil and position.z ~= nil then
        return position
    end
    position = smbInventoryPosition(destination)
    if position ~= nil and position.x ~= nil and position.y ~= nil and position.z ~= nil then
        return position
    end
    return nil
end

local function smbInventoryObjectSquare(container)
    local object = smbInventoryMethod(container, "getObject")
    if object == nil then
        return nil
    end
    return smbInventoryMethod(object, "getSquare")
end

local function smbInventoryResolveBase(character, source, destination, args)
    if type(SMBManagerServerAccessAudit) ~= "table" then
        return {inSafehouse = false}
    end
    local square = smbInventoryMember(args, "square") or smbInventoryObjectSquare(source) or smbInventoryObjectSquare(destination)
    if square ~= nil and type(SMBManagerServerAccessAudit.smbBaseAtSquare) == "function" then
        local ok, base = pcall(SMBManagerServerAccessAudit.smbBaseAtSquare, square, character)
        if ok and type(base) == "table" then
            return base
        end
        return {inSafehouse = false}
    end
    if type(SMBManagerServerAccessAudit.smbBaseAt) ~= "function" then
        return {inSafehouse = false}
    end
    local position = smbInventoryBasePosition(source, destination)
    if position == nil then
        return {inSafehouse = false}
    end
    local ok, base = pcall(SMBManagerServerAccessAudit.smbBaseAt, position.x, position.y, position.z, character)
    if ok and type(base) == "table" then
        return base
    end
    return {inSafehouse = false}
end

local function smbInventoryObserveUnsafe(action, character, item, source, destination, args)
    if not smbInventoryServerAuthority() then
        return false, "server_authority_required"
    end
    local rawAction = type(action) == "string" and action or ""
    local normalizedAction = smbInventoryText(rawAction, SMBManagerServerInventoryAudit.MAX_ACTION, "")
    if normalizedAction ~= rawAction or not SMB_MANAGER_INVENTORY_ACTIONS[normalizedAction] then
        local state = smbInventoryState()
        state.ignored = state.ignored + 1
        return false, "unsupported_action"
    end
    local base = smbInventoryResolveBase(character, source, destination, args)
    if base == nil or base.inSafehouse ~= true then
        local state = smbInventoryState()
        state.outOfScope = state.outOfScope + 1
        return true, nil
    end
    if SMB_MANAGER_INVENTORY_MEMBER_ONLY_ACTIONS[normalizedAction] and base.actorAllowed == true then
        return true, nil
    end
    if not smbInventoryIsPlayer(character) then
        return smbInventoryFailure("not_player")
    end
    local subject, subjectReason = smbInventorySubject(character)
    if not subject then
        return smbInventoryFailure(subjectReason)
    end
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return smbInventoryFailure("audit_unavailable")
    end
    local gapFlushed, gapReason = smbInventoryFlushGap(subject)
    if not gapFlushed then
        return smbInventoryFailure(gapReason)
    end
    local itemData = smbInventoryItem(item)
    local sourceData = smbInventoryContainer(source)
    local destinationData = smbInventoryContainer(destination)
    local argsData = smbInventoryArgs(args)
    local targetAccountRef = nil
    if type(SMBManagerServerAccessAudit) == "table" and type(SMBManagerServerAccessAudit.smbBaseOwnerRef) == "function" then
        local okTarget, value = pcall(SMBManagerServerAccessAudit.smbBaseOwnerRef, base)
        targetAccountRef = okTarget and value or nil
    end
    local payload = {
        adminSchema = SMBManagerServerAdminEvents.ADMIN_SCHEMA,
        inventorySchema = SMBManagerServerInventoryAudit.SCHEMA,
        eventKind = "inventory.transaction",
        phase = "observed",
        authority = argsData.via == "timed_action" and "vanilla.server.timed_action" or "vanilla.server.callback",
        authorityQuality = argsData.via == "timed_action" and "server_postcondition" or "server_callback",
        sourcePath = argsData.via == "timed_action" and "ISMoveablesAction.complete" or "zombie.core.Transaction.updateItem",
        processorPath = argsData.via == "timed_action" and "media/lua/shared/Moveables/ISMoveablesAction.lua" or "media/lua/server/TransactionProcessor.lua",
        actualSprite = argsData.sprite,
        transactionAction = normalizedAction,
        transactionResult = "not_exposed",
        actorAccountRef = subject.accountRef,
        actorLoginRef = subject.loginRef,
        actorCharacterRef = subject.characterRef,
        actorSlotRef = subject.slotRef,
        actorAccountStrength = subject.accountStrength,
        actorGeneration = subject.generation,
        worldRef = subject.worldRef,
        itemPresent = itemData.present,
        itemType = itemData.itemType,
        itemFullType = itemData.fullType,
        itemTypeQuality = itemData.typeQuality,
        runtimeItemId = itemData.runtimeId,
        itemIdentity = itemData.identity,
        sourceContainerPresent = sourceData.present,
        sourceContainerType = sourceData.kind,
        sourceContainerPosition = sourceData.position,
        sourceContainerPositionQuality = sourceData.positionQuality,
        sourceContainerRuntimeId = sourceData.runtimeId,
        destinationContainerPresent = destinationData.present,
        destinationContainerType = destinationData.kind,
        destinationContainerPosition = destinationData.position,
        destinationContainerPositionQuality = destinationData.positionQuality,
        destinationContainerRuntimeId = destinationData.runtimeId,
        argsPresent = argsData.present,
        direction = argsData.direction,
        directionQuality = argsData.directionQuality,
        squarePosition = argsData.squarePosition,
        squarePositionQuality = argsData.squarePositionQuality,
        locatorIdentity = "runtime_or_position_only",
        targetAccountRef = targetAccountRef,
        actorAllowed = base.actorAllowed,
        inSafehouse = true,
        sensorId = "inventory.transaction"
    }
    local ok, accepted = pcall(SMBManagerServerAudit.smbEmit, "inventory", "transaction_" .. normalizedAction, subject.characterRef, payload, {
        target = targetAccountRef,
        result = "observed",
        reason = "server_callback",
        sensitivity = "internal",
        retentionClass = "operational_30d"
    })
    if not ok or accepted ~= true then
        return smbInventoryFailure(ok and "audit_rejected" or "audit_emit_failed")
    end
    local state = smbInventoryState()
    state.observed = state.observed + 1
    state.lastFailure = nil
    pcall(smbInventoryTouchSensorSuccess, state)
    return true, nil
end

function SMBManagerServerInventoryAudit.smbOnProcessTransaction(action, character, item, source, destination, args)
    local ok, accepted, reason = pcall(smbInventoryObserveUnsafe, action, character, item, source, destination, args)
    if not ok then
        return smbInventoryFailure("observer_exception")
    end
    return accepted, reason
end

local function smbInventoryObjectPresent(square, object)
    if square == nil or object == nil then
        return nil
    end
    local objects = smbInventoryMethod(square, "getObjects")
    if objects == nil or type(objects.contains) ~= "function" then
        return nil
    end
    local ok, present = pcall(objects.contains, objects, object)
    if ok then
        return present == true
    end
    return nil
end

local function smbInventoryMoveableBefore(action)
    local actionName = SMBManagerServerInventoryAudit.MOVEABLE_MODES[action and action.mode]
    if actionName == nil or action.character == nil or action.square == nil then
        return nil
    end
    if type(SMBManagerServerAccessAudit) ~= "table" or type(SMBManagerServerAccessAudit.smbBaseAtSquare) ~= "function" then
        return nil
    end
    local base = SMBManagerServerAccessAudit.smbBaseAtSquare(action.square, action.character)
    if type(base) ~= "table" or base.inSafehouse ~= true then
        return nil
    end
    local object = type(action.moveProps) == "table" and action.moveProps.object or nil
    return {actionName = actionName, object = object}
end

local function smbInventoryMoveableAfter(action, before)
    if (before.actionName == "pickUpMoveable" or before.actionName == "scrapMoveable")
        and smbInventoryObjectPresent(action.square, before.object) == true then
        return
    end
    SMBManagerServerInventoryAudit.smbOnProcessTransaction(before.actionName, action.character, nil, nil, nil,
        {square = action.square, sprite = action.origSpriteName, via = "timed_action"})
end

local function smbInventoryMoveableComplete(action, ...)
    local original = smbInventoryState().moveablesOriginal
    local okBefore, before = pcall(smbInventoryMoveableBefore, action)
    local okCall, result = pcall(original, action, ...)
    if okBefore and before ~= nil then
        pcall(smbInventoryMoveableAfter, action, before)
    end
    if not okCall then
        error(result)
    end
    return result
end

function SMBManagerServerInventoryAudit.smbWrapMoveables()
    local state = smbInventoryState()
    if state.moveablesWrapped == true then
        return true
    end
    if not smbInventoryServerAuthority() or type(ISMoveablesAction) ~= "table" or type(ISMoveablesAction.complete) ~= "function" then
        return false
    end
    state.moveablesOriginal = ISMoveablesAction.complete
    ISMoveablesAction.complete = smbInventoryMoveableComplete
    state.moveablesWrapped = true
    return true
end

function SMBManagerServerInventoryAudit.smbStatus()
    local state = smbInventoryState()
    return {
        schema = SMBManagerServerInventoryAudit.SCHEMA,
        registered = state.registered == true,
        observed = state.observed,
        ignored = state.ignored,
        dropped = state.dropped,
        outOfScope = state.outOfScope,
        gapOpen = state.gapOpen,
        gapDropped = state.gapDropped,
        gapStartedAt = state.gapStartedAt,
        lastFailure = state.lastFailure,
        quality = state.registered == true and "partial" or "none",
        complete = false
    }
end

local function smbInventoryReadEvent()
    return Events and Events.OnProcessTransaction or nil
end

local function smbInventoryAddEvent(event)
    event.Add(SMBManagerServerInventoryAudit.smbOnProcessTransaction)
end

function SMBManagerServerInventoryAudit.smbRegister()
    local state = smbInventoryState()
    if state.registered == true then
        return true
    end
    if not smbInventoryServerAuthority() then
        if type(SMBManagerServerAdminEvents) == "table"
            and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
            SMBManagerServerAdminEvents.smbSetSensorState("inventory.transaction", false, false, "server_authority_required", "none", false)
        end
        return false
    end
    local eventOk, event = pcall(smbInventoryReadEvent)
    if not eventOk then
        event = nil
    end
    if event == nil or type(event.Add) ~= "function" then
        if type(SMBManagerServerAdminEvents) == "table"
            and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
            SMBManagerServerAdminEvents.smbSetSensorState("inventory.transaction", false, false, "event_unavailable", "none", false)
        end
        return false
    end
    local ok = pcall(smbInventoryAddEvent, event)
    if not ok then
        if type(SMBManagerServerAdminEvents) == "table"
            and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
            SMBManagerServerAdminEvents.smbSetSensorState("inventory.transaction", false, false, "event_registration_failed", "none", false)
        end
        return false
    end
    state.registered = true
    if type(SMBManagerServerAdminEvents) == "table"
        and type(SMBManagerServerAdminEvents.smbSetSensorState) == "function" then
        SMBManagerServerAdminEvents.smbSetSensorState("inventory.transaction", true, not state.gapOpen, state.gapOpen and "inventory_gap_open" or nil, "partial", false)
    end
    return true
end

SMBManagerServerInventoryAudit.smbRegister()
SMBManagerServerInventoryAudit.smbWrapMoveables()
