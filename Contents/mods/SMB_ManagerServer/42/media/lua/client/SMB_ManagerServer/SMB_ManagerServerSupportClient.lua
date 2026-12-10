--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "Chat/ISChat"
SMBManagerServerSupportClient = SMBManagerServerSupportClient or {} -- Small command entry surface, all decisions remain server-side.
local SMB_SUPPORT_CLIENT = SMBManagerServerSupportClient -- Local response correlation.
local SMB_SUPPORT_NEXT = 0 -- Monotonic request suffix within this connection.
local SMB_SUPPORT_PENDING = {} -- Bounded outstanding read or write requests.
local SMB_SUPPORT_ORIGINAL = ISChat.onCommandEntered -- Preserve the existing vanilla chat route.

local function smbSupportClientMessage(text)
    if type(smbManagerServerPanelInjectVanillaChat) == "function" then
        smbManagerServerPanelInjectVanillaChat({ok = true, author = "SMB", text = text})
    end
end

function SMB_SUPPORT_CLIENT.smbRequest(action, onlineId, hours)
    local player = getPlayer()
    if not player or not isClient() then return false end
    local count = 0
    local now = getTimestampMs()
    for id, issued in pairs(SMB_SUPPORT_PENDING) do
        if now - issued > 30000 then SMB_SUPPORT_PENDING[id] = nil else count = count + 1 end
    end
    if count >= 8 then return false end
    SMB_SUPPORT_NEXT = SMB_SUPPORT_NEXT + 1
    local id = "support-" .. tostring(now) .. "-" .. tostring(SMB_SUPPORT_NEXT)
    SMB_SUPPORT_PENDING[id] = now
    sendClientCommand(player, "SMB_ManagerServer", "support_request", {
        schema = 1, requestId = id, action = action, onlineId = onlineId, hours = hours
    })
    return true
end

local function smbSupportClientCommand(self)
    local text = self.textEntry:getText()
    if not string.match(text or "", "^/smb%s") and text ~= "/smb" then
        return SMB_SUPPORT_ORIGINAL(self)
    end
    local args = {}
    for word in string.gmatch(text, "%S+") do args[#args + 1] = word end
    local sent = false
    if args[2] == "players" and #args == 2 then
        sent = SMB_SUPPORT_CLIENT.smbRequest("roster")
    elseif args[2] == "survival" and #args == 3 then
        sent = SMB_SUPPORT_CLIENT.smbRequest("survival_read", tonumber(args[3]))
    elseif args[2] == "survival" and #args == 5 and args[5] == "confirm" then
        sent = SMB_SUPPORT_CLIENT.smbRequest("survival_set", tonumber(args[3]), tonumber(args[4]))
    else
        smbSupportClientMessage(getText("UI_SMB_ManagerServer_SupportHelp"))
    end
    if sent then smbSupportClientMessage(getText("UI_SMB_ManagerServer_Waiting")) end
    self.textEntry:setText("")
    self:unfocus()
end

local function smbSupportClientResponse(module, command, reply)
    if module ~= "SMB_ManagerServer" or command ~= "support_response" or type(reply) ~= "table" or reply.schema ~= 1 then return end
    if not SMB_SUPPORT_PENDING[reply.requestId] then return end
    SMB_SUPPORT_PENDING[reply.requestId] = nil
    if reply.ok ~= true then
        smbSupportClientMessage(getText("UI_SMB_ManagerServer_SupportFailure", tostring(reply.reason or "unknown")))
        return
    end
    local data = reply.data or {}
    if type(data.players) == "table" then
        smbSupportClientMessage(getText("UI_SMB_ManagerServer_SupportRoster", tostring(#data.players)))
        for i = 1, math.min(#data.players, 128) do
            local p = data.players[i]
            local label = string.gsub(tostring(p.label or "?"), "[%c<>]", "")
            local state = p.online and "UI_SMB_ManagerServer_SupportOnline" or "UI_SMB_ManagerServer_SupportOffline"
            smbSupportClientMessage(getText(state, label, tostring(p.onlineId or "")))
        end
    elseif type(data.hours) == "number" then
        smbSupportClientMessage(getText("UI_SMB_ManagerServer_SupportHours", string.format("%.2f", data.hours)))
    end
end

local function smbSupportClientReset()
    SMB_SUPPORT_PENDING = {}
end

ISChat.onCommandEntered = smbSupportClientCommand
Events.OnServerCommand.Add(smbSupportClientResponse)
Events.OnDisconnect.Add(smbSupportClientReset)
