--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerPresence = SMBManagerServerPresence or {} -- Notifications from committed SMB identity transitions.
local SMB_PRESENCE = SMBManagerServerPresence -- Server-owned notification state.
local SMB_PRESENCE_QUEUE = {} -- At most 128 transient notices, never a second identity registry.
local SMB_PRESENCE_LAST_SEQUENCE = 0 -- Duplicate committed callbacks are ignored within this process.
local SMB_PRESENCE_ACTIONS = {character_joined = "arrival", character_reconnected = "arrival", character_left = "departure"} -- Material presence transitions.

local function smbPresenceReadOption(name)
    local options = getSandboxOptions()
    local option = options and options:getOptionByName("SMB_ManagerServer." .. name)
    if option then
        return option:getValue()
    end
    return nil
end

function SMB_PRESENCE.smbBoolean(name, fallback)
    local ok, value = pcall(smbPresenceReadOption, name)
    if ok and type(value) == "boolean" then
        return value
    end
    return fallback == true
end

local function smbPresenceText(name)
    local ok, value = pcall(smbPresenceReadOption, name)
    if ok and type(value) == "string" and #value <= 320 then
        return value
    end
    return ""
end

local function smbPresencePlain(text)
    return (string.gsub(tostring(text or ""), "[%c<>]", ""))
end

function SMB_PRESENCE.smbFormat(template, label)
    local safe = smbPresencePlain(label)
    local remaining = smbPresencePlain(template)
    local output = ""
    while true do
        local first, last = string.find(remaining, "{player}", 1, true)
        if not first then
            return string.sub(output .. remaining, 1, 512)
        end
        output = output .. string.sub(remaining, 1, first - 1) .. safe
        remaining = string.sub(remaining, last + 1)
    end
end

local function smbPresenceAudit(item, result, reason)
    return SMBManagerServerAudit.smbEmit("session", "presence_notice", item.accountRef, {
        historySequence = item.sequence,
        presenceKind = item.kind,
        messageBytes = #item.text
    }, {target = item.characterRef, requestId = item.requestId, result = result, reason = reason})
end

function SMB_PRESENCE.smbCommitted(event, record)
    if type(event) ~= "table" or type(record) ~= "table" or type(event.sequence) ~= "number" then
        return false
    end
    if event.sequence <= SMB_PRESENCE_LAST_SEQUENCE then
        return false
    end
    SMB_PRESENCE_LAST_SEQUENCE = event.sequence
    local kind = SMB_PRESENCE_ACTIONS[event.action]
    if not kind then
        return false
    end
    local prefix = kind == "arrival" and "PresenceJoinNotice" or "PresenceLeaveNotice"
    if not SMB_PRESENCE.smbBoolean(prefix .. "Enabled", false) then
        return false
    end
    local template = smbPresenceText(prefix .. "Template")
    if template == "" then
        local key = kind == "arrival" and "UI_SMB_ManagerServer_PresenceArrival" or "UI_SMB_ManagerServer_PresenceDeparture"
        template = getText(key)
        if template == key then
            template = kind == "arrival" and "{player} connected." or "{player} disconnected."
        end
    end
    local item = {
        kind = kind, sequence = event.sequence, accountRef = record.accountRef,
        characterRef = record.characterRef, requestId = "presence-" .. tostring(event.sequence),
        text = SMB_PRESENCE.smbFormat(template, record.label), readyAt = getTimestampMs() + 2000
    }
    if #SMB_PRESENCE_QUEUE >= 128 then
        smbPresenceAudit(item, "failed", "notice_queue_full")
        return false
    end
    SMB_PRESENCE_QUEUE[#SMB_PRESENCE_QUEUE + 1] = item
    return true
end

function SMB_PRESENCE.smbTick()
    local now = getTimestampMs()
    for count = 1, 4 do
        local item = SMB_PRESENCE_QUEUE[1]
        if not item or now < item.readyAt then
            return
        end
        table.remove(SMB_PRESENCE_QUEUE, 1)
        local prefix = item.kind == "arrival" and "PresenceJoinNotice" or "PresenceLeaveNotice"
        if SMB_PRESENCE.smbBoolean(prefix .. "Enabled", false) then
            local audited, accepted = pcall(smbPresenceAudit, item, "requested", "identity_committed")
            if audited and accepted == true then
                local ok, sent = pcall(SMBManagerServer.smbBroadcastSystemMessage, item.requestId, item.text)
                smbPresenceAudit(item, ok and sent == true and "dispatched" or "failed", "transport_attempt")
            end
        end
    end
end

if isServer() then
Events.OnTickEvenPaused.Add(SMB_PRESENCE.smbTick)
end
