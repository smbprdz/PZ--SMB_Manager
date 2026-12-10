--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerLiveFeed = SMBManagerServerLiveFeed or {} -- Server live event feed for staff.
SMBManagerServerLiveFeed.SCHEMA = 1 -- Push payload schema.
SMBManagerServerLiveFeed.RING_SIZE = 256 -- Accepted ledger events kept for catch-up.
SMBManagerServerLiveFeed.PUSH_INTERVAL_MS = 500 -- Minimum time between two pushes.
SMBManagerServerLiveFeed.MAX_ROWS_PER_PUSH = 20 -- Event rows in one push.
SMBManagerServerLiveFeed.MAX_PUSH_BYTES = 6144 -- Serialized ceiling of one push.
SMBManagerServerLiveFeed.PUSH_OVERHEAD_BYTES = 160 -- Fixed envelope estimate of one push.
SMBManagerServerLiveFeed.SUBSCRIPTION_TTL_MS = 30000 -- Silence after which a subscription lapses.
SMBManagerServerLiveFeed.DENIED_AUDIT_INTERVAL_MS = 600000 -- One ledger record per denied player in this window.
SMBManagerServerLiveFeed.COMMAND_MIN_INTERVAL_MS = 200 -- Per-player floor between two subscribe commands.
SMBManagerServerLiveFeed.MAX_SUBSCRIBERS = 16 -- Simultaneous live viewers.
SMBManagerServerLiveFeed.MAX_PROVISIONAL = 32 -- Open in-progress rows.
SMBManagerServerLiveFeed.MAX_PROVISIONAL_PER_PUSH = 8 -- In-progress rows in one push.
SMBManagerServerLiveFeed.INITIAL_BACKLOG = 40 -- Sequences replayed to a fresh subscriber.
SMBManagerServerLiveFeed.MAX_REQUEST_ID = 96 -- Request identifier length.
SMBManagerServerLiveFeed.MAX_DENIED_TRACKED = 64 -- Denied-player memory bound.
SMBManagerServerLiveFeed.MAX_TEXT = 240 -- Text field ceiling.
SMBManagerServerLiveFeed.watchers = SMBManagerServerLiveFeed.watchers or 0 -- Live subscriber count read by cheap guards.
SMBManagerServerLiveFeed.projectionCalls = SMBManagerServerLiveFeed.projectionCalls or 0 -- Projections built, one per event at most.
SMBManagerServerLiveFeed.state = SMBManagerServerLiveFeed.state or {slots = {}, newest = 0, subscribers = {}, subscriberCount = 0, provisional = {}, provisionalCount = 0, deniedAt = {}, deniedCount = 0, attemptAt = {}, attemptCount = 0, lastPushMs = 0} -- Ring, subscribers and in-progress rows.

local SMB_LIVE_FEED_FILTERS = {all = true, base = true, items = true, cheat = true, admin = true, death = true, fire = true, build = true, vehicle = true, session = true, technical = true} -- Selectable family filters.
local SMB_LIVE_FEED_TECHNICAL_CATEGORIES = {audit = true, integrity = true, permission = true, integration = true} -- Ledger categories hidden by default.
local SMB_LIVE_FEED_PROVISIONAL_FILTERS = {all = true, base = true, items = true} -- Filters that receive in-progress rows.
local SMB_LIVE_FEED_SESSION_ACTIONS = {admin_character_first_seen = true, admin_character_joined = true, admin_character_reconnected = true, admin_character_left = true, admin_character_replaced = true, admin_character_observed = true} -- Join and leave records emitted as administration.

local function smbLiveFeedNowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        value = tonumber(ok and value or nil)
        if value and value == value and value >= 0 then
            return math.floor(value)
        end
    end
    return 0
end

local function smbLiveFeedStarts(text, prefix)
    return string.sub(text, 1, #prefix) == prefix
end

local function smbLiveFeedModule()
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.MODULE) == "string" then
        return SMBManagerServer.MODULE
    end
    return "SMB_ManagerServer"
end

local function smbLiveFeedCommandName(field, fallback)
    if type(SMBManagerServer) == "table" and type(SMBManagerServer[field]) == "string" then
        return SMBManagerServer[field]
    end
    return fallback
end

local function smbLiveFeedSend(player, command, payload)
    if not player or type(sendServerCommand) ~= "function" then
        return false
    end
    local ok = pcall(sendServerCommand, player, smbLiveFeedModule(), command, payload)
    return ok
end

local function smbLiveFeedClassify(event)
    local category = event.category
    local action = tostring(event.action or "")
    local payload = type(event.payload) == "table" and event.payload or {}
    local set = {}
    if SMB_LIVE_FEED_TECHNICAL_CATEGORIES[category] == true or string.find(action, "_gap$") ~= nil or action == "staff_decision" then
        set.technical = true
        return set
    end
    if category == "access" then
        set.base = true
        if smbLiveFeedStarts(action, "vehicle_") then
            set.vehicle = true
        end
    elseif category == "inventory" then
        set.items = true
        if smbLiveFeedStarts(action, "base_items_") or string.find(action, "^transaction_.*Moveable$") ~= nil then
            set.base = true
        end
    elseif category == "world" then
        if action == "appliance_toggled" then
            set.base = true
        end
        if smbLiveFeedStarts(action, "fire_") then
            set.fire = true
        end
        if smbLiveFeedStarts(action, "build_") or smbLiveFeedStarts(action, "sledgehammer_") then
            set.build = true
            if payload.inSafehouse == true then
                set.base = true
            end
        end
    elseif category == "guard" then
        set.cheat = true
    elseif category == "moderation" then
        set.admin = true
    elseif category == "administration" then
        if action == "admin_character_died" then
            set.death = true
        elseif SMB_LIVE_FEED_SESSION_ACTIONS[action] == true then
            set.session = true
        else
            set.admin = true
        end
    elseif category == "death" then
        set.death = true
    elseif category == "combat" then
        if smbLiveFeedStarts(action, "pvp_") then
            set.death = true
        end
    elseif category == "session" then
        if action == "character_died" then
            set.death = true
        else
            set.session = true
        end
    elseif category == "vehicle" then
        set.vehicle = true
    end
    return set
end

local function smbLiveFeedMatches(slot, filter)
    if slot.families == nil then
        slot.families = smbLiveFeedClassify(slot.event)
    end
    local set = slot.families
    if filter == "technical" then
        return set.technical == true
    end
    if set.technical == true then
        return false
    end
    if filter == "all" then
        return true
    end
    return set[filter] == true
end

local function smbLiveFeedProjection(slot)
    if slot.projection == nil then
        slot.projection = false
        slot.bytes = 0
        local audit = SMBManagerServerAudit
        if type(audit) == "table" and type(audit.smbProjectEvent) == "function" then
            SMBManagerServerLiveFeed.projectionCalls = SMBManagerServerLiveFeed.projectionCalls + 1
            local ok, projection, bytes = pcall(audit.smbProjectEvent, slot.event)
            if ok and type(projection) == "table" then
                slot.projection = projection
                slot.bytes = tonumber(bytes) or 0
            end
        end
    end
    if slot.projection == false then
        return nil, 0
    end
    return slot.projection, slot.bytes
end

local function smbLiveFeedAccountLabel(ref)
    local history = SMBManagerServerPlayerHistory
    if type(ref) ~= "string" or ref == "" or type(history) ~= "table" or type(history.smbAccountLabel) ~= "function" then
        return nil
    end
    local ok, label = pcall(history.smbAccountLabel, ref)
    if ok and type(label) == "string" and label ~= "" then
        return label
    end
    return nil
end

local function smbLiveFeedCut(text)
    text = tostring(text or "")
    local limit = SMBManagerServerLiveFeed.MAX_TEXT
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

local function smbLiveFeedTypesText(summary)
    if type(summary.itemTypes) ~= "table" then
        return nil
    end
    local parts = {}
    for index = 1, #summary.itemTypes do
        if type(summary.itemTypes[index]) == "string" then
            table.insert(parts, summary.itemTypes[index])
        end
    end
    local joined = table.concat(parts, ", ")
    local more = tonumber(summary.moreTypes)
    if more and more > 0 then
        joined = (joined == "" and "" or (joined .. " ")) .. "+" .. tostring(math.floor(more))
    end
    if joined == "" then
        return nil
    end
    return smbLiveFeedCut(joined)
end

local function smbLiveFeedApproxBytes(row)
    local total = 8
    for key, value in pairs(row) do
        total = total + #tostring(key) + #tostring(value) + 6
    end
    return total
end

local function smbLiveFeedProvisionalRow(key, entry)
    if entry.projection == nil then
        local summary = entry.summary
        local position = type(summary.containerPosition) == "table" and summary.containerPosition or {}
        local row = {
            key = key,
            provisional = true,
            category = "inventory",
            action = summary.direction == "taken" and "base_items_taken" or "base_items_put",
            result = "in_progress",
            actorAccountRef = type(summary.actorAccountRef) == "string" and summary.actorAccountRef or nil,
            actorCharacterRef = type(summary.actorCharacterRef) == "string" and summary.actorCharacterRef or nil,
            targetAccountRef = type(summary.targetAccountRef) == "string" and summary.targetAccountRef or nil,
            actorLabel = smbLiveFeedAccountLabel(summary.actorAccountRef) or smbLiveFeedAccountLabel(summary.actorCharacterRef),
            targetLabel = smbLiveFeedAccountLabel(summary.targetAccountRef),
            baseKind = type(summary.baseKind) == "string" and summary.baseKind or nil,
            containerType = type(summary.containerType) == "string" and summary.containerType or nil,
            positionX = tonumber(position.x),
            positionY = tonumber(position.y),
            positionZ = tonumber(position.z),
            itemCount = tonumber(summary.itemCount),
            itemTypesText = smbLiveFeedTypesText(summary),
            actorAllowed = false,
            timestampUtc = smbLiveFeedNowMs()
        }
        entry.projection = row
        entry.bytes = smbLiveFeedApproxBytes(row)
    end
    return entry.projection, entry.bytes
end

local function smbLiveFeedResetProvisional(state)
    state.provisional = {}
    state.provisionalCount = 0
end

local function smbLiveFeedRemove(player)
    local state = SMBManagerServerLiveFeed.state
    if state.subscribers[player] == nil then
        return false
    end
    state.subscribers[player] = nil
    state.subscriberCount = state.subscriberCount - 1
    if state.subscriberCount < 0 then
        state.subscriberCount = 0
    end
    SMBManagerServerLiveFeed.watchers = state.subscriberCount
    if state.subscriberCount == 0 then
        smbLiveFeedResetProvisional(state)
    end
    return true
end

local function smbLiveFeedBacklogStart(state)
    local start = state.newest - SMBManagerServerLiveFeed.INITIAL_BACKLOG
    if start < 0 then
        return 0
    end
    return start
end

local function smbLiveFeedBuildPush(sub, now)
    local state = SMBManagerServerLiveFeed.state
    local newest = state.newest
    local ring = SMBManagerServerLiveFeed.RING_SIZE
    local oldest = newest - ring + 1
    if oldest < 1 then
        oldest = 1
    end
    local payload = {schema = SMBManagerServerLiveFeed.SCHEMA, requestId = sub.ackRequestId, events = {}, serverTimeUtcMs = now}
    local pending = sub.ackRequestId ~= nil
    sub.ackRequestId = nil
    if sub.lastSequence > newest then
        sub.lastSequence = smbLiveFeedBacklogStart(state)
    elseif sub.lastSequence + 1 < oldest then
        payload.gap = oldest - sub.lastSequence - 1
        sub.lastSequence = oldest - 1
        pending = true
    end
    local events = payload.events
    local bytes = SMBManagerServerLiveFeed.PUSH_OVERHEAD_BYTES
    local rows = 0
    local seq = sub.lastSequence
    while seq < newest do
        local nextSeq = seq + 1
        local slot = state.slots[nextSeq % ring + 1]
        if slot ~= nil and slot.sequence == nextSeq and smbLiveFeedMatches(slot, sub.filter) then
            local projection, size = smbLiveFeedProjection(slot)
            if projection and size > SMBManagerServerLiveFeed.MAX_PUSH_BYTES then
                payload.dropped = (payload.dropped or 0) + 1
            elseif projection then
                if rows >= SMBManagerServerLiveFeed.MAX_ROWS_PER_PUSH or (rows > 0 and bytes + size > SMBManagerServerLiveFeed.MAX_PUSH_BYTES) then
                    payload.more = true
                    break
                end
                rows = rows + 1
                events[rows] = projection
                bytes = bytes + size + 1
            end
        end
        seq = nextSeq
    end
    sub.lastSequence = seq
    payload.lastSequence = seq
    if SMB_LIVE_FEED_PROVISIONAL_FILTERS[sub.filter] == true then
        local provisional = {}
        for key, entry in pairs(state.provisional) do
            if sub.provSent[key] ~= entry.version and #provisional < SMBManagerServerLiveFeed.MAX_PROVISIONAL_PER_PUSH then
                local row, size = smbLiveFeedProvisionalRow(key, entry)
                if bytes + size <= SMBManagerServerLiveFeed.MAX_PUSH_BYTES then
                    table.insert(provisional, row)
                    sub.provSent[key] = entry.version
                    bytes = bytes + size
                end
            end
        end
        local finished = {}
        for key in pairs(sub.provSent) do
            if state.provisional[key] == nil then
                table.insert(finished, key)
            end
        end
        for index = 1, #finished do
            sub.provSent[finished[index]] = nil
        end
        if #provisional > 0 then
            payload.provisional = provisional
            pending = true
        end
        if #finished > 0 then
            payload.provisionalDone = finished
            pending = true
        end
    end
    if rows > 0 then
        pending = true
    end
    return payload, pending
end

function SMBManagerServerLiveFeed.smbOnEvent(event)
    local state = SMBManagerServerLiveFeed.state
    local sequence = type(event) == "table" and tonumber(event.sequence) or nil
    if not sequence then
        return
    end
    local index = sequence % SMBManagerServerLiveFeed.RING_SIZE + 1
    local slot = state.slots[index]
    if slot == nil then
        state.slots[index] = {sequence = sequence, event = event}
    else
        slot.sequence = sequence
        slot.event = event
        slot.families = nil
        slot.projection = nil
        slot.bytes = nil
    end
    state.newest = sequence
end

function SMBManagerServerLiveFeed.smbProvisional(rowKey, summary)
    local state = SMBManagerServerLiveFeed.state
    if state.subscriberCount == 0 or type(rowKey) ~= "string" or #rowKey > 128 or type(summary) ~= "table" then
        return
    end
    local entry = state.provisional[rowKey]
    if entry == nil then
        if state.provisionalCount >= SMBManagerServerLiveFeed.MAX_PROVISIONAL then
            return
        end
        entry = {version = 0}
        state.provisional[rowKey] = entry
        state.provisionalCount = state.provisionalCount + 1
    end
    state.provisionalSerial = (state.provisionalSerial or 0) + 1
    entry.version = state.provisionalSerial
    entry.summary = summary
    entry.projection = nil
end

function SMBManagerServerLiveFeed.smbProvisionalDone(rowKey)
    local state = SMBManagerServerLiveFeed.state
    if state.provisional[rowKey] == nil then
        return
    end
    state.provisional[rowKey] = nil
    state.provisionalCount = state.provisionalCount - 1
end

function SMBManagerServerLiveFeed.smbDisconnect(player)
    return smbLiveFeedRemove(player)
end

local function smbLiveFeedValidRequest(payload)
    if type(payload) ~= "table" then
        return false
    end
    if type(SMBManagerServer) == "table" and SMBManagerServer.PROTOCOL_SCHEMA ~= nil and payload.schema ~= SMBManagerServer.PROTOCOL_SCHEMA then
        return false
    end
    local requestId = payload.requestId
    if type(requestId) ~= "string" or requestId == "" or #requestId > SMBManagerServerLiveFeed.MAX_REQUEST_ID or string.find(requestId, "[%c]", 1) then
        return false
    end
    if payload.filter ~= nil and (type(payload.filter) ~= "string" or SMB_LIVE_FEED_FILTERS[payload.filter] ~= true) then
        return false
    end
    local after = payload.afterSequence
    if after ~= nil and (type(after) ~= "number" or after ~= math.floor(after) or after < 0 or after > 9007199254740991) then
        return false
    end
    local keys = 0
    for _ in pairs(payload) do
        keys = keys + 1
    end
    return keys <= 12
end

local function smbLiveFeedCanRead(player, payload)
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbCanReadAudit) ~= "function" then
        return false
    end
    local ok, allowed = pcall(SMBManagerServer.smbCanReadAudit, player, payload)
    return ok and allowed == true
end

local function smbLiveFeedAuditDenied(player, requestId, now)
    local state = SMBManagerServerLiveFeed.state
    local last = state.deniedAt[player]
    if last ~= nil and now - last < SMBManagerServerLiveFeed.DENIED_AUDIT_INTERVAL_MS then
        return
    end
    if last == nil then
        if state.deniedCount >= SMBManagerServerLiveFeed.MAX_DENIED_TRACKED then
            state.deniedAt = {}
            state.deniedCount = 0
        end
        state.deniedCount = state.deniedCount + 1
    end
    state.deniedAt[player] = now
    if type(SMBManagerServerAudit) ~= "table" or type(SMBManagerServerAudit.smbEmit) ~= "function" then
        return
    end
    local actor = nil
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbAuditPlayerName) == "function" then
        local named, name = pcall(SMBManagerServer.smbAuditPlayerName, player)
        actor = named and name or nil
    end
    pcall(SMBManagerServerAudit.smbEmit, "permission", "live_subscribe_denied", actor, {}, {requestId = requestId, result = "denied", reason = "capability_denied"})
end

local function smbLiveFeedDeny(player, requestId, reason)
    smbLiveFeedSend(player, smbLiveFeedCommandName("LIVE_DENIED", "live_denied"), {schema = SMBManagerServerLiveFeed.SCHEMA, requestId = requestId, reason = reason})
end

function SMBManagerServerLiveFeed.smbOnCommand(player, command, payload)
    local state = SMBManagerServerLiveFeed.state
    if command == smbLiveFeedCommandName("LIVE_UNSUBSCRIBE", "live_unsubscribe") then
        smbLiveFeedRemove(player)
        return true
    end
    local now = smbLiveFeedNowMs()
    local attempted = state.attemptAt[player]
    if attempted ~= nil and now - attempted < SMBManagerServerLiveFeed.COMMAND_MIN_INTERVAL_MS then
        return true
    end
    if attempted == nil then
        if state.attemptCount >= SMBManagerServerLiveFeed.MAX_DENIED_TRACKED then
            state.attemptAt = {}
            state.attemptCount = 0
        end
        state.attemptCount = state.attemptCount + 1
    end
    state.attemptAt[player] = now
    if not smbLiveFeedValidRequest(payload) then
        smbLiveFeedDeny(player, type(payload) == "table" and type(payload.requestId) == "string" and payload.requestId or nil, "live_request_invalid")
        return true
    end
    local sub = state.subscribers[player]
    if not smbLiveFeedCanRead(player, payload) then
        smbLiveFeedRemove(player)
        smbLiveFeedDeny(player, payload.requestId, "capability_denied")
        smbLiveFeedAuditDenied(player, payload.requestId, now)
        return true
    end
    local filter = payload.filter or "all"
    if sub == nil then
        if state.subscriberCount >= SMBManagerServerLiveFeed.MAX_SUBSCRIBERS then
            smbLiveFeedDeny(player, payload.requestId, "live_capacity")
            return true
        end
        local start = payload.afterSequence
        if start == nil then
            start = smbLiveFeedBacklogStart(state)
        end
        sub = {filter = filter, lastSequence = start, provSent = {}}
        state.subscribers[player] = sub
        state.subscriberCount = state.subscriberCount + 1
        SMBManagerServerLiveFeed.watchers = state.subscriberCount
    elseif sub.filter ~= filter then
        sub.filter = filter
        sub.provSent = {}
        sub.lastSequence = payload.afterSequence or smbLiveFeedBacklogStart(state)
    end
    sub.expiresAtMs = now + SMBManagerServerLiveFeed.SUBSCRIPTION_TTL_MS
    sub.ackRequestId = payload.requestId
    return true
end

function SMBManagerServerLiveFeed.smbTick()
    local state = SMBManagerServerLiveFeed.state
    if state.subscriberCount == 0 then
        return
    end
    local now = smbLiveFeedNowMs()
    if now - state.lastPushMs < SMBManagerServerLiveFeed.PUSH_INTERVAL_MS then
        return
    end
    state.lastPushMs = now
    local lapsed = {}
    for player, sub in pairs(state.subscribers) do
        if now >= sub.expiresAtMs then
            table.insert(lapsed, player)
        else
            local payload, pending = smbLiveFeedBuildPush(sub, now)
            if pending then
                smbLiveFeedSend(player, smbLiveFeedCommandName("LIVE_EVENTS", "live_events"), payload)
            end
        end
    end
    for index = 1, #lapsed do
        smbLiveFeedRemove(lapsed[index])
    end
end

if type(isServer) == "function" and isServer() and Events then
    if Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add then
        Events.OnTickEvenPaused.Add(SMBManagerServerLiveFeed.smbTick)
    elseif Events.OnTick and Events.OnTick.Add then
        Events.OnTick.Add(SMBManagerServerLiveFeed.smbTick)
    end
end
