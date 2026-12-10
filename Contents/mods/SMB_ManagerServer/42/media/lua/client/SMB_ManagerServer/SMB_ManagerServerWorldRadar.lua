--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISToolTip"

SMBManagerServerWorldRadar = {} -- Read-only build attribution overlay over the world.

local R = SMBManagerServerWorldRadar -- Client-only namespace.
local SMB_MANAGER_RADAR_RADIUS = 24 -- Tiles fetched around the operator by one area read.
local SMB_MANAGER_RADAR_REFETCH_TILES = 10 -- Operator movement that earns a new area read.
local SMB_MANAGER_RADAR_COOLDOWN_MS = 5000 -- Minimum gap between area reads, well inside the server rate limit.
local SMB_MANAGER_RADAR_MAX_RECORDS = 96 -- Mirror of the server ceiling; a larger payload is refused.

R.enabled = false
R.records = {}
R.coverage = nil
R.truncated = false
R.anchorX = nil
R.anchorY = nil
R.anchorZ = nil
R.lastRequestMs = nil
R.expectedRequestId = nil
R.tooltip = nil
R.shownKey = nil

function smbManagerServerWorldRadarText(key)
    return getText(key)
end

function smbManagerServerWorldRadarKey(x, y, z)
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
end

function smbManagerServerWorldRadarClock()
    if type(getTimestampMs) ~= "function" then
        return nil
    end
    local ok, value = pcall(getTimestampMs)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

function smbManagerServerWorldRadarLocalTime(timestampMs)
    local stamp = tonumber(timestampMs)
    if not stamp or type(os) ~= "table" or type(os.date) ~= "function" then
        return nil
    end
    local offset = 0
    if type(smbManagerLocalUtcOffsetMs) == "function" then
        local read, value = pcall(smbManagerLocalUtcOffsetMs, stamp)
        if read and type(value) == "number" and value == value then
            offset = value
        end
    end
    local ok, text = pcall(os.date, "!%Y-%m-%d %H:%M", (stamp + offset) / 1000)
    if not ok then
        return nil
    end
    return text
end

function smbManagerServerWorldRadarOverWindow()
    if type(getMouseX) ~= "function" or type(getMouseY) ~= "function" then
        return false
    end
    local x, y = getMouseX(), getMouseY()
    local windows = {SMBManagerServerStaffPanel, SMBManagerServerActionsPanel, SMBManagerServerEventPanel,
        SMBManagerServerPlayerHistoryPanel, SMBManagerServerVehicleClaimsPanel}
    for _, holder in ipairs(windows) do
        local window = type(holder) == "table" and holder.instance or nil
        if window ~= nil and type(window.getIsVisible) == "function" and window:getIsVisible() then
            local ok, inside = pcall(function()
                return x >= window:getX() and x <= window:getX() + window:getWidth()
                    and y >= window:getY() and y <= window:getY() + window:getHeight()
            end)
            if ok and inside then
                return true
            end
        end
    end
    return false
end

function smbManagerServerWorldRadarSquareUnderCursor()
    if type(getPlayer) ~= "function" or type(screenToIsoX) ~= "function" or type(screenToIsoY) ~= "function" then
        return nil
    end
    local player = getPlayer()
    if not player then
        return nil
    end
    local ok, x, y, z = pcall(function()
        local index = player:getPlayerNum()
        local level = player:getZ()
        local worldX = screenToIsoX(index, getMouseX(), getMouseY(), level)
        local worldY = screenToIsoY(index, getMouseX(), getMouseY(), level)
        return math.floor(worldX), math.floor(worldY), math.floor(level)
    end)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil
    end
    return x, y, z
end

function smbManagerServerWorldRadarDescribe(record)
    local lines = {}
    local objectType = type(record.objectType) == "string" and record.objectType or "?"
    lines[#lines + 1] = getText("UI_SMB_ManagerServer_RadarObject", objectType)
    local actor = type(record.actor) == "string" and record.actor ~= "" and record.actor or nil
    if actor then
        lines[#lines + 1] = getText("UI_SMB_ManagerServer_RadarActor", actor)
    else
        lines[#lines + 1] = smbManagerServerWorldRadarText("UI_SMB_ManagerServer_RadarActorUnknown")
    end
    local when = smbManagerServerWorldRadarLocalTime(record.timestampMs)
    if when then
        lines[#lines + 1] = getText("UI_SMB_ManagerServer_RadarWhen", when)
    end
    if record.actorBinding ~= nil and record.actorBinding ~= "server_action_character" then
        lines[#lines + 1] = getText("UI_SMB_ManagerServer_RadarBinding", tostring(record.actorBinding))
    end
    return table.concat(lines, "\n")
end

function smbManagerServerWorldRadarMissText()
    local coverage = R.coverage
    if coverage == nil then
        return smbManagerServerWorldRadarText("UI_SMB_ManagerServer_RadarWaiting")
    end
    if R.truncated == true then
        return smbManagerServerWorldRadarText("UI_SMB_ManagerServer_RadarTruncated")
    end
    return smbManagerServerWorldRadarText("UI_SMB_ManagerServer_RadarNoRecord")
end

function smbManagerServerWorldRadarHide()
    R.shownKey = nil
    if R.tooltip then
        R.tooltip:setVisible(false)
        R.tooltip:removeFromUIManager()
    end
end

function smbManagerServerWorldRadarShow(key, description)
    if R.shownKey == key and R.tooltip and R.tooltip:getIsVisible() then
        return
    end
    if not R.tooltip then
        R.tooltip = ISToolTip:new()
        R.tooltip:initialise()
        R.tooltip.followMouse = true
        R.tooltip.maxLineWidth = 320
    end
    R.tooltip:setName(smbManagerServerWorldRadarText("UI_SMB_ManagerServer_RadarTitle"))
    R.tooltip:setDescription(description)
    R.tooltip:setVisible(true)
    R.tooltip:addToUIManager()
    R.shownKey = key
end

function smbManagerServerWorldRadarRequest(force)
    if not R.enabled then
        return false
    end
    if R.expectedRequestId ~= nil then
        return false
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbRequestWorldLookup) ~= "function" then
        return false
    end
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if not player then
        return false
    end
    local now = smbManagerServerWorldRadarClock()
    if force ~= true and now ~= nil and R.lastRequestMs ~= nil and now - R.lastRequestMs < SMB_MANAGER_RADAR_COOLDOWN_MS then
        return false
    end
    local ok, x, y, z = pcall(function()
        return math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    end)
    if not ok or type(x) ~= "number" then
        return false
    end
    local requestId = SMBManagerServer.smbRequestWorldLookup(x, y, z, SMB_MANAGER_RADAR_RADIUS)
    if type(requestId) ~= "string" then
        return false
    end
    R.expectedRequestId = requestId
    R.lastRequestMs = now
    R.anchorX, R.anchorY, R.anchorZ = x, y, z
    return true
end

function smbManagerServerWorldRadarOnResponse(payload)
    if type(payload) ~= "table" then
        return
    end
    if R.expectedRequestId == nil or payload.requestId ~= R.expectedRequestId then
        return
    end
    R.expectedRequestId = nil
    local records = type(payload.records) == "table" and payload.records or {}
    if #records > SMB_MANAGER_RADAR_MAX_RECORDS then
        return
    end
    local mapped = {}
    for _, record in ipairs(records) do
        if type(record) == "table" and record.x ~= nil and record.y ~= nil and record.z ~= nil then
            mapped[smbManagerServerWorldRadarKey(record.x, record.y, record.z)] = record
        end
    end
    R.records = mapped
    R.coverage = type(payload.coverage) == "string" and payload.coverage or "unknown"
    R.truncated = payload.truncated == true
    R.shownKey = nil
end

function smbManagerServerWorldRadarMoved()
    if R.anchorX == nil then
        return true
    end
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if not player then
        return false
    end
    local ok, moved = pcall(function()
        local dx = math.floor(player:getX()) - R.anchorX
        local dy = math.floor(player:getY()) - R.anchorY
        local dz = math.floor(player:getZ()) - R.anchorZ
        if dz ~= 0 then
            return true
        end
        if dx < 0 then dx = -dx end
        if dy < 0 then dy = -dy end
        return dx >= SMB_MANAGER_RADAR_REFETCH_TILES or dy >= SMB_MANAGER_RADAR_REFETCH_TILES
    end)
    return ok and moved == true
end

function smbManagerServerWorldRadarTick()
    if not R.enabled then
        return
    end
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbCanReadPlayerHistory) ~= "function"
        or not SMBManagerServer.smbCanReadPlayerHistory() then
        smbManagerServerWorldRadarSetEnabled(false)
        return
    end
    if smbManagerServerWorldRadarMoved() then
        smbManagerServerWorldRadarRequest(false)
    end
    if smbManagerServerWorldRadarOverWindow() then
        smbManagerServerWorldRadarHide()
        return
    end
    local x, y, z = smbManagerServerWorldRadarSquareUnderCursor()
    if x == nil then
        smbManagerServerWorldRadarHide()
        return
    end
    local key = smbManagerServerWorldRadarKey(x, y, z)
    local record = R.records[key]
    if record ~= nil then
        smbManagerServerWorldRadarShow(key, smbManagerServerWorldRadarDescribe(record))
        return
    end
    smbManagerServerWorldRadarShow(key, smbManagerServerWorldRadarMissText())
end

function smbManagerServerWorldRadarSetEnabled(on)
    local wanted = on == true
    if wanted and (type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbCanReadPlayerHistory) ~= "function"
        or not SMBManagerServer.smbCanReadPlayerHistory()) then
        wanted = false
    end
    if R.enabled == wanted then
        return R.enabled
    end
    R.enabled = wanted
    if not wanted then
        smbManagerServerWorldRadarHide()
        R.records = {}
        R.coverage = nil
        R.truncated = false
        R.anchorX, R.anchorY, R.anchorZ = nil, nil, nil
        R.expectedRequestId = nil
        return false
    end
    R.records = {}
    R.coverage = nil
    smbManagerServerWorldRadarRequest(true)
    return true
end

function smbManagerServerWorldRadarToggle()
    return smbManagerServerWorldRadarSetEnabled(not R.enabled)
end

function smbManagerServerWorldRadarIsEnabled()
    return R.enabled == true
end

if type(isServer) == "function" and isServer() then
    return
end

Events.OnTick.Add(smbManagerServerWorldRadarTick)
